"""FastAPI routes for Phase 2C Group 9 (Automation/DLQ) & Group 10 (Internal Ingestion/Worker) endpoints."""
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.phase2c_schemas import (
    AutomationKillSwitchBody,
    AutomationRuleCreateBody,
    AutomationRulePublishBody,
    AutomationSimulateBody,
    InternalEventIngestBody,
    ReconciliationTriggerBody,
    WorkerRunOnceBody,
)
from customer_support.domain.enums import (
    AutomationRuleStatus,
    AutomationRunState,
    SupportRole,
)
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal, validate_safe_id
from customer_support.middleware.authorization import require_roles


_HEALTH_ROLES = frozenset({
    SupportRole.INTERNAL_SERVICE,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.SUPER_ADMIN,
})


def _to_http(exc: SupportError) -> HTTPException:
    return HTTPException(status_code=exc.http_status, detail=exc.message)


def _rule_view(rule: Any) -> Dict[str, Any]:
    return {
        "id": rule.id,
        "code": rule.code,
        "version": rule.version,
        "name": rule.name,
        "event_type": rule.event_type,
        "conditions": rule.conditions,
        "actions": list(rule.actions),
        "cooldown_seconds": rule.cooldown_seconds,
        "max_executions_per_ticket": rule.max_executions_per_ticket,
        "status": rule.status.value,
        "active": rule.active,
        "kill_switch": rule.kill_switch,
        "row_version": rule.row_version,
        "created_by": rule.created_by,
        "published_by": rule.published_by,
        "published_at": rule.published_at,
        "created_at": rule.created_at,
    }


def _run_view(run: Any) -> Dict[str, Any]:
    return {
        "id": run.id,
        "rule_id": run.rule_id,
        "event_id": run.event_id,
        "ticket_id": run.ticket_id,
        "state": run.state.value,
        "result": run.result,
        "executed_at": run.executed_at,
    }


def _dlq_view(d: Any) -> Dict[str, Any]:
    return {
        "id": d.id,
        "job_id": d.job_id,
        "kind": d.kind,
        "original_dedupe_key": d.original_dedupe_key,
        "failure_code": d.failure_code,
        "sanitized_error": d.sanitized_error,
        "payload": d.payload,
        "failed_at": d.failed_at,
        "replayed_at": d.replayed_at,
        "replayed_by": d.replayed_by,
    }


def _inbox_view(e: Any, *, outcome: Optional[str] = None) -> Dict[str, Any]:
    out = {
        "id": e.id,
        "source": e.source.value,
        "source_event_id": e.source_event_id,
        "event_type": e.event_type,
        "schema_version": e.schema_version,
        "entity_type": e.entity_type.value,
        "entity_id": e.entity_id,
        "partner_id": e.partner_id,
        "source_version": e.source_version,
        "source_occurred_at": e.source_occurred_at,
        "correlation_id": e.correlation_id,
        "payload_hash": e.payload_hash,
        "state": e.state.value,
        "attempts": e.attempts,
        "last_error": e.last_error,
        "received_at": e.received_at,
        "processed_at": e.processed_at,
    }
    if outcome is not None:
        out["outcome"] = outcome
    return out


