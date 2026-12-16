# Health Tribe — Phase 9 Confirmed Performance Bottlenecks

## 1. Bottleneck 1 — Authenticated Cold Start to Interactive `DiscoverPage` (`4,210.5 ms` p50 vs `< 2,000 ms` Target)

**Observed Evidence (`n=10` cold starts on `24116RNC1I`):**
1. **`secure_storage_ready` (`1,311.5 ms` p50):** `FlutterSecureStorage` / Android Keystore first read takes **~1.15 seconds** after `first_flutter_frame` (`164.5 ms`).
2. **`session_restore_done` -> `profile_ready` (`+1,034 ms` gap, `1,900.5 ms` -> `2,934.5 ms`):** `AuthProvider` initialization and profile hydration take **~1.03 seconds** before `AuthSwitchGate` proceeds to `onboardingStageProvider`.
3. **`profile_ready` -> `discover_mount` (`+398 ms`):** Riverpod provider resolution and `BottomNavShell` / `DiscoverPage` mount.
4. **`discover_mount` -> `discover_interactive` (`+878 ms`, `3,332.5 ms` -> `4,210.5 ms`):** Sequential waterfall of `GET /api/discovery/filters` (`476 ms`) followed by `GET /api/discovery/filters/{id}/content` (`355 ms`).

**Focused Recommendations (For Future Phase):**
- Pre-warm `TokenVault` / `SecureStore` read concurrently with `HiveService.init()` in `main()` rather than waiting until `AuthSwitchGate` post-frame.
- Cache minimal `AuthProvider` profile summary alongside `OnboardingRoutingSnapshot` so `profile_ready` does not block `AuthSwitchGate` for ~1.0s.
- Speculatively prefetch `GET /api/discovery/filters` on `session_restore_done` when `OnboardingRoutingSnapshot` is `home`.

---

## 2. Bottleneck 2 — Duplicate `POST /api/push/register` Calls at Startup

**Observed Evidence ([phase9_api_request_trace.csv](./phase9_api_request_trace.csv)):**
- `POST /api/push/register` fired **3 times** during a single cold startup (`id=6` at `2,237 ms`, `id=7` at `2,243 ms`, `id=8` at `2,938 ms`).
- Contributed to peak request concurrency reaching `7–10` during startup.

**Focused Recommendation:**
- Add single-flight / idempotent deduplication in `PushNotificationService` for `POST /api/push/register` per session/token.

---

## 3. Bottleneck 3 — Raster Thread Frame Budget Exceeded During Sustained `DiscoverPage` Scrolling

**Observed Evidence ([phase9_frame_performance.csv](./phase9_frame_performance.csv)):**
- UI thread is well within the `16.67 ms` (60 Hz) budget (`ui_p50`: `0.58–1.54 ms`, `ui_p90`: `0.74–5.21 ms`).
- Raster thread (`Impeller Vulkan` on `24116RNC1I`) averaged `17.28–22.70 ms` median (`p90: 23.53–25.42 ms`) during continuous/rapid scroll batches 1–6, missing `40–60` of `60` frame deadlines per batch.

**Focused Recommendation:**
- Profile `DiscoverPage` card shadows, `BackdropFilter` / blur, or `ClipRRect` layers in DevTools Rasterize view and replace expensive saveLayer/elevation passes with pre-composited borders or `RepaintBoundary` isolation.
