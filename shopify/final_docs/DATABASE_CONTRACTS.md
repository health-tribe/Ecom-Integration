# Consolidated persistence contracts
The local repository is a reference implementation. Actual PostgreSQL names, data types, FK targets, migration history and row-level access policy require the existing backend source/schema. Do not deploy a parallel partner, SKU, warehouse, payment or order master.

| Local table / group | Key / relationship | Production invariant |
|---|---|---|
| p2_connections | connection PK; partner FK; provider+store unique | One ACTIVE per partner, immutable provider/store, credential reference not plaintext |
| p2_claims | claim PK; connection FK; generation | Durable dispatch fence; abandoned claims require verified reconciliation |
| p2_jobs | job PK; connection FK | One OPEN job per connection, cursor, time watermark, version, generation |
| p2_stage | job + external variant PK | Stage partial import until completed |
| p2_catalogue | connection + external variant PK | Idempotent normalized snapshot, active flag |
| p2_mappings | mapping PK; connection FK; kind | Unique active canonical and external mappings per connection/kind; version and soft deactivate |
| p2_inventory_policy | connection PK | Versioned mode, TTL, overrides, optional allocation |
| p2_inventory_observation | connection + canonical SKU PK | Context snapshot (policy, mapping, generation, event watermark), quantity, observed time |
| p2_order_route | partner + canonical order PK; connection FK | immutable provider/store/generation; unique operation ID and connection+external order ID; no customer address |
| p2_order_action | partner + order + action PK | approved kind, fingerprint, state, external resource ID; original route FK |
| operations + operation_recovery | partner/provider/operation identity | idempotency and uncertainty ledger; recovery evidence committed atomically where applicable |
| webhook_events | shop + delivery ID unique | durable authenticated inbox, restricted raw body, retry state; verified tenant binding required in production |
| lifecycle_events + lifecycle_projection | provider/partner/store/resource/event identity | deduplication, event ordering, scoped projection |
| integration_incidents + actions | incident PK; action history | role separation, assignment, auditable resolution |
| api_transaction_trail | transaction PK; partner + created, correlation, expiry indexes | sanitized payload only, bounded storage, auditable access, retention |
| p4_schedule | connection + kind + canonical SKU PK | bounded scheduler, due index, distributed fenced lease required |
| p2_audit + p4_ledger_audit | append-only actor/action/evidence | transactionally record business state changes; restrict UPDATE/DELETE |

## Repository ownership and transaction rules
- Existing partner registry and canonical master IDs must be provided by `PartnerRepository`, `MasterData`; do not replace them with local fixtures. `OrderSource` resolves immutable approved snapshots from existing checkout and refund/return workflow. `LocalPhase2BRepository` implements the combined local contract; production must use one shared authoritative repository for lifecycle, catalogue, inventory and order routing.
- Lock canonical partner row and affected connections in consistent order for activation/switch; verify expected revision/generation and active uniqueness inside transaction. Reject switch if dispatch claims exist. Historical reads use immutable original connection and identity.
- For dispatch, validate current connection + policy/mapping versions, atomically insert route and claim, then release DB transaction BEFORE network call; persist result under the same claim. Network timeout is UNCERTAIN, never assume absence. Do not release and replay based only on elapsed time.
- Use `SELECT ... FOR UPDATE SKIP LOCKED` and monotonically increasing fencing token for read-only scheduled tasks. Lease expiry may allow read refresh but never replay financial mutations. Job commit validates lease/generation/revision. No local flock reliance across hosts.
- Canonical warehouse approval and physical stock pool uniqueness must be checked by backend; stock observations are not reservations. Checkout owns reservation, splits and fulfilment policy.
- Encrypt credentials with managed secret/key strategy. Restrict raw webhook inbox to workers; separate PII retention policy. Audit payloads must not contain addresses, tokens or raw health records. Monitor logical quota and compaction independently.
- PostgreSQL proposal: `POSTGRESQL_SCHEMA_PROPOSAL.sql` is an illustrative non-executable template with unresolved canonical identifiers and types. It is NOT a migration. No AWS or DB changes performed.
