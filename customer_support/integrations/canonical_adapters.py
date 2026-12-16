"""Canonical-compatible backend adapters aligned to extracted Health Tribe backend contracts (Python 3.9).

Strictly dependency-injected callable interfaces matching actual signatures in `source/backend/`:
- No direct imports from the extracted backend repository.
- No implicit fallback from unavailable canonical services to test-only reference adapters.
- Fail closed (`CanonicalContractUnavailableError`, `AuthorizationDeniedError`) when required contracts are absent.
"""
from typing import Any, Callable, Dict, FrozenSet, List, Optional, Sequence, Tuple
import uuid

from customer_support.domain.canonical_registry import (
    CANONICAL_ORDER_STATUS_MAP,
    CANONICAL_REFUND_STATUS_MAP,
    CANONICAL_RETURN_STATUS_MAP,
    CANONICAL_SHIPMENT_STATUS_MAP,
    normalize_canonical_status,
    paise_to_rupees_str,
    rupees_str_to_paise,
)
from customer_support.domain.enums import (
    EntityType,
    FinancialAuthority,
    FulfilmentResponsibility,
    IntegrationMode,
    InventoryOwner,
    PrincipalType,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal


def _require_callable(fn: Optional[Any], contract_name: str) -> Callable[..., Any]:
    if fn is None or not callable(fn):
        raise CanonicalContractUnavailableError(
            f"Canonical contract '{contract_name}' is unavailable (fail closed)"
        )
    return fn


def _validate_uuid_str(value: str, field_name: str) -> str:
    try:
        return str(uuid.UUID(value.strip()))
    except Exception as exc:
        raise ValidationError(f"Canonical {field_name} must be a valid UUID") from exc


class CanonicalCustomerIdentityAdapter:
    """Implements CustomerIdentityProvider aligned to core/auth_deps.py & core/canonical_identity.py."""

    is_test_only = False

    def __init__(
        self,
        *,
        authenticate_bearer_fn: Optional[Callable[[str], str]] = None,
        resolve_canonical_strict_fn: Optional[Callable[[Sequence[str]], Dict[str, str]]] = None,
        get_account_lifecycle_fn: Optional[Callable[[str], Optional[Dict[str, Any]]]] = None,
        get_session_epoch_fn: Optional[Callable[[str, str], Optional[str]]] = None,
        check_ownership_fn: Optional[Callable[[str, str, str], bool]] = None,
        verify_contact_ref_fn: Optional[Callable[[str, str], Tuple[bool, Optional[str]]]] = None,
        list_verified_contacts_fn: Optional[Callable[[str], List[Dict[str, Any]]]] = None,
        require_session_epoch_support: bool = False,
    ) -> None:
        self._authenticate_bearer = authenticate_bearer_fn
        self._resolve_canonical = resolve_canonical_strict_fn
        self._get_lifecycle = get_account_lifecycle_fn
        self._get_session_epoch = get_session_epoch_fn
        self._check_ownership = check_ownership_fn
        self._verify_contact_ref = verify_contact_ref_fn
        self._list_verified_contacts = list_verified_contacts_fn
        self._require_session_epoch = require_session_epoch_support

    def authenticate_customer_principal(
        self,
        bearer_token: str,
        *,
        claimed_session_epoch: Optional[str] = None,
    ) -> SupportPrincipal:
        token = (bearer_token or "").strip()
        if not token:
            raise AuthorizationDeniedError("Missing bearer token")
        auth_fn = _require_callable(self._authenticate_bearer, "core.auth_deps.get_authenticated_account_user")
        resolve_fn = _require_callable(
            self._resolve_canonical, "core.canonical_identity.resolve_many_to_canonical_strict"
        )
        lifecycle_fn = _require_callable(self._get_lifecycle, "repositories.account_lifecycle.get_lifecycle")

        # Never treat raw Cognito sub as canonical customer ID; enforce user_identity_links lookup.
        raw_auth_id = str(auth_fn(token) or "").strip()
        if not raw_auth_id:
            raise AuthorizationDeniedError("Authenticated identity unresolved")
        canonical_map = resolve_fn([raw_auth_id])
        canonical_id = str(canonical_map.get(raw_auth_id) or "").strip()
        if not canonical_id:
            raise CanonicalContractUnavailableError("Canonical user_identity_links mapping missing or inactive")
        canonical_id = _validate_uuid_str(canonical_id, "canonical_user_id")

        lc = lifecycle_fn(canonical_id)
        if not lc or not lc.get("status"):
            raise CanonicalContractUnavailableError("Canonical account_lifecycle status unavailable")
        status = str(lc["status"]).strip().lower()
        if status != "active":
            raise AuthorizationDeniedError(f"Canonical account access blocked in state '{status}'")

        epoch_str = "canonical-unscoped-jwt"
        if self._get_session_epoch is not None:
            resolved_ep = self._get_session_epoch(canonical_id, token)
            if not resolved_ep or (
                claimed_session_epoch is not None and claimed_session_epoch != resolved_ep
            ):
                raise AuthorizationDeniedError("Session epoch expired or account switched")
            epoch_str = resolved_ep
        elif self._require_session_epoch:
            raise CanonicalContractUnavailableError(
                "Canonical backend lacks native JWT session_epoch table (Phase 5C extension required)"
            )

        return SupportPrincipal(
            actor_id=canonical_id,
            actor_type=PrincipalType.CUSTOMER,
            role=SupportRole.CUSTOMER,
            session_epoch=epoch_str,
            verified_channels=frozenset(lc.get("verified_channels") or ("APP",)),
        )

    async def authenticate(self, token: str) -> Optional[SupportPrincipal]:
        return self.authenticate_customer_principal(token)

    async def verify_entity_ownership(
        self, customer_id: str, entity_type: EntityType, entity_id: str
    ) -> bool:
        fn = _require_callable(self._check_ownership, "CustomerIdentityProvider.verify_entity_ownership")
        cid = _validate_uuid_str(customer_id, "customer_id")
        et = entity_type.value if isinstance(entity_type, EntityType) else str(entity_type)
        return bool(fn(cid, et, entity_id))

    async def verify_contact_ref(
        self, customer_id: str, contact_ref: str
    ) -> Tuple[bool, Optional[str]]:
        fn = _require_callable(self._verify_contact_ref, "CustomerIdentityProvider.verify_contact_ref")
        cid = _validate_uuid_str(customer_id, "customer_id")
        return fn(cid, contact_ref)

    async def list_verified_contacts(self, customer_id: str) -> List[Dict[str, Any]]:
        fn = _require_callable(self._list_verified_contacts, "CustomerIdentityProvider.list_verified_contacts")
        cid = _validate_uuid_str(customer_id, "customer_id")
        return list(fn(cid))


class CanonicalActorAuthorizationAdapter:
    """Implements ActorAuthorizationProvider; canonical 'admin' alone never grants SUPER_ADMIN/FINANCE_ADMIN."""

    is_test_only = False

    def __init__(
        self,
        *,
        get_canonical_roles_fn: Optional[Callable[[str], Sequence[str]]] = None,
        get_support_grants_fn: Optional[Callable[[str], Optional[Dict[str, Any]]]] = None,
        get_seller_membership_fn: Optional[Callable[[str], Sequence[Dict[str, Any]]]] = None,
    ) -> None:
        self._get_canonical_roles = get_canonical_roles_fn
        self._get_support_grants = get_support_grants_fn
        self._get_seller_membership = get_seller_membership_fn

    def _build_principal_sync(self, canonical_user_id: str) -> SupportPrincipal:
        uid = _validate_uuid_str(canonical_user_id, "user_id")
        roles_fn = _require_callable(self._get_canonical_roles, "public.user_roles")
        grants_fn = _require_callable(self._get_support_grants, "support.actor_role_grants")

        canonical_roles = {str(r).strip().lower() for r in roles_fn(uid)}
        grant = grants_fn(uid)
        if not grant or not grant.get("active", True):
            raise AuthorizationDeniedError(
                "Support role provisioning required; coarse canonical role alone is insufficient"
            )
        support_role = SupportRole(str(grant["role"]).strip().upper())

        if support_role not in {
            SupportRole.CUSTOMER,
            SupportRole.PARTNER_ADMIN,
            SupportRole.PARTNER_AGENT,
        } and not (canonical_roles & {"admin", "moderator"}):
            raise AuthorizationDeniedError("Canonical user lacks internal admin/moderator baseline role")

        partner_ids: List[str] = [str(p) for p in (grant.get("partner_ids") or []) if p]
        if support_role in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}:
            seller_fn = _require_callable(
                self._get_seller_membership, "services/commerce_company.py::get_company_context"
            )
            active_sellers = {
                str(m["seller_id"])
                for m in seller_fn(uid)
                if str(m.get("status") or "").upper() == "ACTIVE"
            }
            if not active_sellers:
                raise AuthorizationDeniedError("No active commerce_seller_members membership for seller principal")
            if partner_ids:
                partner_ids = [p for p in partner_ids if p in active_sellers]
            else:
                partner_ids = sorted(active_sellers)
            if not partner_ids:
                raise AuthorizationDeniedError("Requested partner scope conflicts with active seller membership")

        ptype = (
            PrincipalType.PARTNER
            if support_role in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}
            else PrincipalType.ADMIN
        )
        return SupportPrincipal(
            actor_id=uid,
            actor_type=ptype,
            role=support_role,
            partner_ids=frozenset(partner_ids),
            team_scopes=frozenset(grant.get("team_scopes") or ()),
        )

    async def resolve_principal(self, credentials: Any) -> Optional[SupportPrincipal]:
        uid = str(credentials or "").strip()
        if not uid:
            return None
        try:
            return self._build_principal_sync(uid)
        except AuthorizationDeniedError:
            return None

    async def validate_assignee(
        self, actor_id: str, queue_id: str, partner_id: Optional[str]
    ) -> bool:
        try:
            principal = self._build_principal_sync(actor_id)
        except (AuthorizationDeniedError, ValidationError, ValueError):
            return False
        if partner_id and principal.partner_ids and partner_id not in principal.partner_ids:
            return False
        if partner_id and principal.role in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}:
            return partner_id in principal.partner_ids
        return principal.role not in {
            SupportRole.CUSTOMER,
            SupportRole.UNVERIFIED_INTAKE,
            SupportRole.INTERNAL_SERVICE,
        }

    async def validate_actor_role(
        self,
        actor_id: str,
        participant_role: str,
        partner_id: Optional[str] = None,
        ticket_partner_ids: FrozenSet[str] = frozenset(),
    ) -> bool:
        try:
            principal = self._build_principal_sync(actor_id)
        except (AuthorizationDeniedError, ValidationError, ValueError):
            return False
        role_upper = (participant_role or "").strip().upper()
        if role_upper in {r.value for r in SupportRole} and principal.role.value != role_upper:
            return False
        if role_upper == "COMPLIANCE" and principal.role not in {
            SupportRole.COMPLIANCE_OFFICER,
            SupportRole.SUPER_ADMIN,
        }:
            return False
        if role_upper == "FINANCE" and principal.role not in {
            SupportRole.FINANCE_ADMIN,
            SupportRole.SUPER_ADMIN,
        }:
            return False
        if role_upper == "PARTNER_REPRESENTATIVE":
            if principal.role not in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}:
                return False
            if not partner_id or partner_id not in principal.partner_ids:
                return False
        elif partner_id and principal.partner_ids and partner_id not in principal.partner_ids:
            return False
        if ticket_partner_ids and principal.partner_ids and not (
            set(principal.partner_ids) & set(ticket_partner_ids)
        ):
            return False
        return True


