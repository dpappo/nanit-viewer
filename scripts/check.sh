#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
.venv/bin/python -m pytest -q
out=$(mktemp -d)
common=(-parse-as-library native/Readiness.swift native/APIModels.swift)
xcrun swiftc "${common[@]}" tests/native_readiness.swift -o "$out/readiness"
"$out/readiness"
common+=(-framework AppKit -framework AVKit native/ViewerModel.swift)
xcrun swiftc "${common[@]}" tests/native_recovery.swift -o "$out/recovery"
"$out/recovery"
xcrun swiftc "${common[@]}" native/CameraSurface.swift native/PictureInPicture.swift native/ViewerViews.swift tests/native_framing.swift -o "$out/framing"
"$out/framing"
