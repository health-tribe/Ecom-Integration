# Changelog
v1.1 Phase 2B candidate: 14 provider-neutral HTTP endpoints; four inventory modes, optional allocation, SKU overrides, snapshot freshness, pinned routes, protected test-only order and after-sales translation, same SQLite repository extension, 26 new offline tests. Reuses Phase 2A warehouse CRUD and provider discovery. Existing test allowlist extended, not replaced. No deployment or real financial operations.

## Python 3.9 compatibility hotfix
- Replace runtime PEP 604 optional annotations in inventory and order models with typing.Optional. No functional changes. Full Mac regression pending.