def _canonical_order_to_support_dict(raw: Dict[str, Any]) -> Dict[str, Any]:
    oid = str(raw["id"])
    cid = _validate_uuid_str(str(raw["user_id"]), "user_id")
    payable_paise = int(raw.get("payable_paise", 0))
    remaining_paise = int(raw.get("remaining_refundable_paise", payable_paise))
    shipments_by_seller: Dict[str, Dict[str, Any]] = {
        str(s["seller_id"]): s for s in (raw.get("shipments") or []) if s.get("seller_id")
    }
    norm_lines: List[Dict[str, Any]] = []
    partner_ids: set = set()
    for it in raw.get("items") or []:
        sid = str(it.get("seller_id") or "") or None
        if sid:
            partner_ids.add(sid)
        ship = shipments_by_seller.get(sid or "")
        qty = int(it.get("quantity") or 0)
        unit_paise = int(it.get("unit_price_paise") or 0)
        line_paise = int(it.get("line_subtotal_paise") or (qty * unit_paise))
        snap = dict(it.get("item_snapshot_json") or {})
        norm_lines.append(
            {
                "order_id": oid,
                "line_id": str(it["id"]),
                "sku_id": str(it["sku_id"]) if it.get("sku_id") else None,
                "title": str(snap.get("product_title") or snap.get("title") or "Item"),
                "quantity": qty,
                "refundable_quantity": int(it.get("refundable_quantity", qty)),
                "unit_price": paise_to_rupees_str(unit_paise),
                "unit_price_minor": unit_paise,
                "line_total_minor": line_paise,
                "currency": "INR",
                "partner_id": sid,
                "provider": "HEALTH_TRIBE_COMMERCE",
                "connection_id": str(ship["id"]) if ship and ship.get("id") else None,
                "fulfilment_status": normalize_canonical_status(
                    (ship or {}).get("status") or raw.get("status"),
                    CANONICAL_SHIPMENT_STATUS_MAP,
                ),
                "integration_mode": IntegrationMode.MANUAL_PORTAL.value,
                "inventory_owner": InventoryOwner.BRAND_PARTNER.value if sid else InventoryOwner.HEALTH_TRIBE.value,
                "fulfilment_responsibility": (
                    FulfilmentResponsibility.PARTNER_DIRECT.value if sid else FulfilmentResponsibility.HEALTH_TRIBE_3PL.value
                ),
                "financial_authority": FinancialAuthority.HT_PAYMENTS.value,
            }
        )
    return {
        "order_id": oid,
        "order_number": str(raw.get("order_number") or oid),
        "customer_id": cid,
        "currency": "INR",
        "total_paid": paise_to_rupees_str(payable_paise),
        "total_paid_minor": payable_paise,
        "remaining_refundable": paise_to_rupees_str(remaining_paise),
        "remaining_refundable_minor": remaining_paise,
        "order_status": normalize_canonical_status(raw.get("status"), CANONICAL_ORDER_STATUS_MAP),
        "payment_status": "CAPTURED" if raw.get("payment_ref") else "UNKNOWN",
        "payment_id": str(raw["payment_ref"]) if raw.get("payment_ref") else None,
        "promised_delivery_at": None,  # Not tracked on public.commerce_orders (GAP-02)
        "partner_ids": sorted(partner_ids),
        "provider": "HEALTH_TRIBE_COMMERCE",
        "source_system": "CANONICAL_POSTGRES",
        "lines": norm_lines,
        "shipments": list(raw.get("shipments") or []),
    }