def register_phase2c_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Any],
    event_ingestion_service: Any = None,
    automation_rule_service: Any = None,
    automation_worker: Any = None,
) -> None:
    if automation_rule_service is not None:

        @router.get("/admin/automation/rules")
        async def list_automation_rules(
            response: Response,
            status: Optional[AutomationRuleStatus] = None,
            event_type: Optional[str] = None,
            active_only: bool = False,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rows = await automation_rule_service.list_rules(
                    principal, status=status, event_type=event_type, active_only=active_only
                )
                return [_rule_view(r) for r in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/automation/rules", status_code=201)
        async def create_automation_rule(
            body: AutomationRuleCreateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rule = await automation_rule_service.create_rule_draft(
                    principal,
                    code=body.code,
                    name=body.name,
                    event_type=body.event_type,
                    conditions=body.conditions,
                    actions=tuple(body.actions),
                    cooldown_seconds=body.cooldown_seconds,
                    max_executions_per_ticket=body.max_executions_per_ticket,
                )
                return _rule_view(rule)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/automation/rules/{rule_id}/simulate")
        async def simulate_automation_rule(
            rule_id: str,
            body: AutomationSimulateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(rule_id, "rule_id")
                return await automation_rule_service.simulate_rule(
                    principal,
                    rule_id,
                    sample_events=body.sample_events,
                    limit=body.limit,
                )
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/automation/rules/{rule_id}/publish")
        async def publish_automation_rule(
            rule_id: str,
            body: AutomationRulePublishBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(rule_id, "rule_id")
                rule = await automation_rule_service.publish_rule(
                    principal, rule_id, expected_row_version=body.expected_row_version
                )
                return _rule_view(rule)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/automation/rules/{rule_id}/kill-switch")
        async def toggle_automation_kill_switch(
            rule_id: str,
            body: AutomationKillSwitchBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                if rule_id != "global":
                    validate_safe_id(rule_id, "rule_id")
                return await automation_rule_service.toggle_rule_kill_switch(
                    principal,
                    rule_id,
                    enabled=body.enabled,
                    reason=body.reason,
                    expected_row_version=body.expected_row_version,
                )
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/admin/automation/runs")
        async def list_automation_runs(
            response: Response,
            rule_id: Optional[str] = None,
            ticket_id: Optional[str] = None,
            state: Optional[AutomationRunState] = None,
            limit: int = Query(default=100, ge=1, le=500),
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rows = await automation_rule_service.list_runs(
                    principal, rule_id=rule_id, ticket_id=ticket_id, state=state, limit=limit
                )
                return [_run_view(r) for r in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/admin/automation/dlq")
        async def list_dlq_jobs(
            response: Response,
            limit: int = Query(default=100, ge=1, le=500),
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rows = await automation_rule_service.list_dlq(principal, limit=limit)
                return [_dlq_view(d) for d in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/automation/dlq/{dlq_id}/replay")
        async def replay_dlq_job(
            dlq_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(dlq_id, "dlq_id")
                job = await automation_rule_service.replay_dlq(principal, dlq_id)
                return {
                    "job_id": job.id,
                    "kind": job.kind,
                    "dedupe_key": job.dedupe_key,
                    "state": job.state.value,
                    "run_at": job.run_at,
                }
            except SupportError as exc:
                raise _to_http(exc) from None

    if event_ingestion_service is not None:

        @router.post("/internal/events/ingest")
        async def ingest_internal_event(
            body: InternalEventIngestBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                stored, outcome = await event_ingestion_service.ingest_event(
                    principal,
                    source=body.source.value,
                    source_event_id=body.source_event_id,
                    event_id=body.event_id,
                    event_type=body.event_type,
                    schema_version=body.schema_version,
                    entity_type=body.entity_type.value,
                    entity_id=body.entity_id,
                    correlation_id=body.correlation_id,
                    partner_id=body.partner_id,
                    source_version=body.source_version,
                    source_occurred_at=body.source_occurred_at,
                    occurred_at=body.occurred_at,
                    payload=body.payload,
                )
                return _inbox_view(stored, outcome=outcome)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/internal/events/{event_id}")
        async def get_internal_event(
            event_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(event_id, "event_id")
                entry = await event_ingestion_service.get_event(principal, event_id)
                return _inbox_view(entry)
            except SupportError as exc:
                raise _to_http(exc) from None

    if automation_worker is not None:

        @router.post("/internal/workers/run-once")
        async def run_worker_once(
            body: WorkerRunOnceBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                return await automation_worker.run_once(
                    principal,
                    worker_id=body.worker_id,
                    lease_ttl_seconds=body.lease_ttl_seconds,
                    limit=body.limit,
                    include_sla_recovery=body.include_sla_recovery,
                )
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/internal/reconciliation/trigger")
        async def trigger_reconciliation_sweep(
            body: ReconciliationTriggerBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                verified = require_roles(
                    principal,
                    frozenset({
                        SupportRole.INTERNAL_SERVICE,
                        SupportRole.TECHNICAL_ADMIN,
                        SupportRole.SUPER_ADMIN,
                    }),
                    allow_system=True,
                )
                summary = await automation_worker.reconcile_sla_lifecycle_recovery(
                    limit=body.limit, actor=verified
                )
                return {
                    "sla_recovery": summary,
                    "financial_action_reconciliation": "DEFERRED_TO_PHASE_3A",
                }
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/internal/health")
        async def internal_health(
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                require_roles(principal, _HEALTH_ROLES, allow_system=True)
                counts = await automation_worker.phase2c_repo.get_health_counts()
                ctrl = await automation_worker.phase2c_repo.get_global_control()
                return {
                    "status": "READY",
                    "sla_engine_wired": automation_worker.sla_engine is not None,
                    "global_kill_switch": ctrl.global_kill_switch,
                    "counts": counts,
                }
            except SupportError as exc:
                raise _to_http(exc) from None
