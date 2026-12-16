# Performance Report — V0.4.2

## Environment & Methodology

- **Host:** macOS arm64 (`darwin-arm64`), Dart SDK `3.12.2` (stable)
- **Script:** [bin/benchmark.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_engagement/bin/benchmark.dart)
- **Command:** `dart run bin/benchmark.dart`
- **Scope:** Synthetic microbenchmarks on local Dart VM (`MemoryStore`, `FilePort` on temp directory, `FakeNotificationPort`, `HealthTribeNotificationBridge`). Not a physical mobile device battery/UI startup test.

## Measured Results

| Benchmark | Iterations | Total (ms) | Mean (us) | P50 (us) | P95 (us) | P99 (us) | Max (us) |
|---|---:|---:|---:|---:|---:|---:|---:|
| Event processing (`MemoryStore`) | 1,000 | 453.94 | 453.94 (0.45 ms) | 273 | 1,568 (1.57 ms) | 1,984 | 6,018 |
| Rule evaluation + candidate selection | 1,000 | 41.32 | 41.32 | 33 | 81 | 202 | 1,640 |
| Persistent write (`JsonStore` + `FilePort`) | 100 | 31.40 | 314.04 | 310 | 347 | 378 | 397 |
| Persistent read (`JsonStore` + `FilePort`) | 100 | 29.04 | 290.35 | 286 | 327 | 340 | 398 |
| Cold profile restoration (`activate` + `reconcile`) | 100 | 135.06 | 1,350.60 (1.35 ms) | 1,303 | 1,511 | 2,264 | 2,939 |
| Notification reconciliation (10 valid, 10 orphan, 10 ext) | 100 | 5.31 | 53.10 | 50 | 84 | 93 | 97 |
| Large event burst (`4,000`) | 4,000 | 4,224.34 | 1,056.08 (1.06 ms) | 711 | 3,936 (3.94 ms) | 7,105 | 33,625 |
| Multi-account profiles (`10 × 50`) | 10 | 20.71 | 2,070.70 | 2,014 | 2,629 | 2,629 | 2,629 |

## Storage Footprint (365-Day Simulated User Journey)

- **Profile JSON (`FilePort`):** `20,384` bytes (~19.9 KB)
- **Notification Registry JSON (`FilePort`):** `18,970` bytes (~18.5 KB)
- **Combined 365-day footprint:** `39,354` bytes (~38.4 KB)

## Process Memory (`ProcessInfo.currentRss`)

- **RSS at start:** `331,235,328` bytes (~315.9 MB)
- **RSS at end:** `229,670,912` bytes (~219.0 MB)
- **RSS delta:** `-101,564,416` bytes (GC reclaimed initial allocation; bounded memory across burst & 365-day runs)

## Target Comparison

| Target | Measured | Status |
|---|---|---|
| In-memory event processing average `< 5 ms` | `0.45 ms` (1,000 events) / `1.06 ms` (4,000 burst) | Met in synthetic benchmark |
| P95 in-memory event processing `< 10 ms` | `1.57 ms` (1,000 events) / `3.94 ms` (4,000 burst) | Met in synthetic benchmark |
| Bounded storage growth | `39,354` bytes after 365 days | Met |
| No background polling | Event-driven + explicit `tick()`/`refresh()` | Met |
| No external AI or analytics calls | Pure local deterministic evaluation | Met |
| No new core runtime dependencies | `dependencies:` absent in core `pubspec.yaml` | Met |