class CanonicalOrderContextAdapter:
    """Implements OrderContextProvider aligned to services/commerce_orders.py."""

    is_test_only = False

    def __init__(
        self,
        *,
        list_user_orders_fn: Optional[Callable[..., Dict[str, Any]]] = None,
        get_user_order_fn: Optional[Callable[[str, str], Optional[Dict[str, Any]]]] = None,
    ) -> None:
        self._list_orders = list_user_orders_fn
        self._get_order = get_user_order_fn

    async def get_customer_order(self, customer_id: str, order_id: str) -> Optional[Dict[str, Any]]:
        fn = _require_callable(self._get_order, "services/commerce_orders.py::get_user_order")
        cid = _validate_uuid_str(customer_id, "customer_id")
        oid = _validate_uuid_str(order_id, "order_id")
        raw = fn(cid, oid)
        if not raw:
            return None
        if str(raw.get("user_id") or "") != cid:
            return None
        return _canonical_order_to_support_dict(raw)

    async def list_recent_orders(self, customer_id: str, limit: int = 10) -> List[Dict[str, Any]]:
        fn = _require_callable(self._list_orders, "services/commerce_orders.py::list_user_orders")
        cid = _validate_uuid_str(customer_id, "customer_id")
        res = fn(cid, limit=limit, offset=0)
        return [_canonical_order_to_support_dict(row) for row in (res.get("items") or [])]


