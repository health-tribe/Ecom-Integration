import sys
import subprocess

from pathlib import Path


ROOT = Path(__file__).resolve().parent

SAFE_TESTS = [
    "test_shopify_adapter.py",
    "test_merchant_admin.py",
    "test_integration_contracts.py",
    "test_financial_recovery.py",
    "test_incident_recovery.py",
    "test_incident_sync.py",
    "test_incidents.py",
    "test_event_worker.py",
    "test_lifecycle_projection.py",
    "test_event_normalizer.py",
    "test_reconciliation_service.py",
    "test_after_sales.py",
    "test_order_writer.py",
    "test_write_executor.py",
    "test_operation_ledger.py",
    "test_common_client.py",
    "test_inventory_processor.py",
    "test_webhook_receiver.py"
]

missing = [
    name for name in SAFE_TESTS
    if not (ROOT / name).is_file()
]

if missing:

    print("Missing regression files:", missing)
    sys.exit(1)

print("Running explicitly allowlisted tests only.",
      flush=True)

result = subprocess.run(
    [
        sys.executable,
        "-m", "pytest",
        *SAFE_TESTS,
        "-q"
    ],
    cwd=str(ROOT)
)

sys.exit(result.returncode)
