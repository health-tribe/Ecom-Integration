# Admin frontend screen and workflow specification
All routes are prefixed `/api/v1/integration`; full method/path registry and response schemas are in API_REGISTRY.md and evidence/OPENAPI_ADMIN.json. UI must use existing backend authentication and authorized partner selection, not trust a client-supplied role. Customer-facing app changes are out of scope.

| Screen | Required data / actions | UI safeguards |
|---|---|---|
| Partner integrations | Partner's existing identity, connection list, register store/provider, authorize, verify, activate, deactivate, switch, status | Show PENDING/VERIFIED/ACTIVE/DRAINING; one active; verified state != active; display conflict and reload; don't delete historical connection; no credentials in UI |
| Catalogue | Initial/incremental sync, job ID/state/pages/error, resume next page using same job ID, committed products/variants | Stage progress vs committed data; no duplicate product master or price overwrite; show partner price informational; resume failed job, don't silently start another |
| SKU mapping | Canonical SKU selector, external variant selector, mapping list, create/update/deactivate | Eligible canonical SKU, active partner variant, expected_version; show 409 reload on concurrent edits |
| Warehouse mapping | Optional provider locations, approved warehouse selector, mapping, priority, version | Default empty allowed. No forced warehouse setup. Inactive/unapproved location disallowed. Partner or 3PL ownership from canonical warehouse data, not connector-derived |
| Inventory | Mode, default CENTRAL; TTL, SKU overrides; refresh and batch refresh; availability/status/observed_at | Aggregation explicit opt-in. Separate allocation flag. UNKNOWN/STALE display no confirmed quantity; no stock reservation. Manual source from backend authority only |
| Order integration | Existing canonical order, pinned route, dispatch status, external ID, original provider/store, shipment status/tracking | Dispatch test-only in connector; no new checkout. Business UNCERTAIN distinct from HTTP success. Do not re-enable dispatch after timeout. Historical route immutable. No unsupported warehouse allocation |
| After-sales | Approved action selection, cancellation/refund/return submission, action history, return status | Finance/super for refund, operator roles for cancel/return; send approved action ID only. Pending cancellation not final. No customer refund initiated by provider record; show evidence/manual review |
| Resolution Centre | Incident list, detail/history, assign, investigate, resolve, eligible retry | Existing role/assignment validator. Do not expose generic retry for uncertain financial mutations. Audit remarks and status transitions |
| Transaction Explorer | Filters (provider/direction/outcome/status/date/operation/endpoint), paginated list, correlation, detail, JSON export | Technical/super only; metadata by default, payload opt-in; 90-day max, bounded export, no-store, explicit capture state. Show HTTP and business outcome separately. Do not show unknown attribution |
| Integration Dashboard | Stored connection states, retained API metrics, catalogue states, inventory count, orders/fulfilment, incidents/retries/uncertainty | Distinguish unavailable from zero. Stored state is not live verification. Warehouse optional. Do not display misleading success when UNCERTAIN |
| Automation maintenance | Internal scheduler enrolment, tick history, retention, quarantine and reconciliation | No public scheduler/quarantine API in this release. Expose only through separately authorized backend operator tooling after review. No frontend direct DB access |

## Suggested Admin navigation
Commerce > Partner integrations > Connection detail tabs: Overview, Catalogue, SKU mappings, Warehouses (optional), Inventory, Orders, Incidents, Diagnostics. Technical monitoring and finance operations separate role gates. Use existing Health Tribe design language; no new frontend implemented here.

## State-specific UX
- 401: reauthenticate; 403: deny without disclosing other partner; 404: resource unavailable; 409: refresh state and explain conflict; 422: field validation; 503: diagnostic unavailable, do not blindly retry a write.
- `PENDING`, `VERIFIED`, `ACTIVE`, `DRAINING` show distinct states. Activation requires fresh verification. Deactivate/switch confirmation describes historical continuation; no deletion.
- `AVAILABLE`, `OUT_OF_STOCK`, `UNKNOWN`, `STALE` with observed time. Warehouse mode changes invalidate cached data. Do not represent unknown as zero confirmed stock or treat availability as reserved.
- `IN_PROGRESS`, `SUCCEEDED`, `UNCERTAIN`, `CANCELLATION_SUBMITTED`, `ALREADY_CANCELLED` are business states. Only confirmed creation with external ID is successful. Pending cancellation requires verification; action success is partner-side test action, not settlement/refund completion.
- Catalogue OPEN/COMPLETE/SUPERSEDED and last_error_code: use saved job ID; on conflict retrieve current job; never duplicate in-progress imports.
