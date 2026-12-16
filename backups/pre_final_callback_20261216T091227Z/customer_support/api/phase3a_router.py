"""FastAPI route registration for Phase 3A Group 8 & Customer Dispute/Cancel endpoints (Python 3.9)."""
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.phase3a_schemas import (
    ActionApprovalView,
    ApprovalDecisionBody,
    ApprovalDecisionResponse,
    CustomerCancelRequestBody,
    CustomerDisputeBody,
    ExecuteActionBody,
    PartnerRecoveryBody,
    ProposeResolutionActionBody,
    ResolutionActionView,
    ResolutionPolicyCreateBody,
    ResolutionPolicyCreateResponse,
    ResolutionPolicyVersionBody,
    ResolutionPolicyView,
)
from customer_support.api.schemas import CustomerTicketDetailView
from customer_support.domain.errors import CanonicalContractUnavailableError, SupportError
from customer_support.domain.models import SupportPrincipal, validate_safe_id
from customer_support.domain.phase3a_models import ActionApproval, ResolutionAction, ResolutionPolicy


def _to_http_exception(exc: SupportError) -> HTTPException:
    return HTTPException(status_code=exc.http_status, detail=exc.message)


def _policy_view(p: ResolutionPolicy) -> Dict[str, Any]:
    return {
        "id": p.id,
        "code": p.code,
        "name": p.name,
        "category_id": p.category_id,
        "domain_category": p.domain_category,
        "partner_id": p.partner_id,
        "priority_precedence": p.priority_precedence,
        "active": p.active,
        "current_version": p.current_version,
        "row_version": p.row_version,
        "created_by": p.created_by,
        "created_at": p.created_at,
        "updated_at": p.updated_at,
    }


def _approval_view(a: ActionApproval) -> Dict[str, Any]:
    return {
        "id": a.id,
        "action_id": a.action_id,
        "reviewer_id": a.reviewer_id,
        "reviewer_role": a.reviewer_role,
        "decision": a.decision.value,
        "payload_hash": a.payload_hash,
        "context_snapshot_hash": a.context_snapshot_hash,
        "policy_version_id": a.policy_version_id,
        "remarks": a.remarks,
        "decided_at": a.decided_at,
    }


def _action_view(a: ResolutionAction, approvals: Optional[List[ActionApproval]] = None) -> Dict[str, Any]:
    return {
        "id": a.id,
        "ticket_id": a.ticket_id,
        "partner_case_id": a.partner_case_id,
        "policy_version_id": a.policy_version_id,
        "action_type": a.action_type.value,
        "approval_state": a.approval_state.value,
        "execution_state": a.execution_state.value,
        "financial_state": a.financial_state.value,
        "partner_recovery_state": a.partner_recovery_state.value,
        "financial_authority": a.financial_authority.value,
        "order_id": a.order_id,
        "line_id": a.line_id,
        "quantity": a.quantity,
        "payment_id": a.payment_id,
        "partner_id": a.partner_id,
        "amount": a.amount,
        "currency": a.currency,
        "command_key": a.command_key,
        "canonical_action_id": a.canonical_action_id,
        "operation_id": a.operation_id,
        "external_ref": a.external_ref,
        "context_snapshot_hash": a.context_snapshot_hash,
        "payload_hash": a.payload_hash,
        "proposed_by": a.proposed_by,
        "expires_at": a.expires_at,
        "last_error_code": a.last_error_code,
        "last_error": a.last_error,
        "row_version": a.row_version,
        "created_at": a.created_at,
        "updated_at": a.updated_at,
        "approvals": [_approval_view(ap) for ap in (approvals or [])],
    }


def _require_svc(svc: Any, name: str) -> Any:
    if svc is None:
        raise HTTPException(status_code=503, detail=f"{name} is unavailable")
    return svc


