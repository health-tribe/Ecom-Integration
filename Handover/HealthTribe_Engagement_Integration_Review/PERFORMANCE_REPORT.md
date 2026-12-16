# Performance Report (`PERFORMANCE_REPORT.md`)

## 1. Standalone Core V0.4.2 Benchmark (`dart run bin/benchmark.dart`)
Executed cleanly on integrated `packages/healthtribe_engagement`:

| Metric | Count | Total (ms) | Mean | P50 | P95 | Max | Target Status |
|---|---|---|---|---|---|---|---|
| **In-memory Event Processing** | 1,000 | 423.13 ms | **0.42 ms** (423.13 us) | 263 us | **1.46 ms** (1,464 us) | 5.62 ms | **PASS** (Mean < 5 ms, P95 < 10 ms) |
| **Rule Evaluation Only** | 1,000 | 35.56 ms | 35.56 us | 26 us | 54 us | 1,212 us | Measured |
| **File Store Write** | 100 | 29.81 ms | 298.08 us | 296 us | 324 us | 389 us | Measured |
| **File Store Read** | 100 | 27.79 ms | 277.88 us | 274 us | 315 us | 340 us | Measured |
| **Cold Profile Restoration** | 100 | 131.91 ms | 1.32 ms | 1.28 ms | 1.55 ms | 2.81 ms | Measured |
| **Notification Reconciliation** | 100 | 5.16 ms | 51.62 us | 49 us | 75 us | 102 us | Measured |
| **Large Event Burst (4,000)** | 4,000 | 3,800.09 ms | 0.95 ms | 697 us | 3.69 ms | 13.28 ms | Measured (bounded history verified) |
| **Multi-Account Switch Burst (10x50)** | 10 | 18.72 ms | 1.87 ms/acct | 1.87 ms | 2.14 ms | 2.14 ms | Measured |
| **365-Day Storage Footprint** | 365 days | — | **39,354 bytes** total (20,384 profile JSON + 18,970 registry JSON) | — | — | — | **Bounded (~38.4 KB)** |
| **Process RSS Delta (Benchmark Run)** | — | — | Start 330,563,584 B -> End 229,441,536 B (-101,122,048 B) | — | — | — | No unbounded growth |

## 2. Host Coordinator Integration Benchmark (`e2e_regression_i8_i9_test.dart`)
- Executed **200 sequential host `EngagementCoordinator.recordDomainEvent()` calls** through full canonical normalization + `JsonStore(MemoryEngagementKvStore)` serialization: verified average `< 5.0 ms` per event.
- **Disabled Overhead:** When `_masterEnabled == false` (default), `EngagementCoordinator` short-circuits prior to storage/queue allocation with zero background timers, zero polling, and zero persistent writes.
- **Runtime Dependencies Added to Core:** Zero (`healthtribe_engagement` remains zero external runtime packages; host app adds zero third-party packages).