class CanonicalFulfilmentUnitAdapter:
    """Implements FulfilmentUnitResolver aligned to seller-split public.commerce_shipments."""

    is_test_only = False

    def __init__(self, get_order_detail_fn: Optional[Callable[[str], Optional[Dict[str, Any]]]] = None) -> None:
        self._get_order = get_order_detail_fn

    async def resolve_units(
        self, order_id: str, line_ids: Optional[Tuple[str, ...]] = None
    ) -> List[Dict[str, Any]]:
        fn = _require_callable(self._get_order, "repositories/commerce_orders.py::get_order_detail")
        oid = _validate_uuid_str(order_id, "order_id")
        raw = fn(oid)
        if not raw:
            return []
        norm = _canonical_order_to_support_dict(raw)
        wanted = set(line_ids) if line_ids else None
        by_seller: Dict[str, List[Dict[str, Any]]] = {}
        for line in norm["lines"]:
            if wanted is not None and line["line_id"] not in wanted:
                continue
            sid = line.get("partner_id") or "UNATTRIBUTED_SELLER"
            by_seller.setdefault(sid, []).append(line)
        units: List[Dict[str, Any]] = []
        for sid, grp in sorted(by_seller.items()):
            units.append(
                {
                    "unit_id": f"ship:{oid}:{sid}",
                    "order_id": oid,
                    "partner_id": sid,
                    "connection_id": grp[0].get("connection_id"),
                    "provider": "HEALTH_TRIBE_COMMERCE",
                    "line_ids": [g["line_id"] for g in grp],
                    "skus": [g.get("sku_id") or g["title"] for g in grp],
                    "status": grp[0]["fulfilment_status"],
                    "integration_mode": IntegrationMode.MANUAL_PORTAL.value,
                    "inventory_owner": grp[0]["inventory_owner"],
                    "fulfilment_responsibility": grp[0]["fulfilment_responsibility"],
                    "financial_authority": FinancialAuthority.HT_PAYMENTS.value,
                }
            )
        return units


