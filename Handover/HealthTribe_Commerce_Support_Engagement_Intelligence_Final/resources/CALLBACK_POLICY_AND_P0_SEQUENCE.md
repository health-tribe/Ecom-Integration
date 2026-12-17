# Callback Operating Policy & Durable P0 Safety Escalation Sequences

## 1. IST `09:00–18:00` 3-Window Callback Policy (`Asia/Kolkata`)

```mermaid
sequenceDiagram
    participant C as Flutter Customer Care
    participant API as Support Callback API
    participant DB as SQLite / PG support.*
    participant A as Web Admin Callbacks Console

    C->>API: GET /customer/human-channels
    API->>DB: Read CALLBACK_REQUEST config + active slot counts
    API-->>C: tz=Asia/Kolkata, 09:00-18:00 Mon-Fri, Sat/Sun off,\neligible_slots=[09_12, 12_15, 15_18], any_available_options,\nholidays, next_working_day_iso, safety_intake_unblocked=true
    C->>API: POST /customer/callbacks (preferred_slot_id, contact_ref, consent=true)
    API->>DB: BEGIN IMMEDIATE -> check slot_capacity_limit (409 if full) -> INSERT
    API-->>C: 201 REQUESTED (advisory preference; no fabricated confirmation)
    A->>API: POST /admin/callbacks/{id}/assign (scheduled_slot_id=date:window, row_version)
    API->>DB: Validate configured hours/holidays + slot capacity + CAS row_version
    API-->>A: 200 ASSIGNED/SCHEDULED (legacy_out_of_hours preserved without rewriting history)
    A->>API: POST /admin/callbacks/{id}/contact-reveal (reason="Manual dial")
    API-->>A: 200 masked + audited tel_ref (Compliance/Partner 403)
    A->>API: POST /admin/callbacks/{id}/attempts (13 outcomes, next_action, enquiry_only/link-ticket)
    Note over API: Normal attempt rejected (422) outside 09:00-18:00 IST;\nis_safety_urgent=true bypasses operating hours 24x7
```

## 2. Durable Automatic P0 Safety Escalation & Recovery

```mermaid
sequenceDiagram
    participant C as Flutter / Chat Client
    participant Chat as ChatService.submit_message
    participant DB as support.* (chat_sessions + event_outbox + tickets)
    participant W as AutomationWorker.run_once

    C->>Chat: POST /chat/sessions/{id}/messages (4000-char clause-aware EN/HI/Hinglish safety)
    Chat->>Chat: Sanitize optional ml_kit_candidates (ML-05, strip secrets/URIs/OTPs)
    Chat->>DB: Persist chat message + ESCALATED status + enqueue CHAT_P0_ESCALATION_PENDING
    Chat->>DB: Create P0 FOOD_SAFETY ticket + route q-safety + suspend pending consequential actions
    alt Ticket creation committed cleanly
        Chat->>DB: Ack P0 outbox consumer -> return linked_ticket_id & factual P0 response (no false 24x7 claim)
    else Crash or timeout between chat commit and ticket creation
        Note over Chat,W: Retry returns idempotently without duplicate P0 tickets
        W->>DB: reconcile_pending_p0_escalations() reads unacked CHAT_P0_ESCALATION_PENDING
        W->>DB: Idempotently creates/links P0 ticket + routes q-safety + acks outbox consumer
    end
```
