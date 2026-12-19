# Lifecycle & Architecture Diagrams

## 1. Paid Membership Checkout, Fail-Closed Verify & Restart Recovery

```mermaid
sequenceDiagram
    participant App as Flutter App
    participant API as FastAPI (club_config)
    participant RZP as Razorpay SDK / API
    participant DB as PostgreSQL

    App->>API: POST /api/club/memberships/purchase-intent (tier, plan)
    API->>DB: Verify APPROVED/is_published plan + price_paise > 0
    API->>RZP: create_razorpay_order_paise(test_mode_only=True)
    API->>DB: Insert club_membership_payment_intents (PENDING)
    API-->>App: intent_id, order_id, key_id, amount_paise

    App->>RZP: Open RazorpayCheckoutPage (no manual Done button)
    RZP-->>App: success / pending / failed / cancelled

    alt outcome == success
        App->>API: POST /api/club/memberships/verify-payment
        API->>RZP: fetch_razorpay_payment (FAIL-CLOSED)
        alt gateway unavailable
            API->>DB: Autonomous commit PENDING_CAPTURE
            API-->>App: HTTP 502 (Recoverable)
        else status == authorized
            API->>DB: Save PENDING_CAPTURE (no access granted)
            API-->>App: HTTP 200 payment_pending=true
        else status == captured & amount/order/HMAC match
            API->>DB: Lock intent -> CAPTURED + Activate Membership
            API-->>App: HTTP 200 membership=ACTIVE + Receipt
        end
    else app restarted or pending
        App->>API: POST /api/club/memberships/payment-intents/{id}/recover
        API->>RZP: fetch_razorpay_order_payments
        API->>DB: Reconcile CAPTURED or FAILED cleanly
    end
```

## 2. Authoritative Commerce Checkout + Club Coin Reservation + Mixed-Cart Partial Refund

```mermaid
flowchart TD
    A[User Cart: Listing A Eligible 100000 + Listing B Ineligible 80000] --> B[POST /api/commerce/checkout with club_offer_code + coins]
    B --> C{Lock Wallet & Published Offer Snapshot}
    C --> D[Debit Gold Wallet 50 Gold & Track club_coins_held in snapshot]
    D --> E[Apply Offer Discount 10000 + Coin Discount 5000 ONLY on Item A]
    E --> F[Payable = 165000 paise]
    F --> G[finalize_checkout: Razorpay Captured 165000]
    G --> H[club_coin_reservations -> CONFIRMED linked to order_id]
    H --> I{Return Requested}
    I -->|Item B Ineligible| J[Refund 80000 Fiat / Restore 0 Gold]
    I -->|Item A Eligible| K[Refund 85000 Cash / Restore 50 Gold ONCE -> REVERSED]
    B -->|Checkout Expires / Abandoned| L[reconcile_club_reservation RELEASE -> Restore 50 Gold]
```

## 3. Taxonomy & Club Configuration Draft-to-Publish Governance

```mermaid
stateDiagram-v2
    [*] --> DRAFT: Maker Edits Offers / Plans / Guide / Taxonomy
    DRAFT --> IN_REVIEW: Maker Submit
    IN_REVIEW --> APPROVED: Independent Checker Approve (Self-Approve 403)
    APPROVED --> PUBLISHED: Publish Snapshot (Live Runtime Reads ONLY PUBLISHED)
    PUBLISHED --> SUPERSEDED: Next Version Published / Rollback
    NOTE: Draft PAUSED or unapproved edits never mutate live PUBLISHED traffic
```
