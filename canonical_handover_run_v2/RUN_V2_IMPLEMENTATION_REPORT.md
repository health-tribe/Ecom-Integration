# Run V2 Implementation Report

**Figma Authority:** File `G4mbhkDGnL0x50vlNR5MmI`, Node `12640:11341` (`RUN2 01`–`RUN2 29`, 29 frames, 117 prototype interactions).

## Architecture & Module Reuse
Rather than building a parallel GPS or persistence engine, the Run V2 Figma experience directly wraps and upgrades the existing canonical Running stack:
- **Design Tokens & Real-Data Calculators** (`lib/features/challenges/presentation/widgets/run_v2_theme.dart`):
  - Exact Figma tokens (`#F1FDEE` canvas, `#14AE5C` primary green, `#0B6234` forest ink, `#202020` primary text, `#777777` muted text).
  - Offline-safe `TextStyle` (`runV2Text`) avoiding runtime `fonts.gstatic.com` HTTP failures during offline runs or headless tests.
  - `RunV2RangeMetrics.computeForPeriod` (`D`, `W`, `M`, `6M`, `Y`) aggregates only valid, non-rejected `RecordedRun` records in local time.
  - `runV2ReliableElevationForRun` + `runV2ElevationLabel` display `'—'` whenever altitude telemetry is absent (`elevationGainMeters == 0` with no altitude points), never substituting sample `+12 m` data.
- **Standalone & Official Challenge Screens** (`run_v2_screens.dart`, `run_challenge_page.dart`, `run_tracking_page.dart`, `run_countdown_overlay.dart`, `run_post_flow.dart`):
  - All personal GPS runs work without an active challenge (`officialConfig == null`) and do not unlock official running rewards (`trek_official_rewards_enabled: false`, `running` rewards gated).
  - `RunV2ExplicitShareWizard` (`RUN2 15–19`) supports independent `Stats only` vs `Protected route` selection, explicit `Buddies` vs `Discover` audience routing passed through `_publish(..., audience: audience)`, and honest failure/retry recovery.
- **Existing Infrastructure Preserved:** `RunTracker` (`hasReliableElevation` added), `RunChallengeStore`, `RunningSyncCoordinator`, `LiveRunMap`, `Stage4RuntimeBindingCoordinator` Live Activities, and `RunYourWayWidget`.
