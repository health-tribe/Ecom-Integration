# KNOWN GAPS AND OWNERSHIP

| Item | Owner | Current Status | Notes |
|---|---|---|---|
| `~/health-tribe-integrations/phase6_contracts/` authoritative API contract | Agent B (Backend) | Pending | Directory does not exist yet; Admin wired to proposed `/api/admin/stage3/recommendations/*` contract with clean unavailable handling. |
| Backend `/api/admin/stage3/recommendations/*` endpoints & DB tables | Agent B (Backend) | Pending | Once mounted on `:8891`, verify `getOverview()`, `policies`, `preview`, `analytics`, `export`, `kill-switch`, and `audit-log` against live FastAPI. |
| Flutter consumer recommendation cards & consent settings (`REC • 01..33`) | Agent A (Flutter) | Out of Phase 6C scope | Admin publishes policies; Flutter consumes published config once backend endpoints exist. |
| Onboarding guides, engagement nudges, API-driven widget content management | Deferred | Explicitly deferred | Per Phase 6C brief, excluded from this delivery. |
| Live backend E2E verification against `:8891` | Agent B + Integration QA | Pending Agent B | Current browser E2E (`15/15` PASS) ran against simulated local API `:18896`; mark live integration verification after Agent B delivery. |
