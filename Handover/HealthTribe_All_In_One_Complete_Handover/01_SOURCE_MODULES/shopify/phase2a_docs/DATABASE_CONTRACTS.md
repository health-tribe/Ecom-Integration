# Database contracts (reference only)
`LocalPhase2ARepository` uses a dedicated `*.phase2a.sqlite3` file. It is never instantiated by the installer. It implements existing ConnectionRepository + LifecycleRepository + CatalogueMappingRepository. No partner master table. Backend must implement same contracts against existing authoritative integration connection table, not copy a second registry.

|Entity|Keys and constraints|
|---|---|
|Existing connection|connection_id PK; partner FK to existing registry; provider/store unique; status; credential reference; revision; generation; verified evidence JSONB|
|Dispatch claim|claim_id PK; connection FK; generation; durable claim until dispatched/settled; recovery needed for abandoned claims|
|Sync job|job_id PK; connection FK; generation; mode/status/cursor/watermarks; revision/pages/error code; one OPEN per connection|
|Staged variant|job_id + external_variant_id PK; normalised JSONB|
|Catalogue snapshot|connection_id + external_variant_id PK; normalised JSONB; active flag|
|Mapping|mapping_id PK; connection FK; kind; canonical ID; external ID; version; active; priority; partial unique active canonical/external IDs per connection+kind|
|Audit|append-only actor, partner, connection, action, before/after JSONB, timestamp|

PostgreSQL proposal: `CREATE UNIQUE INDEX ... ON <existing_connection_table>(partner_id) WHERE status='ACTIVE';` and partial unique indexes on open jobs and active mappings as above. Use row-level locks on partner routing state and affected connections in a single transaction; enforce immutable identity and foreign keys. Do not apply schema blindly; actual table names/IDs must be reconciled against the Health Tribe backend. Master approval interfaces `sku_eligible(partner_id,sku_id)` and `warehouse_approved(partner_id,warehouse_id)` require existing catalog/partner data. No real DB migration included.
