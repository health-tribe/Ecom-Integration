# Gap Analysis

1. **Abandoned Cart Timestamps:** `CartQuote` has `expiresAt` and `quoteHash`, but no `createdAt`, `updatedAt`, `revision`, or server `cartId`.
2. **Streak Freeze / Repair:** Completely absent from Flutter and UCGE models.
3. **Customer Support / Order Complaints:** `BugReportService` is not linked to commerce orders; `ContactSupportPage` is static.
4. **Water Intake:** No dedicated water-logging service or endpoint.
5. **Silver/Gold Conversion Mismatch:** `official_challenge_models.dart` hardcodes `100 Silver = 1 Gold`, conflicting with Commerce's `1000 Silver = 1 Gold`.
6. **Quiet Hours & Notification Backend Sync:** `ReminderPreferencesService._syncWithBackend = false`; no quiet-hours fields exist.
7. **Wishlist / Saved Products:** Not implemented.
8. **Razorpay Live Mode Guard:** `RazorpayCheckoutPage` asserts `rzp_test_` prefix.
