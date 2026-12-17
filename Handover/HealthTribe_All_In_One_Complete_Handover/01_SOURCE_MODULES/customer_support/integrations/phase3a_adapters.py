"""Test-only Phase 3A reference bridges for Financial Execution, Commerce, Wallet & Approvals (Python 3.9)."""
from decimal import Decimal
import uuid
from typing import Any, Dict, List, Optional, Tuple

from customer_support.integrations.reference_adapters import _assert_test_only


class InMemoryPhase3APaymentFinancialBridge:
    """Test-only PaymentFinancialBridge supporting atomic idempotent refunds & UNCERTAIN reconciliation."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._payments: Dict[Tuple[str, Optional[str], Optional[str]], Dict[str, Any]] = {}
        self._order_remaining_minor: Dict[str, int] = {}
        self._payment_remaining_minor: Dict[str, int] = {}
        self._order_currency: Dict[str, str] = {}
        self._executed_by_command: Dict[str, Dict[str, Any]] = {}
        self._uncertain_commands: Dict[str, str] = {}  # command_key -> resolved reconciliation outcome
        self._fail_commands: Dict[str, str] = {}
        self._recoveries: Dict[str, Dict[str, Any]] = {}
        self.execute_call_count: int = 0

    def register_payment(
        self,
        customer_id: str,
        *,
        payment_id: str,
        order_id: Optional[str] = None,
        status: str = "CAPTURED",
        amount: str = "1000.00",
        remaining_refundable: str = "1000.00",
        currency: str = "INR",
    ) -> None:
        rec = {
            "customer_id": customer_id,
            "payment_id": payment_id,
            "order_id": order_id,
            "status": status,
            "amount": amount,
            "remaining_refundable": remaining_refundable,
            "currency": currency,
        }
        self._payments[(customer_id, order_id, payment_id)] = rec
        rem_minor = int(Decimal(remaining_refundable) * 100)
        self._payment_remaining_minor[payment_id] = rem_minor
        if order_id is not None:
            self._payments[(customer_id, order_id, None)] = rec
            self._order_remaining_minor[order_id] = rem_minor
            self._order_currency[order_id] = currency
        self._payments[(customer_id, None, payment_id)] = rec

    def configure_command_outcome(
        self,
        command_key: str,
        *,
        uncertain_with_final_state: Optional[str] = None,
        hard_fail_reason: Optional[str] = None,
    ) -> None:
        if uncertain_with_final_state is not None:
            self._uncertain_commands[command_key] = uncertain_with_final_state
        if hard_fail_reason is not None:
            self._fail_commands[command_key] = hard_fail_reason

    async def get_payment_summary(
        self, customer_id: str, order_id: Optional[str], payment_id: Optional[str]
    ) -> Optional[Dict[str, Any]]:
        rec = self._payments.get((customer_id, order_id, payment_id)) or self._payments.get(
            (customer_id, None, payment_id)
        )
        if rec is None:
            return None
        out = dict(rec)
        oid = out.get("order_id")
        pid = out.get("payment_id")
        if oid and str(oid) in self._order_remaining_minor:
            out["remaining_refundable"] = f"{Decimal(self._order_remaining_minor[str(oid)]) / Decimal(100):.2f}"
        elif pid and str(pid) in self._payment_remaining_minor:
            out["remaining_refundable"] = f"{Decimal(self._payment_remaining_minor[str(pid)]) / Decimal(100):.2f}"
        return out

    async def check_refundable_balance(
        self, order_id: str, requested_amount: str, currency: str
    ) -> Dict[str, Any]:
        rem = self._order_remaining_minor.get(order_id)
        cur = self._order_currency.get(order_id, currency)
        if rem is None:
            return {"order_id": order_id, "remaining_refundable": "0.00", "currency": cur}
        return {
            "order_id": order_id,
            "remaining_refundable": f"{Decimal(rem) / Decimal(100):.2f}",
            "currency": cur,
        }

    async def execute_customer_refund(
        self,
        command_key: str,
        order_id: Optional[str],
        payment_id: str,
        amount: str,
        currency: str,
        payload_hash: str,
    ) -> Dict[str, Any]:
        self.execute_call_count += 1
        if command_key in self._executed_by_command:
            return dict(self._executed_by_command[command_key])

        if command_key in self._fail_commands:
            res = {
                "command_key": command_key,
                "status": "FAILED",
                "error_code": "PAYMENT_GATEWAY_REJECTED",
                "error": self._fail_commands[command_key],
            }
            self._executed_by_command[command_key] = res
            return dict(res)

        amt_minor = int(Decimal(amount) * 100)
        if payment_id in self._payment_remaining_minor:
            if amt_minor > self._payment_remaining_minor[payment_id]:
                return {
                    "command_key": command_key,
                    "status": "FAILED",
                    "error_code": "INSUFFICIENT_REFUNDABLE_BALANCE",
                    "error": "Refund amount exceeds remaining payment balance",
                }
            if command_key not in self._uncertain_commands or self._uncertain_commands[command_key] == "SUCCEEDED":
                self._payment_remaining_minor[payment_id] -= amt_minor
        if order_id is not None and order_id in self._order_remaining_minor:
            if amt_minor > self._order_remaining_minor[order_id]:
                return {
                    "command_key": command_key,
                    "status": "FAILED",
                    "error_code": "INSUFFICIENT_REFUNDABLE_BALANCE",
                    "error": "Refund amount exceeds remaining captured balance",
                }
            if command_key not in self._uncertain_commands or self._uncertain_commands[command_key] == "SUCCEEDED":
                self._order_remaining_minor[order_id] -= amt_minor

        ext_ref = f"payref-{uuid.uuid4().hex[:10]}"
        if command_key in self._uncertain_commands:
            final_state = self._uncertain_commands[command_key]
            self._executed_by_command[command_key] = {
                "command_key": command_key,
                "status": final_state,
                "external_ref": ext_ref if final_state == "SUCCEEDED" else None,
                "operation_id": f"op-{uuid.uuid4().hex[:8]}",
                "error_code": None if final_state == "SUCCEEDED" else "UPSTREAM_TIMEOUT",
            }
            return {
                "command_key": command_key,
                "status": "UNCERTAIN",
                "operation_id": self._executed_by_command[command_key]["operation_id"],
                "error_code": "UPSTREAM_TIMEOUT",
                "error": "Gateway timed out; reconcile before retry",
            }

        res = {
            "command_key": command_key,
            "status": "SUCCEEDED",
            "external_ref": ext_ref,
            "operation_id": f"op-{uuid.uuid4().hex[:8]}",
            "amount": amount,
            "currency": currency,
            "payload_hash": payload_hash,
        }
        self._executed_by_command[command_key] = res
        return dict(res)

    async def reconcile_refund(self, command_key: str) -> Dict[str, Any]:
        rec = self._executed_by_command.get(command_key)
        if rec is None:
            return {"command_key": command_key, "status": "NOT_FOUND"}
        return dict(rec)

    async def record_partner_recovery_intent(
        self,
        command_key: str,
        partner_id: str,
        order_id: str,
        amount: str,
        currency: str,
    ) -> Dict[str, Any]:
        rec = {
            "command_key": command_key,
            "partner_id": partner_id,
            "order_id": order_id,
            "amount": amount,
            "currency": currency,
            "status": "PENDING_SETTLEMENT",
        }
        self._recoveries[command_key] = rec
        return dict(rec)


class InMemoryPhase3ACommerceActionBridge:
    """Test-only channel-agnostic CommerceActionBridge (Shopify, Uniware, Internal, Manual)."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._orders: Dict[Tuple[str, str], Dict[str, Any]] = {}
        self._outcomes: Dict[Tuple[str, str, str], Dict[str, Any]] = {}
        self._reconcile_outcomes: Dict[str, Dict[str, Any]] = {}
        self.executed_actions: List[Dict[str, Any]] = []
        self.canonical_requests: List[Dict[str, Any]] = []

    def register_order_channel_profile(
        self,
        partner_id: str,
        order_id: str,
        *,
        inventory_owner: str = "BRAND_PARTNER",
        inventory_system: str = "SHOPIFY",
        fulfilment_responsibility: str = "PARTNER_DIRECT",
        integration_mode: str = "SHOPIFY",
        financial_authority: str = "HT_PAYMENTS",
        dispatch_state: str = "PENDING_DISPATCH",
        cancellable_qty: int = 1,
        capabilities: Optional[Tuple[str, ...]] = None,
    ) -> None:
        self._orders[(partner_id, order_id)] = {
            "partner_id": partner_id,
            "order_id": order_id,
            "inventory_owner": inventory_owner,
            "inventory_system": inventory_system,
            "fulfilment_responsibility": fulfilment_responsibility,
            "integration_mode": integration_mode,
            "financial_authority": financial_authority,
            "dispatch_state": dispatch_state,
            "cancellable_qty": cancellable_qty,
            "capabilities": list(capabilities or ("supports_cancel", "supports_refund_mirror")),
        }

    def configure_execution_outcome(
        self,
        partner_id: str,
        order_id: str,
        kind: str,
        *,
        status: str,
        reconcile_status: Optional[str] = None,
        external_ref: Optional[str] = None,
        error_code: Optional[str] = None,
        error: Optional[str] = None,
    ) -> None:
        self._outcomes[(partner_id, order_id, kind)] = {
            "status": status,
            "external_ref": external_ref,
            "error_code": error_code,
            "error": error,
        }
        if reconcile_status is not None:
            self._reconcile_outcomes[f"{partner_id}:{order_id}:{kind}"] = {
                "status": reconcile_status,
                "external_ref": external_ref or f"rec-{uuid.uuid4().hex[:8]}",
            }

    async def request_canonical_approval(
        self,
        command_key: str,
        partner_id: str,
        order_id: str,
        kind: str,
        line_id: Optional[str],
        quantity: Optional[int],
        amount: Optional[str],
        restock: bool,
    ) -> Dict[str, Any]:
        req = {
            "command_key": command_key,
            "canonical_action_id": f"can-{uuid.uuid4().hex[:10]}",
            "partner_id": partner_id,
            "order_id": order_id,
            "kind": kind,
            "line_id": line_id,
            "quantity": quantity,
            "amount": amount,
            "restock": restock,
            "status": "APPROVED",
        }
        self.canonical_requests.append(req)
        return dict(req)

    async def execute_provider_action(
        self,
        partner_id: str,
        order_id: str,
        action_id: str,
        kind: str,
        actor_id: str,
    ) -> Dict[str, Any]:
        prof = self._orders.get((partner_id, order_id), {})
        custom = self._outcomes.get((partner_id, order_id, kind))
        if custom is not None:
            res = {
                "partner_id": partner_id,
                "order_id": order_id,
                "action_id": action_id,
                "kind": kind,
                "integration_mode": prof.get("integration_mode", "CUSTOM_WEBHOOK"),
                "inventory_system": prof.get("inventory_system", "UNKNOWN"),
                "customer_refund_executed": False,
                **custom,
            }
            self.executed_actions.append(res)
            return dict(res)

        if kind == "CANCEL" and prof.get("dispatch_state") == "DISPATCHED":
            res = {
                "partner_id": partner_id,
                "order_id": order_id,
                "action_id": action_id,
                "kind": kind,
                "status": "FAILED",
                "error_code": "ALREADY_DISPATCHED",
                "error": "Shipment already dispatched; propose return/replacement instead",
                "customer_refund_executed": False,
            }
            self.executed_actions.append(res)
            return dict(res)

        res = {
            "partner_id": partner_id,
            "order_id": order_id,
            "action_id": action_id,
            "kind": kind,
            "status": "SUCCEEDED",
            "external_ref": f"prov-{uuid.uuid4().hex[:10]}",
            "operation_id": f"provop-{uuid.uuid4().hex[:8]}",
            "integration_mode": prof.get("integration_mode", "SHOPIFY"),
            "inventory_system": prof.get("inventory_system", "SHOPIFY"),
            "customer_refund_executed": False,
            "mirror_only": kind == "PROVIDER_REFUND_MIRROR",
        }
        self.executed_actions.append(res)
        return dict(res)

    async def reconcile_provider_action(
        self, partner_id: str, order_id: str, kind: str
    ) -> Dict[str, Any]:
        return dict(
            self._reconcile_outcomes.get(
                f"{partner_id}:{order_id}:{kind}",
                {"status": "SUBMITTED", "partner_id": partner_id, "order_id": order_id},
            )
        )


