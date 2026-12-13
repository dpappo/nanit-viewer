# Releasing Nanit Viewer

The [README download](https://github.com/dpappo/nanit-viewer/releases/latest/download/Nanit-Viewer-macOS-arm64.zip) points to the latest published release. Keep the filename exactly `Nanit-Viewer-macOS-arm64.zip`. The link will return 404 until a full release with that asset is published. GitHub generates separate source archives.

## Before the first push

Check the proposed files **and the commit history** for names, email addresses, home paths, credentials, camera identifiers, and media. Adding an ignore rule leaves earlier commits intact. For a fresh public project, start with a reviewed source snapshot in a new folder and set a [GitHub no-reply commit email](https://docs.github.com/en/account-and-profile/how-tos/email-preferences/setting-your-commit-email-address) before the first commit. Preserve your private development history separately.

Keep `.local/`, `.env` files, keys, screenshots, logs, build directories, and design exports out of source control. Never zip a working checkout for distribution. The development app contains an absolute project path and depends on local tools.

## Prepare a draft on GitHub

1. From the default branch, open **Actions → Prepare Mac release → Run workflow** and supply a new tag such as `v0.1.0`.
2. The [workflow](../.github/workflows/release.yml) runs tests on Apple silicon, builds the app, checks the extracted ZIP, and attaches the ZIP and SHA-256 checksum to a **draft**. It uses ad hoc signing.
3. Review the draft and try the download on a clean Mac. Check first launch, sign-in, video, sound, Picture in Picture, and sign-out. Avoid sharing screenshots or diagnostic data from a real camera.
4. Publish when ready and mark it as the latest full release. Try the download from the README while signed out of GitHub.

## Build the same archive locally

Use an Apple silicon Mac with Xcode Command Line Tools and a recent [uv](https://docs.astral.sh/uv/) that provides standalone CPython 3.13.15. The build downloads the interpreter, locked wheels, and checksum-verified FFmpeg source. It compiles a small FFmpeg executable that uses system frameworks.

```sh
uv sync --frozen --python 3.13.15
./scripts/check.sh
python3 scripts/package-release.py
cd build
shasum -a 256 Nanit-Viewer-macOS-arm64.zip > SHA256SUMS.txt
```

The package check runs automatically. To repeat it from the repository root, run `python3 scripts/check-release.py build/Nanit-Viewer-macOS-arm64.zip`. Upload only the checked app ZIP and its checksum to a release.

## Developer ID and notarization

For a smoother first launch, use an Apple Developer ID Application identity on a trusted Mac. Set `DEVELOPER_ID_APPLICATION` to the identity name before running the local package script. It signs the helpers and app with the hardened runtime. Signing alone does not notarize a build.

Follow [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). After Apple accepts the submission, staple the ticket to the extracted app, recreate the ZIP with `ditto -c -k --norsrc --keepParent`, repeat the package check and Gatekeeper assessment, and regenerate the checksum. Update the release notes and README to describe the actual build. Keep signing credentials outside the repository.
