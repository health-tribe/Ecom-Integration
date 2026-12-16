"""Channel-agnostic CommandGateway isolating Payments, Commerce Providers & Wallets (Python 3.9)."""
from typing import Any, Dict, Optional

from customer_support.domain.enums import (
    ActionType,
    ExecutionState,
    FinancialAuthority,
    FinancialState,
    PartnerRecoveryState,
)
from customer_support.domain.errors import CanonicalContractUnavailableError, PolicyViolationError
from customer_support.domain.phase3a_models import FinancialCommandResult, ResolutionAction
from customer_support.integrations.contracts import (
    CommerceActionBridge,
    FailClosedCommerceActionBridge,
    FailClosedPaymentFinancialBridge,
    FailClosedRewardsWalletBridge,
    FailClosedTechnicalIncidentBridge,
    PaymentFinancialBridge,
    RewardsWalletBridge,
    TechnicalIncidentBridge,
)


class CommandGateway:
    """Routes resolution executions cleanly across authoritative backend financial & commerce bridges."""

    def __init__(
        self,
        *,
        payment_bridge: Optional[PaymentFinancialBridge] = None,
        commerce_bridge: Optional[CommerceActionBridge] = None,
        rewards_bridge: Optional[RewardsWalletBridge] = None,
        incident_bridge: Optional[TechnicalIncidentBridge] = None,
    ) -> None:
        self.payments = payment_bridge or FailClosedPaymentFinancialBridge()
        self.commerce = commerce_bridge or FailClosedCommerceActionBridge()
        self.rewards = rewards_bridge or FailClosedRewardsWalletBridge()
        self.incidents = incident_bridge or FailClosedTechnicalIncidentBridge()

    @staticmethod
    def resolve_authority(action_type: ActionType) -> FinancialAuthority:
        if action_type == ActionType.CUSTOMER_REFUND:
            return FinancialAuthority.HT_PAYMENTS
        if action_type == ActionType.WALLET_CREDIT:
            return FinancialAuthority.HT_WALLET
        if action_type == ActionType.PROVIDER_REFUND_MIRROR:
            return FinancialAuthority.PROVIDER_MIRROR
        if action_type == ActionType.SETTLEMENT_ADJUSTMENT:
            return FinancialAuthority.SETTLEMENT_LEDGER
        return FinancialAuthority.NONE

    async def execute(
        self,
        action: ResolutionAction,
        *,
        customer_id: str,
        actor_id: str,
    ) -> FinancialCommandResult:
        """Dispatch an approved resolution action exactly once without blind retry on UNCERTAIN."""
        if action.action_type == ActionType.CUSTOMER_REFUND:
            if not action.payment_id or not action.amount or not action.currency:
                raise PolicyViolationError("CUSTOMER_REFUND requires payment_id, amount, and currency")
            res = await self.payments.execute_customer_refund(
                action.command_key,
                action.order_id,
                action.payment_id,
                action.amount,
                action.currency,
                action.payload_hash,
            )
            status = str(res.get("status") or "FAILED").upper()
            if status == "SUCCEEDED":
                return FinancialCommandResult(
                    command_key=action.command_key,
                    execution_state=ExecutionState.SUCCEEDED,
                    financial_state=FinancialState.CUSTOMER_REFUNDED,
                    financial_authority=FinancialAuthority.HT_PAYMENTS,
                    operation_id=res.get("operation_id"),
                    external_ref=res.get("external_ref"),
                    partner_recovery_state=(
                        PartnerRecoveryState.PENDING_SETTLEMENT
                        if action.partner_id
                        else PartnerRecoveryState.NOT_APPLICABLE
                    ),
                    customer_refund_executed=True,
                    details=res,
                )
            if status in {"UNCERTAIN", "SUBMITTED"}:
                return FinancialCommandResult(
                    command_key=action.command_key,
                    execution_state=(
                        ExecutionState.UNCERTAIN if status == "UNCERTAIN" else ExecutionState.SUBMITTED
                    ),
                    financial_state=FinancialState.RECONCILE_REQUIRED,
                    financial_authority=FinancialAuthority.HT_PAYMENTS,
                    operation_id=res.get("operation_id"),
                    external_ref=res.get("external_ref"),
                    error_code=res.get("error_code"),
                    error_message=res.get("error"),
                    reconcilable=True,
                    details=res,
                )
            return FinancialCommandResult(
                command_key=action.command_key,
                execution_state=ExecutionState.FAILED,
                financial_state=FinancialState.FAILED,
                financial_authority=FinancialAuthority.HT_PAYMENTS,
                error_code=res.get("error_code"),
                error_message=res.get("error"),
                details=res,
            )

        if action.action_type == ActionType.WALLET_CREDIT:
            if not action.amount or not action.currency:
                raise PolicyViolationError("WALLET_CREDIT requires amount and currency")
            res = await self.rewards.apply_credit_adjustment(
                action.command_key,
                customer_id,
                action.amount,
                str(action.payload.get("reason") or "SUPPORT_CREDIT"),
                action.id,
            )
            status = str(res.get("status") or "FAILED").upper()
            if status == "SUCCEEDED":
                return FinancialCommandResult(
                    command_key=action.command_key,
                    execution_state=ExecutionState.SUCCEEDED,
                    financial_state=FinancialState.CUSTOMER_REFUNDED,
                    financial_authority=FinancialAuthority.HT_WALLET,
                    external_ref=res.get("external_ref"),
                    customer_refund_executed=False,
                    details=res,
                )
            return FinancialCommandResult(
                command_key=action.command_key,
                execution_state=ExecutionState.FAILED,
                financial_state=FinancialState.FAILED,
                financial_authority=FinancialAuthority.HT_WALLET,
                error_code=res.get("error_code"),
                error_message=res.get("error"),
                details=res,
            )

        if action.action_type in {
            ActionType.CANCEL,
            ActionType.RETURN,
            ActionType.REPLACEMENT,
            ActionType.PROVIDER_REFUND_MIRROR,
        }:
            if not action.partner_id or not action.order_id:
                raise PolicyViolationError(
                    f"{action.action_type.value} requires partner_id and order_id"
                )
            appr_res = await self.commerce.request_canonical_approval(
                action.command_key,
                action.partner_id,
                action.order_id,
                action.action_type.value,
                action.line_id,
                action.quantity,
                action.amount,
                bool(action.payload.get("restock", False)),
            )
            can_id = appr_res.get("canonical_action_id")
            exec_res = await self.commerce.execute_provider_action(
                action.partner_id,
                action.order_id,
                action.id,
                action.action_type.value,
                actor_id,
            )
            # Safety assertion: provider mirror/cancel/return NEVER executes an independent HT customer refund
            if exec_res.get("customer_refund_executed") is True:
                raise PolicyViolationError(
                    "Provider connector bridge must never execute direct customer refund"
                )
            status = str(exec_res.get("status") or "FAILED").upper()
            if status == "SUCCEEDED":
                return FinancialCommandResult(
                    command_key=action.command_key,
                    execution_state=ExecutionState.SUCCEEDED,
                    financial_state=action.financial_state,
                    financial_authority=(
                        FinancialAuthority.PROVIDER_MIRROR
                        if action.action_type == ActionType.PROVIDER_REFUND_MIRROR
                        else FinancialAuthority.NONE
                    ),
                    canonical_action_id=can_id,
                    operation_id=exec_res.get("operation_id"),
                    external_ref=exec_res.get("external_ref"),
                    customer_refund_executed=False,
                    details=exec_res,
                )
            if status in {"UNCERTAIN", "SUBMITTED", "CANCELLATION_SUBMITTED"}:
                return FinancialCommandResult(
                    command_key=action.command_key,
                    execution_state=(
                        ExecutionState.SUBMITTED
                        if status in {"SUBMITTED", "CANCELLATION_SUBMITTED"}
                        else ExecutionState.UNCERTAIN
                    ),
                    financial_state=FinancialState.RECONCILE_REQUIRED,
                    financial_authority=action.financial_authority,
                    canonical_action_id=can_id,
                    operation_id=exec_res.get("operation_id"),
                    error_code=exec_res.get("error_code"),
                    error_message=exec_res.get("error"),
                    reconcilable=True,
                    details=exec_res,
                )
            return FinancialCommandResult(
                command_key=action.command_key,
                execution_state=ExecutionState.FAILED,
                financial_state=FinancialState.FAILED,
                financial_authority=action.financial_authority,
                canonical_action_id=can_id,
                error_code=exec_res.get("error_code"),
                error_message=exec_res.get("error"),
                details=exec_res,
            )

        if action.action_type == ActionType.SETTLEMENT_ADJUSTMENT:
            if not action.partner_id or not action.order_id or not action.amount or not action.currency:
                raise PolicyViolationError(
                    "SETTLEMENT_ADJUSTMENT requires partner_id, order_id, amount, and currency"
                )
            rec = await self.payments.record_partner_recovery_intent(
                action.command_key,
                action.partner_id,
                action.order_id,
                action.amount,
                action.currency,
            )
            return FinancialCommandResult(
                command_key=action.command_key,
                execution_state=ExecutionState.SUCCEEDED,
                financial_state=FinancialState.NONE,
                financial_authority=FinancialAuthority.SETTLEMENT_LEDGER,
                external_ref=rec.get("command_key"),
                partner_recovery_state=PartnerRecoveryState.PENDING_SETTLEMENT,
                details=rec,
            )

        # Non-financial reminder / manual review
        return FinancialCommandResult(
            command_key=action.command_key,
            execution_state=ExecutionState.SUCCEEDED,
            financial_state=FinancialState.NONE,
            financial_authority=FinancialAuthority.NONE,
            details={"action_type": action.action_type.value},
        )

    async def reconcile(self, action: ResolutionAction) -> FinancialCommandResult:
        """Read-only reconciliation for DISPATCHING, SUBMITTED, or UNCERTAIN actions."""
        if action.action_type == ActionType.CUSTOMER_REFUND:
            rec = await self.payments.reconcile_refund(action.command_key)
            status = str(rec.get("status") or "NOT_FOUND").upper()
            if status == "SUCCEEDED":
                return FinancialCommandResult(
                    command_key=action.command_key,
                    execution_state=ExecutionState.SUCCEEDED,
                    financial_state=FinancialState.CUSTOMER_REFUNDED,
                    financial_authority=FinancialAuthority.HT_PAYMENTS,
                    operation_id=rec.get("operation_id"),
                    external_ref=rec.get("external_ref"),
                    partner_recovery_state=(
                        PartnerRecoveryState.PENDING_SETTLEMENT
                        if action.partner_id
                        else PartnerRecoveryState.NOT_APPLICABLE
                    ),
                    details=rec,
                )
            if status in {"FAILED", "NOT_FOUND"}:
                return FinancialCommandResult(
                    command_key=action.command_key,
                    execution_state=ExecutionState.FAILED,
                    financial_state=FinancialState.FAILED,
                    financial_authority=FinancialAuthority.HT_PAYMENTS,
                    error_code=rec.get("error_code") or status,
                    error_message=rec.get("error") or f"Reconciliation status: {status}",
                    details=rec,
                )
            return FinancialCommandResult(
                command_key=action.command_key,
                execution_state=ExecutionState.UNCERTAIN,
                financial_state=FinancialState.RECONCILE_REQUIRED,
                financial_authority=FinancialAuthority.HT_PAYMENTS,
                operation_id=rec.get("operation_id"),
                reconcilable=True,
                details=rec,
            )

        if action.partner_id and action.order_id:
            rec_fn = getattr(self.commerce, "reconcile_provider_action", None)
            rec: Optional[Dict[str, Any]] = None
            if callable(rec_fn):
                res_obj = rec_fn(action.partner_id, action.order_id, action.action_type.value)
                if hasattr(res_obj, "__await__"):
                    rec = await res_obj  # type: ignore[misc]
                elif isinstance(res_obj, dict):
                    rec = res_obj
            if rec is None and action.operation_id:
                try:
                    rec = await self.incidents.get_operation_recovery(
                        action.partner_id, action.operation_id
                    )
                except CanonicalContractUnavailableError:
                    rec = None
            if rec is not None:
                st = str(rec.get("status") or "SUBMITTED").upper()
                if st == "SUCCEEDED":
                    return FinancialCommandResult(
                        command_key=action.command_key,
                        execution_state=ExecutionState.SUCCEEDED,
                        financial_state=action.financial_state,
                        financial_authority=action.financial_authority,
                        external_ref=rec.get("external_ref"),
                        details=rec,
                    )
                if st in {"FAILED", "DISPATCHED_CONFLICT", "ALREADY_DISPATCHED"}:
                    return FinancialCommandResult(
                        command_key=action.command_key,
                        execution_state=ExecutionState.FAILED,
                        financial_state=FinancialState.FAILED,
                        financial_authority=action.financial_authority,
                        error_code=st,
                        error_message=str(rec.get("error") or st),
                        details=rec,
                    )
                return FinancialCommandResult(
                    command_key=action.command_key,
                    execution_state=ExecutionState.SUBMITTED,
                    financial_state=FinancialState.RECONCILE_REQUIRED,
                    financial_authority=action.financial_authority,
                    reconcilable=True,
                    details=rec,
                )

        raise CanonicalContractUnavailableError(
            "Reconciliation provider is unavailable for this action type"
        )
