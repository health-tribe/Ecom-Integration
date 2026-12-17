## Running · 2026-12-13

Run Your Way retains its local promotion, goal, duration, privacy zones, sharing and widget. RunTrackingPage uses the existing GPS panel and RunRoutePainter. The live coordinate map follows the latest accepted fix. Pinch to zoom, drag to explore, double tap to follow again. It has no street tiles or Directions calls.

RunTracker uses Geolocator foreground notification and wake lock on Android and fitness background updates on iOS. Start in foreground with precise permission. Rejected fixes add no distance. Pause, restart and prolonged signal loss split the route. Current and average pace use active time and local metres.

RunChallengeStore writes private samples and session headers in the account-scoped running_v1 Hive journal. Checkpoints occur on accepted fixes, every five seconds while active and on lifecycle changes. Restore interrupted runs paused. Recover completed runs idempotently into the existing SharedPreferences history. Legacy drafts without sample timestamps remain local only. No automatic uploads, XP or coins.

Check test/run_challenge_test.dart. Device checks remain for permissions, lock screen, background, weak signal, real GPS drift, offline restart and map gestures on Android and iOS.

Walking correction: Short out-and-back walks can stay within the accuracy radius. RunTracker now checks consecutive aligned fixes and speed before crediting shorter movement. The five-minute regression with 8 m legs and 12 m accuracy previously returned zero. All 14 run tests pass. Verify on physical devices.

Run Your Way now requires 1 metre on each of 10 consecutive local calendar days from the first saved run. RunDailyProgress sums by run start date. Extra distance never carries over and missed days cannot be made up. Existing history is preserved. The screen, timeline, share summary and Android widget count qualifying days. Official rules remain separate.
