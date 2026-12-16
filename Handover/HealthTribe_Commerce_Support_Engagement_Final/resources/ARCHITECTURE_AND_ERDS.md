# Health Tribe Commerce, Support & Engagement — Architecture & ERDs

## 1. System Boundary & Authority Diagram

```mermaid
flowchart LR
    subgraph Client["Mobile & Web Channels (No Business Authority)"]
        Flutter["Flutter App\nCustomer Care (F01..F27, C01..C06, CS19..CS23)\nEngagement (isMasterEnabled = false)"]
        AdminHost["Host Web Admin Portal\nmounts CustomerSupportAdminPlugin"]
    end

    subgraph Support["Customer Support Backend (/api/v1/support/* — 184 ops across 157 paths, 52 tables)"]
        API["FastAPI Support Router\nFail-closed Auth + OCC + RBAC"]
        CoreSvc["Tickets, Categories, Queues, Routing\nPartner Cases, SLA & Escalations"]
        Auto["Inbox/Outbox Consumers, Worker\nLeased Fencing + DLQ"]
        Res["Maker-Checker Resolution\nCommandGateway (HT_PAYMENTS vs MIRROR)"]
        ChatCB["Deterministic Chat (EN/HI/Hinglish)\n& Voice Callbacks (CS19..CS23)"]
    end

    subgraph Canonical["Canonical Health Tribe Backend (Authoritative)"]
        Ident["Cognito Auth + canonical_identity\nverify_contact_ref"]
        Orders["commerce_orders + Payments + Refunds"]
        Wallet["wallet_service\n1,000 Silver = 1 Gold = INR 1"]
        Storage["Private S3 + KMS + Scanner"]
        Push["OneSignal / MSG91 / Deep Links"]
    end

    subgraph Shopify["Shopify Connector (51 endpoints, Preserved 281/281)"]
        Conn["OrderService & ShopifyOrderWriter\ntest_mode / allow_test_writes guards"]
    end

    Flutter -->|Bearer + ScopedCareTransport| API
    AdminHost -->|SupportAdminHostAdapter| API
    API --> CoreSvc & Auto & Res & ChatCB
    API -->|Fail-Closed Protocols| Ident & Orders & Wallet & Storage & Push
    Res -->|Provider Mirror Only| Conn
```

## 2. Core Support Entity-Relationship Diagram (PostgreSQL `support.*`)

```mermaid
erDiagram
    tickets ||--o{ ticket_entity_links : "links"
    tickets ||--o{ ticket_messages : "contains"
    tickets ||--o{ ticket_attachments : "attaches"
    tickets ||--o{ ticket_assignments : "assigns"
    tickets ||--o{ partner_cases : "splits_to"
    tickets ||--o{ sla_instances : "tracks"
    tickets ||--o{ resolution_actions : "proposes"
    tickets ||--o{ customer_feedback : "rates"
    tickets ||--o{ callback_requests : "optionally_links"
    chat_sessions ||--o{ chat_messages : "records"
    chat_sessions ||--o{ callback_requests : "escalates_to"
    callback_requests ||--o{ callback_events : "appends"
    sla_policies ||--o{ sla_instances : "governs"
    business_calendars ||--o{ sla_policies : "schedules"
    resolution_actions ||--o{ action_approvals : "audits_maker_checker"
    event_outbox ||--o{ event_outbox_consumers : "fans_out"
    jobs ||--o{ dead_letter_jobs : "exhausts_to"
```

## 3. Maker-Checker Refund, Suppression & Callback Flows

```mermaid
sequenceDiagram
    participant C as Customer (Flutter)
    participant E as EngagementCoordinator
    participant S as Support API
    participant P as Payments Bridge
    participant A as Finance Admin (Web Admin)

    C->>S: POST /customer/tickets (P0 Food Safety / Dispute)
    S-->>C: 201 ticket (suppression active)
    E->>S: GET /customer/suppression-summary
    S-->>E: UNRESOLVED_COMPLAINT (cancels promo nudges)
    C->>S: POST /customer/callbacks (verified contact_ref + consent)
    S-->>C: 201 CB-* REQUESTED (advisory window)
    A->>S: POST /admin/actions/{id}/approve (Maker != Checker + payload_hash)
    S->>P: Execute Refund (idempotent command_key)
    P-->>S: REFUND_COMPLETED (independent of Partner Recovery)
    S-->>E: suppression-summary -> CLEAR upon closure
```
