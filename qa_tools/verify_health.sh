#!/usr/bin/env bash
set -euo pipefail
PORT="${HT_SUPPORT_PORT:-8765}"
curl -sf "http://127.0.0.1:${PORT}/health"
echo ""
curl -sf -H "Authorization: Bearer ops-token-1" "http://127.0.0.1:${PORT}/api/v1/support/admin/categories" >/dev/null
echo "Admin API verified healthy on http://127.0.0.1:${PORT}"
curl -sf -H "Authorization: Bearer cust-token-1" "http://127.0.0.1:${PORT}/api/v1/support/customer/suppression-summary"
echo ""
