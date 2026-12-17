# UNIFIED HEALTH TRIBE SYSTEM ARCHITECTURE (STAGE 5)

```mermaid
flowchart LR
  App["Flutter Consolidated App (integrate/stage5-final-app)"]
  Admin["Web Admin Portal (integrate/stage5-final-admin)"]
  BE["Canonical FastAPI Backend (integrate/stage5-final-backend)"]
  Sup["Customer Support Module (support.* 52 tables)"]
  Shop["Shopify Connector (local-testing M1-M4)"]
  PG["PostgreSQL 17.11"]

  App -->|"Cognito Bearer + API_BASE_URL"| BE
  Admin -->|"authGeneration + single-flight refresh + allowlist"| BE
  App -->|"17 Care Entrypoints (staging mount pending)"| Sup
  Admin -->|"/support-admin/* Plugin (staging mount pending)"| Sup
  BE -->|"Stage 3 Config / Push / Inbox / Wallet / KliK"| PG
  Sup -->|"isolated support.* schema"| PG
  BE -.->|"PYTHONPATH=shopify/ gated"| Shop
```

## Shared State, Shared Space & Time State Invariants
- **Single Time Anchor:** `TimeStateService` (`nextLocalMidnight` uses calendar-day `DateTime(y, m, d + 1)` handling DST cleanly) paired with backend `GET /api/config/shared-context?timezone=<IANA>`.
- **Single Session Fence:** `AuthSessionCleanupCoordinator` (`_sessionEpoch`) synchronously invalidates `Stage4RuntimeBindingCoordinator`, `AdvancedWidgetOrchestrator`, `LiveActivityBridge`, `WidgetNavigationCoordinator`, `NotificationActionCoordinator`, and `Stage3RuntimeConfigAdapter` across logout, forceLogout, same-account relogin, and A-to-B switch.
- **Privacy-Safe Shared Space:** `WidgetSharedSnapshotV3` stores non-PII 16-hex SHA-256 `accountScopeDigest` (`<= 16 KB`), never raw user IDs, tokens, GPS lat/lon, support text, or `lifetimeEarnedInr`.
