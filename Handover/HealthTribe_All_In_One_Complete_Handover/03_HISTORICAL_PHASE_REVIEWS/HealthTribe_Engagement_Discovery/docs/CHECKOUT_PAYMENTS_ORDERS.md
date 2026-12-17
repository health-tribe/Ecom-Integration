# Checkout, Payments & Orders

- **Checkout Endpoints:** `POST /api/commerce/checkout` (idempotency_key), `GET /api/commerce/checkouts/active`, `GET /api/commerce/checkouts/{sessionId}`, `POST /api/commerce/checkouts/{sessionId}/cancel`.
- **Payment Endpoints:** `POST .../initiate-payment`, `POST .../payment-processing`, `POST .../verify-payment`, `POST .../payment-failed`, `POST .../recover-payment`.
- **State Transitions (`CheckoutStatus` + `paymentStatus`):**
  - `CheckoutStatus`: `requiresPayment`, `pending`, `confirmed`, `failed`, `cancelled`, `expired`.
  - `RazorpayCheckoutPage` (`razorpay_checkout_page.dart:41`) currently enforces `rzp_test_` key prefix.
  - **Authoritative Distinction:** Client Razorpay WebView callback (`RazorpayCheckoutOutcome`) is **never** trusted alone; `CommerceController.startOrResumePayment` (`commerce_controller.dart:263-418`) calls `verifyPayment` (or `recoverPayment` on network error / pending) and checks `verified == true && order != null`.
- **Orders & Returns:** `GET /api/commerce/orders`, `GET /api/commerce/orders/{id}`, `GET /api/commerce/orders/{id}/return-options`, `POST /api/commerce/orders/{id}/returns` (known `CONTRACT_MISMATCH` in `docs/app_upgrade/21_cross_repository_api_mapping.md`).
