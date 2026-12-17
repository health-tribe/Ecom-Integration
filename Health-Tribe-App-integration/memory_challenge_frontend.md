## Running · 2026-12-13

Run Your Way retains its local promotion, goal, duration, privacy zones, sharing and widget. RunTrackingPage uses the existing GPS panel and RunRoutePainter. The live coordinate map follows the latest accepted fix. Pinch to zoom, drag to explore, double tap to follow again. It has no street tiles or Directions calls.

RunTracker uses Geolocator foreground notification and wake lock on Android and fitness background updates on iOS. Start in foreground with precise permission. Rejected fixes add no distance. Pause, restart and prolonged signal loss split the route. Current and average pace use active time and local metres.

RunChallengeStore writes private samples and session headers in the account-scoped running_v1 Hive journal. Checkpoints occur on accepted fixes, every five seconds while active and on lifecycle changes. Restore interrupted runs paused. Recover completed runs idempotently into the existing SharedPreferences history. Legacy drafts without sample timestamps remain local only. No automatic uploads, XP or coins.

Check test/run_challenge_test.dart. Device checks remain for permissions, lock screen, background, weak signal, real GPS drift, offline restart and map gestures on Android and iOS.

Walking correction: Short out-and-back walks can stay within the accuracy radius. RunTracker now checks consecutive aligned fixes and speed before crediting shorter movement. The five-minute regression with 8 m legs and 12 m accuracy previously returned zero. All 14 run tests pass. Verify on physical devices.

Run Your Way now requires 1 metre on each of 10 consecutive local calendar days from the first saved run. RunDailyProgress sums by run start date. Extra distance never carries over and missed days cannot be made up. Existing history is preserved. The screen, timeline, share summary and Android widget count qualifying days. Official rules remain separate.

## Stage 1A Final Hardening UI & Navigation · 2026-12-17

Founder-approved navigation places `Run` as inner tab index `0` inside `KlikInsightPage` (`lib/features/health_vitals/presentation/screens/klik_insight_page.dart`) ahead of `Insights`, `Nutrition`, `Fitness`, and `Vitals`, preserving bottom navigation (`bottomnavigation.dart` untouched), camera, and voice (`CodyScreen`) entry points, with `RunChallengePage` launching in general outdoor activity mode (`OUTDOOR RUNNING` eyebrow; no fabricated `challenge_id`, daily goal, or rewards).

Optional pre-run `Auto-pause when stopped` toggle is exposed in `_ReadyPage` (`ValueKey('run_ready_auto_pause_switch')`), disabled by default, persisted per account (`loadAutoPauseEnabled` / `setAutoPauseEnabled`), preserved across draft recovery (`RunTracker`), and strictly subordinate to manual pause/resume. Battery saver UI toggle remains unexposed.

`RunHistorySection` (`lib/features/challenges/presentation/widgets/run_history_section.dart`) implements `Today`, `Week` (Monday-Sunday local calendar), and `Month` views using aggregate pace (`sumActiveDuration / sumDistance`), lazy route hydration, pagination (`pageSize = 10`), and explicit status chips (`Waiting to sync`, `Validation pending`, `Server-confirmed`, `Sync failed`, `Exceeds 20k limit`, `Rejected / Invalidated`) excluding rejected/invalidated runs from totals.

Post-run selfie journey triggers automatically after durable local save for all completed runs (KliK general, Discover general, Official Challenge, online, offline, recovered drafts) with `_offerWidget()` ordered after `_review(...)`. `RunSelfiePromptSheet` offers equal Take Selfie / Skip actions without re-prompting on history reopen/restart, supports front-camera retake with account-ownership checks across async capture/copy and orphan file cleanup, defaults to `RunVisibility.privateOnly`, and keeps all five sharing options decoupled from challenge qualification and rewards.
