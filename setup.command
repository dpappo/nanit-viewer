#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
uv sync --frozen
./scripts/build-app.sh
echo "Open build/Nanit Viewer.app to launch your camera viewer."
