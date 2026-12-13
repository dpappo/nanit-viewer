#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
exec .venv/bin/python -m nanit_viewer.app --port 8765
