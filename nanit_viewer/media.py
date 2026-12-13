"""Camera signaling, bounded LAN fallback and owned FFmpeg playback buffers."""
import asyncio
import contextlib
from datetime import datetime, timedelta, timezone
import ipaddress
from pathlib import Path
import secrets
import shutil
import ssl
import subprocess
import time

from aionanit.local_stream import LocalStreamServer
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

STALL_TIMEOUT = 20.0
HEALTH_INTERVAL = 1.0


def lan_address() -> str:
    address = subprocess.check_output(
        ["/usr/sbin/ipconfig", "getifaddr", "en0"], timeout=3, stderr=subprocess.DEVNULL
    ).decode().strip()
    parsed = ipaddress.ip_address(address)
    if not parsed.is_private or parsed.is_loopback:
        raise ValueError("Wi-Fi address unavailable")
    return address


def receiver_tls(directory: Path, address: str) -> ssl.SSLContext:
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    key = ec.generate_private_key(ec.SECP256R1())
    subject = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Personal Nanit receiver")])
    now = datetime.now(timezone.utc)
    certificate = (x509.CertificateBuilder().subject_name(subject).issuer_name(subject)
                   .public_key(key.public_key()).serial_number(x509.random_serial_number())
                   .not_valid_before(now - timedelta(minutes=5))
                   .not_valid_after(now + timedelta(days=30))
                   .add_extension(x509.SubjectAlternativeName([x509.IPAddress(ipaddress.ip_address(address))]), False)
                   .sign(key, hashes.SHA256()))
    key_path, cert_path = directory / "receiver-key.pem", directory / "receiver-cert.pem"
    key_path.touch(mode=0o600, exist_ok=True)
    key_path.chmod(0o600)
    key_path.write_bytes(key.private_bytes(serialization.Encoding.PEM,
                                         serialization.PrivateFormat.PKCS8,
                                         serialization.NoEncryption()))
    cert_path.write_bytes(certificate.public_bytes(serialization.Encoding.PEM))
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert_path, key_path)
    return context