def register_phase3a_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Any],
    ticket_service: Any,
    resolution_service: Any = None,
) -> None:
    """Mount Phase 3A Group 8 (10 routes) and Group 1 dispute/cancel-request (2 routes)."""

    @router.post(
        "/customer/tickets/{ticket_id}/dispute",
        response_model=CustomerTicketDetailView,
    )
    async def customer_dispute_or_confirm_closure(
        ticket_id: str,
        body: CustomerDisputeBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            updated = await svc.submit_customer_dispute(
                principal,
                ticket_id,
                action=body.action,
                expected_row_version=body.expected_row_version,
                reason=body.reason,
            )
            return await ticket_service.get_customer_ticket(principal, updated.id)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/customer/tickets/{ticket_id}/cancel-request",
        response_model=ResolutionActionView,
        status_code=201,
    )
    async def customer_cancel_request(
        ticket_id: str,
        body: CustomerCancelRequestBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            validate_safe_id(body.order_id, "order_id")
            if body.line_id is not None:
                validate_safe_id(body.line_id, "line_id")
            act = await svc.submit_customer_cancel_request(
                principal,
                ticket_id,
                order_id=body.order_id,
                line_id=body.line_id,
                quantity=body.quantity,
                reason=body.reason,
                command_key=body.command_key,
            )
            return _action_view(act)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/admin/resolution-policies",
        response_model=List[ResolutionPolicyView],
    )
    async def list_resolution_policies(
        response: Response,
        active_only: bool = False,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            rows = await svc.list_policies(principal, active_only=active_only)
            return [_policy_view(p) for p in rows]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/resolution-policies",
        response_model=ResolutionPolicyCreateResponse,
        status_code=201,
    )
    async def create_resolution_policy(
        body: ResolutionPolicyCreateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            if body.partner_id is not None:
                validate_safe_id(body.partner_id, "partner_id")
            pol, ver = await svc.create_policy(
                principal,
                code=body.code,
                name=body.name,
                category_id=body.category_id,
                domain_category=body.domain_category,
                partner_id=body.partner_id,
                priority_precedence=body.priority_precedence,
                initial_config=body.initial_config,
            )
            return {
                "policy": _policy_view(pol),
                "version_ref": (
                    {
                        "policy_id": ver.policy_id,
                        "policy_version_id": ver.policy_version_id,
                        "version": ver.version,
                        "rules": ver.rules,
                        "checksum": ver.checksum,
                    }
                    if ver is not None
                    else None
                ),
            }
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/resolution-policies/{policy_id}/versions",
        response_model=ResolutionPolicyCreateResponse,
        status_code=201,
    )
    async def publish_resolution_policy_version(
        policy_id: str,
        body: ResolutionPolicyVersionBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            validate_safe_id(policy_id, "policy_id")
            pol, ver = await svc.publish_policy_version(
                principal,
                policy_id,
                expected_row_version=body.expected_row_version,
                config=body.config,
            )
            return {
                "policy": _policy_view(pol),
                "version_ref": {
                    "policy_id": ver.policy_id,
                    "policy_version_id": ver.policy_version_id,
                    "version": ver.version,
                    "rules": ver.rules,
                    "checksum": ver.checksum,
                },
            }
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/admin/tickets/{ticket_id}/actions",
        response_model=List[ResolutionActionView],
    )
    async def list_ticket_actions(
        ticket_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            rows = await svc.list_ticket_actions(principal, ticket_id)
            return [_action_view(a, apprs) for a, apprs in rows]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/tickets/{ticket_id}/actions",
        response_model=ResolutionActionView,
        status_code=201,
    )
    async def propose_resolution_action(
        ticket_id: str,
        body: ProposeResolutionActionBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            if body.partner_id is not None:
                validate_safe_id(body.partner_id, "partner_id")
            act = await svc.propose_action(
                principal,
                ticket_id=ticket_id,
                action_type=body.action_type,
                command_key=body.command_key,
                reason=body.reason,
                partner_case_id=body.partner_case_id,
                order_id=body.order_id,
                line_id=body.line_id,
                quantity=body.quantity,
                payment_id=body.payment_id,
                partner_id=body.partner_id,
                amount=body.amount,
                currency=body.currency,
                restock=body.restock,
                expected_context_snapshot_hash=body.expected_context_snapshot_hash,
            )
            return _action_view(act)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/admin/approvals/pending",
        response_model=List[ResolutionActionView],
    )
    async def list_pending_approvals(
        response: Response,
        limit: int = Query(50, ge=1, le=200),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            rows = await svc.list_pending_approvals(principal, limit=limit)
            return [_action_view(a) for a in rows]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/actions/{action_id}/approve",
        response_model=ApprovalDecisionResponse,
    )
    async def approve_or_reject_action(
        action_id: str,
        body: ApprovalDecisionBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            validate_safe_id(action_id, "action_id")
            act, appr = await svc.approve_or_reject_action(
                principal,
                action_id,
                decision=body.decision,
                expected_row_version=body.expected_row_version,
                expected_payload_hash=body.expected_payload_hash,
                remarks=body.remarks,
            )
            return {"action": _action_view(act, [appr]), "approval": _approval_view(appr)}
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/actions/{action_id}/execute",
        response_model=ResolutionActionView,
    )
    async def execute_resolution_action(
        action_id: str,
        body: ExecuteActionBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            validate_safe_id(action_id, "action_id")
            act = await svc.execute_action(
                principal, action_id, expected_row_version=body.expected_row_version
            )
            return _action_view(act)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/actions/{action_id}/reconcile",
        response_model=ResolutionActionView,
    )
    async def reconcile_resolution_action(
        action_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            validate_safe_id(action_id, "action_id")
            act = await svc.reconcile_action(principal, action_id)
            return _action_view(act)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/actions/{action_id}/partner-recovery",
        response_model=ResolutionActionView,
    )
    async def update_partner_recovery(
        action_id: str,
        body: PartnerRecoveryBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(resolution_service, "ResolutionService")
        try:
            validate_safe_id(action_id, "action_id")
            act = await svc.update_partner_recovery(
                principal,
                action_id,
                expected_row_version=body.expected_row_version,
                partner_recovery_state=body.partner_recovery_state,
                note=body.note,
            )
            return _action_view(act)
        except SupportError as exc:
            raise _to_http_exception(exc) from None
