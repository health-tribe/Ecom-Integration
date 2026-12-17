# Context

Frozen standalone `0.4.2` candidate inside `healthtribe_engagement/`.
Strict UI preservation: zero production UI pages, widgets, banners, dialogs, or bottom sheets; interventions navigate only to existing Health Tribe screens via verified contracts (disabling or falling back when unavailable). `example/` is strictly a developer testing harness and must never be integrated into production. Any visible UI change requires explicit approval from Nirmala.
Read `MASTER_SUMMARY.md`, `docs/HANDOVER.md`, `docs/VALIDATION_REPORT.md`, `docs/PERFORMANCE_REPORT.md`, `docs/INTEGRATION_READINESS.md`, `docs/UPDATED_KNOWN_LIMITATIONS.md`, and `docs/NATIVE_NOTIFICATION_TEST_PLAN.md`.
No main Flutter application, backend, PostgreSQL, AWS, staging, or production files were modified.
Outstanding requirements before production rollout: physical Android/iOS native notification testing and live authenticated backend verification.
