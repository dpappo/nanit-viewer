#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
runtime_dir="${1:-$project_dir}"
app_dir="${2:-$project_dir/build/Nanit Viewer.app}"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$project_dir/LICENSE" "$app_dir/Contents/Resources/LICENSE"
xcrun swiftc -parse-as-library -file-prefix-map "$project_dir"=. -target "$(uname -m)-apple-macos14.0" -O -framework Cocoa -framework SwiftUI -framework AVKit -framework AVFoundation "$project_dir/native/Readiness.swift" "$project_dir/native/APIModels.swift" "$project_dir/native/ViewerModel.swift" "$project_dir/native/CameraSurface.swift" "$project_dir/native/PictureInPicture.swift" "$project_dir/native/ViewerViews.swift" "$project_dir/native/main.swift" -o "$app_dir/Contents/MacOS/Nanit Viewer"
mkdir -p "$project_dir/build/AppIcon.iconset"
xcrun swift "$project_dir/scripts/make-icon.swift" "$project_dir/build/AppIcon-1024.png"
for icon_size in 16 32 128 256 512; do
  sips -z "$icon_size" "$icon_size" "$project_dir/build/AppIcon-1024.png" --out "$project_dir/build/AppIcon.iconset/icon_${icon_size}x${icon_size}.png" >/dev/null
  retina_size=$((icon_size * 2))
  sips -z "$retina_size" "$retina_size" "$project_dir/build/AppIcon-1024.png" --out "$project_dir/build/AppIcon.iconset/icon_${icon_size}x${icon_size}@2x.png" >/dev/null
done
iconutil -c icns "$project_dir/build/AppIcon.iconset" -o "$app_dir/Contents/Resources/AppIcon.icns"
python3 - "$app_dir" "$runtime_dir" <<'PY'
import plistlib,sys
from pathlib import Path
app=Path(sys.argv[1])
info={"CFBundleExecutable":"Nanit Viewer","CFBundleIconFile":"AppIcon","CFBundleIdentifier":"com.personal.nanitviewer",
      "CFBundleName":"Nanit Viewer","CFBundleDisplayName":"Nanit Viewer",
      "CFBundleVersion":"1","CFBundleShortVersionString":"0.1.0",
      "CFBundlePackageType":"APPL","NSHighResolutionCapable":True,
      "LSMinimumSystemVersion":"14.0",
      "NSAppTransportSecurity":{"NSAllowsLocalNetworking":True},
      "NSLocalNetworkUsageDescription":"Receive live video from your Nanit camera on your Wi-Fi network."}
(app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
if sys.argv[2] != '--standalone':
    (app/'Contents/Resources/project-path.txt').write_text(str(Path(sys.argv[2]).resolve()))
PY
if [[ "$runtime_dir" != --standalone ]]; then
  codesign --force --sign - "$app_dir"
fi
echo "Built $app_dir"
