# Running Physical-Device Test Plan (Step 2)

**Date:** 2026-12-15  
**Target Build:** Safe isolated development APK (`FLAVOR=dev`, local/mocked API — never production)

## 1. Device Preparation

- Verify connected Android device (Android 16 / API 36 detected during Step 2 setup; serial redacted).
- Do **not** uninstall any existing production Health Tribe installation.
- Ensure precise location permission (`While using the app` + `Use precise location`) and notification permission are granted when prompted.
- For local API testing on a physical device, configure `API_BASE_URL` to the development machine's LAN IP or `adb reverse tcp:8000 tcp:8000` (never `127.0.0.1` without `adb reverse`).

## 2. 12 Physical-Device Test Scenarios

| Test ID | Scenario | Target |
|---|---|---|
| `PHY-01` | 10-minute stationary GPS drift outdoors | `< 10 m` false distance |
| `PHY-02` | 100 m short walk (measured route) | Within `±10 m` |
| `PHY-03` | 500 m normal walk (measured route) | Within `±25 m` |
| `PHY-04` | 1 km outdoor run (measured route) | Within `±50 m` |
| `PHY-05` | 5 km outdoor run (measured route) | Within `±150 m` |
| `PHY-06` | 10 km outdoor run (measured route) | Within `±300 m` |
| `PHY-07` | 30-minute screen-locked recording | No unexplained stop or gap; foreground notification visible |
| `PHY-08` | 30-minute offline (airplane mode + GPS) + reconnect | 1 local session + 1 confirmed server session |
| `PHY-09` | Interruption recovery (kill/restart mid-run) | Restores paused with same UUID; gap excluded |
| `PHY-10` | Battery efficiency (screen-on vs screen-locked) | Record battery % delta and GPS gap comparison |
| `PHY-11` | Weak GPS (tree cover/tunnel/indoor) & recovery | Weak GPS warning shown; inaccurate fixes rejected; recovers |
| `PHY-12` | Multiple sessions (3 runs: 1 offline, 1 pause/resume) | 3 distinct UUIDs, accurate history, no duplicates |

## 3. Measurement & Privacy Rules

- **Distance error %:** `ABS(recorded - reference) / reference * 100`.
- **Stationary drift:** Report absolute accumulated metres.
- **Privacy-safe diagnostics:** Record only `RunDiagnostics` aggregate counts (`receivedSamples`, `acceptedSamples`, `rejectedAccuracy`, `rejectedStaleOrOrder`, `rejectedSpeed`, `rejectedDrift`, `longestGapSeconds`, `segmentCount`, `checkpointCount`, `storageFailureCount`). Never record raw latitude/longitude or addresses.
