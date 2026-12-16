CREATE TYPE account_status AS ENUM (
    'active',
    'deactivated',
    'deletion_pending',
    'deletion_processing',
    'deleted',
    'erasure_complete'
);

CREATE TABLE account_lifecycle (
    user_id UUID PRIMARY KEY,
    status account_status NOT NULL DEFAULT 'active',
    deactivated_at TIMESTAMPTZ,
    deletion_requested_at TIMESTAMPTZ,
    deletion_scheduled_at TIMESTAMPTZ,
    deletion_cancelled_at TIMESTAMPTZ,
    deletion_started_at TIMESTAMPTZ,
    deleted_at TIMESTAMPTZ,
    erasure_due_at TIMESTAMPTZ,
    erasure_completed_at TIMESTAMPTZ,
    deletion_reason TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TYPE deletion_request_status AS ENUM (
    'pending',
    'cancelled',
    'processing',
    'completed',
    'failed'
);

CREATE TABLE account_deletion_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    status deletion_request_status NOT NULL DEFAULT 'pending',
    requested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    scheduled_at TIMESTAMPTZ NOT NULL,
    cancelled_at TIMESTAMPTZ,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    reason TEXT,
    request_source TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_account_deletion_requests_user_id
ON account_deletion_requests(user_id);

CREATE INDEX idx_account_deletion_requests_status_scheduled
ON account_deletion_requests(status, scheduled_at);

CREATE UNIQUE INDEX uq_account_deletion_requests_active_user
ON account_deletion_requests(user_id)
WHERE status IN ('pending', 'processing');

ALTER TABLE account_deletion_requests
ADD CONSTRAINT chk_deletion_scheduled_after_requested
CHECK (scheduled_at >= requested_at);

ALTER TABLE account_deletion_requests
ADD CONSTRAINT chk_deletion_started_after_requested
CHECK (started_at IS NULL OR started_at >= requested_at);

ALTER TABLE account_deletion_requests
ADD CONSTRAINT chk_deletion_completed_after_started
CHECK (
    completed_at IS NULL
    OR started_at IS NULL
    OR completed_at >= started_at
);

CREATE INDEX idx_deletion_scheduler
ON account_deletion_requests(scheduled_at)
WHERE status = 'pending';

CREATE TYPE erasure_task_status AS ENUM (
    'pending',
    'processing',
    'completed',
    'failed',
    'skipped'
);

CREATE TABLE account_erasure_tasks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    deletion_request_id UUID NOT NULL,
    user_id UUID NOT NULL,
    domain TEXT NOT NULL,
    status erasure_task_status NOT NULL DEFAULT 'pending',
    attempt_count INTEGER NOT NULL DEFAULT 0,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    last_error TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_account_erasure_task
        UNIQUE (deletion_request_id, domain)
);

CREATE INDEX idx_account_erasure_tasks_request
ON account_erasure_tasks(deletion_request_id);

CREATE INDEX idx_account_erasure_tasks_user
ON account_erasure_tasks(user_id);

CREATE INDEX idx_account_erasure_tasks_status
ON account_erasure_tasks(status);

ALTER TABLE account_erasure_tasks
ADD CONSTRAINT fk_account_erasure_tasks_request
FOREIGN KEY (deletion_request_id)
REFERENCES account_deletion_requests(id)
ON DELETE CASCADE;

ALTER TABLE account_erasure_tasks
ADD CONSTRAINT chk_erasure_attempt_count
CHECK (attempt_count >= 0);

CREATE INDEX idx_erasure_worker
ON account_erasure_tasks(created_at)
WHERE status IN ('pending', 'failed');

CREATE TABLE account_erasure_ledger (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    deletion_request_id UUID NOT NULL,
    effective_deleted_at TIMESTAMPTZ NOT NULL,
    erasure_completed_at TIMESTAMPTZ,
    erasure_version INTEGER NOT NULL DEFAULT 1,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_account_erasure_ledger_request
        UNIQUE (deletion_request_id),
    CONSTRAINT fk_account_erasure_ledger_request
        FOREIGN KEY (deletion_request_id)
        REFERENCES account_deletion_requests(id)
);

CREATE INDEX idx_account_erasure_ledger_user
ON account_erasure_ledger(user_id);

CREATE INDEX idx_account_erasure_ledger_deleted_at
ON account_erasure_ledger(effective_deleted_at);

CREATE TABLE account_retention_holds (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    data_category TEXT NOT NULL,
    legal_basis TEXT NOT NULL,
    reason TEXT NOT NULL,
    retain_until TIMESTAMPTZ,
    case_reference TEXT,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_account_retention_holds_user
ON account_retention_holds(user_id);

CREATE INDEX idx_account_retention_holds_active
ON account_retention_holds(user_id, active);

ALTER TABLE account_retention_holds
ADD CONSTRAINT chk_retention_hold_until
CHECK (
    retain_until IS NULL
    OR retain_until >= created_at
);