class InMemoryPhase3ARewardsWalletBridge:
    """Test-only RewardsWalletBridge executing idempotent wallet credit adjustments."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._balances_minor: Dict[str, int] = {}
        self._wallet_meta: Dict[str, Dict[str, Any]] = {}
        self._reward_txs: Dict[Tuple[str, str], Dict[str, Any]] = {}
        self._credits_by_key: Dict[str, Dict[str, Any]] = {}
        self.apply_credit_call_count: int = 0

    def register_wallet(
        self,
        customer_id: str,
        *,
        balance: str = "0.00",
        currency: str = "INR",
        active: bool = True,
        eligible: bool = True,
    ) -> None:
        self._balances_minor[customer_id] = int(Decimal(balance) * 100)
        self._wallet_meta[customer_id] = {
            "currency": currency,
            "active": active,
            "eligible": eligible,
        }

    def register_reward_transaction(
        self, customer_id: str, tx_id: str, *, amount: str = "10.00", currency: str = "INR", status: str = "COMPLETED"
    ) -> None:
        self._reward_txs[(customer_id, tx_id)] = {
            "customer_id": customer_id,
            "tx_id": tx_id,
            "amount": amount,
            "currency": currency,
            "status": status,
        }

    async def get_wallet_summary(self, customer_id: str) -> Dict[str, Any]:
        if customer_id not in self._balances_minor:
            return {"customer_id": customer_id, "exists": False, "active": False, "eligible": False}
        bal = self._balances_minor[customer_id]
        meta = self._wallet_meta.get(customer_id, {})
        return {
            "customer_id": customer_id,
            "exists": True,
            "balance": f"{Decimal(bal) / Decimal(100):.2f}",
            "currency": str(meta.get("currency", "INR")),
            "active": bool(meta.get("active", True)),
            "eligible": bool(meta.get("eligible", True)),
        }

    async def get_reward_transaction(self, customer_id: str, tx_id: str) -> Optional[Dict[str, Any]]:
        rec = self._reward_txs.get((customer_id, tx_id))
        return dict(rec) if rec is not None else None

    async def get_challenge_progress(self, customer_id: str, challenge_id: str) -> Optional[Dict[str, Any]]:
        return None

    async def apply_credit_adjustment(
        self,
        command_key: str,
        customer_id: str,
        amount: str,
        reason_code: str,
        approval_ref: str,
    ) -> Dict[str, Any]:
        self.apply_credit_call_count += 1
        if command_key in self._credits_by_key:
            return dict(self._credits_by_key[command_key])
        minor = int(Decimal(amount) * 100)
        self._balances_minor[customer_id] = self._balances_minor.get(customer_id, 0) + minor
        rec = {
            "command_key": command_key,
            "customer_id": customer_id,
            "amount": amount,
            "reason_code": reason_code,
            "approval_ref": approval_ref,
            "status": "SUCCEEDED",
            "external_ref": f"wal-{uuid.uuid4().hex[:10]}",
        }
        self._credits_by_key[command_key] = rec
        return dict(rec)


class InMemoryPhase3AApprovalBridge:
    """Test-only canonical SupportApprovalBridge."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._records: Dict[str, Dict[str, Any]] = {}

    async def record_canonical_approval(
        self,
        *,
        command_key: str,
        action_id: str,
        action_type: str,
        ticket_id: str,
        order_id: Optional[str],
        partner_id: Optional[str],
        amount: Optional[str],
        currency: Optional[str],
        payload_hash: str,
        reviewer_id: str,
    ) -> Dict[str, Any]:
        rec = {
            "command_key": command_key,
            "action_id": action_id,
            "action_type": action_type,
            "ticket_id": ticket_id,
            "order_id": order_id,
            "partner_id": partner_id,
            "amount": amount,
            "currency": currency,
            "payload_hash": payload_hash,
            "reviewer_id": reviewer_id,
            "canonical_approval_ref": f"cappr-{uuid.uuid4().hex[:8]}",
        }
        self._records[command_key] = rec
        return dict(rec)

    async def verify_approval_integrity(self, *, command_key: str, payload_hash: str) -> bool:
        rec = self._records.get(command_key)
        return rec is not None and rec["payload_hash"] == payload_hash
