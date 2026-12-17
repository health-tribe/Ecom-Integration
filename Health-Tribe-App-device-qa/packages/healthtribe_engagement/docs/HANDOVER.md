# Integration Handover — Health Tribe Engagement V0.4.2 (Frozen Standalone)

## Frozen Baseline

- **Package Version:** `0.4.2` (frozen standalone candidate; no further standalone feature additions)
- **Verified Checks:** `85/85` tests passing (`80/80` pure Dart + `4/4` Flutter bridge + `1/1` example harness), `0` analyzer issues across core/bridge/example, `0` formatting diffs across 42 files.
- **Host Config Default (`config/engagement_rules.json`):** `enabled: false` (feature kill-switch), `allowNeutralCartRecoveryWhenSupportUnavailable: true`, `suppressCommerceOnUnknownSupport: true`.

## Mandatory Host Integration Steps

1. **Wrap Existing Reminder Services Without Modifying Them:**
   - Implement `ExternalNotificationInventory` returning active IDs and scheduled timestamps from `MealReminderService` (`0..12314`) and `ChallengeReminderService` (`800000..899999`).
   - Share the existing `FlutterLocalNotificationsPlugin` singleton with `FlutterLocalNotificationDriver`.
   - Never overlap `[900000..999999]`.
2. **Wire Mandatory Interaction-Time Revalidation:**
   - Every tap on a commerce or eligibility-dependent reward notification via `EngagementService.dispatchNotification(..., revalidate: ...)` **must** pass a `revalidate` callback fetching fresh `DomainSnapshots` for the active account.
   - Missing, failed, stale, cross-account, entity-mismatched, or unsafe-payment responses fail closed automatically without falling back to cached state.
3. **Wire Authenticated Read Transport & Navigation:**
   - Implement `ReadTransport` for the 8 paths in `HealthTribeReadApi`.
   - Wire `HealthTribeNavigationAdapter` (`ActionPort`) to existing Health Tribe destinations only (`HostDestination`), configuring `unavailableDestinations` / `fallbackDestinations` as needed. Never integrate `example/`.
4. **Timezone & Lifecycle Hooks:**
   - Initialize `tzdata` and inject `TimezoneCalendarPolicy`.
   - Call `activate(accountId)` on startup/login (runs orphan & crash reconciliation) and `logout()` on logout.
5. **Outstanding Pre-Rollout Verification (Required Before Production):**
   - **Native Mobile Testing:** Execute [NATIVE_NOTIFICATION_TEST_PLAN.md](NATIVE_NOTIFICATION_TEST_PLAN.md) on physical Android and iOS devices/simulators.
   - **Authenticated Backend Verification:** Validate live authenticated responses from the 8 documented backend endpoints against `wire.dart` projections.
