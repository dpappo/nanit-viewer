#!/usr/bin/env python3
"""Build the downloadable app from a new staging directory, never the working .app."""
from hashlib import sha256
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
PYTHON = "3.13.15"
FFMPEG = "ffmpeg-8.1.1"
SOURCE = FFMPEG + ".tar.xz"
DIGEST = "b6863adde98898f42602017462871b5f6333e65aec803fdd7a6308639c52edf3"
UV = os.environ.get("UV", "uv")
ARCHIVE = "Nanit-Viewer-macOS-arm64.zip"


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def build_media(work, runtime, notices):
    source = BUILD / SOURCE
    if not source.exists():
        downloaded = work / SOURCE
        run("curl", "-fSL", "--retry", "3", "https://ffmpeg.org/releases/" + SOURCE, "-o", downloaded)
        if sha256(downloaded.read_bytes()).hexdigest() != DIGEST:
            raise ValueError("Unexpected FFmpeg download")
        downloaded.replace(source)
    if sha256(source.read_bytes()).hexdigest() != DIGEST:
        raise ValueError(f"Invalid source archive: {source}")
    run("tar", "-xf", source, "-C", work)
    directory = work / FFMPEG
    run(ROOT / "scripts/build-ffmpeg.sh", cwd=directory)
    shutil.copyfile(directory / "ffmpeg", runtime / "bin/ffmpeg")
    (runtime / "bin/ffmpeg").chmod(0o755)
    for file in (source, directory / "COPYING.LGPLv2.1", ROOT / "scripts/build-ffmpeg.sh"):
        shutil.copy(file, notices)


def build_python(work, runtime, notices):
    # Use the standalone distribution, never the developer's venv or user packages.
    os.environ.setdefault("UV_PYTHON_INSTALL_DIR", str(work / "python"))
    run(UV, "python", "install", PYTHON, "--no-bin")
    exe = Path(subprocess.check_output(
        [UV, "python", "find", "--managed-python", "--no-project", PYTHON], text=True
    ).strip()).resolve()
    base = exe.parents[1]
    shutil.copy(exe, runtime / "bin/python3")
    lib = runtime / "lib/python3.13"
    shutil.copytree(base / "lib/python3.13", lib, ignore=shutil.ignore_patterns(
        "site-packages", "__pycache__", "*.pyc", "config-3.13-*", "idlelib",
        "tkinter", "_tkinter*", "ensurepip", ".DS_Store"))
    # uv substitutes the installation directory into CPython's build metadata.
    for config in lib.glob("_sysconfigdata*.py"):
        config.write_text(config.read_text().replace(str(base), "/usr/local"))
    requirements = work / "requirements.txt"
    run(UV, "export", "--frozen", "--no-dev", "--no-emit-project", "--no-emit-package",
        "aionanit", "-o", requirements, stdout=subprocess.DEVNULL)
    run(UV, "pip", "install", "--python", exe, "--only-binary", ":all:", "--require-hashes",
        "--target", work / "wheels", "-r", requirements)
    packages = lib / "site-packages"
    shutil.copytree(work / "wheels", packages, ignore=shutil.ignore_patterns(
        "bin", ".lock", "__pycache__", "*.pyc", "direct_url.json"))
    for folder in ("nanit_viewer", "vendor/aionanit/aionanit"):
        # Only source modules and the known web assets may enter from the checkout.
        for module in (ROOT / folder).rglob("*.py"):
            dest = packages / Path(folder).name / module.relative_to(ROOT / folder)
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(module, dest)
    static = packages / "nanit_viewer/static"
    static.mkdir()
    for name in ("app.js", "hls.min.js", "hls.LICENSE", "icon.svg", "index.html", "pip.css", "style.css"):
        shutil.copy(ROOT / "nanit_viewer/static" / name, static)
    shutil.copy(ROOT / "vendor/aionanit/LICENSE", notices / "aionanit-LICENSE.txt")


def sign(app, runtime):
    identity = os.environ.get("DEVELOPER_ID_APPLICATION", "-")
    options = ["--options", "runtime", "--timestamp"] if identity != "-" else []
    for binary in [*sorted((runtime / "bin").iterdir()), *sorted(runtime.rglob("*.so")), app]:
        run("codesign", "--force", "--sign", identity, *options, binary)
    run("codesign", "--verify", "--deep", "--strict", app)


def main():
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise SystemExit("Build this Apple silicon release on an arm64 Mac.")
    os.chdir(ROOT)
    BUILD.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=BUILD) as temp:
        work = Path(temp)
        app = work / "Nanit Viewer.app"
        runtime = app / "Contents/Resources/runtime"
        notices = app / "Contents/Resources/ThirdParty"
        notices.mkdir(parents=True)
        (runtime / "bin").mkdir(parents=True)
        build_python(work, runtime, notices)
        build_media(work, runtime, notices)
        run(ROOT / "scripts/build-app.sh", "--standalone", app)
        sign(app, runtime)
        archive = work / ARCHIVE
        run("ditto", "-c", "-k", "--norsrc", "--keepParent", app, archive)
        run("python3", ROOT / "scripts/check-release.py", archive)
        archive.replace(BUILD / ARCHIVE)
        print("Ready:", BUILD / ARCHIVE)


if __name__ == "__main__":
    main()
