# Health Tribe — Final Top-Up Architecture, Sequence & State Machine Diagrams

## 1. Paid Membership Payment Lifecycle (Server Intent → Razorpay Verification → Webhook)

```mermaid
sequenceDiagram
    autonumber
    actor Customer as Flutter App User
    participant API as FastAPI (/api/club)
    participant DB as PostgreSQL (intents / memberships / events)
    participant RZP as Razorpay Orders API & Webhooks

    Customer->>API: POST /api/club/memberships/purchase-intent (tier_code, plan_code, idempotency_key)
    API->>DB: Read PUBLISHED club_ecosystem_snapshots (reject DRAFT/killed tiers)
    API->>RZP: Create server order (authoritative amount_paise, INR, receipt)
    RZP-->>API: razorpay_order_id
    API->>DB: Insert club_membership_payment_intents (PENDING, expires_at)
    API-->>Customer: purchase_intent + razorpay_order_id

    Customer->>API: POST /api/club/memberships/verify-payment (intent_id, order_id, payment_id, signature)
    API->>DB: SELECT ... FOR UPDATE + check razorpay_payment_id uniqueness
    API->>RZP: HMAC-SHA256 signature verification + payment fetch (amount/currency/status)
    alt Invalid signature or amount/currency mismatch or expired
        API->>DB: Mark FAILED/EXPIRED + audit PAYMENT_FAILED
        API-->>Customer: HTTP 403 / 410 / 422
    else Valid & Captured
        API->>DB: Mark CAPTURED, activate/renew/upgrade club_user_memberships, log PAYMENT_VERIFIED
        API-->>Customer: HTTP 200 ACTIVE membership
    end

    RZP->>API: POST /api/webhooks/razorpay/club (X-Razorpay-Signature, event_id)
    API->>DB: Deduplicate club_payment_webhook_events.event_id
    alt refund.processed
        API->>DB: Mark intent REFUNDED, revoke membership tied to payment_reference
    end
```

## 2. Club Coin Redemption & Commerce Order State Machine

```mermaid
stateDiagram-v2
    [*] --> QUOTED: POST /api/club/redemption/quote (real listing + stock + published offer)
    QUOTED --> HELD: POST /api/club/redemption/reserve (advisory lock + atomic wallet debit + expires_at)
    HELD --> RELEASED: Customer RELEASE before settlement (wallet restored)
    HELD --> EXPIRED: Sweep expires overdue HELD holds (wallet restored)
    HELD --> CONFIRMED: Commerce _finalize_locked_checkout_in_cur (PAID order)
    CONFIRMED --> PARTIALLY_REVERSED: Commerce partial refund / mixed-cart cancellation
    CONFIRMED --> REVERSED: Commerce full order cancellation / full refund
    PARTIALLY_REVERSED --> REVERSED: Remaining items refunded
```

## 3. Stage 3 Draft Isolation & Maker-Checker Governance

```mermaid
flowchart LR
    A[Admin Edits Draft Tables] -->|Isolated from Customers| B[(Draft Working State)]
    B -->|Submit for Review| C[IN_REVIEW Snapshot]
    C -->|Blocked if Same Actor| X[HTTP 403 Self-Approval Blocked]
    C -->|Independent Reviewer Approve| D[APPROVED Snapshot]
    D -->|Publish / Schedule| E[PUBLISHED Immutable Snapshot]
    E -->|Served by Runtime APIs| F[/api/club/config & /api/recommendations/context/]
    E -->|Regression Detected| G[Rollback Snapshot]
```
