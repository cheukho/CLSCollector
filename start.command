#!/bin/zsh

set -euo pipefail

SCRIPT_DIR="${0:A:h}"
cd "$SCRIPT_DIR"

if [[ ! -x ".build/release/cls-collector" ]]; then
  swift build -c release
fi

exec ".build/release/cls-collector" \
  --db "$SCRIPT_DIR/data/cls_messages.sqlite3" \
  --md-dir "$SCRIPT_DIR/data/markdown" \
  --verbose
