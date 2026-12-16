"""Loopback account UI and authenticated camera lifecycle."""
import argparse
import asyncio
import contextlib
import logging
import os
from pathlib import Path
import sys
import time
import re
import fcntl
import secrets
from urllib.parse import urlsplit

import aiohttp
from aiohttp import web
from aionanit.client import NanitClient
from aionanit.exceptions import NanitAuthError, NanitError, NanitMfaRequiredError

from .state import TokenStore
from .media import MediaBridge

STATIC = Path(__file__).parent / "static"


@web.middleware
async def local_only(request, handler):
    try:
        host = urlsplit("http://" + request.host).hostname
        origin = request.headers.get("Origin")
        foreign = origin and origin != f"{request.scheme}://{request.host}"
        if host not in {"127.0.0.1", "localhost", "::1"} or foreign:
            raise web.HTTPForbidden(text="Local access only")
        if request.headers.get("Sec-Fetch-Site") == "cross-site":
            raise web.HTTPForbidden(text="Local access only")
        if request.method == "POST" and request.content_type != "application/json":
            raise web.HTTPUnsupportedMediaType(text="JSON required")
    except ValueError:
        raise web.HTTPForbidden(text="Local access only") from None
    response = await handler(request)
    response.headers["Cache-Control"] = "no-store"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; script-src 'self'; style-src 'self'; "
        "media-src 'self' blob:; worker-src 'self' blob:; connect-src 'self'; "
        "frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
    )
    return response


class Viewer:
    def __init__(self, state_dir: Path, media_dir: Path, instance_id: str):
        self.store = TokenStore(state_dir)
        self.media_dir = media_dir
        self.session = None
        self.client = None
        self.babies = []
        self.authenticated = False
        self.error = ""
        self.pending_mfa = None
        self.auth_lock = asyncio.Lock()
        self.bridge = MediaBridge(media_dir, state_dir)
        self.instance_id = instance_id

    async def open(self):
        self.session = aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=20))
        self.client = NanitClient(self.session)
        saved = self.store.load()
        if saved:
            self.client.restore_tokens(**saved)
            self.watch_tokens()
            try:
                self.babies = await self.client.async_get_babies()
                self.authenticated = True
            except NanitAuthError:
                self.store.clear()
                self.error = "Your Nanit session expired. Please sign in again."
            except NanitError:
                self.error = "Could not reach Nanit. Please retry signing in."

    def watch_tokens(self):
        self.client.token_manager.on_tokens_refreshed(self.store.save)

    def status(self):
        return {
            "app_id": "personal-nanit-viewer",
            "instance_id": self.instance_id,
            "authenticated": self.authenticated,
            "mfa_required": bool(self.pending_mfa),
            "error": self.error,
            "cameras": [{"uid": b.camera_uid, "baby_uid": b.uid,
                         "name": b.name or "Nanit camera", "online": b.camera_connected}
                        for b in self.babies if b.camera_uid],
            "stream": self.bridge.status() if self.bridge else {"state": "stopped"},
        }

    async def login(self, data):
        async with self.auth_lock:
            self.error = ""
            try:
                if data.get("mfa_code"):
                    pending = self.pending_mfa
                    if not pending or time.monotonic() - pending[4] > 300:
                        self.pending_mfa = None
                        return {"error": "Verification expired. Please sign in again."}, 400
                    email, password, challenge, candidate, _ = pending
                    tokens = await candidate.async_verify_mfa(
                        email, password, challenge, str(data["mfa_code"]).strip())
                else:
                    email, password = data.get("email"), data.get("password")
                    if not isinstance(email, str) or not email.strip() or not isinstance(password, str) or not password:
                        return {"error": "Enter your Nanit email and password."}, 400
                    candidate = NanitClient(self.session)
                    try:
                        tokens = await candidate.async_login(email.strip(), password)
                    except NanitMfaRequiredError as challenge:
                        self.pending_mfa = (email.strip(), password, challenge.mfa_token, candidate, time.monotonic())
                        return {"mfa_required": True}, 200
                if self.bridge:
                    await self.bridge.stop()
                await self.client.async_close()
                self.authenticated = False
                self.babies = []
                self.client = candidate
                self.pending_mfa = None
                self.store.save(**tokens)
                self.watch_tokens()
                self.babies = await self.client.async_get_babies()
                self.authenticated = True
                return self.status(), 200
            except NanitMfaRequiredError:
                return {"error": "Verification code was not accepted. Try again."}, 401
            except NanitAuthError:
                return {"error": "Nanit did not accept those credentials or verification code."}, 401
            except (NanitError, aiohttp.ClientError, TimeoutError):
                return {"error": "Could not reach Nanit. Please try again."}, 502

    async def logout(self):
        async with self.auth_lock:
            if self.bridge:
                await self.bridge.stop()
            await self.client.async_close()
            self.client = NanitClient(self.session)
            self.store.clear()
            self.authenticated = False
            self.babies = []
            self.pending_mfa = None
            self.error = ""

    async def close(self):
        self.pending_mfa = None
        if self.bridge:
            await self.bridge.stop()
        await self.client.async_close()
        await self.session.close()


