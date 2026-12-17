#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNTIME_DIR="$ROOT_DIR/qa_tools/runtime"
SRC_QA_DB="$ROOT_DIR/backups/pre_consolidated_hardening_20261216T101500Z/qa_support_reference_v1.db"
TARGET_DB="${1:-$RUNTIME_DIR/qa_support_active.db}"

mkdir -p "$RUNTIME_DIR" "$RUNTIME_DIR/sandbox"
cp "$SRC_QA_DB" "$TARGET_DB"
echo "Reset disposable QA DB -> $TARGET_DB (original support_reference.db preserved untouched)"
