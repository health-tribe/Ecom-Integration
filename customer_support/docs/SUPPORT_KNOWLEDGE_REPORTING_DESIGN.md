# Customer Support Module — Knowledge Base, CSAT & Reporting Design (Phase 4A)

## 1. Scope & Ownership
- **Authoritative Owner:** Customer Support owns `knowledge_articles` and `customer_feedback` plus operational/financial/partner reporting projections.
- **No Duplicate Canonical Tables:** Reporting reads Customer Support operational tables + verified `resolution_actions`, `partner_cases`, `sla_instances`, and `automation_runs` without duplicating canonical commerce `orders` or `payments` ledgers.

## 2. Knowledge Base Architecture (`knowledge_articles`)
- **States:** `DRAFT -> APPROVED -> RETIRED`. Immutable versioned publication snapshot guarantees customer/agent reads never expose draft or retired content.
- **Audiences & Visibility Isolation:**
  - `CUSTOMER`: Readable by authenticated customers (`GET /customer/kb/articles`, `GET /customer/kb/articles/{slug}`) and deterministic Phase 4C chat lookup.
  - `PARTNER`: Strictly restricted to authenticated partners (`PARTNER_ADMIN`, `PARTNER_AGENT`) and internal agents — never returned on customer search/endpoints.
  - `INTERNAL_AGENT`, `COMPLIANCE`: Strictly restricted to internal support/compliance staff.
- **SQLite Reference Immutability Triggers:** `trg_kb_approved_immutable` and `trg_kb_no_delete` block destructive mutation or deletion of published knowledge records.

## 3. Customer Feedback & CSAT (`customer_feedback`)
- **Eligible States:** Submitted ONLY on `RESOLVED` or `CLOSED` tickets owned by the verified customer (`404` on foreign tickets, no existence leak).
- **Idempotency & Policy Bounds:** Enforces `(ticket_id, customer_id)` uniqueness + `idempotency_key` conflict checking; `FeedbackPolicyConfig` controls `dissatisfied_threshold` (triggering follow-up / dissatisfaction flag) and `allow_update`.

## 4. Reporting & Audit APIs (Group 12 + Group 13)
- **Role & Scope Enforcement:** Internal Ops/Supervisor/Admin roles can query summary, volume, SLA compliance, partner performance, SKU complaint hotspots, financial exposure, automation efficiency, and CSAT metrics. Partner-scoped roles cannot query cross-partner global metrics (`403`).
- **Audit Timeline:** `GET /admin/tickets/{ticket_id}/audit` returns chronologically ordered immutable `audit_log` entries bound to the ticket and authorized scope.
- **SQLite Reference Endpoints Implemented (18 Operations):**
  - Admin KB: `GET /admin/kb/articles`, `POST /admin/kb/articles`, `PATCH /admin/kb/articles/{article_id}`, `POST /admin/kb/articles/{article_id}/publish`, `POST /admin/kb/articles/{article_id}/retire`
  - Customer KB: `GET /customer/kb/articles`, `GET /customer/kb/articles/{slug}`
  - Feedback & Audit: `POST /customer/tickets/{ticket_id}/feedback`, `GET /customer/tickets/{ticket_id}/feedback`, `GET /admin/tickets/{ticket_id}/audit`
  - Reporting: `GET /admin/dashboard/summary`, `GET /admin/reports/tickets/volume`, `GET /admin/reports/sla/compliance`, `GET /admin/reports/partners`, `GET /admin/reports/skus`, `GET /admin/reports/financial-exposure`, `GET /admin/reports/automation`, `GET /admin/reports/csat`