class CanonicalShipmentTrackingAdapter:
    """Implements ShipmentTrackingBridge reading public.commerce_shipments without fabricating EDD/POD."""

    is_test_only = False

    def __init__(self, list_shipments_fn: Optional[Callable[[str, str], List[Dict[str, Any]]]] = None) -> None:
        self._list_shipments = list_shipments_fn

    async def get_shipments(
        self, partner_id: str, partner_order_id: str, refresh: bool = False
    ) -> List[Dict[str, Any]]:
        fn = _require_callable(self._list_shipments, "public.commerce_shipments")
        rows = fn(partner_id, partner_order_id)
        out: List[Dict[str, Any]] = []
        for r in rows:
            awb = r.get("awb_number")
            courier = r.get("courier_name")
            url = r.get("tracking_url")
            out.append(
                {
                    "shipment_id": str(r["id"]),
                    "order_id": str(r.get("order_id") or partner_order_id),
                    "partner_id": str(r.get("seller_id") or partner_id),
                    "connection_id": str(r["id"]),
                    "provider": "HEALTH_TRIBE_COMMERCE",
                    "status": normalize_canonical_status(r.get("status"), CANONICAL_SHIPMENT_STATUS_MAP),
                    "tracking_number": str(awb) if awb else None,
                    "courier_name": str(courier) if courier else None,
                    "tracking_url": str(url) if url else None,
                    "detailed_tracking_available": bool(awb or courier or url),
                    "promised_delivery_at": None,  # Absent in public.commerce_shipments
                    "edd_available": False,
                    "pod_available": False,
                    "delivered_at": r.get("delivered_at"),
                    "source_updated_at": r.get("updated_at"),
                    "is_stale": False,
                }
            )
        return out


class CanonicalPaymentFinancialAdapter:
    """Implements PaymentFinancialBridge with integer paise & fail-closed ad-hoc partial refund guard (GAP-03)."""

    is_test_only = False
    supports_external_refund_idempotency = False  # integrations/payment.py omits X-Razorpay-Idempotency

    def __init__(
        self,
        *,
        get_payment_summary_fn: Optional[Callable[[str, Optional[str], Optional[str]], Optional[Dict[str, Any]]]] = None,
        get_user_order_refund_fn: Optional[Callable[[str, str], Dict[str, Any]]] = None,
    ) -> None:
        self._get_summary = get_payment_summary_fn
        self._get_refund = get_user_order_refund_fn

    async def get_payment_summary(
        self, customer_id: str, order_id: Optional[str], payment_id: Optional[str]
    ) -> Optional[Dict[str, Any]]:
        fn = _require_callable(self._get_summary, "CanonicalPaymentFinancialAdapter.get_payment_summary_fn")
        cid = _validate_uuid_str(customer_id, "customer_id")
        rec = fn(cid, order_id, payment_id)
        if not rec:
            return None
        if str(rec.get("user_id") or cid) != cid:
            return None
        cap_paise = int(rec.get("captured_paise", rec.get("payable_paise", 0)))
        ref_paise = int(rec.get("refunded_paise", 0))
        rem_paise = max(0, cap_paise - ref_paise)
        return {
            "payment_id": str(rec.get("payment_id") or payment_id or ""),
            "customer_id": cid,
            "order_id": str(rec["order_id"]) if rec.get("order_id") else order_id,
            "status": str(rec.get("status") or "CAPTURED"),
            "captured_amount": paise_to_rupees_str(cap_paise),
            "captured_amount_minor": cap_paise,
            "remaining_refundable": paise_to_rupees_str(rem_paise),
            "remaining_refundable_minor": rem_paise,
            "currency": "INR",
            "provider": "RAZORPAY",
        }

    async def check_refundable_balance(
        self, order_id: str, requested_amount: str, currency: str
    ) -> Dict[str, Any]:
        if currency.upper() != "INR":
            raise ValidationError("Canonical payment settlement supports INR only")
        req_paise = rupees_str_to_paise(requested_amount)
        fn = _require_callable(self._get_summary, "CanonicalPaymentFinancialAdapter.get_payment_summary_fn")
        rec = fn("", order_id, None)
        if not rec:
            return {"eligible": False, "remaining_refundable": "0.00", "currency": "INR"}
        rem = max(0, int(rec.get("captured_paise", rec.get("payable_paise", 0))) - int(rec.get("refunded_paise", 0)))
        return {
            "eligible": req_paise <= rem,
            "remaining_refundable": paise_to_rupees_str(rem),
            "remaining_refundable_minor": rem,
            "currency": "INR",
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
        raise CanonicalContractUnavailableError(
            "GAP-03: Canonical backend lacks standalone ad-hoc partial refund API outside return/cancel workflows"
        )

    async def reconcile_refund(self, command_key: str) -> Dict[str, Any]:
        fn = _require_callable(self._get_refund, "services/commerce_orders.py::get_user_order_refund")
        res = fn(command_key, "")
        return {
            "status": normalize_canonical_status(res.get("status"), CANONICAL_REFUND_STATUS_MAP),
            "provider_refund_id": res.get("provider_refund_id"),
            "refund_paise": int(res.get("refund_paise", 0)),
        }

    async def record_partner_recovery_intent(
        self,
        command_key: str,
        partner_id: str,
        order_id: str,
        amount: str,
        currency: str,
    ) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical backend lacks partner settlement ledger (commerce_settlements absent)"
        )


