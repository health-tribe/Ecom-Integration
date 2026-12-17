# API registry — Phase 2C
Prefix `/api/v1/integration`. Existing 13 Phase 1 endpoints, 16 Phase 2A endpoints, 14 Phase 2B endpoints. This phase adds eight endpoints (51 total, including two separate webhook app routes; 49 admin routes). See phase2a_docs/API_REGISTRY.md and phase2b_docs/API_REGISTRY.md for prior contracts. Existing ten-method CommerceProvider unchanged; no new provider operation methods. All APIs below implemented and exercised using dummy HTTP fixtures; Mac full regression pending.

Base `/partners/{partner_id}/monitoring`:

| Method | Suffix | Roles | Response |
|---|---|---|---|
| GET | /transactions | TECHNICAL_ADMIN, SUPER_ADMIN | TransactionPage |
| GET | /transactions/{transaction_id} | TECHNICAL_ADMIN, SUPER_ADMIN | TransactionDetail |
| GET | /correlations/{correlation_id} | TECHNICAL_ADMIN, SUPER_ADMIN | TransactionPage |
| GET | /transactions/failures | TECHNICAL_ADMIN, SUPER_ADMIN | FailureView |
| GET | /transactions/export | TECHNICAL_ADMIN, SUPER_ADMIN | ExportView, JSON attachment |
| GET | /dashboard/overview | Technical, super, operations, finance admin | OverviewView |
| GET | /dashboard/operations | Technical, super, operations, finance admin | OperationsView |
| GET | /dashboard/exceptions | Technical, super, operations, finance admin | ExceptionsView |

List/failure/export/overview filters: start/end Unix epoch seconds (default last 24h, maximum 90d); provider SHOPIFY/UNIWARE/INTERNAL; direction INBOUND/OUTBOUND; outcome; exact endpoint; operation_id; http_status 100–599. List and correlation limit 1–100 default 50; offset 0–10000. Correlation searches retained 90d history, newest first. Export default metadata-only, max 500 rows, payload opt-in max 100, 1 MiB item budget, truncated flag. Details include stored capture envelopes, not raw headers or arbitrary context. All success responses Cache-Control: no-store. Errors 401, 403, 404, 422, 503 as applicable. Existing backend reuse: canonical partner lookup, admin principal and role assignment, connection repository, monitoring repository and audit sink, webhook inbox, lifecycle projection, incident manager.
