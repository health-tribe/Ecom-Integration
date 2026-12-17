# Widget & Notification Integration Contract (Future Phase Preparation)

**Source Implementations & Coordinators Referenced:**
- Stage 1B Personalization Contract: `Health-Tribe-App-integration/lib/core/services/klik/widget_notification_contract.dart` (`PersonalizationSuggestionPayload`, `WidgetNotificationContract`, `WidgetNotificationGateResult`)
- Host Engagement Orchestrator: `packages/healthtribe_engagement` (`EngagementCoordinator`, master-disabled by default)
- Host Widget Coordinator: `Health-Tribe-App-integration/lib/core/services/widget_navigation_coordinator.dart` (`WidgetNavigationCoordinator`)
- Host Notification Coordinator: `Health-Tribe-App-integration/lib/core/services/notification_action_coordinator.dart` (`NotificationActionCoordinator`)

## 1. Strict Phase Boundaries Preserved
- **Zero notifications enabled or scheduled in Stage 1B.**
- **No duplicate notification scheduler introduced.** Existing `EngagementCoordinator` (`masterEnabled: false`), `MealReminderSettings`, and OS notification channels remain master-disabled by default.
- Native iOS WidgetKit / Android AppWidget providers and live `flutter_local_notifications` schedules remain untouched until the separately approved Widget & Notification phase.

## 2. Reusable Privacy-Safe Payload (`PersonalizationSuggestionPayload`)
Every suggestion produced by `MealPatternEngine` maps cleanly via `WidgetNotificationContract.fromPatternSuggestion(...)`:
- `suggestion_id`: Deterministic pattern identifier
- `account_id`: Account scope (`DioClient.instance.activeAccountId`, verified before dispatch or UI mount)
- `suggestion_type`: `pattern_prompt` | `saved_meal_cta` | `sunday_breakfast_prompt` (`pattern_${patternType.name}`)
- `saved_meal_ref`: Nullable `SavedMeal.id` reference (zero raw nutrition DB dumps or sensitive clinical notes embedded)
- `title`: Neutral prompt (e.g., `"You usually have Black Coffee around 11:00 AM"`)
- `applicable_window_start` / `applicable_window_end` (ISO-8601 time-aware window) & `expires_at`
- `confidence` (`0.0–1.0`) & `evidence_summary` (`"${evidenceCount}x confirmed history"`)
- `action_route`: Deep-link route compatible with `WidgetNavigationCoordinator` (`healthtribe://klik/track-saved?patternId=...` / `klik://nutrition/track-saved?patternId=...`)
- `deduplication_key`: Daily/pattern uniqueness key (`${accountId}_${suggestionId}_${YYYY-MM-DD}`)
- `requires_user_confirmation`: **Locked `true`** (Widgets and Notifications must always open explicit confirmation preview; never auto-log diary entries or award UCGE points from notification/widget tap)
- `dismissal_actions`: `['Not today', "Don't suggest again"]`

## 3. Compatibility with Host Coordinators & Time-Aware User State
1. **`EngagementCoordinator` (Engagement Gate):**
   - `EngagementCoordinator` master toggle (`engagementMasterEnabled`) defaults to `false`. Unless explicitly enabled in a future release phase with verified user opt-in, `evaluateDispatchGate(...)` returns `ENGAGEMENT_MASTER_DISABLED`.
   - Time-aware evaluation reads active meal timing windows (e.g., Breakfast/Morning/Lunch/Snack/Dinner) and current clock against `applicableWindowStart`..`applicableWindowEnd` and quiet hours.
2. **`WidgetNavigationCoordinator` (Deep-Link & Auth Readiness):**
   - `WidgetNavigationCoordinator` enforces `_isAppReady && _isAuthenticated`, deduplicates same URI within `1200ms`, and checks `DioClient.instance.activeAccountId` before routing deep links (`healthtribe://...`).
   - Future saved-meal widget taps must pass the account-scoped `suggestion_id`, `saved_meal_ref`, and `deduplication_key` into the KliK confirmation sheet (`SavedMealDialogs.showTrackSavedMealSheet`) which allocates one stable idempotent `submissionId` per user confirmation.
3. **`NotificationActionCoordinator` (Action Expiry, Auth Reset & Retry Dedup):**
   - `NotificationActionCoordinator` expires pending tap payloads older than **15 minutes**, deduplicates rapid double-taps (`1200ms`), and calls `clearPendingActions()` on `setAuthState(authenticated: false)` or account switch.
   - Confirmed tracking from a notification route MUST still require explicit confirmation inside `SavedMealDialogs` and reuse the stable `submissionId` (`SavedMealsService.trackSavedMeal`) so network retries never create duplicate diary entries.

## 4. Dispatch Gate Evaluation (`WidgetNotificationContract.evaluateDispatchGate`)
Before a future Widget provider or Notification scheduler renders or dispatches a `PersonalizationSuggestionPayload`, it must pass all 9 checks:
1. Active account matches `payload.accountId` (`ACCOUNT_MISMATCH`)
2. Feature flag `personalizationEnabled == true` (`FEATURE_DISABLED`)
3. Existing engagement master switch `engagementMasterEnabled == true` (`ENGAGEMENT_MASTER_DISABLED`)
4. `userNotificationConsent == true` (`NO_USER_CONSENT`)
5. `hasPendingComplaint == false` (`PENDING_COMPLAINT_SUPPRESSED`)
6. `!isWithinQuietHours` (`QUIET_HOURS_ACTIVE`)
7. Current timestamp precedes `payload.expiresAt` (`SUGGESTION_EXPIRED`)
8. `payload.deduplicationKey` not present in today's sent keys (`DUPLICATE_SUPPRESSED`)
9. `payload.requiresUserConfirmation == true` (`CONFIRMATION_REQUIRED`)

## 5. Admin-Driven Registry & Notification Policy Hooks
Future Web Admin controls (`learn-hub` + `/api/config/klik`) bind cleanly to this contract without schema rework:
- **Notification Timing, Priority & Frequency:** Admin-configurable per-suggestion priority tier (`low | normal`), daily/weekly cap (`max_suggestions_per_day`), applicable meal timing windows & timezone policy, and quiet-hours defaults.
- **Approved CTA Copy & Routes:** Server-delivered CTA keys (`Track`, `Edit`, `Not today`, `Skip`) mapped deterministically in app navigation.
- **Versioned AI & ML Policies:** Versioned prompt registry (`task_code` A–G, `prompt_version`, `schema_version`, `gemini-flash-latest` locked), meal timing window definitions, and capability-specific ML confidence thresholds (`food_gate_min = 0.40`, `personalization_min_confidence = 0.55`).