VIEWER = web.AppKey("viewer", Viewer)


async def status(request):
    return web.json_response(request.app[VIEWER].status())


async def login(request):
    try:
        data = await request.json()
        if not isinstance(data, dict):
            raise ValueError
    except (ValueError, TypeError):
        return web.json_response({"error": "Invalid request."}, status=400)
    data, code = await request.app[VIEWER].login(data)
    return web.json_response(data, status=code)


async def logout(request):
    await request.app[VIEWER].logout()
    return web.json_response({"ok": True})


async def index(request):
    return web.FileResponse(STATIC / "index.html")


async def start_stream(request):
    viewer = request.app[VIEWER]
    async with viewer.auth_lock:
        if not viewer.authenticated:
            return web.json_response({"error": "Please sign in first."}, status=401)
        try:
            data = await request.json()
            baby = next((b for b in viewer.babies if b.camera_uid == data.get("camera_uid")), None)
            if not baby:
                raise ValueError
            camera = viewer.client.camera(baby.camera_uid, baby.uid, prefer_local=False)
            await viewer.bridge.start(camera, data.get("mode", "auto"))
        except (ValueError, TypeError, AttributeError):
            return web.json_response({"error": "Choose an available camera and connection."}, status=400)
    return web.json_response(viewer.status())


async def stop_stream(request):
    await request.app[VIEWER].bridge.stop()
    return web.json_response({"ok": True})


async def media_file(request):
    name = request.match_info["name"]
    if not re.fullmatch(r"index\.m3u8|seg[0-9]+\.ts", name):
        raise web.HTTPNotFound()
    path = request.app[VIEWER].media_dir / name
    if not path.is_file():
        raise web.HTTPNotFound()
    response = web.FileResponse(path)
    response.content_type = "application/vnd.apple.mpegurl" if name.endswith(".m3u8") else "video/mp2t"
    return response


async def lifecycle(app):
    viewer = app[VIEWER]
    await viewer.open()
    yield
    await viewer.close()


def create_app(state_dir: Path, media_dir: Path, *, instance_id: str | None = None) -> web.Application:
    app = web.Application(middlewares=[local_only], client_max_size=8192)
    app[VIEWER] = Viewer(state_dir, media_dir, instance_id or secrets.token_urlsafe(24))
    app.cleanup_ctx.append(lifecycle)
    app.router.add_get("/api/status", status)
    app.router.add_post("/api/login", login)
    app.router.add_post("/api/logout", logout)
    app.router.add_post("/api/start", start_stream)
    app.router.add_post("/api/stop", stop_stream)
    app.router.add_get("/media/{name}", media_file)
    app.router.add_get("/", index)
    app.router.add_static("/static/", STATIC)
    return app


async def watch_parent(app):
    # The Mac app holds the only writer. EOF follows even an uncatchable app crash.
    loop = asyncio.get_running_loop()
    fd = sys.stdin.fileno()

    def readable():
        if not os.read(fd, 1024):
            loop.remove_reader(fd)
            raise web.GracefulExit()

    loop.add_reader(fd, readable)
    try:
        yield
    finally:
        loop.remove_reader(fd)


def acquire_instance_lock(directory: Path, timeout: float = 0):
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    handle = (directory / "instance.lock").open("a+b")
    (directory / "instance.lock").chmod(0o600)
    deadline = time.monotonic() + timeout
    while True:
        try:
            fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            return handle
        except BlockingIOError:
            if time.monotonic() >= deadline:
                handle.close()
                raise RuntimeError("A viewer already owns this account session.") from None
            time.sleep(0.1)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--instance-id")
    parser.add_argument("--watch-stdin", action="store_true")
    parser.add_argument("--data-dir", type=Path,
                        default=Path(__file__).resolve().parents[1] / ".local")
    args = parser.parse_args()
    logging.basicConfig(level=logging.ERROR)
    # Vendor diagnostics may include camera identities; keep them out of public logs.
    logging.getLogger("aionanit").disabled = True
    try:
        # A just-crashed viewer may still be closing its camera and FFmpeg.
        handle = acquire_instance_lock(args.data_dir, timeout=15 if args.watch_stdin else 0)
    except RuntimeError as error:
        raise SystemExit(str(error)) from None
    with handle:
        app = create_app(args.data_dir / "state", args.data_dir / "media", instance_id=args.instance_id)
        if args.watch_stdin:
            app.cleanup_ctx.insert(0, watch_parent)
        web.run_app(app, host="127.0.0.1", port=args.port, access_log=None,
                    print=lambda _: None, shutdown_timeout=5)


if __name__ == "__main__":
    main()
