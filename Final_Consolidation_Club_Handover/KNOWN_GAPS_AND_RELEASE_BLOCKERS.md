# Known Gaps & Release Blockers

1. **Un-Inspected Figma Continuation Nodes (CRITICAL DESIGN BLOCKER):**
   - `figma_figma` MCP tools became unavailable after the runtime server restart.
   - Blocked nodes (`G4mbhkDGnL0x50vlNR5MmI`): `12776:5657` (remaining guide nudges), `12781:7631` (new Fitness Activity screen), `12891:22778` (updated Trek character node check), `12785:16481` (`M03`, `M04`, `M09`, `M10`, `M11`, `M13`, `M14`), `12803:10812` (Premium Club reference), `12787:6318` / `12787:6360` (`R00–R12` Coin Redemption screens), and `12729:5657` (product recommendations/admin alignment).
   - **Action needed:** Reconnect `figma_figma` MCP server before implementing or signing off these screens.

2. **Physical iPhone UAT Pending Founder Approval (`Admin’s iPhone`):**
   - `flutter build ios --debug --no-codesign` succeeded (`Runner.app`, `22.1s`), but installation/runtime UAT on physical `Admin’s iPhone` (`00008120-000A4D2036C3A01E`) was held pending founder go-ahead.

3. **Android Toolchain Absent Locally:**
   - `ANDROID_HOME` is unset and `gradle` / `adb` are unavailable on this Mac, preventing Android `.apk` compilation and Android physical-device widget/notification UAT.

4. **Pre-Existing Test DB / Clock-Sensitive / Stale-Copy Test Exceptions:**
   - See `CLUB_ECOSYSTEM_AND_EXCEPTION_AUDIT.md` for full breakdown:
     - `test_gulp_hydration_closure.py` (2 assertions expecting `2000` vs DB `3000`)
     - `test_profile_avatar_media.py::test_05` (missing `moderation_content_state` table in `healthtribe_phase6_final_integration_test`)
     - `test_phase6_recommendation_intelligence.py` (`test_02, 04–07` suppressed by runtime `QUIET_HOURS_ACTIVE` at `22:40` IST)
     - `test_deployed_routes_v1_support_features.py::test_challenges_v1_adapter_contract` (empty seeded challenge list) & `test_running_ucge_rewards.py::test_02` (`user_rank_history == 0`)
     - `test_commerce_integration_m4_repository.py` & `test_commerce_phase1a..1g.py` (hardcoded `healthtribe` / `healthtribe_test` DB guards)
     - Flutter `test/challenge_hub_dynamic_test.dart` (`4 passed, 4 failed` stale strings) and `test/bottomnavigation_test.dart` (`2` pending-timer assertions).

5. **Live Gemini / OTP External Credentials:**
   - Local server-side OTP provider and live Gemini API behavior depend on valid upstream credentials/quota; earlier Hinglish `/parse-voice` returned upstream `503` fail-closed without fabrication, while prior `/scan-food` & multi-turn tests succeeded when upstream responded `200`. Live Gemini re-verification requires active key & network quota during UAT.
