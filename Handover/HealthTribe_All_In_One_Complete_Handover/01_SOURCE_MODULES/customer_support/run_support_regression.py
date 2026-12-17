"""Explicitly allowlisted regression runner for customer_support (Python 3.9+)."""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPO_ROOT = ROOT.parent

SAFE_SUPPORT_TESTS = [
    "customer_support/tests/test_domain_models.py",
    "customer_support/tests/test_lifecycle_and_tickets.py",
    "customer_support/tests/test_security_and_rbac.py",
    "customer_support/tests/test_integrations_and_isolation.py",
    "customer_support/tests/test_api_and_persistence.py",
    "customer_support/tests/test_categories_and_forms.py",
    "customer_support/tests/test_queues_and_routing.py",
    "customer_support/tests/test_assignments_concurrency.py",
    "customer_support/tests/test_partner_cases.py",
    "customer_support/tests/test_relationships_and_participants.py",
    "customer_support/tests/test_phase1b_api.py",
    "customer_support/tests/test_phase2a_bridges.py",
    "customer_support/tests/test_phase2a_context_and_api.py",
    "customer_support/tests/test_phase2b_calendars_and_policies.py",
    "customer_support/tests/test_phase2b_sla_and_escalation.py",
    "customer_support/tests/test_phase2c_ingestion_and_rules.py",
    "customer_support/tests/test_phase2c_worker_concurrency_and_sla_recovery.py",
    "customer_support/tests/test_phase2c_corrections_def_01_08.py",
    "customer_support/tests/test_phase3a_resolution_and_finance.py",
    "customer_support/tests/test_phase3b_evidence_and_quarantine.py",
    "customer_support/tests/test_phase3c_notifications_and_deeplinks.py",
    "customer_support/tests/test_phase3abc_combined_e2e.py",
    "customer_support/tests/test_phase3_hardening_defects.py",
    "customer_support/tests/test_stage1_canonical_alignment.py",
    "customer_support/tests/test_def_3c_04_callback_identity_and_dispatch_proof.py",
    "customer_support/tests/test_phase4a_kb_feedback_and_reports.py",
    "customer_support/tests/test_phase4c_conversational_support.py",
    "customer_support/tests/test_human_channels_and_callbacks.py",
    "customer_support/tests/test_callback_operations_centralized.py",
    "customer_support/tests/test_stage5_end_to_end_matrix.py",
    "customer_support/tests/test_stage5_individual_scenarios.py",
    "customer_support/tests/test_final_engineering_closures.py",
    "customer_support/tests/test_admin_extensions_acceptance.py",
    "customer_support/tests/test_admin_export_security_hardening.py",
    "customer_support/tests/test_ml_safety_p0_durability_and_privacy.py",
]

if __name__ == "__main__":
    missing = [rel for rel in SAFE_SUPPORT_TESTS if not (REPO_ROOT / rel).is_file()]
    if missing:
        print("Missing allowlisted support tests:", missing)
        sys.exit(1)
    print("Running explicitly allowlisted customer_support tests only.", flush=True)
    sys.exit(
        subprocess.run(
            [sys.executable, "-m", "pytest", *SAFE_SUPPORT_TESTS, "-q"],
            cwd=REPO_ROOT,
        ).returncode
    )
