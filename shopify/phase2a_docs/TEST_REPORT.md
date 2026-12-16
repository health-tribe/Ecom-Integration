# Test report — 2026-12-15
Archive baseline seven explicit modules: 100 passed before changes. After changes same seven plus test_phase2a.py: 122 passed (22 new). No unrestricted discovery. Other 13 allowlisted baseline modules omitted from archive. Expected full count if baseline remains unchanged: 277; not yet verified.

New tests: verification, activation with fresh verification, atomic switch and unsupported provider, in-flight lease and stale generation, guarded adapter, atomic catalogue publication and checkpoint retry, incremental refresh and missing variants, SKU uniqueness/version, warehouse eligibility, HTTP routes and actual sanitised trail payload, default authentication and role checks, partner isolation, mocked Shopify normalization, concurrent activation, stale checkpoint, failure status, active reauthorisation, OAuth callback state change, cross-connection mapping, superseded job, append-only audit, OpenAPI operation uniqueness.

Execution command used in sandbox:
`python -m pytest -q test_phase2a.py test_api_trail.py test_final_hardening.py test_integration_contracts.py test_inventory_processor.py test_merchant_admin.py test_shopify_adapter.py test_webhook_receiver.py`
Mac acceptance: `python run_regression.py` only. Installer does not execute tests.
