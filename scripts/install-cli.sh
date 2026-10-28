#!/bin/bash
# Build the `openowl` CLI and link it onto PATH.
#
# The CLI talks to a running openOwl over the control socket, so it needs no
# entitlements and can live outside the app bundle (AppleScript-free, scriptable).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
BIN_DIR="${OPENOWL_BIN_DIR:-$HOME/.local/bin}"

cd "$PROJECT_DIR/Tools/openowl"
swift build -c release

mkdir -p "$BIN_DIR"
ln -sfn "$PROJECT_DIR/Tools/openowl/.build/release/openowl" "$BIN_DIR/openowl"

echo "installed: $BIN_DIR/openowl -> $PROJECT_DIR/Tools/openowl/.build/release/openowl"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "note: add $BIN_DIR to PATH to run 'openowl' from anywhere" ;;
esac
