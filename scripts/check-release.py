"""Check the actual ZIP after relocating it, without using a camera or saved account."""
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

SMOKE = """
import asyncio, shutil, ssl, sys
from pathlib import Path
from nanit_viewer.app import STATIC, VIEWER, create_app
from nanit_viewer.media import receiver_tls
from aionanit.camera import NanitCamera

async def check():
    assert Path(sys.prefix) == Path.cwd()
    assert ssl.create_default_context().get_ca_certs()
    assert (STATIC / 'index.html').is_file()
    assert Path(shutil.which('ffmpeg')).samefile(Path.cwd() / 'bin/ffmpeg')
    home = Path.home()
    app = create_app(home / 'state', home / 'media')
    viewer = app[VIEWER]
    await viewer.open()
    try:
        assert not viewer.status()['authenticated']
        receiver_tls(home / 'state', '127.0.0.1')
    finally:
        await viewer.close()

asyncio.run(check())
"""


def check(archive, work):
    with zipfile.ZipFile(archive) as z:
        license_file = Path(__file__).resolve().parents[1] / "LICENSE"
        if z.read("Nanit Viewer.app/Contents/Resources/LICENSE") != license_file.read_bytes():
            raise ValueError("Bundled license does not match the project's LICENSE")
        for name in z.namelist():
            path = Path(name)
            if not name.startswith("Nanit Viewer.app/") or any(part in {
                "..", ".local", ".venv", ".git", ".env", "tokens.json", "project-path.txt", ".DS_Store"
            } for part in path.parts) or path.suffix in {".m3u8", ".ts", ".pem", ".key", ".log", ".pyc"}:
                raise ValueError(f"Unexpected file in release: {name}")
            data = z.read(name)
            if any(value in data for value in (str(Path.home()).encode(), str(Path.cwd()).encode())):
                raise ValueError(f"Build machine path in {name}")
    subprocess.run(["ditto", "-x", "-k", archive, work], check=True)
    app = work / "Nanit Viewer.app"
    runtime = app / "Contents/Resources/runtime"
    binaries = runtime / "bin"
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    for binary in [app / "Contents/MacOS/Nanit Viewer", *binaries.iterdir(), *runtime.rglob("*.so")]:
        # Inspect dependencies only. A wheel's own LC_ID_DYLIB can name its build system.
        commands = subprocess.check_output(["otool", "-arch", "arm64", "-l", binary], text=True)
        for command in commands.split("Load command "):
            if "cmd LC_LOAD_DYLIB" in command or "cmd LC_LOAD_WEAK_DYLIB" in command:
                lib = command.split("name ", 1)[1].split(" (offset", 1)[0]
                if not lib.startswith(("/usr/lib/", "/System/Library/", "@rpath/libswift")):
                    raise ValueError(f"Non-system dependency in {binary.name}: {lib}")
    env = {"PATH": f"{binaries}:/usr/bin:/bin", "HOME": str(work)}
    subprocess.run([binaries / "python3", "-I", "-B", "-c", SMOKE], cwd=runtime, env=env, check=True)
    protocols = subprocess.check_output([binaries / "ffmpeg", "-hide_banner", "-protocols"], env=env)
    if not {b"http", b"rtmps", b"file"} <= set(protocols.split(b"Output:")[0].split()):
        raise ValueError("Missing FFmpeg input protocol")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    print("Relocated app, signature, privacy, libraries, account service and FFmpeg checks passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="Viewer test ") as temp:
        check(Path(sys.argv[1]).resolve(), Path(temp))
