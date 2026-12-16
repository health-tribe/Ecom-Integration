# Health Tribe — Customer Support Supplementary Flutter Discovery (`SUMMARY`)

- **Repository:** `c:\Project\HealthTribe\Health-Tribe-App` (`aws-production-migration` @ `855f3ec135ce19f84a140b65efd3a2d0bb89d71f`)
- **Mode:** Strictly read-only supplementary extraction (delta over `HealthTribe_Engagement_Discovery`)
- **Newly Exported Files:** `13` source/config/test files + `10` supplementary analysis docs in `Customer_Support_Flutter_Supplementary.zip` (indexed by `SOURCE_MANIFEST.json`); `7` overlapping files referenced from `HealthTribe_Engagement_Discovery` without duplication.

## Key Findings

1. **Existing Support Functionality:**
   - **Static Only:** `ContactSupportPage` (`lib/features/settings/presentation/screens/contact_support_page.dart`) has no API calls or chat—only `mailto:`, `tel:`, Google Maps, and `https://healthtribe.co.in/programs`.
   - **Implemented (Bug Reports Only):** `IssueReportingPage` + `BugReportService` + `BugReport` (`lib/core/models/bug_report_model.dart`) + `ApiErrorState._openBugReport` (`lib/shared/widgets/api_error_state.dart`). No `order_id` or commerce complaint linkage.
   - **Missing:** Help Centre, Order Help, Support Ticket History/Details, Support Chat, Refund Status, Agent Handoff.
2. **Contextual Entry Points:** All 17 target surfaces (`OrderDetailScreen`, `OrderHistoryScreen`, `CheckoutScreen`, `ReturnScreen`, `ProductScreen`, `WalletActivityScreen`, `ChallengeHubPage`, `RunChallengePage`, `NutritionPage`, `HealthDashboardScreen`, `ProfilePage`, `SettingsPage`, etc.) already hold canonical IDs (`order.id`, `CheckoutSession.id`, `Product.id`, `WalletTransaction`, `challengeId`, `clientSessionId`) and can push Support via `Navigator.push` without redesigning existing screens.
3. **Attachments & Evidence:** `StoryMediaPipeline` (`25 MB` image / `100 MB` & `60s` video validation), `HealthDocumentService` (`.pdf`, `.png`, `.webp`, `.jpg` multipart), `StoryService` (chunked stream progress + `isCancelled` polling), `ImageCompressionService`, `CameraService`, and `AppPermissionService` (Android system Photo Picker, iOS `Permission.photos`) are ready for reuse. **Gaps:** No presigned URLs, no Dio `FormData`/`CancelToken`/`onSendProgress`, and no upload checksums.
4. **Conversational UI Reuse:** `CodyScreen` (`cody_screen.dart:1123-1529`) provides extractable `_MessageBubble`, `_DocAttachmentBubble`, `_ImageAttachmentBubble`, `_TypingIndicator`, `_QuickPromptChip`, and `_buildInputBar`; `VoiceLoggingSheet` provides `_buildFormattedAiText` and anchored attachment popover. All must be decoupled from `NutritionService`, and **retry controls, post-reply chips, structured support/CSAT cards, and widget tests** must be built fresh.
5. **Session Isolation & Offline:** `AuthInterceptor` + `DioClient` discard/cancel requests on `_sessionEpoch` change; `SyncQueueStore` (`account_id`-scoped), `LocalCacheStore`, and UUID v4 `idempotency_key` patterns are directly reusable for support message/attachment retry.
6. **Notifications & Deep Links:** `NotificationActionCoordinator` (`ht_notification_pending_action_v2`, 15m TTL, auth-gated) and `DeepLinkService` can route all 7 support event types using a disjoint local notification ID range (e.g., `700000..799999`).
7. **Engagement Coordination:** Recommend a minimal `SupportSuppressionSummary` (`hasOpenOrderComplaint`, `openComplaintOrderIds`, `hasPendingPaymentDispute`, `hasPendingRefund`, `hasFoodSafetyEscalation`, `lastResolutionAtUtc`) without exposing raw ticket messages or clinical/financial records.
8. **ML Kit Readiness:** Only `pose_detection`, `object_detection`, and `image_labeling` are installed; OCR (`text_recognition`), barcode scanning, language ID, translation, and entity extraction are **not installed**. Use manual input + server-side OCR.
9. **Verified Contract Discrepancies (Unmodified):**
   - Silver-to-Gold: `official_challenge_models.dart:431,437-438,447,532,587-599` (`100`) vs `commerce_repository.dart:494-495,502-506` (`1000`).
   - `ReturnDraft.toJson` (`commerce_models.dart:593-612`) sends `order_line_id`/`reason_id`/`details` to `POST /api/commerce/orders/{orderId}/returns` (`commerce_repository.dart:1132-1143`); `ReturnCreateRequest` is absent from Flutter `lib/`.
   - Razorpay test-key guard: `razorpay_checkout_page.dart:41-45` (`rzp_test_` only).
   - Notification prefs sync disabled: `reminder_preferences_service.dart:16-18,43,67` (`_syncWithBackend = false`).
   - Quiet hours missing: `reminder_preferences.dart:1-95`.