class MediaBridge:
    def __init__(self, media_dir: Path, state_dir: Path):
        self.media_dir = media_dir
        self.state_dir = state_dir
        self.process = None
        self.task = None
        self.camera = None
        self.receiver = None
        self.phase = "stopped"
        self.transport = ""
        self.error = ""
        self.note = ""
        self.generation = 0
        self.lock = asyncio.Lock()
        self.publication_requested = False
        self.stage = ""
        self.diagnostic = ""

    def status(self):
        return {"state": self.phase, "transport": self.transport, "error": self.error,
                "note": self.note, "generation": self.generation,
                "diagnostic": self.diagnostic,
                "playlist": "/media/index.m3u8" if self.phase == "playing" else None}

    async def start(self, camera, mode: str):
        if mode not in {"auto", "local", "cloud"}:
            raise ValueError("Invalid streaming mode")
        async with self.lock:
            await self._stop()
            self.camera = camera
            self.phase, self.error, self.note, self.diagnostic = "connecting", "", "", ""
            self.task = asyncio.create_task(self._run(mode))

    async def _local_source(self):
        self.stage = "Wi-Fi address"
        address = await asyncio.to_thread(lan_address)
        self.stage = "Receiver certificate"
        tls = await asyncio.to_thread(receiver_tls, self.state_dir, address)
        self.receiver = LocalStreamServer(port=1935, host=address, ssl_context=tls, port_attempts=4)
        self.stage = "Receiver bind"
        await self.receiver.async_start()
        channel = self.receiver.register(self.camera.uid, secrets.token_urlsafe(24))
        source = self.receiver.publish_url(address, self.camera.uid)
        self.publication_requested = True
        self.stage = "Camera LAN publication request"
        await self.camera.async_start_streaming(rtmps_url=source)
        self.stage = "LAN publication wait"
        async with asyncio.timeout(12):
            while not channel.publishing:
                await asyncio.sleep(0.1)
        return self.receiver.flv_url(self.camera.uid), source

    async def _cloud_source(self):
        self.stage = "Cloud stream URL"
        source = await self.camera.async_get_stream_rtmps_url()
        self.publication_requested = True
        await self.camera.async_start_streaming(rtmps_url=source)
        return source, source

    async def _spawn(self, source: str):
        self.stage = "Media reader"
        executable = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
        self.media_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.process = await asyncio.create_subprocess_exec(
            executable, "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
            "-fflags", "+genpts+discardcorrupt", "-analyzeduration", "2000000",
            "-probesize", "2000000", "-i", source,
            "-map", "0:v:0", "-map", "0:a?", "-c:v", "copy", "-c:a", "aac",
            "-b:a", "64k", "-af", "aresample=async=1:first_pts=0",
            "-f", "hls", "-hls_time", "1", "-hls_list_size", "5",
            "-hls_delete_threshold", "6", "-start_number", str(self.generation * 1000000),
            "-hls_flags", "delete_segments+temp_file+omit_endlist+independent_segments",
            "-hls_segment_filename", str(self.media_dir / "seg%06d.ts"),
            str(self.media_dir / "index.m3u8"),
            stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)

    async def _wait_for_media(self):
        self.stage = "Playback buffer"
        async with asyncio.timeout(35):
            while True:
                if self.process.returncode is not None:
                    raise RuntimeError("Encoder did not receive playable video")
                playlist = self.media_dir / "index.m3u8"
                if playlist.exists() and playlist.read_text().count("#EXTINF") >= 3:
                    return
                await asyncio.sleep(0.2)

    async def _monitor(self, publish_url: str):
        self.stage = "Live media progress"
        started = keepalive = changed = time.monotonic()
        playlist = self.media_dir / "index.m3u8"
        previous = playlist.stat().st_mtime_ns
        while self.process.returncode is None:
            await asyncio.sleep(HEALTH_INTERVAL)
            now = time.monotonic()
            current = playlist.stat().st_mtime_ns
            if current != previous:
                previous, changed = current, now
            if now - changed >= STALL_TIMEOUT:
                raise RuntimeError("Camera video stalled")
            if now - keepalive >= 25:
                with contextlib.suppress(Exception):
                    async with asyncio.timeout(10):
                        await self.camera.async_start_streaming(
                            rtmps_url=publish_url, reconnect_on_failure=False)
                keepalive = time.monotonic()
            if now - started >= 2400:
                return
        raise RuntimeError("Camera stopped delivering video")

    async def _run(self, mode):
        try:
            self.stage = "Camera control connection"
            async with asyncio.timeout(45):
                await self.camera.async_start()
            choices = ["local", "cloud"] if mode == "auto" else [mode]
            for chosen in choices:
                try:
                    while True:
                        self.phase, self.transport = "connecting", chosen
                        self.generation += 1
                        source, publish_url = await (self._local_source() if chosen == "local" else self._cloud_source())
                        await self._spawn(source)
                        await self._wait_for_media()
                        self.phase = "playing"
                        await self._monitor(publish_url)
                        await self._dispose_source()
                except Exception as error:
                    self.diagnostic = f"{self.stage}: {type(error).__name__}"
                    await self._dispose_source()
                    if chosen == "local" and mode == "auto":
                        self.note = "Wi-Fi stream unavailable; using the cloud connection."
                        continue
                    raise
        except asyncio.CancelledError:
            raise
        except Exception as error:
            if not self.diagnostic:
                self.diagnostic = f"{self.stage}: {type(error).__name__}"
            self.phase = "error"
            self.error = "The camera did not deliver playable video. Check that it is online, close extra viewers, and retry."
            await self._dispose_source()
            if self.camera:
                with contextlib.suppress(Exception):
                    async with asyncio.timeout(5):
                        await self.camera.async_stop()

    async def _dispose_source(self):
        if self.publication_requested and self.camera:
            self.publication_requested = False
            with contextlib.suppress(Exception):
                async with asyncio.timeout(5):
                    await self.camera.async_stop_streaming()
        if self.process:
            if self.process.returncode is None:
                self.process.terminate()
                try:
                    await asyncio.wait_for(self.process.wait(), 3)
                except TimeoutError:
                    self.process.kill()
                    await self.process.wait()
            self.process = None
        if self.receiver:
            await self.receiver.async_stop()
            self.receiver = None
        if self.media_dir.exists():
            for path in self.media_dir.iterdir():
                if path.is_file():
                    path.unlink()

    async def _stop(self):
        if self.task:
            self.task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self.task
            self.task = None
        await self._dispose_source()
        if self.camera:
            with contextlib.suppress(Exception):
                async with asyncio.timeout(5):
                    await self.camera.async_stop()
            self.camera = None
        self.phase, self.transport, self.error, self.note = "stopped", "", "", ""

    async def stop(self):
        async with self.lock:
            await self._stop()
