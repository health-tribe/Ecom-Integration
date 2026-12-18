# Implementation Status Registry

Classification Key: `IMPLEMENTED_AND_VERIFIED` | `PENDING_PHYSICAL_UAT` | `PENDING_DESIGN_APPROVAL` | `BLOCKED`

| Module / Requirement | Classification | Evidence / Notes |
|---|---|---|
| Standalone Run V2 Figma Journey (29 frames, `12640:11341`) | IMPLEMENTED_AND_VERIFIED | `run_v2_theme.dart`, `run_v2_screens.dart`, `run_challenge_page.dart`, `run_tracking_page.dart`, `run_countdown_overlay.dart`, `run_post_flow.dart`; 7 rendered Run V2 screenshots + `154/154` Flutter tests |
| General Runs Independent of Challenges & UCGE Authority | IMPLEMENTED_AND_VERIFIED | `RunChallengePage` & `RunPersonalVsChallengeScreen`; official running rewards remain disabled |
| Fitness Integration (Run & Trek History + Source Attribution) | IMPLEMENTED_AND_VERIFIED | `klik_fitness_combined_screen.dart` (`fitness_run_activity_card`, `fitness_trek_history_card`), HealthKit/Health Connect dedup preserved |
| KliK Overview Fitness Card Redundant Source Badge Removal | IMPLEMENTED_AND_VERIFIED | `_InsightFitnessCard` in `klik_insight_page.dart`; `test/run_v2_closure_and_screenshots_test.dart` |
| Defect 5.1 — Trek Audience Authorization & Pin Media Auth | IMPLEMENTED_AND_VERIFIED | `services/trek_service.py`, `routers/stories.py`; `test_trek_full_stack.py` + live `:8891` HTTP `403` |
| Defect 5.2 — Trek Share Confirmation Honesty | IMPLEMENTED_AND_VERIFIED | `trek_repository.dart`, `trek_completion_screen.dart`; `test/run_v2_closure_and_screenshots_test.dart` negative test |
| Defect 5.3 — Trek Invitation Cancellation (`CANCELLED`) | IMPLEMENTED_AND_VERIFIED | `services/trek_service.py::respond_invitation` -> `cancel_ping_invitation` |
| Defect 5.4 — Authoritative Buddy, Block & Consent Checks | IMPLEMENTED_AND_VERIFIED | `repositories/trek.py` (`list_accepted_buddy_rows`, `is_accepted_buddy`) |
| Defect 5.5 — Symmetric Run/Trek Mutual Exclusion | IMPLEMENTED_AND_VERIFIED | `services/activity_exclusion.py`, `repositories/running.py`, `repositories/trek.py`; live `:8891` bidirectional `409` |
| Defect 5.6 — Public ID Privacy & `is_hidden_from_search` | IMPLEMENTED_AND_VERIFIED | `services/buddy_ping_poke_service.py`, `routers/users.py`, `tests/test_public_profile_privacy.py` |
| Gulp Hydration, Buddy/Ping/Poke, KliK AI, YAP, Meals, Support, Admin | IMPLEMENTED_AND_VERIFIED | Preserved without regression across `64/64` PG17 backend, `154/154` Flutter, `87/87` Admin tests |
| Physical iPhone Installation (`Admin’s iPhone`) | IMPLEMENTED_AND_VERIFIED | `com.healthtribe.app` (`217.3MB`, `FLAVOR=dev`, `http://192.168.1.16:8891`) installed in-place preserving device data |
| Physical Device Founder UAT Execution | PENDING_PHYSICAL_UAT | Outdoor GPS, lock-screen backgrounding, camera selfie, HealthKit, Live Activities, widgets, notifications await founder execution per [IPHONE_UAT_RUNBOOK.md](IPHONE_UAT_RUNBOOK.md) |
