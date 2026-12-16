# Abandoned Cart Recovery Readiness

**Status: PARTIALLY_READY**

- **What Works:**
  - `GET /api/commerce/cart` returns `CartQuote` with `itemCount`, `payablePaise`, `quoteHash`, `expiresAt`, and `lines`.
  - `GET /api/commerce/checkouts/active` detects open `CheckoutSession` (`id`, `status`, `paymentStatus`, `orderId`, `expiresAt`).
  - `CommerceController.startOrResumePayment` confirms `verifiedOrder != null` on checkout completion and refreshes `cart()`.
  - `openCommerceCart(context)` provides a direct navigation destination.
- **Gaps:**
  - `CartQuote` lacks `updatedAt`, `createdAt`, `revision`, and a server-issued `cartId` (`id` is synthesized client-side). Local engagement storage must record client-observed `cartUpdatedAt` and `lastQuoteHash` to compute abandonment age.
  - `SupportSnapshot` lacks order-linked complaint status, so suppression during active support complaints is unavailable.
