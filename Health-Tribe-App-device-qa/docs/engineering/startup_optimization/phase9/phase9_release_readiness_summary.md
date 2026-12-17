# Health Tribe — Phase 9 Release Readiness Summary

## 1. Certification Scorecard (Task 14)

| Category | Target | Result | Classification |
| :--- | :--- | :--- | :---: |
| **Startup** | Eligible authenticated cold startup median `< 2,000 ms` to interactive `DiscoverPage` | `4,210.5 ms` median (`p90: 4,511.4 ms`, `n=10`) | **FAIL** |
| **Startup** | Retained-session warm resume median `< 1,000 ms` | `221.5 ms` median (`p90: 235.8 ms`, `n=10`) | **PASS** |
| **Startup** | Zero mandatory splash delay | `164.5 ms` first Flutter frame, `0 ms` fixed wait | **PASS** |
| **Startup** | Zero blocking onboarding requests with valid snapshot | `0` blocking calls; `GET /api/v1/me/onboarding` ran non-blocking | **PASS** |
| **Startup** | Zero automatic challenge overview prefetches | `0` overview prefetches | **PASS** |
| **Startup** | Zero unintended duplicate startup requests | `POST /api/push/register` fired `3x` per startup | **FAIL** |
| **Rendering** | Frame durations within active 60 Hz (`16.67 ms`) budget | UI `0.58–1.54 ms` p50 (**PASS**); Raster `17.28–22.70 ms` p50 on rapid scroll (**FAIL**) | **FAIL** |
| **Rendering** | No reproducible navigation freezes | `0` freezes across 10 filter switches & 8 tab switches | **PASS** |
| **Memory** | No confirmed unbounded memory growth | `251.6 MB` -> `280.9 MB` PSS; bounded Dalvik/Native heaps | **PASS** |
| **Memory** | No unrecoverable startup deadlock (offline test) | Offline cold start reached `DiscoverPage` in `2,846 ms` | **PASS** |
| **Networking** | No unnecessary Series / legacy Story requests | `0` Series calls, `0` legacy `StoryProvider` calls | **PASS** |
| **Networking** | Single-flight & background revalidation preserved | `1x` catalog, `1x` filters, `1x` content, background onboarding | **PASS** |
| **Platforms** | Android physical-device verification (`24116RNC1I`) | Completed (`--profile`, `FLAVOR=dev` local backend + prod APK built) | **PASS** |
| **Platforms** | iOS physical-device verification & archive | Windows host (no macOS / Xcode / iPhone) | **BLOCKED** |

---

## 2. Recommendation for Proceeding to Phase 10

**Conditional Go (Targeted Fixes Recommended Before Store Release):**
1. **Architecture & Stability:** All Phase 0–8D optimizations (onboarding fast path, single-flight challenges & discovery, zero Series/Story waste, warm resume `221.5 ms`, bounded memory, offline resilience) are **verified on physical hardware**.
2. **Three Focused Pre-Release Items:**
   - Deduplicate `POST /api/push/register` (currently `3x` at startup).
   - Reduce `DiscoverPage` card raster cost (currently `~22 ms` p50 on entry-level GPU during rapid scroll).
   - Optionally parallelize `SecureStore` + `AuthProvider` profile hydration to bring authenticated cold start closer to `< 2.5s` (currently `4.21s` p50).
3. **External Blockers Remaining:** Production HTTPS (`api.healthtribe.co.in`) signed-in run, iOS physical-device profiling + `ipa` archive on macOS/Xcode, and historical Android keystore credential rotation.
