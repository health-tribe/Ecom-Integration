"""SQLite Reference Repository for Phase 3A Resolution, Maker-Checker & Finance (Python 3.9)."""
import json
import sqlite3
from typing import Any, Dict, List, Optional, Tuple, Union

from customer_support.domain.enums import (
    ActionType,
    ApprovalDecision,
    ApprovalState,
    ExecutionState,
    FinancialAuthority,
    FinancialState,
    PartnerRecoveryState,
)
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    EntityNotFoundError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import AuditLogEntry, PolicyVersionRef
from customer_support.domain.phase3a_models import (
    ActionApproval,
    ResolutionAction,
    ResolutionPolicy,
)
from customer_support.persistence.sqlite_reference import (
    SQLiteReferenceTicketRepository,
    assert_lease_fence_tx,
)


PHASE3A_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS resolution_policies (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    category_id TEXT,
    domain_category TEXT,
    partner_id TEXT,
    priority_precedence INTEGER NOT NULL DEFAULT 100,
    active INTEGER NOT NULL DEFAULT 1,
    current_version INTEGER NOT NULL DEFAULT 0,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_resolution_policies_lookup
    ON resolution_policies (active, priority_precedence ASC, partner_id, domain_category);

CREATE TABLE IF NOT EXISTS resolution_actions (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    partner_case_id TEXT REFERENCES partner_cases(id),
    policy_version_id TEXT NOT NULL REFERENCES policy_versions(id),
    action_type TEXT NOT NULL,
    approval_state TEXT NOT NULL DEFAULT 'NOT_REQUIRED',
    execution_state TEXT NOT NULL DEFAULT 'PROPOSED',
    financial_state TEXT NOT NULL DEFAULT 'NONE',
    partner_recovery_state TEXT NOT NULL DEFAULT 'NOT_APPLICABLE',
    financial_authority TEXT NOT NULL DEFAULT 'NONE',
    order_id TEXT,
    line_id TEXT,
    quantity INTEGER,
    payment_id TEXT,
    partner_id TEXT,
    amount TEXT,
    amount_minor INTEGER,
    currency TEXT,
    command_key TEXT NOT NULL UNIQUE,
    canonical_action_id TEXT,
    operation_id TEXT,
    external_ref TEXT,
    context_snapshot_hash TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    payload_hash TEXT NOT NULL,
    proposed_by TEXT NOT NULL,
    expires_at TEXT,
    last_error_code TEXT,
    last_error TEXT,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    CHECK (amount_minor IS NULL OR amount_minor > 0),
    CHECK ((amount IS NULL) = (currency IS NULL)),
    CHECK ((amount IS NULL) = (amount_minor IS NULL)),
    CHECK (quantity IS NULL OR quantity > 0)
);

CREATE INDEX IF NOT EXISTS idx_resolution_actions_ticket
    ON resolution_actions (ticket_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_resolution_actions_approval
    ON resolution_actions (approval_state, partner_id, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_resolution_actions_order_cap
    ON resolution_actions (order_id, action_type, execution_state);
CREATE INDEX IF NOT EXISTS idx_resolution_actions_payment_cap
    ON resolution_actions (payment_id, action_type, execution_state);

CREATE UNIQUE INDEX IF NOT EXISTS uq_active_financial_action_scope
    ON resolution_actions (COALESCE(order_id, ''), COALESCE(line_id, ''), action_type)
    WHERE order_id IS NOT NULL
      AND action_type IN ('CUSTOMER_REFUND', 'CANCEL', 'WALLET_CREDIT')
      AND execution_state IN ('DISPATCHING', 'SUBMITTED', 'UNCERTAIN');

CREATE UNIQUE INDEX IF NOT EXISTS uq_active_payment_refund_scope
    ON resolution_actions (payment_id, action_type)
    WHERE payment_id IS NOT NULL
      AND action_type = 'CUSTOMER_REFUND'
      AND execution_state IN ('DISPATCHING', 'SUBMITTED', 'UNCERTAIN');

CREATE TABLE IF NOT EXISTS action_approvals (
    id TEXT PRIMARY KEY,
    action_id TEXT NOT NULL REFERENCES resolution_actions(id),
    reviewer_id TEXT NOT NULL,
    reviewer_role TEXT NOT NULL,
    decision TEXT NOT NULL CHECK (decision IN ('APPROVED', 'REJECTED')),
    payload_hash TEXT NOT NULL,
    context_snapshot_hash TEXT NOT NULL,
    policy_version_id TEXT NOT NULL,
    remarks TEXT,
    decided_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_action_approvals_action
    ON action_approvals (action_id, decided_at ASC);

CREATE TRIGGER IF NOT EXISTS trg_action_approvals_no_update
BEFORE UPDATE ON action_approvals
BEGIN
    SELECT RAISE(ABORT, 'action_approvals is append-only');
END;

CREATE TRIGGER IF NOT EXISTS trg_action_approvals_no_delete
BEFORE DELETE ON action_approvals
BEGIN
    SELECT RAISE(ABORT, 'action_approvals is append-only');
END;
"""


class SQLitePhase3ARepository:
    """Atomic SQLite reference persistence for Phase 3A resolution & maker-checker workflows."""

    is_test_only = True

    def __init__(self, core_repo: SQLiteReferenceTicketRepository) -> None:
        self._core = core_repo
        with self._core._connect() as conn:
            conn.executescript(PHASE3A_SQLITE_SCHEMA)
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        return self._core._connect()

    @staticmethod
    def _row_to_policy(r: sqlite3.Row) -> ResolutionPolicy:
        return ResolutionPolicy(
            id=r["id"],
            code=r["code"],
            name=r["name"],
            category_id=r["category_id"],
            domain_category=r["domain_category"],
            partner_id=r["partner_id"],
            priority_precedence=int(r["priority_precedence"]),
            active=bool(r["active"]),
            current_version=int(r["current_version"]),
            row_version=int(r["row_version"]),
            created_by=r["created_by"],
            created_at=r["created_at"],
            updated_at=r["updated_at"],
        )

    @staticmethod
    def _row_to_action(r: sqlite3.Row) -> ResolutionAction:
        return ResolutionAction(
            id=r["id"],
            ticket_id=r["ticket_id"],
            partner_case_id=r["partner_case_id"],
            policy_version_id=r["policy_version_id"],
            action_type=ActionType(r["action_type"]),
            approval_state=ApprovalState(r["approval_state"]),
            execution_state=ExecutionState(r["execution_state"]),
            financial_state=FinancialState(r["financial_state"]),
            partner_recovery_state=PartnerRecoveryState(r["partner_recovery_state"]),
            financial_authority=FinancialAuthority(r["financial_authority"]),
            order_id=r["order_id"],
            line_id=r["line_id"],
            quantity=int(r["quantity"]) if r["quantity"] is not None else None,
            payment_id=r["payment_id"],
            partner_id=r["partner_id"],
            amount=r["amount"],
            amount_minor=int(r["amount_minor"]) if r["amount_minor"] is not None else None,
            currency=r["currency"],
            command_key=r["command_key"],
            canonical_action_id=r["canonical_action_id"],
            operation_id=r["operation_id"],
            external_ref=r["external_ref"],
            context_snapshot_hash=r["context_snapshot_hash"],
            payload=json.loads(r["payload_json"]),
            payload_hash=r["payload_hash"],
            proposed_by=r["proposed_by"],
            expires_at=r["expires_at"],
            last_error_code=r["last_error_code"],
            last_error=r["last_error"],
            row_version=int(r["row_version"]),
            created_at=r["created_at"],
            updated_at=r["updated_at"],
        )

    @staticmethod
    def _row_to_approval(r: sqlite3.Row) -> ActionApproval:
        return ActionApproval(
            id=r["id"],
            action_id=r["action_id"],
            reviewer_id=r["reviewer_id"],
            reviewer_role=r["reviewer_role"],
            decision=ApprovalDecision(r["decision"]),
            payload_hash=r["payload_hash"],
            context_snapshot_hash=r["context_snapshot_hash"],
            policy_version_id=r["policy_version_id"],
            remarks=r["remarks"],
            decided_at=r["decided_at"],
        )

    def _insert_outbox(self, conn: sqlite3.Connection, outbox_payload: Dict[str, Any]) -> None:
        conn.execute(
            """
            INSERT INTO event_outbox (
                id, aggregate_type, aggregate_id, event_type,
                dedupe_key, correlation_id, payload_json, created_at, published_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
            """,
            (
                outbox_payload["id"],
                outbox_payload["aggregate_type"],
                outbox_payload["aggregate_id"],
                outbox_payload["event_type"],
                outbox_payload["dedupe_key"],
                outbox_payload["correlation_id"],
                json.dumps(outbox_payload["payload"], sort_keys=True, allow_nan=False),
                outbox_payload["created_at"],
            ),
        )

    def _insert_audit(self, conn: sqlite3.Connection, audit_entry: Any) -> None:
        if isinstance(audit_entry, dict):
            aid = audit_entry["id"]
            actor_id = audit_entry.get("actor_id")
            actor_type = audit_entry["actor_type"]
            actor_role = audit_entry["actor_role"]
            action = audit_entry["action"]
            entity_type = audit_entry["entity_type"]
            entity_id = audit_entry["entity_id"]
            ticket_id = audit_entry.get("ticket_id")
            partner_id = audit_entry.get("partner_id")
            correlation_id = audit_entry["correlation_id"]
            diff_val = audit_entry.get("diff", {})
            occurred_at = audit_entry["occurred_at"]
        else:
            aid = audit_entry.id
            actor_id = audit_entry.actor_id
            actor_type = audit_entry.actor_type
            actor_role = audit_entry.actor_role
            action = audit_entry.action
            entity_type = audit_entry.entity_type
            entity_id = audit_entry.entity_id
            ticket_id = audit_entry.ticket_id
            partner_id = audit_entry.partner_id
            correlation_id = audit_entry.correlation_id
            diff_val = audit_entry.diff
            occurred_at = audit_entry.occurred_at
        conn.execute(
            """
            INSERT INTO audit_log (
                id, actor_id, actor_type, actor_role, action,
                entity_type, entity_id, ticket_id, partner_id,
                correlation_id, diff_json, occurred_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                aid,
                actor_id,
                actor_type,
                actor_role,
                action,
                entity_type,
                entity_id,
                ticket_id,
                partner_id,
                correlation_id,
                json.dumps(diff_val, sort_keys=True, allow_nan=False),
                occurred_at,
            ),
        )

    async def create_resolution_policy(
        self,
        policy: ResolutionPolicy,
        *,
        initial_version: Optional[PolicyVersionRef] = None,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ResolutionPolicy:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            dup = conn.execute(
                "SELECT id FROM resolution_policies WHERE code = ?", (policy.code,)
            ).fetchone()
            if dup is not None:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Resolution policy code '{policy.code}' already exists"
                )
            conn.execute(
                """
                INSERT INTO resolution_policies (
                    id, code, name, category_id, domain_category, partner_id,
                    priority_precedence, active, current_version, row_version,
                    created_by, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    policy.id,
                    policy.code,
                    policy.name,
                    policy.category_id,
                    policy.domain_category,
                    policy.partner_id,
                    policy.priority_precedence,
                    1 if policy.active else 0,
                    policy.current_version,
                    policy.row_version,
                    policy.created_by,
                    policy.created_at,
                    policy.updated_at,
                ),
            )
            if initial_version is not None:
                conn.execute(
                    """
                    INSERT INTO policy_versions (id, policy_id, version, config_json, checksum, published_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    (
                        initial_version.policy_version_id,
                        initial_version.policy_id,
                        initial_version.version,
                        json.dumps(initial_version.rules, sort_keys=True),
                        initial_version.checksum,
                        policy.updated_at,
                    ),
                )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM resolution_policies WHERE id = ?", (policy.id,)
            ).fetchone()
            assert row is not None
            return self._row_to_policy(row)

    async def get_resolution_policy(self, policy_id: str) -> Optional[ResolutionPolicy]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM resolution_policies WHERE id = ?", (policy_id,)
            ).fetchone()
            return self._row_to_policy(row) if row is not None else None

    async def list_resolution_policies(
        self, *, partner_id: Optional[str] = None, active_only: bool = False
    ) -> List[ResolutionPolicy]:
        clauses: List[str] = []
        params: List[Any] = []
        if active_only:
            clauses.append("active = 1")
        if partner_id is not None:
            clauses.append("(partner_id IS NULL OR partner_id = ?)")
            params.append(partner_id)
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM resolution_policies {where} ORDER BY priority_precedence ASC, code ASC",
                params,
            ).fetchall()
            return [self._row_to_policy(r) for r in rows]

    async def publish_policy_version(
        self,
        policy_id: str,
        *,
        expected_row_version: int,
        version_ref: PolicyVersionRef,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> Tuple[ResolutionPolicy, PolicyVersionRef]:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM resolution_policies WHERE id = ?", (policy_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Resolution policy not found")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Resolution policy row_version mismatch")
            conn.execute(
                """
                INSERT INTO policy_versions (id, policy_id, version, config_json, checksum, published_at)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                (
                    version_ref.policy_version_id,
                    policy_id,
                    version_ref.version,
                    json.dumps(version_ref.rules, sort_keys=True),
                    version_ref.checksum,
                    updated_at,
                ),
            )
            conn.execute(
                """
                UPDATE resolution_policies
                   SET current_version = ?, row_version = row_version + 1, updated_at = ?
                 WHERE id = ?
                """,
                (version_ref.version, updated_at, policy_id),
            )
            self._insert_audit(conn, audit_entry)
            if outbox_payload is not None:
                self._insert_outbox(conn, outbox_payload)
            conn.commit()
            updated = conn.execute(
                "SELECT * FROM resolution_policies WHERE id = ?", (policy_id,)
            ).fetchone()
            assert updated is not None
            return self._row_to_policy(updated), version_ref

    async def get_policy_version(self, policy_version_id: str) -> Optional[PolicyVersionRef]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM policy_versions WHERE id = ?", (policy_version_id,)
            ).fetchone()
            if row is None:
                return None
            return PolicyVersionRef(
                policy_id=row["policy_id"],
                policy_version_id=row["id"],
                version=int(row["version"]),
                rules=json.loads(row["config_json"]),
                checksum=row["checksum"],
            )

    async def resolve_effective_policy_version(
        self,
        *,
        category_id: Optional[str] = None,
        domain_category: Optional[str] = None,
        partner_id: Optional[str] = None,
    ) -> Optional[Tuple[ResolutionPolicy, PolicyVersionRef]]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT * FROM resolution_policies
                 WHERE active = 1 AND current_version > 0
                 ORDER BY priority_precedence ASC, created_at ASC
                """
            ).fetchall()
            scored: List[Tuple[int, sqlite3.Row]] = []
            for r in rows:
                if r["partner_id"] is not None and r["partner_id"] != partner_id:
                    continue
                if r["category_id"] is not None and r["category_id"] != category_id:
                    continue
                if r["domain_category"] is not None and r["domain_category"] != domain_category:
                    continue
                spec = 0
                if r["partner_id"] is not None:
                    spec += 4
                if r["category_id"] is not None:
                    spec += 2
                if r["domain_category"] is not None:
                    spec += 1
                scored.append((-spec, r))
            if not scored:
                return None
            scored.sort(key=lambda item: (item[0], int(item[1]["priority_precedence"]), item[1]["code"]))
            chosen = scored[0][1]
            ver_row = conn.execute(
                """
                SELECT * FROM policy_versions
                 WHERE policy_id = ? AND version = ?
                """,
                (chosen["id"], int(chosen["current_version"])),
            ).fetchone()
            if ver_row is None:
                return None
            return (
                self._row_to_policy(chosen),
                PolicyVersionRef(
                    policy_id=ver_row["policy_id"],
                    policy_version_id=ver_row["id"],
                    version=int(ver_row["version"]),
                    rules=json.loads(ver_row["config_json"]),
                    checksum=ver_row["checksum"],
                ),
            )

    def _check_cumulative_caps_tx(
        self,
        conn: sqlite3.Connection,
        *,
        action_type: ActionType,
        order_id: Optional[str],
        line_id: Optional[str],
        payment_id: Optional[str],
        candidate_amount_minor: Optional[int],
        candidate_quantity: Optional[int],
        refundable_cap_minor: Optional[int],
        max_order_quantity: Optional[int],
        exclude_action_id: Optional[str] = None,
    ) -> None:
        if action_type == ActionType.CUSTOMER_REFUND and candidate_amount_minor is not None:
            if refundable_cap_minor is None:
                raise PolicyViolationError("Missing authoritative refundable balance cap")
            if order_id is not None:
                row = conn.execute(
                    """
                    SELECT COALESCE(SUM(amount_minor), 0) AS used_minor
                      FROM resolution_actions
                     WHERE order_id = ?
                       AND action_type = 'CUSTOMER_REFUND'
                       AND id <> COALESCE(?, '')
                       AND approval_state NOT IN ('REJECTED', 'INVALIDATED')
                       AND execution_state NOT IN ('FAILED', 'CANCELLED')
                    """,
                    (order_id, exclude_action_id),
                ).fetchone()
                already_used = int(row["used_minor"]) if row is not None else 0
                if already_used + candidate_amount_minor > refundable_cap_minor:
                    raise PolicyViolationError(
                        f"Cumulative refund {already_used + candidate_amount_minor} minor units exceeds remaining refundable cap {refundable_cap_minor}"
                    )
            if payment_id is not None:
                prow = conn.execute(
                    """
                    SELECT COALESCE(SUM(amount_minor), 0) AS used_minor
                      FROM resolution_actions
                     WHERE payment_id = ?
                       AND action_type = 'CUSTOMER_REFUND'
                       AND id <> COALESCE(?, '')
                       AND approval_state NOT IN ('REJECTED', 'INVALIDATED')
                       AND execution_state NOT IN ('FAILED', 'CANCELLED')
                    """,
                    (payment_id, exclude_action_id),
                ).fetchone()
                pay_used = int(prow["used_minor"]) if prow is not None else 0
                if pay_used + candidate_amount_minor > refundable_cap_minor:
                    raise PolicyViolationError(
                        f"Cumulative payment refund {pay_used + candidate_amount_minor} minor units exceeds remaining refundable cap {refundable_cap_minor}"
                    )
        if order_id is not None and action_type in {ActionType.CANCEL, ActionType.RETURN} and candidate_quantity is not None:
            if max_order_quantity is not None:
                row = conn.execute(
                    """
                    SELECT COALESCE(SUM(quantity), 0) AS used_qty
                      FROM resolution_actions
                     WHERE order_id = ?
                       AND COALESCE(line_id, '') = COALESCE(?, '')
                       AND action_type IN ('CANCEL', 'RETURN')
                       AND id <> COALESCE(?, '')
                       AND approval_state NOT IN ('REJECTED', 'INVALIDATED')
                       AND execution_state NOT IN ('FAILED', 'CANCELLED')
                    """,
                    (order_id, line_id, exclude_action_id),
                ).fetchone()
                used_qty = int(row["used_qty"]) if row is not None else 0
                if used_qty + candidate_quantity > max_order_quantity:
                    raise PolicyViolationError(
                        f"Cumulative quantity {used_qty + candidate_quantity} exceeds order line quantity {max_order_quantity}"
                    )

    async def create_resolution_action(
        self,
        action: ResolutionAction,
        *,
        refundable_cap_minor: Optional[int] = None,
        max_order_quantity: Optional[int] = None,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[ResolutionAction, bool]:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            existing = conn.execute(
                "SELECT * FROM resolution_actions WHERE command_key = ?",
                (action.command_key,),
            ).fetchone()
            if existing is not None:
                if existing["payload_hash"] != action.payload_hash:
                    conn.rollback()
                    raise ConcurrencyConflictError(
                        "command_key already used with a different resolution payload"
                    )
                conn.rollback()
                return self._row_to_action(existing), False

            try:
                self._check_cumulative_caps_tx(
                    conn,
                    action_type=action.action_type,
                    order_id=action.order_id,
                    line_id=action.line_id,
                    payment_id=action.payment_id,
                    candidate_amount_minor=action.amount_minor,
                    candidate_quantity=action.quantity,
                    refundable_cap_minor=refundable_cap_minor,
                    max_order_quantity=max_order_quantity,
                )
            except Exception:
                conn.rollback()
                raise

            conn.execute(
                """
                INSERT INTO resolution_actions (
                    id, ticket_id, partner_case_id, policy_version_id, action_type,
                    approval_state, execution_state, financial_state, partner_recovery_state,
                    financial_authority, order_id, line_id, quantity, payment_id, partner_id,
                    amount, amount_minor, currency, command_key, canonical_action_id, operation_id,
                    external_ref, context_snapshot_hash, payload_json, payload_hash, proposed_by,
                    expires_at, last_error_code, last_error, row_version, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    action.id,
                    action.ticket_id,
                    action.partner_case_id,
                    action.policy_version_id,
                    action.action_type.value,
                    action.approval_state.value,
                    action.execution_state.value,
                    action.financial_state.value,
                    action.partner_recovery_state.value,
                    action.financial_authority.value,
                    action.order_id,
                    action.line_id,
                    action.quantity,
                    action.payment_id,
                    action.partner_id,
                    action.amount,
                    action.amount_minor,
                    action.currency,
                    action.command_key,
                    action.canonical_action_id,
                    action.operation_id,
                    action.external_ref,
                    action.context_snapshot_hash,
                    json.dumps(action.payload, sort_keys=True),
                    action.payload_hash,
                    action.proposed_by,
                    action.expires_at,
                    action.last_error_code,
                    action.last_error,
                    action.row_version,
                    action.created_at,
                    action.updated_at,
                ),
            )
            self._insert_audit(conn, audit_entry)
            self._insert_outbox(conn, outbox_payload)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action.id,)
            ).fetchone()
            assert row is not None
            return self._row_to_action(row), True

    async def get_resolution_action(self, action_id: str) -> Optional[ResolutionAction]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            return self._row_to_action(row) if row is not None else None

    async def get_resolution_action_by_command_key(
        self, command_key: str
    ) -> Optional[ResolutionAction]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM resolution_actions WHERE command_key = ?", (command_key,)
            ).fetchone()
            return self._row_to_action(row) if row is not None else None

    async def list_ticket_actions(
        self, ticket_id: str
    ) -> List[Tuple[ResolutionAction, List[ActionApproval]]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM resolution_actions WHERE ticket_id = ? ORDER BY created_at ASC",
                (ticket_id,),
            ).fetchall()
            out: List[Tuple[ResolutionAction, List[ActionApproval]]] = []
            for r in rows:
                app_rows = conn.execute(
                    "SELECT * FROM action_approvals WHERE action_id = ? ORDER BY decided_at ASC",
                    (r["id"],),
                ).fetchall()
                out.append(
                    (
                        self._row_to_action(r),
                        [self._row_to_approval(ar) for ar in app_rows],
                    )
                )
            return out

    async def list_pending_approvals(
        self,
        *,
        exclude_proposer_id: str,
        partner_id: Optional[str] = None,
        limit: int = 100,
    ) -> List[ResolutionAction]:
        clauses = ["approval_state = 'PENDING'", "proposed_by <> ?"]
        params: List[Any] = [exclude_proposer_id]
        if partner_id is not None:
            clauses.append("partner_id = ?")
            params.append(partner_id)
        params.append(limit)
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM resolution_actions WHERE {' AND '.join(clauses)} ORDER BY created_at ASC LIMIT ?",
                params,
            ).fetchall()
            return [self._row_to_action(r) for r in rows]

    async def has_unconfirmed_financial_actions(self, ticket_id: str) -> bool:
        with self._connect() as conn:
            row = conn.execute(
                """
                SELECT 1 FROM resolution_actions
                 WHERE ticket_id = ?
                   AND action_type IN ('CUSTOMER_REFUND', 'WALLET_CREDIT', 'CANCEL', 'SETTLEMENT_ADJUSTMENT')
                   AND approval_state NOT IN ('REJECTED', 'INVALIDATED')
                   AND (
                        execution_state IN ('PROPOSED', 'DISPATCHING', 'SUBMITTED', 'UNCERTAIN')
                     OR financial_state IN ('PENDING', 'RECONCILE_REQUIRED')
                   )
                 LIMIT 1
                """,
                (ticket_id,),
            ).fetchone()
            return row is not None

    async def record_approval_decision(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        expected_payload_hash: str,
        approval: ActionApproval,
        new_approval_state: str,
        new_execution_state: Optional[str] = None,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> Tuple[ResolutionAction, ActionApproval]:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Resolution action not found")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Resolution action row_version mismatch")
            if cur["payload_hash"] != expected_payload_hash or cur["payload_hash"] != approval.payload_hash:
                conn.rollback()
                raise ConcurrencyConflictError("Approval payload_hash mismatch")
            if cur["proposed_by"] == approval.reviewer_id:
                conn.rollback()
                raise PolicyViolationError(
                    "Maker-checker violation: proposer cannot approve/reject own action"
                )
            if cur["approval_state"] != ApprovalState.PENDING.value:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Action approval_state is already {cur['approval_state']}"
                )

            conn.execute(
                """
                INSERT INTO action_approvals (
                    id, action_id, reviewer_id, reviewer_role, decision,
                    payload_hash, context_snapshot_hash, policy_version_id, remarks, decided_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    approval.id,
                    approval.action_id,
                    approval.reviewer_id,
                    approval.reviewer_role,
                    approval.decision.value,
                    approval.payload_hash,
                    approval.context_snapshot_hash,
                    approval.policy_version_id,
                    approval.remarks,
                    approval.decided_at,
                ),
            )
            exec_state = new_execution_state or cur["execution_state"]
            fin_state = (
                FinancialState.NONE.value
                if new_approval_state in {ApprovalState.REJECTED.value, ApprovalState.INVALIDATED.value}
                else cur["financial_state"]
            )
            conn.execute(
                """
                UPDATE resolution_actions
                   SET approval_state = ?,
                       execution_state = ?,
                       financial_state = ?,
                       row_version = row_version + 1,
                       updated_at = ?
                 WHERE id = ?
                """,
                (new_approval_state, exec_state, fin_state, approval.decided_at, action_id),
            )
            self._insert_audit(conn, audit_entry)
            self._insert_outbox(conn, outbox_payload)
            conn.commit()
            updated = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            assert updated is not None
            return self._row_to_action(updated), approval

    async def invalidate_action(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        reason_code: str,
        reason: str,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> ResolutionAction:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Resolution action not found")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Resolution action row_version mismatch")
            conn.execute(
                """
                UPDATE resolution_actions
                   SET approval_state = 'INVALIDATED',
                       execution_state = 'CANCELLED',
                       financial_state = 'NONE',
                       last_error_code = ?,
                       last_error = ?,
                       row_version = row_version + 1,
                       updated_at = ?
                 WHERE id = ?
                """,
                (reason_code, reason, updated_at, action_id),
            )
            self._insert_audit(conn, audit_entry)
            self._insert_outbox(conn, outbox_payload)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_action(row)

    async def claim_action_dispatch(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        expected_payload_hash: str,
        refundable_cap_minor: Optional[int],
        max_order_quantity: Optional[int],
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ResolutionAction:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Resolution action not found")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Resolution action row_version mismatch")
            if cur["payload_hash"] != expected_payload_hash:
                conn.rollback()
                raise ConcurrencyConflictError("Action payload_hash changed before execution")
            if cur["approval_state"] not in {
                ApprovalState.APPROVED.value,
                ApprovalState.NOT_REQUIRED.value,
            }:
                conn.rollback()
                raise PolicyViolationError(
                    f"Cannot execute action in approval_state '{cur['approval_state']}'"
                )
            if cur["execution_state"] in {
                ExecutionState.DISPATCHING.value,
                ExecutionState.SUBMITTED.value,
                ExecutionState.UNCERTAIN.value,
                ExecutionState.SUCCEEDED.value,
                ExecutionState.CANCELLED.value,
            }:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Action in '{cur['execution_state']}' cannot be blindly re-dispatched; reconcile instead"
                )
            try:
                self._check_cumulative_caps_tx(
                    conn,
                    action_type=ActionType(cur["action_type"]),
                    order_id=cur["order_id"],
                    line_id=cur["line_id"],
                    payment_id=cur["payment_id"],
                    candidate_amount_minor=int(cur["amount_minor"]) if cur["amount_minor"] is not None else None,
                    candidate_quantity=int(cur["quantity"]) if cur["quantity"] is not None else None,
                    refundable_cap_minor=refundable_cap_minor,
                    max_order_quantity=max_order_quantity,
                    exclude_action_id=action_id,
                )
                fin_next = (
                    FinancialState.PENDING.value
                    if ActionType(cur["action_type"])
                    in {ActionType.CUSTOMER_REFUND, ActionType.WALLET_CREDIT, ActionType.SETTLEMENT_ADJUSTMENT}
                    else cur["financial_state"]
                )
                conn.execute(
                    """
                    UPDATE resolution_actions
                       SET execution_state = 'DISPATCHING',
                           financial_state = ?,
                           row_version = row_version + 1,
                           updated_at = ?
                     WHERE id = ?
                    """,
                    (fin_next, updated_at, action_id),
                )
            except sqlite3.IntegrityError:
                conn.rollback()
                raise ConcurrencyConflictError(
                    "Concurrent financial action already in progress for this order/line scope"
                ) from None
            except Exception:
                conn.rollback()
                raise
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_action(row)

    async def complete_action_dispatch(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        execution_state: str,
        financial_state: str,
        partner_recovery_state: Optional[str] = None,
        canonical_action_id: Optional[str] = None,
        operation_id: Optional[str] = None,
        external_ref: Optional[str] = None,
        last_error_code: Optional[str] = None,
        last_error: Optional[str] = None,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> ResolutionAction:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Resolution action not found")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Resolution action row_version mismatch during completion")
            conn.execute(
                """
                UPDATE resolution_actions
                   SET execution_state = ?,
                       financial_state = ?,
                       partner_recovery_state = COALESCE(?, partner_recovery_state),
                       canonical_action_id = COALESCE(?, canonical_action_id),
                       operation_id = COALESCE(?, operation_id),
                       external_ref = COALESCE(?, external_ref),
                       last_error_code = ?,
                       last_error = ?,
                       row_version = row_version + 1,
                       updated_at = ?
                 WHERE id = ?
                """,
                (
                    execution_state,
                    financial_state,
                    partner_recovery_state,
                    canonical_action_id,
                    operation_id,
                    external_ref,
                    last_error_code,
                    last_error,
                    updated_at,
                    action_id,
                ),
            )
            self._insert_audit(conn, audit_entry)
            self._insert_outbox(conn, outbox_payload)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_action(row)

    async def update_partner_recovery(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        partner_recovery_state: str,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> ResolutionAction:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Resolution action not found")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Resolution action row_version mismatch")
            conn.execute(
                """
                UPDATE resolution_actions
                   SET partner_recovery_state = ?,
                       row_version = row_version + 1,
                       updated_at = ?
                 WHERE id = ?
                """,
                (partner_recovery_state, updated_at, action_id),
            )
            self._insert_audit(conn, audit_entry)
            self._insert_outbox(conn, outbox_payload)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM resolution_actions WHERE id = ?", (action_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_action(row)

    async def record_operational_alert(
        self,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> None:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            self._insert_audit(conn, audit_entry)
            if outbox_payload is not None:
                self._insert_outbox(conn, outbox_payload)
            conn.commit()
