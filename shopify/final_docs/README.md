# Health Tribe Integration v1.1.0 — local final release candidate
Use the existing Python 3.9 .venv. Installer preview and apply require exact Phase 4 source fingerprints. Do not run unrestricted pytest.

```
cd ~/health-tribe-integrations/shopify
source .venv/bin/activate
python ~/Downloads/install_final_v1_1.py --apply
python final_release.py --build
```
Expected full regression 364 passed, then `~/Downloads/Health_Tribe_Integration_v1.1_source.zip` produced. If output exists use `--output ~/Downloads/Health_Tribe_Integration_v1.1_source_2.zip`; no overwrite. Source-only isolated regression excludes local secret/bootstrap files and DBs. Source archive includes Mac report, test evidence, manifest, existing phase docs, current source and safe tests. The package is a developer handover, not deployment approval.

Optional explicitly requested read-only live acceptance: `python final_live_read.py --execute` (uses existing trusted local credential helper, excluded from ZIP). Optional `--test-order-id` for existing known dummy order. Live writes prohibited until explicitly approved. No production deployment.

Read PROJECT_MEMORY, API_REGISTRY, FUNCTIONAL_RULES, DATABASE_CONTRACTS, IMPLEMENTATION_STATUS, TEST_REPORT, KNOWN_LIMITATIONS, CHANGELOG first. BACKEND_INTEGRATION, ADMIN_WORKFLOWS, POSTGRESQL_SCHEMA_PROPOSAL, E2E_TEST_PLAN and PRODUCTION_READINESS define next owner responsibilities. Historical phase docs are retained for detailed contracts and chronology. Word handover summarizes architecture and workflows. OpenAPI and JSON evidence reflect actual offline routes and mock transports, not live Shopify results.
