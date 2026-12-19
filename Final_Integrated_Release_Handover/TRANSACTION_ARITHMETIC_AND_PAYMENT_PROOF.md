# Transaction Arithmetic & Payment Verification Proof

## 1. Mixed-Cart Checkout Club Offer + Coin Arithmetic Proof
Verified end-to-end in `tests/test_club_p0_payments_commerce_governance_adversarial.py::test_p0_commerce_checkout_order_lifecycle_auto_settles_and_reverses_club_coins`:

| Stage | Line Item A (Eligible) | Line Item B (Ineligible) | Checkout / Order Total | User Gold Wallet |
|---|---|---|---|---|
| Initial Seed | `100,000 paise` (₹1,000.00) | `80,000 paise` (₹800.00) | `180,000 paise` subtotal | `60 Gold` |
| `POST /api/commerce/checkout` (`club_offer_code="p0_chk_offer"`, `club_coins_amount=50`, `GOLD`) | `-10,000 paise` Offer (`automatic_discount_paise`), `-5,000 paise` Coin (`coin_discount_paise`) -> net paid basis `85,000 paise` | `0 paise` discount -> net paid basis `80,000 paise` | `payable_paise = 165,000 paise` | `10 Gold` (`50 Gold` held in `club_coin_reservations`, no double-hold in `coins_held`) |
| `finalize_checkout` (Razorpay signature & `status=captured`, `165,000 paise`) | Reservation `CONFIRMED`, linked `order_id` | Settled cleanly | `commerce_orders.payable_paise = 165,000` | `10 Gold` (no double debit) |
| Partial Return 1: Item B (`listing_b`) | Unchanged (`0 Gold` touched) | Refund `80,000 paise` fiat | Item B returned & refunded | `10 Gold` (`0 Gold` restored) |
| Partial Return 2: Item A (`listing_a`) | Refund `85,000 paise` cash + exact `50 Gold` restored ONCE | Already refunded | Reservation `REVERSED` (`refunded_coins = 50`) | `60 Gold` (exact full restoration) |
| Late Capture on Expired Zero-Stock Checkout 2 | — | `80,000 paise` late capture (`recover_checkout_payment`) | Raises `CommerceConflict` + invokes `create_razorpay_refund_paise(..., 80000)` | Unchanged |

## 2. Membership Payment Verification Matrix (`verify_membership_payment` & Webhook)
- Direct client `payment_reference` PAID activation -> **HTTP 403**.
- Unapproved/unpriced paid tier (`price_paise=0, plan_options_json=[]`) -> **HTTP 422**.
- `fetch_razorpay_payment` gateway exception -> **HTTP 502** + autonomous persisted intent `PAYMENT_PENDING_CAPTURE`.
- Incomplete gateway response (missing `order_id`/`amount`) -> **HTTP 422**.
- Gateway `status="authorized", captured=False` -> **HTTP 200** (`payment_pending=True`, `intent.status="PENDING_CAPTURE"`, `membership=None` — no premature entitlement).
- App restart recovery (`POST /api/club/memberships/payment-intents/{id}/recover`) once `captured=True` -> `status="CAPTURED"`, `membership="ACTIVE"`.
- Invalid Razorpay HMAC signature -> **HTTP 403** + autonomous persisted `intent.status="FAILED"`.
- Client-side / amount mismatch -> **HTTP 422**.
- Cross-user/cross-intent `razorpay_payment_id` reuse -> **HTTP 409**.
- Renewal (`+30d`) 50% partial refund webhook (`5000` of `10000` paise) -> trims proportional days while preserving active period; full renewal refund rolls back `expires_at` & `payment_reference` cleanly to prior paid purchase; initial purchase full refund revokes membership (`REVOKED`).
- Out-of-order delayed `payment.captured` webhook on `REFUNDED` intent -> `processing_status="IGNORED"`, membership stays `REVOKED`.