class CanonicalCommerceActionAdapter:
    """Implements CommerceActionBridge mapping canonical full-cancel/return while rejecting partial-cancel/replacement."""

    is_test_only = False

    def __init__(
        self,
        *,
        cancel_order_customer_fn: Optional[Callable[..., Dict[str, Any]]] = None,
        create_order_return_fn: Optional[Callable[..., Dict[str, Any]]] = None,
    ) -> None:
        self._cancel_full = cancel_order_customer_fn
        self._create_return = create_order_return_fn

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
        k = (kind or "").strip().upper()
        if k in {"PARTIAL_CANCEL", "REPLACEMENT"}:
            raise CanonicalContractUnavailableError(
                f"Canonical commerce_orders.py does not support automated '{k}'"
            )
        return {"command_key": command_key, "status": "ELIGIBLE", "kind": k}

    async def execute_provider_action(
        self,
        partner_id: str,
        order_id: str,
        action_id: str,
        kind: str,
        actor_id: str,
    ) -> Dict[str, Any]:
        k = (kind or "").strip().upper()
        if k in {"PARTIAL_CANCEL", "REPLACEMENT"}:
            raise CanonicalContractUnavailableError(
                f"Canonical commerce_orders.py does not support automated '{k}'"
            )
        if k == "CANCEL_ORDER":
            fn = _require_callable(self._cancel_full, "services/commerce_orders.py::cancel_order_customer")
            return fn(order_id, actor_id, reason=f"Support action {action_id}")
        raise CanonicalContractUnavailableError(f"Unsupported canonical commerce action '{k}'")


class CanonicalRewardsWalletAdapter:
    """Implements RewardsWalletBridge read-only via services/wallet_service.py; fails closed on credit mutation."""

    is_test_only = False

    def __init__(
        self,
        *,
        get_wallet_balance_fn: Optional[Callable[[str], Dict[str, Any]]] = None,
        get_wallet_tx_fn: Optional[Callable[[str, str], Optional[Dict[str, Any]]]] = None,
        get_currency_config_fn: Optional[Callable[[], Dict[str, Any]]] = None,
        get_challenge_progress_fn: Optional[Callable[[str, str], Optional[Dict[str, Any]]]] = None,
        get_activity_summary_fn: Optional[Callable[[str, str], Optional[Dict[str, Any]]]] = None,
    ) -> None:
        self._get_balance = get_wallet_balance_fn
        self._get_tx = get_wallet_tx_fn
        self._get_cfg = get_currency_config_fn
        self._get_progress = get_challenge_progress_fn
        self._get_activity = get_activity_summary_fn

    async def get_wallet_summary(self, customer_id: str) -> Dict[str, Any]:
        bal_fn = _require_callable(self._get_balance, "services/wallet_service.py::get_wallet_balance")
        cfg_fn = _require_callable(self._get_cfg, "services/wallet_service.py::get_active_currency_config")
        cid = _validate_uuid_str(customer_id, "customer_id")
        bal = dict(bal_fn(cid))
        cfg = dict(cfg_fn())
        return {
            "customer_id": cid,
            "balance_silver": int(bal.get("silver_balance", bal.get("balance", 0))),
            "balance_gold": int(bal.get("gold_balance", 0)),
            "silver_per_gold": cfg.get("silver_per_gold"),
            "currency_config_version": cfg.get("version"),
            "active": True,
            "eligible": True,
        }

    async def get_reward_transaction(
        self, customer_id: str, tx_id: str
    ) -> Optional[Dict[str, Any]]:
        fn = _require_callable(self._get_tx, "services/wallet_service.py::get_wallet_transaction")
        cid = _validate_uuid_str(customer_id, "customer_id")
        res = fn(cid, tx_id)
        return dict(res) if res else None

    async def get_challenge_progress(
        self, customer_id: str, challenge_id: str
    ) -> Optional[Dict[str, Any]]:
        fn = _require_callable(self._get_progress, "services/universal_challenge_engine.py::get_progress")
        cid = _validate_uuid_str(customer_id, "customer_id")
        res = fn(cid, challenge_id)
        return dict(res) if res else None

    async def get_activity_sync_summary(
        self, customer_id: str, activity_domain: str
    ) -> Dict[str, Any]:
        key = activity_domain.strip().upper()
        if key not in {"STEP_COUNT", "RUNNING_DISTANCE", "NUTRITION_DIARY", "WORKOUT_SESSION"}:
            raise CanonicalContractUnavailableError(
                f"Activity domain '{key}' lacks dedicated canonical tracker module"
            )
        fn = _require_callable(self._get_activity, f"activity_reader::{key}")
        cid = _validate_uuid_str(customer_id, "customer_id")
        res = fn(cid, key)
        if res is None:
            raise CanonicalContractUnavailableError(f"No activity sync record for '{key}'")
        return dict(res)

    async def apply_credit_adjustment(
        self,
        command_key: str,
        customer_id: str,
        amount: str,
        reason_code: str,
        approval_ref: str,
    ) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical backend lacks a support-approved idempotent wallet adjustment API (requires approval workflow)"
        )


