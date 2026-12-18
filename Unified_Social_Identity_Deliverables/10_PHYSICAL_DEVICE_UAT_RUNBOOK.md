# Physical iPhone Founder UAT Runbook

**Target Canonical Backend:** Port `8892` (`healthtribe_phase6_final_integration_test`)  
**Target Admin Host:** Port `4177` (`VITE_API_BASE_URL=http://127.0.0.1:8892`)  
**Note:** Physical iPhone install on `Admin’s iPhone` (`00008120-000A4D2036C3A01E`) was held pending founder confirmation to preserve existing device data.

## Checklist
1. **Unified Social Identity & People Discovery**
   - [ ] On Home / Profile `Find your people`, verify `#14AE5C` circular Follow pills toggle Follow state independently without granting Buddy status or Ping/Poke access.
   - [ ] Open `View All` / `FindYourPeoplePage`, search by `@public_id` and display name, tap a card to open `UserProfilePage`, verify verified badge (`VerifiedIdentityBadge`) and missing-photo neutral silhouette (no mascot fallback).
   - [ ] Share profile via `ShareProfileSheet` -> verify `@public_id` link instead of raw UUID.
   - [ ] Open any Challenge card / `ChallengeDetailSheet` / `ChallengeHubPage` -> verify overlapping participant avatars + authoritative `+N joined` count, tap to open common participants sheet.
2. **Buddy, Ping, Poke & Tagging**
   - [ ] Open `BuddiesHubScreen` (`Add a buddy. Wait for them to accept. Choose which habits to share.`), `PingHubScreen` (`Ping a buddy to make a plan.`), and `PokeHubScreen` (`Poke your buddy with a gentle reminder.`).
   - [ ] On `CreatePingScreen`, tap `Find Buddy` to test the shared single-recipient picker.
   - [ ] On Run share (`RunChallengePage` / `RunV2ExplicitShareWizard`) and Stories (`PostVideoPage`) / `TrekTrackingScreen`, verify buddy tagging and `@mention` handle navigation.
   - [ ] Verify `/partner/<slug>` opens `VerifiedBrandProfileScreen`.
3. **KliK Circular Feature Discovery Guide**
   - [ ] Open KliK `Your Insights`, tap the `?` replay icon (`klik_replay_guide_button`) or observe first-time guide -> verify it highlights the actual bottom-right circular wheel, prompts `Tap Menu`, animates circular orbit, steps cleanly through `Run -> Trek -> Ping -> Gulp -> Poke`, supports `Open [Feature]`, `Next`, `Back`, `Skip`, and `Replay`.
4. **Trek Place Photography & Route Builder (Admin `:4177` + Flutter)**
   - [ ] In Web Admin -> `Trek`, edit a trek, upload 2+ photos, edit caption, reorder, set cover, verify Mobile Discovery & Detail Preview, add waypoints or import `.gpx`, verify `Unverified` disclaimer, and publish a trek without a GPS route.
   - [ ] Open `TrekDiscoveryScreen` & `TrekDetailScreen` on mobile -> confirm cover image banner, `+N photos`, swipeable gallery with captions, route polyline (when attached), and honest disclaimer.
5. **Logout / Account Switch**
   - [ ] Switch accounts -> verify social discovery caches and guide state reset cleanly.
