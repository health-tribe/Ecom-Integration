import subprocess
import sys
from pathlib import Path
ROOT=Path(__file__).resolve().parent
SAFE_TESTS = [
    "test_final_stage.py",
    "test_phase4.py",
    "test_phase3a.py",
    "test_phase2c.py",
    "test_phase2b_orders.py",
    "test_phase2b_inventory.py",
    "test_phase2a.py",
    "test_api_trail.py",
    'test_final_hardening.py', 'test_shopify_adapter.py', 'test_merchant_admin.py',
    'test_integration_contracts.py', 'test_financial_recovery.py', 'test_incident_recovery.py',
    'test_incident_sync.py', 'test_incidents.py', 'test_event_worker.py',
    'test_lifecycle_projection.py', 'test_event_normalizer.py', 'test_reconciliation_service.py',
    'test_after_sales.py', 'test_order_writer.py', 'test_write_executor.py',
    'test_operation_ledger.py', 'test_common_client.py', 'test_inventory_processor.py', 'test_webhook_receiver.py'
]
if __name__ == '__main__':
    missing=[name for name in SAFE_TESTS if not (ROOT/name).is_file()]
    if missing:
        print('Missing safe tests:',missing)
        sys.exit(1)
    print('Running explicitly allowlisted tests only.',flush=True)
    sys.exit(subprocess.run([sys.executable,'-m','pytest',*SAFE_TESTS,'-q'],cwd=ROOT).returncode)
