# Phase 4 progress register
4.01 Implemented opt-in persisted catalogue schedule and checkpoint resume.
4.02 Implemented opt-in SKU schedules; refresh UNKNOWN/STALE records including webhook invalidation when inbox wired.
4.03 Partial: merchant-bound GraphQL attribution, validated OAuth callback/exchange/refresh and legacy verification inbound. Older/unattributed and webhook ingress remain unassigned, fail closed in explorer.
4.04 Implemented offline-only ledger quarantine, with explicit all-writers-stopped prerequisite. Automatic distributed recovery remains pending.
4.05 Partial: local ledger evidence and read-only pinned candidate inspection; ambiguous refund/return remains manual review.
4.06 Implemented local process-independent scheduler lock; existing order and revision fences reused. Multi-host fencing pending.
4.07 Targeted audit/testing: schedule isolation, authenticated merchant binding, existing API authorization regression, historical candidate ownership. Full production audit pending.
4.08 Targeted sanitisation tests and known credential prefix improvements. Arbitrary sensitive data disguised as approved identifiers and legacy records require additional review.
4.09 Configurable retention and optional expired-record purge in foreground worker; physical compaction and historical retention rewrite excluded.
4.10 16 new offline tests including restart, failure backoff, duplicate prevention, candidate ownership, retention and return shape. Combined available 200 passed; full Mac target 355 pending.
