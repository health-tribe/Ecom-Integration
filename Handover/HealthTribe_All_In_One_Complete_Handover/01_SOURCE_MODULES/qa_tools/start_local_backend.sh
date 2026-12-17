#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${HT_SUPPORT_PORT:-8765}"
DB_PATH="${HT_SUPPORT_REF_DB:-$ROOT_DIR/qa_tools/runtime/qa_support_active.db}"
SANDBOX_DIR="${HT_SUPPORT_SANDBOX_DIR:-$ROOT_DIR/qa_tools/runtime/sandbox}"

if [ ! -f "$DB_PATH" ]; then
  bash "$ROOT_DIR/qa_tools/reset_qa_db.sh" "$DB_PATH"
fi

HT_SUPPORT_PORT="$PORT" \
HT_SUPPORT_REF_DB="$DB_PATH" \
HT_SUPPORT_SANDBOX_DIR="$SANDBOX_DIR" \
  exec "$ROOT_DIR/shopify/.venv/bin/python" "$ROOT_DIR/qa_tools/local_support_ref_server.py"