class CanonicalDiagnosticsContextAdapter:
    """Fail-closed adapter aligned to GAP-04 (Diagnostics module 0% implemented in canonical backend)."""

    is_test_only = False

    async def get_booking(
        self, customer_id: str, booking_id: str, include_sensitive: bool = False
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError("GAP-04: Diagnostics booking module is not implemented")


class CanonicalDeviceContextAdapter:
    """Fail-closed adapter aligned to GAP-05 (HEALTH_CONNECT/APPLE_HEALTHKIT are step sources only)."""

    is_test_only = False

    async def get_device(self, customer_id: str, device_id: str) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError("GAP-05: Device registration and pairing module is not implemented")


class CanonicalPartnerRegistryAdapter:
    """Implements PartnerRegistryProvider using public.commerce_sellers (read-only)."""

    is_test_only = False

    def __init__(
        self,
        *,
        get_seller_fn: Optional[Callable[[str], Optional[Dict[str, Any]]]] = None,
        get_attribution_fn: Optional[Callable[[str, Optional[str]], Optional[Dict[str, Any]]]] = None,
    ) -> None:
        self._get_seller = get_seller_fn
        self._get_attr = get_attribution_fn

    async def get_partner(self, partner_id: str) -> Optional[Dict[str, Any]]:
        fn = _require_callable(self._get_seller, "public.commerce_sellers")
        row = fn(partner_id)
        if not row:
            return None
        return {
            "partner_id": str(row["id"]),
            "name": str(row.get("display_name") or row.get("seller_code") or partner_id),
            "portal_mode": "PORTAL",
            "active": str(row.get("status") or "").upper() == "ACTIVE",
        }

    async def is_partner_active(self, partner_id: str) -> bool:
        p = await self.get_partner(partner_id)
        return bool(p and p.get("active"))

    async def get_order_partner_attribution(
        self, order_id: str, partner_id: Optional[str] = None
    ) -> Optional[Dict[str, Any]]:
        fn = _require_callable(self._get_attr, "commerce_order_items.seller_id")
        return fn(order_id, partner_id)


class CanonicalEvidenceStorageAdapter:
    """Implements EvidenceStorageProvider enforcing private support bucket isolation."""

    is_test_only = False

    def __init__(
        self,
        *,
        presign_put_fn: Optional[Callable[[str, str, str, int], str]] = None,
        presign_get_fn: Optional[Callable[[str, str, int], str]] = None,
        get_scan_status_fn: Optional[Callable[[str, str], str]] = None,
        delete_object_fn: Optional[Callable[[str, str], bool]] = None,
        configured_private_bucket: Optional[str] = None,
    ) -> None:
        self._presign_put = presign_put_fn
        self._presign_get = presign_get_fn
        self._get_scan = get_scan_status_fn
        self._delete = delete_object_fn
        self._bucket = (configured_private_bucket or "").strip()

    def _require_private_bucket(self) -> str:
        if not self._bucket or self._bucket in {"media", "careers", "profile-images", "admin-uploads"}:
            raise CanonicalContractUnavailableError(
                "GAP-09: Dedicated private support-evidence bucket required (cannot use public media buckets)"
            )
        return self._bucket

    async def create_presigned_upload(
        self, object_key: str, mime_type: str, max_bytes: int, sha256: str
    ) -> Dict[str, Any]:
        bucket = self._require_private_bucket()
        fn = _require_callable(self._presign_put, "integrations/storage.py::presigned_put_url")
        url = str(fn(bucket, object_key, mime_type, max_bytes))
        return {"upload_url": url, "bucket": bucket, "object_key": object_key, "sha256": sha256}

    async def get_scan_status(self, object_key: str) -> str:
        bucket = self._require_private_bucket()
        fn = _require_callable(self._get_scan, "GAP-09: production malware scanner")
        return str(fn(bucket, object_key))

    async def create_presigned_download(
        self,
        object_key: str,
        ttl_seconds: int = 120,
        *,
        expected_version: Optional[str] = None,
        expected_sha256: Optional[str] = None,
    ) -> str:
        bucket = self._require_private_bucket()
        fn = _require_callable(self._presign_get, "integrations/storage.py::presigned_get_url")
        return str(fn(bucket, object_key, min(ttl_seconds, 120)))

    async def delete_object(self, object_key: str) -> bool:
        bucket = self._require_private_bucket()
        fn = _require_callable(self._delete, "integrations/storage.py::delete_object")
        return bool(fn(bucket, object_key))


class CanonicalNotificationDeliveryAdapter:
    """Implements NotificationDeliveryProvider via create_app_notification (IN_APP/PUSH only; never OTP SMS)."""

    is_test_only = False
    provider_name = "HEALTH_TRIBE_IN_APP"
    SUPPORTED_CHANNELS = frozenset({"IN_APP", "IN_APP_PUSH", "IN_APP_CHAT"})

    def __init__(
        self,
        *,
        create_app_notification_fn: Optional[Callable[..., Optional[Dict[str, Any]]]] = None,
    ) -> None:
        self._create_notif = create_app_notification_fn

    async def send(
        self,
        dedupe_key: str,
        channel: str,
        recipient_ref: str,
        subject: Optional[str],
        body: str,
        metadata: Dict[str, Any],
    ) -> Dict[str, Any]:
        ch = (channel or "").strip().upper()
        if ch not in self.SUPPORTED_CHANNELS:
            raise CanonicalContractUnavailableError(
                f"GAP-10: Channel '{ch}' lacks canonical delivery worker (cannot misuse OTP SMS)"
            )
        fn = _require_callable(self._create_notif, "integrations/notification_delivery.py::create_app_notification")
        uid = _validate_uuid_str(recipient_ref, "recipient user_id")
        res = fn(
            user_id=uid,
            notification_type="SUPPORT_UPDATE",
            title=subject or "Support Update",
            body=body,
            push_data={"dedupe_key": dedupe_key, **{k: str(v) for k, v in metadata.items() if k != "email"}},
            send_push=(ch == "IN_APP_PUSH"),
        )
        if not res:
            return {"status": "UNCERTAIN", "error": "Canonical notification row not returned"}
        nid = str(res["id"]).strip() if res.get("id") else None
        return {
            "status": "ACCEPTED",
            "provider_message_id": nid,
            "dedupe_key": dedupe_key,
        }


class CanonicalCatalogAttributionAdapter:
    """Implements CatalogAttributionProvider against canonical product/brand/batch catalog lookups."""

    is_test_only = False

    def __init__(self, *, get_attribution_fn: Optional[Callable[..., Optional[Dict[str, Any]]]] = None) -> None:
        self._get_attr = get_attribution_fn

    async def get_entity_attribution(
        self,
        entity_type: EntityType,
        entity_id: str,
        *,
        partner_id: Optional[str] = None,
        line_id: Optional[str] = None,
    ) -> Optional[Dict[str, Any]]:
        fn = _require_callable(self._get_attr, "CatalogAttributionProvider.get_entity_attribution")
        res = fn(entity_type.value, entity_id, partner_id=partner_id, line_id=line_id)
        if res is None:
            return None
        return {
            "brand_id": res.get("brand_id"),
            "brand_name": res.get("brand_name"),
            "product_id": res.get("product_id"),
            "product_name": res.get("product_name"),
            "sku_id": res.get("sku_id"),
            "batch_number": res.get("batch_number"),
            "partner_id": res.get("partner_id") or partner_id,
            "fulfilment_provider": res.get("fulfilment_provider"),
            "shipment_id": res.get("shipment_id"),
        }


# Validate return status mapping import
assert CANONICAL_RETURN_STATUS_MAP["REFUNDED"] == "REFUNDED"
