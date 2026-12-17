"""Phase 4C ChatService: Context-First Deterministic Conversational Support (Python 3.9)."""
from datetime import datetime, timedelta, timezone
import re
from typing import Any, Dict, FrozenSet, List, Optional, Sequence, Tuple
import uuid

from customer_support.domain.canonical_registry import (
    CANONICAL_ORDER_STATUS_MAP,
    CANONICAL_REFUND_STATUS_MAP,
    CANONICAL_RETURN_STATUS_MAP,
    CANONICAL_SHIPMENT_STATUS_MAP,
    CanonicalAvailabilityState,
    CanonicalCapabilityRegistry,
    DEFAULT_CAPABILITY_REGISTRY,
    normalize_canonical_status,
)
from customer_support.domain.enums import (
    ChatIntentRuleStatus,
    ChatMessageResponseType,
    ChatSenderType,
    ChatSessionStatus,
    DomainCategory,
    EntityType,
    MessageVisibility,
    PrincipalType,
    Priority,
    RelationshipType,
    Severity,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    ConcurrencyConflictError,
    EntityNotFoundError,
    IdempotencyConflictError,
    OwnershipMismatchError,
    SessionInvalidError,
    ValidationError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
    canonical_json_hash,
    validate_non_empty_text,
    validate_safe_id,
)
from customer_support.domain.phase1b_models import TicketRelationship
from customer_support.domain.phase4c_models import (
    ALLOWLISTED_CHAT_HANDLERS,
    ChatFlowDefinition,
    ChatIntentRule,
    ChatMessage,
    ChatSession,
    has_deterministic_safety_signal,
    match_deterministic_intent,
    normalize_chat_utterance,
    validate_flow_graph,
)
from customer_support.integrations.contracts import (
    CustomerIdentityProvider,
    DeviceContextBridge,
    DiagnosticsContextBridge,
    FailClosedDeviceContextBridge,
    FailClosedDiagnosticsContextBridge,
    FailClosedIdentityProvider,
    FailClosedOrderContextProvider,
    FailClosedPaymentFinancialBridge,
    FailClosedRewardsWalletBridge,
    FailClosedShipmentTrackingBridge,
    OrderContextProvider,
    PaymentFinancialBridge,
    RewardsWalletBridge,
    ShipmentTrackingBridge,
)
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    require_customer,
    require_human_principal,
    require_roles,
)
from customer_support.persistence.phase4c_repositories import Phase4CRepository


CHAT_ADMIN_EDIT_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.SUPER_ADMIN,
    }
)

CHAT_ADMIN_PUBLISH_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.SUPER_ADMIN,
    }
)

_EXPLICIT_ENTITY_RE = re.compile(
    r"\b(ord[-_][A-Za-z0-9_-]+|pay[-_][A-Za-z0-9_-]+|ship[-_][A-Za-z0-9_-]+|chal[-_][A-Za-z0-9_-]+|diag[-_][A-Za-z0-9_-]+|dev[-_][A-Za-z0-9_-]+)\b",
    re.IGNORECASE,
)

_MAX_CONFIRMATION_TTL_SECONDS = 600
_MAX_SESSION_TTL_SECONDS = 86400

_DOMAIN_ENTITY_PREFIX: Dict[str, EntityType] = {
    "ord": EntityType.ORDER,
    "pay": EntityType.PAYMENT,
    "ship": EntityType.SHIPMENT,
    "chal": EntityType.CHALLENGE,
    "diag": EntityType.DIAGNOSTIC_BOOKING,
    "dev": EntityType.DEVICE,
}


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _parse_iso(ts: str) -> datetime:
    cleaned = ts.replace("Z", "+00:00")
    dt = datetime.fromisoformat(cleaned)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt


def _future_iso(now_iso: str, seconds: int) -> str:
    return (_parse_iso(now_iso) + timedelta(seconds=seconds)).isoformat()


_SUPPORTED_ML_LANGUAGES: FrozenSet[str] = frozenset(
    {"en", "hi", "hinglish", "en-in", "hi-in", "hi-latn"}
)
_PERMITTED_ML_TOKEN_RE = re.compile(r"^(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9_-]{1,79}$")
_SENSITIVE_ML_TOKEN_RE = re.compile(
    r"^(?:otp|pin|pwd|pass|password|passwd|cvv|cvc|secret|bearer|upi|qr|pan|aadhaar)(?:[-_0-9].*)?$",
    re.IGNORECASE,
)
_FORBIDDEN_ML_URI_RE = re.compile(
    r"(?:://|www\.|mailto:|tel:|data:|javascript:|\?pa=|&am=|@)",
    re.IGNORECASE,
)


def _sanitize_ml_kit_candidates(raw_candidates: Any) -> Optional[Dict[str, Any]]:
    """Strictly validate optional on-device ML Kit hints (JSON array tokens, identifier format, zero secrets)."""
    if not raw_candidates or not isinstance(raw_candidates, dict):
        return None
    raw_tokens = raw_candidates.get("candidate_tokens")
    tokens: List[str] = []
    seen = set()
    if isinstance(raw_tokens, list):
        for item in raw_tokens[:24]:
            if len(tokens) >= 12:
                break
            if not isinstance(item, str) or isinstance(item, bool):
                continue
            tok = item.strip()
            if not tok or len(tok) > 80:
                continue
            if any(ch.isspace() for ch in tok):
                continue
            if _FORBIDDEN_ML_URI_RE.search(tok) or _SENSITIVE_ML_TOKEN_RE.match(tok):
                continue
            if not _PERMITTED_ML_TOKEN_RE.match(tok):
                continue
            if tok not in seen:
                seen.add(tok)
                tokens.append(tok)
    lang = raw_candidates.get("detected_language")
    safe_lang: Optional[str] = None
    if isinstance(lang, str) and not isinstance(lang, bool):
        norm_lang = lang.strip().lower()[:16]
        if norm_lang in _SUPPORTED_ML_LANGUAGES:
            safe_lang = norm_lang
    return {
        "source": "ON_DEVICE_ML_KIT_UNTRUSTED",
        "detected_language": safe_lang,
        "candidate_tokens": tokens,
    }


class ChatService:
    """Deterministic, backend-driven, context-first conversational support orchestrator."""

    def __init__(
        self,
        *,
        repo: Phase4CRepository,
        ticket_service: Any,
        knowledge_service: Any = None,
        resolution_service: Any = None,
        assignment_service: Any = None,
        phase1b_repo: Any = None,
        identity_provider: Optional[CustomerIdentityProvider] = None,
        order_provider: Optional[OrderContextProvider] = None,
        shipment_bridge: Optional[ShipmentTrackingBridge] = None,
        payment_bridge: Optional[PaymentFinancialBridge] = None,
        rewards_bridge: Optional[RewardsWalletBridge] = None,
        diagnostics_bridge: Optional[DiagnosticsContextBridge] = None,
        device_bridge: Optional[DeviceContextBridge] = None,
        capability_registry: Optional[CanonicalCapabilityRegistry] = None,
        clock_fn: Any = None,
    ) -> None:
        self.repo = repo
        self._tickets = ticket_service
        self._kb = knowledge_service
        self._resolution = resolution_service
        self._assignments = assignment_service
        self._phase1b = phase1b_repo
        self._identity: CustomerIdentityProvider = identity_provider or FailClosedIdentityProvider()
        self._orders: OrderContextProvider = order_provider or FailClosedOrderContextProvider()
        self._shipments: ShipmentTrackingBridge = shipment_bridge or FailClosedShipmentTrackingBridge()
        self._payments: PaymentFinancialBridge = payment_bridge or FailClosedPaymentFinancialBridge()
        self._rewards: RewardsWalletBridge = rewards_bridge or FailClosedRewardsWalletBridge()
        self._diagnostics: DiagnosticsContextBridge = diagnostics_bridge or FailClosedDiagnosticsContextBridge()
        self._devices: DeviceContextBridge = device_bridge or FailClosedDeviceContextBridge()
        self._registry = capability_registry or DEFAULT_CAPABILITY_REGISTRY
        self._now = clock_fn or _utc_now_iso

    def _require_customer_session_access(
        self, principal: Optional[SupportPrincipal], session: Optional[ChatSession]
    ) -> SupportPrincipal:
        verified = require_customer(principal)
        if session is None:
            raise EntityNotFoundError("Chat session not found")
        if session.customer_id != verified.actor_id:
            raise OwnershipMismatchError("Chat session belongs to another customer")
        if not verified.session_epoch or verified.session_epoch != session.session_epoch:
            raise SessionInvalidError("Session epoch changed; start a new support session")
        return verified

    # ------------------------------------------------------------------
    # Context Verification & Capability-Driven Quick Actions
    # ------------------------------------------------------------------
    async def _verify_and_build_context(
        self,
        customer_id: str,
        entity_type_str: Optional[str],
        entity_id: Optional[str],
    ) -> Dict[str, Any]:
        """Resolve and verify a customer-owned context without exposing foreign records."""
        if not entity_type_str and not entity_id:
            return {"entity_type": None, "entity_id": None, "verified": False, "capability_state": "NONE"}
        if not entity_type_str or not entity_id:
            raise ValidationError("Both entity_type and entity_id are required together")

        try:
            etype = EntityType(entity_type_str.strip().upper())
        except ValueError as exc:
            raise ValidationError(f"Unsupported entity_type '{entity_type_str}'") from exc
        validate_safe_id(entity_id, "entity_id")

        owned = await self._identity.verify_entity_ownership(customer_id, etype, entity_id)
        if not owned:
            # Fail closed with generic 404 (never disclose whether foreign entity exists).
            raise EntityNotFoundError("Requested entity is unavailable")

        ctx: Dict[str, Any] = {
            "entity_type": etype.value,
            "entity_id": entity_id,
            "verified": True,
            "capability_state": CanonicalAvailabilityState.AVAILABLE.value,
        }

        if etype in {EntityType.ORDER, EntityType.ORDER_LINE}:
            try:
                order = await self._orders.get_customer_order(customer_id, entity_id)
            except CanonicalContractUnavailableError:
                ctx["capability_state"] = CanonicalAvailabilityState.TEMPORARILY_UNAVAILABLE.value
                ctx["unavailable_reason"] = "Order context provider unavailable"
                return ctx
            if order is None:
                raise EntityNotFoundError("Requested entity is unavailable")
            raw_status = str(order.get("status") or order.get("order_status") or "").upper()
            ctx["domain_category"] = DomainCategory.COMMERCE.value
            ctx["status"] = normalize_canonical_status(raw_status, CANONICAL_ORDER_STATUS_MAP)
            ctx["raw_status"] = raw_status
            ctx["currency"] = order.get("currency", "INR")
            ctx["total_paid"] = order.get("total_paid")
            ctx["remaining_refundable"] = order.get("remaining_refundable")
            ctx["partner_id"] = order.get("partner_id")
            ctx["payment_id"] = order.get("payment_id")
            ctx["lines"] = list(order.get("lines") or [])
            try:
                ship_pid = str(order.get("partner_id") or "")
                if not ship_pid:
                    line_pids = [str(l.get("partner_id")) for l in (order.get("lines") or []) if l.get("partner_id")]
                    ship_pid = "PLATFORM" if len(set(line_pids)) > 1 else (line_pids[0] if line_pids else "default")
                shipments = await self._shipments.get_shipments(
                    ship_pid, entity_id, refresh=False
                )
                if shipments:
                    shipment = shipments[0]
                    ctx["shipment_id"] = shipment.get("shipment_id")
                    ctx["shipment_status"] = normalize_canonical_status(
                        shipment.get("status"), CANONICAL_SHIPMENT_STATUS_MAP
                    )
                    ctx["courier_name"] = shipment.get("courier_name") or shipment.get("carrier")
                    ctx["carrier"] = shipment.get("carrier") or shipment.get("courier_name")
                    ctx["awb_number"] = shipment.get("awb_number") or shipment.get("tracking_number")
                    ctx["tracking_number"] = shipment.get("tracking_number") or shipment.get("awb_number")
                    ctx["tracking_url"] = shipment.get("tracking_url")
                    ctx["shipments"] = shipments
            except CanonicalContractUnavailableError:
                ctx["shipment_unavailable"] = True
        elif etype == EntityType.PAYMENT:
            ctx["domain_category"] = DomainCategory.PAYMENTS.value
            try:
                pay = await self._payments.get_payment_summary(customer_id, None, entity_id)
                ctx["payment_summary"] = pay or {}
            except CanonicalContractUnavailableError:
                ctx["capability_state"] = CanonicalAvailabilityState.TEMPORARILY_UNAVAILABLE.value
        elif etype in {EntityType.WALLET, EntityType.REWARD_TX, EntityType.CHALLENGE}:
            ctx["domain_category"] = DomainCategory.REWARDS.value
            try:
                if etype == EntityType.CHALLENGE:
                    ctx["challenge_summary"] = await self._rewards.get_challenge_progress(customer_id, entity_id) or {}
                else:
                    ctx["wallet_summary"] = await self._rewards.get_wallet_summary(customer_id) or {}
            except CanonicalContractUnavailableError:
                ctx["capability_state"] = CanonicalAvailabilityState.TEMPORARILY_UNAVAILABLE.value
        elif etype == EntityType.DIAGNOSTIC_BOOKING:
            ctx["domain_category"] = DomainCategory.DIAGNOSTICS.value
            try:
                diag = await self._diagnostics.get_booking(customer_id, entity_id)
                ctx["diagnostics_summary"] = diag or {}
            except CanonicalContractUnavailableError:
                ctx["capability_state"] = CanonicalAvailabilityState.MANUAL_REVIEW_ONLY.value
                ctx["unavailable_reason"] = "Canonical diagnostics booking API not available (GAP-04)"
        elif etype == EntityType.DEVICE:
            ctx["domain_category"] = DomainCategory.DEVICES.value
            try:
                dev = await self._devices.get_device(customer_id, entity_id)
                ctx["device_summary"] = dev or {}
            except CanonicalContractUnavailableError:
                ctx["capability_state"] = CanonicalAvailabilityState.MANUAL_REVIEW_ONLY.value
                ctx["unavailable_reason"] = "Canonical device pairing API not available (GAP-05)"
        elif etype == EntityType.ACCOUNT:
            ctx["domain_category"] = DomainCategory.ACCOUNT.value
        return ctx

    def compute_quick_actions(self, validated_context: Dict[str, Any]) -> List[Dict[str, Any]]:
        """Derive dynamic quick actions strictly from verified context + CanonicalCapabilityRegistry."""
        etype = validated_context.get("entity_type")
        actions: List[Dict[str, Any]] = []

        if not etype:
            for cid, hid, label in (
                ("wallet.read_history", "wallet.status", "Check wallet & coins"),
                ("activity.read_sync_status", "activity.sync_status", "Check activity sync"),
            ):
                entry = self._registry.get(cid)
                state, _ = self._registry.evaluate_for_context(cid, entity_present=True)
                actions.append(
                    {
                        "action_id": hid,
                        "label": label,
                        "handler_id": hid,
                        "capability_id": cid,
                        "availability": state.value,
                        "requires_confirmation": bool(entry and entry.requires_confirmation),
                    }
                )
            actions.extend(
                [
                    {
                        "action_id": "complaint.create_confirmed",
                        "label": "Report an issue / Talk to support",
                        "handler_id": "complaint.create_confirmed",
                        "capability_id": None,
                        "availability": CanonicalAvailabilityState.AVAILABLE.value,
                        "requires_confirmation": True,
                    },
                    {
                        "action_id": "human.handoff",
                        "label": "Talk to human agent",
                        "handler_id": "safety.immediate_escalate",
                        "capability_id": None,
                        "availability": CanonicalAvailabilityState.AVAILABLE.value,
                        "requires_confirmation": False,
                    },
                ]
            )
            return actions

        if etype in {"ORDER", "ORDER_LINE"}:
            order_status = str(validated_context.get("status") or "").upper()
            cancel_eligible = order_status in {"PAID", "PACKED"}
            read_items = [
                ("order.read_status", "order.status", "View order summary", True),
                ("shipment.track_basic", "shipment.status", "Track shipment", True),
                ("refund.read_status", "refund.status", "Check refund status", True),
                ("order.cancel_full", "order.cancel_request", "Cancel entire order", cancel_eligible),
                ("order.cancel_partial", "order.partial_cancel_review", "Request partial cancellation", True),
                ("order.replacement_create", "order.return_or_replacement_review", "Request return / replacement", order_status == "DELIVERED"),
            ]
            for cid, hid, label, eligible in read_items:
                entry = self._registry.get(cid)
                state, reason = self._registry.evaluate_for_context(
                    cid,
                    entity_present=True,
                    entity_state_eligible=eligible,
                )
                if hid == "order.cancel_request" and not cancel_eligible:
                    # Do not expose automated cancel when already SHIPPED/DELIVERED/CANCELLED
                    continue
                if hid == "order.return_or_replacement_review" and order_status != "DELIVERED":
                    continue
                actions.append(
                    {
                        "action_id": hid,
                        "label": label,
                        "handler_id": hid,
                        "capability_id": cid,
                        "availability": state.value,
                        "reason": reason,
                        "requires_confirmation": bool(entry and entry.requires_confirmation),
                    }
                )
        elif etype in {"WALLET", "REWARD_TX"}:
            for cid, hid, label in (
                ("wallet.read_history", "wallet.status", "Check wallet & coin history"),
                ("wallet.credit_adjustment", "wallet.credit_review", "Raise missing coins review"),
            ):
                entry = self._registry.get(cid)
                state, reason = self._registry.evaluate_for_context(cid, entity_present=True)
                actions.append(
                    {
                        "action_id": hid,
                        "label": label,
                        "handler_id": hid,
                        "capability_id": cid,
                        "availability": state.value,
                        "reason": reason,
                        "requires_confirmation": bool(entry and entry.requires_confirmation),
                    }
                )
        elif etype == "CHALLENGE":
            state, reason = self._registry.evaluate_for_context("challenge.read_progress", entity_present=True)
            actions.append(
                {
                    "action_id": "challenge.progress",
                    "label": "Check challenge progress",
                    "handler_id": "challenge.progress",
                    "capability_id": "challenge.read_progress",
                    "availability": state.value,
                    "reason": reason,
                    "requires_confirmation": False,
                }
            )
        elif etype == "PAYMENT":
            state, reason = self._registry.evaluate_for_context("payment.read_and_recover", entity_present=True)
            actions.append(
                {
                    "action_id": "payment.status",
                    "label": "Check payment & recovery status",
                    "handler_id": "payment.status",
                    "capability_id": "payment.read_and_recover",
                    "availability": state.value,
                    "reason": reason,
                    "requires_confirmation": False,
                }
            )
        elif etype == "DIAGNOSTIC_BOOKING":
            state, reason = self._registry.evaluate_for_context("diagnostics.read_booking", entity_present=True)
            actions.append(
                {
                    "action_id": "diagnostics.status",
                    "label": "Diagnostics manual support ticket",
                    "handler_id": "complaint.create_confirmed",
                    "capability_id": "diagnostics.read_booking",
                    "availability": state.value,
                    "reason": reason,
                    "requires_confirmation": True,
                }
            )
        elif etype == "DEVICE":
            state, reason = self._registry.evaluate_for_context("device.read_registration", entity_present=True)
            actions.append(
                {
                    "action_id": "device.status",
                    "label": "Device manual support ticket",
                    "handler_id": "complaint.create_confirmed",
                    "capability_id": "device.read_registration",
                    "availability": state.value,
                    "reason": reason,
                    "requires_confirmation": True,
                }
            )

        actions.append(
            {
                "action_id": "human.handoff",
                "label": "Talk to human agent",
                "handler_id": "safety.immediate_escalate",
                "capability_id": None,
                "availability": CanonicalAvailabilityState.AVAILABLE.value,
                "requires_confirmation": False,
            }
        )
        return actions

    # ------------------------------------------------------------------
    # Customer Session Lifecycle & Guided Flows
    # ------------------------------------------------------------------
    async def start_session(
        self,
        principal: Optional[SupportPrincipal],
        *,
        entry_entity_type: Optional[str] = None,
        entry_entity_id: Optional[str] = None,
        flow_id: Optional[str] = None,
        locale: str = "en",
        idempotency_key: str,
        correlation_id: Optional[str] = None,
    ) -> Tuple[ChatSession, bool, List[Dict[str, Any]], List[Dict[str, Any]]]:
        verified = require_customer(principal)
        if not verified.session_epoch:
            raise SessionInvalidError("Customer session_epoch is required for support chat")
        validate_safe_id(idempotency_key, "idempotency_key")
        norm_locale = (locale or "en").strip() or "en"

        # Tier 1: Verify screen context if provided (fails closed on foreign entity)
        validated_context = await self._verify_and_build_context(
            verified.actor_id, entry_entity_type, entry_entity_id
        )

        # Tier 4 fallback: heuristic recent orders as SUGGESTION ONLY when no screen context supplied
        recent_suggestions: List[Dict[str, Any]] = []
        if not validated_context.get("entity_id"):
            try:
                recent = await self._orders.list_recent_orders(verified.actor_id, limit=3)
                for ro in recent:
                    recent_suggestions.append(
                        {
                            "entity_type": EntityType.ORDER.value,
                            "entity_id": str(ro.get("order_id") or ""),
                            "status": str(ro.get("status") or ""),
                            "placed_at": ro.get("placed_at"),
                            "suggestion_only": True,
                        }
                    )
            except CanonicalContractUnavailableError:
                recent_suggestions = []

        flow_version_id: Optional[str] = None
        flow_version_num: Optional[int] = None
        current_node_key: Optional[str] = None
        if flow_id is not None:
            validate_safe_id(flow_id, "flow_id")
            fdef = await self.repo.get_flow_definition(flow_id)
            if fdef is None or fdef.status != ChatIntentRuleStatus.PUBLISHED:
                raise EntityNotFoundError("Published conversation flow not found")
            # Resolve latest published immutable snapshot
            versions = [
                v for v in (await self._list_published_versions_for_flow(flow_id))
            ]
            if not versions:
                raise EntityNotFoundError("Published conversation flow snapshot not found")
            latest_ver = versions[-1]
            flow_version_id = latest_ver.id
            flow_version_num = latest_ver.version
            current_node_key = str(latest_ver.snapshot.get("start_node") or "")

        now = self._now()
        session = ChatSession(
            id=str(uuid.uuid4()),
            customer_id=verified.actor_id,
            session_epoch=verified.session_epoch,
            status=ChatSessionStatus.ACTIVE,
            flow_id=flow_id,
            flow_version_id=flow_version_id,
            flow_version=flow_version_num,
            current_node_key=current_node_key,
            linked_ticket_id=None,
            detected_locale=norm_locale,
            safety_escalated=False,
            validated_context=validated_context,
            collected_fields={},
            pending_action=None,
            confirmation_state=None,
            handoff_payload=None,
            idempotency_key=idempotency_key,
            row_version=1,
            last_activity_at=now,
            expires_at=_future_iso(now, _MAX_SESSION_TTL_SECONDS),
            created_at=now,
            updated_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="CHAT_SESSION_STARTED",
            entity_type="CHAT_SESSION",
            entity_id=session.id,
            correlation_id=correlation_id or uuid.uuid4().hex,
            diff={"entity_type": entry_entity_type, "entity_id": entry_entity_id, "flow_id": flow_id},
        )
        stored, created = await self.repo.create_or_get_session(session, audit_entry=audit)
        if not created and (stored.validated_context.get("entity_id") != validated_context.get("entity_id")):
            # If same idempotency_key was reused with different starting context, surface conflict
            raise IdempotencyConflictError("Idempotency key reused with conflicting starting context")
        quick_actions = self.compute_quick_actions(stored.validated_context)
        return stored, created, quick_actions, recent_suggestions

    async def _list_published_versions_for_flow(self, flow_id: str) -> List[Any]:
        # Phase4CRepository SQLite exposes get_flow_version(id); look up deterministic seq v1..v50 via list or helper
        if hasattr(self.repo, "list_flow_versions"):
            return await getattr(self.repo, "list_flow_versions")(flow_id)
        return []

    async def get_session_state(
        self,
        principal: Optional[SupportPrincipal],
        session_id: str,
    ) -> Tuple[ChatSession, List[Dict[str, Any]], List[ChatMessage]]:
        validate_safe_id(session_id, "session_id")
        session = await self.repo.get_session(session_id)
        self._require_customer_session_access(principal, session)
        assert session is not None
        messages = await self.repo.list_messages(session_id, limit=100)
        quick_actions = self.compute_quick_actions(session.validated_context)
        return session, quick_actions, messages

    async def submit_context(
        self,
        principal: Optional[SupportPrincipal],
        session_id: str,
        *,
        entity_type: Optional[str] = None,
        entity_id: Optional[str] = None,
        collected_fields: Optional[Dict[str, Any]] = None,
        expected_row_version: Optional[int] = None,
        correlation_id: Optional[str] = None,
    ) -> Tuple[ChatSession, List[Dict[str, Any]]]:
        validate_safe_id(session_id, "session_id")
        session = await self.repo.get_session(session_id)
        verified = self._require_customer_session_access(principal, session)
        assert session is not None

        new_ctx = session.validated_context
        clear_pending = False
        if entity_type is not None or entity_id is not None:
            new_ctx = await self._verify_and_build_context(verified.actor_id, entity_type, entity_id)
            if new_ctx.get("entity_id") != session.validated_context.get("entity_id"):
                # Context changed -> invalidate any pending confirmation immediately
                clear_pending = True

        merged_fields = dict(session.collected_fields)
        if collected_fields:
            for k, v in collected_fields.items():
                validate_safe_id(k, "field_key")
                merged_fields[k] = v

        next_node = session.current_node_key
        if session.flow_version_id and session.current_node_key:
            fver = await self.repo.get_flow_version(session.flow_version_id)
            if fver is not None:
                nodes = fver.snapshot.get("nodes") or {}
                cur_spec = nodes.get(session.current_node_key) or {}
                req_fields = list(cur_spec.get("required_fields") or [])
                missing = [rf for rf in req_fields if not merged_fields.get(rf)]
                if missing:
                    raise ValidationError(f"Missing required flow fields: {missing}")
                choice = str(merged_fields.get("choice") or "")
                transitions = cur_spec.get("transitions") or {}
                if choice and choice in transitions:
                    next_node = str(transitions[choice])
                elif cur_spec.get("next"):
                    next_node = str(cur_spec["next"])

        now = self._now()
        updated = await self.repo.update_session_state(
            session.id,
            expected_row_version=expected_row_version or session.row_version,
            current_node_key=next_node,
            validated_context=new_ctx,
            collected_fields=merged_fields,
            clear_pending_action=clear_pending,
            clear_confirmation_state=clear_pending,
            updated_at=now,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_CONTEXT_UPDATED",
                entity_type="CHAT_SESSION",
                entity_id=session.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"entity_id": new_ctx.get("entity_id"), "cleared_pending": clear_pending},
            ),
        )
        return updated, self.compute_quick_actions(updated.validated_context)

    async def _run_read_only_handler(
        self,
        customer_id: str,
        handler_id: str,
        validated_context: Dict[str, Any],
        *,
        raw_text: str = "",
    ) -> Tuple[str, Dict[str, Any]]:
        etype = validated_context.get("entity_type")
        eid = validated_context.get("entity_id")
        if handler_id == "marketplace.search":
            stop_words = {
                "hi", "hello", "please", "show", "me", "find", "a", "an", "the",
                "product", "products", "search", "browse", "shop", "marketplace",
                "looking", "for", "want", "to", "buy", "in", "stock", "available",
                "price", "of", "dikhao", "kya", "hai", "kaunse", "kaun", "se",
                "mein", "kimat", "khareedna", "kharidna", "milega",
            }
            norm = normalize_chat_utterance(raw_text)
            q_tokens = [tok for tok in norm.split() if tok and tok not in stop_words]
            search_query = " ".join(q_tokens[:6]).strip() or norm[:120].strip()
            brand_hint: Optional[str] = None
            raw_tokens = norm.split()
            for idx in range(len(raw_tokens) - 1):
                if raw_tokens[idx] == "brand" and raw_tokens[idx + 1] not in stop_words:
                    brand_hint = raw_tokens[idx + 1]
                    break
            payload = {
                "route": "/api/commerce/products",
                "query": search_query[:120],
                "brand": brand_hint,
                "category": validated_context.get("category") if isinstance(validated_context, dict) else None,
                "read_only": True,
                "creates_ticket": False,
            }
            label = f"'{payload['query']}'" if payload["query"] else "Health Tribe products"
            return (
                f"Browse {label} in the Health Tribe Shop. No support ticket is needed for product searches.",
                {"marketplace_search": payload, "entity_type": etype or "NONE"},
            )
        if handler_id == "order.status":
            order = await self._orders.get_customer_order(customer_id, str(eid))
            if not order:
                raise EntityNotFoundError("Requested order is unavailable")
            norm_st = normalize_canonical_status(order.get("status"), CANONICAL_ORDER_STATUS_MAP)
            return (
                f"Order {eid} is currently {norm_st} (total {order.get('currency', 'INR')} {order.get('total_paid')}).",
                {
                    "entity_type": "ORDER",
                    "entity_id": eid,
                    "status": norm_st,
                    "currency": order.get("currency", "INR"),
                    "total_paid": order.get("total_paid"),
                    "remaining_refundable": order.get("remaining_refundable"),
                    "lines": order.get("lines", []),
                },
            )
        if handler_id == "shipment.status":
            order = await self._orders.get_customer_order(customer_id, str(eid))
            if not order:
                raise EntityNotFoundError("Requested order is unavailable")
            candidate_pids: List[str] = []
            for p in (
                [validated_context.get("partner_id"), order.get("partner_id")]
                + [li.get("partner_id") for li in (order.get("lines") or [])]
                + ["PLATFORM", "default"]
            ):
                if p and str(p) not in candidate_pids:
                    candidate_pids.append(str(p))
            ships: List[Dict[str, Any]] = []
            for pid in candidate_pids:
                ships = await self._shipments.get_shipments(pid, str(eid), refresh=False)
                if ships:
                    break
            order_number = order.get("order_number") or order.get("order_reference")
            order_status = str(order.get("status") or "").upper()
            if not ships:
                return (
                    f"Order {order_number or eid} is {order_status or 'CONFIRMED'} and does not have courier tracking assigned yet.",
                    {
                        "entity_type": "SHIPMENT",
                        "order_id": eid,
                        "order_number": order_number,
                        "order_status": order_status or "CONFIRMED",
                        "status": order_status or "PENDING_PACKING",
                        "shipment_id": None,
                        "carrier": None,
                        "courier_name": None,
                        "tracking_number": None,
                        "awb_number": None,
                        "partial_fulfilment": order_status == "PARTIALLY_SHIPPED",
                        "shipments": [],
                        "lines": order.get("lines", []),
                        "updated_at": order.get("updated_at"),
                    },
                )
            ship = ships[0]
            st = normalize_canonical_status(ship.get("status"), CANONICAL_SHIPMENT_STATUS_MAP)
            carrier = ship.get("courier_name") or ship.get("carrier")
            trk = ship.get("awb_number") or ship.get("tracking_number")
            return (
                f"Shipment for order {order_number or eid} is {st}"
                + (f" via {carrier} (Tracking {trk})" if trk else "."),
                {
                    "entity_type": "SHIPMENT",
                    "order_id": eid,
                    "order_number": order_number,
                    "order_status": order_status,
                    "status": st,
                    "shipment_id": ship.get("shipment_id"),
                    "carrier": carrier,
                    "courier_name": carrier,
                    "tracking_number": trk,
                    "awb_number": trk,
                    "tracking_url": ship.get("tracking_url"),
                    "partial_fulfilment": bool(
                        ship.get("partial_fulfilment") or order_status == "PARTIALLY_SHIPPED"
                    ),
                    "shipments": ships,
                    "lines": order.get("lines", []),
                    "updated_at": order.get("updated_at") or ship.get("updated_at"),
                },
            )
        if handler_id == "order.cancel_eligibility":
            order = await self._orders.get_customer_order(customer_id, str(eid))
            if not order:
                raise EntityNotFoundError("Requested order is unavailable")
            norm_st = normalize_canonical_status(order.get("status"), CANONICAL_ORDER_STATUS_MAP)
            eligible = norm_st in {"PAID", "PACKED"}
            msg = (
                f"Order {eid} is {norm_st} and eligible for full cancellation request."
                if eligible
                else f"Order {eid} is already {norm_st}, so automatic cancellation is unavailable. You can raise a support ticket or return inquiry."
            )
            return msg, {"entity_type": "ORDER", "entity_id": eid, "status": norm_st, "cancel_eligible": eligible}
        if handler_id == "refund.status":
            order = await self._orders.get_customer_order(customer_id, str(eid))
            if not order:
                raise EntityNotFoundError("Requested order is unavailable")
            raw_ref = str(order.get("refund_status") or "NOT_APPLICABLE")
            norm_ref = normalize_canonical_status(raw_ref, CANONICAL_REFUND_STATUS_MAP)
            return (
                f"Refund status for order {eid}: {norm_ref}.",
                {"entity_type": "ORDER", "entity_id": eid, "refund_status": norm_ref},
            )
        if handler_id == "payment.status":
            pay = await self._payments.get_payment_summary(customer_id, None, str(eid))
            if not pay:
                raise EntityNotFoundError("Payment record unavailable")
            return (
                f"Payment {eid} status: {pay.get('status')} ({pay.get('currency', 'INR')} {pay.get('amount')}).",
                pay,
            )
        if handler_id == "wallet.status":
            w = await self._rewards.get_wallet_summary(customer_id)
            return (
                f"Your wallet balance is {w.get('balance', '0')} {w.get('unit', w.get('currency', 'COINS'))}.",
                w,
            )
        if handler_id == "challenge.progress":
            ch = await self._rewards.get_challenge_progress(customer_id, str(eid)) or {}
            return (
                f"Challenge {eid}: status {ch.get('status', 'UNKNOWN')} ({ch.get('progress', 0)}/{ch.get('target', 0)}).",
                ch,
            )
        if handler_id == "activity.sync_status":
            w = await self._rewards.get_wallet_summary(customer_id)
            return (
                f"Activity sync summary: {w.get('activity_sync_status', 'AVAILABLE_FOR_STEPS_AND_WORKOUTS')}.",
                {"entity_type": "ACTIVITY_SYNC", "summary": w},
            )
        if handler_id in {"diagnostics.status", "device.status"}:
            state, reason = self._registry.evaluate_for_context(
                ALLOWLISTED_CHAT_HANDLERS[handler_id]["capability_id"], entity_present=True
            )
            return (
                f"Self-service is currently {state.value} ({reason}). You can raise a manual support ticket directly.",
                {"availability": state.value, "reason": reason, "entity_type": etype, "entity_id": eid},
            )
        return ("Here are your support options.", {"entity_type": etype, "entity_id": eid})

    async def submit_message(
        self,
        principal: Optional[SupportPrincipal],
        session_id: str,
        *,
        raw_text: str,
        client_message_id: str,
        locale: Optional[str] = None,
        selected_quick_action: Optional[str] = None,
        ml_kit_candidates: Optional[Any] = None,
        expected_row_version: Optional[int] = None,
        correlation_id: Optional[str] = None,
    ) -> Tuple[ChatSession, ChatMessage, bool]:
        validate_safe_id(session_id, "session_id")
        validate_safe_id(client_message_id, "client_message_id")
        validate_non_empty_text(raw_text, "raw_text", max_len=4000)

        session = await self.repo.get_session(session_id)
        verified = self._require_customer_session_access(principal, session)
        assert session is not None

        if session.status in {ChatSessionStatus.CLOSED, ChatSessionStatus.EXPIRED}:
            raise ValidationError(f"Cannot submit message to {session.status.value} chat session")

        now = self._now()
        if session.expires_at and _parse_iso(now) > _parse_iso(session.expires_at):
            raise SessionInvalidError("Chat session expired; start a new session")

        norm_text = normalize_chat_utterance(raw_text)
        sanitized_ml = _sanitize_ml_kit_candidates(ml_kit_candidates)
        used_locale = (locale or session.detected_locale or "en").strip() or "en"

        cust_msg = ChatMessage(
            id=str(uuid.uuid4()),
            chat_session_id=session.id,
            customer_id=verified.actor_id,
            sender_type=ChatSenderType.CUSTOMER,
            response_type=None,
            raw_text=raw_text,
            normalized_text=norm_text,
            locale=used_locale,
            client_message_id=client_message_id,
            structured_response={},
            metadata={"ml_kit_hints": sanitized_ml} if sanitized_ml else {},
            created_at=now,
        )

        # ML-06 + Section 3 Durable P0 Escalation: evaluate safety unconditionally before quick actions,
        # explicit context-conflict clarification, KB lookup, and ordinary intent rules.
        if has_deterministic_safety_signal(raw_text):
            safety_intent = {
                "matched": True,
                "intent_id": "SAFETY_COMPLIANCE",
                "rule_code": "BUILTIN_SAFETY_OVERRIDE",
                "rule_version": 1,
                "allowed_handler": "safety.immediate_escalate",
                "safety_triggered": True,
                "negated": False,
                "ambiguous": False,
                "confidence": 1.0,
                "normalized_text": norm_text,
                "required_entity_type": None,
            }
            had_pending_consequential = bool(session.pending_action or session.confirmation_state)
            corr = correlation_id or uuid.uuid4().hex
            p0_dedupe_key = f"CHAT_P0_ESC:{session.id}:{client_message_id}"
            pending_handoff = {
                "safety_escalated": True,
                "escalation_state": "PENDING_DURABLE_RECOVERY",
                "priority": Priority.P0.value,
                "pending_action_suspended": had_pending_consequential,
                "complaint_summary": raw_text[:1000],
                "client_message_id": client_message_id,
            }
            safety_bot = ChatMessage(
                id=str(uuid.uuid4()),
                chat_session_id=session.id,
                customer_id=verified.actor_id,
                sender_type=ChatSenderType.BOT,
                response_type=ChatMessageResponseType.SAFETY_ESCALATION,
                raw_text=(
                    "Your safety concern is urgent. It has been logged with P0 priority for immediate review by "
                    "our Food Safety & Compliance team."
                ),
                normalized_text="",
                locale=used_locale,
                client_message_id=None,
                structured_response={
                    "intent": safety_intent,
                    "quick_actions": self.compute_quick_actions(session.validated_context),
                    "safety_escalated": True,
                    "priority": Priority.P0.value,
                    "handoff_ready": True,
                    "pending_action_suspended": had_pending_consequential,
                    "escalation_state": "PENDING_DURABLE_RECOVERY",
                },
                metadata={"intent_id": "SAFETY_COMPLIANCE"},
                created_at=now,
            )
            upd_s, sb, created = await self.repo.append_message_pair_idempotent(
                cust_msg,
                safety_bot,
                session_id=session.id,
                expected_row_version=expected_row_version or session.row_version,
                new_status=ChatSessionStatus.ESCALATED.value,
                detected_locale=used_locale,
                safety_escalated=True,
                validated_context=session.validated_context,
                clear_pending_action=True,
                clear_confirmation_state=True,
                handoff_payload=pending_handoff,
                updated_at=now,
                audit_entry=build_audit_entry(
                    principal=verified,
                    action="CHAT_SAFETY_INTAKE_COMMITTED",
                    entity_type="CHAT_SESSION",
                    entity_id=session.id,
                    correlation_id=corr,
                    diff={
                        "response_type": ChatMessageResponseType.SAFETY_ESCALATION.value,
                        "handler_id": "safety.immediate_escalate",
                        "pending_action_suspended": had_pending_consequential,
                    },
                ),
                outbox_entry={
                    "id": str(uuid.uuid4()),
                    "aggregate_type": "CHAT_SESSION",
                    "aggregate_id": session.id,
                    "event_type": "CHAT_P0_ESCALATION_PENDING",
                    "dedupe_key": p0_dedupe_key,
                    "correlation_id": corr,
                    "created_at": now,
                    "payload": {
                        "session_id": session.id,
                        "customer_id": verified.actor_id,
                        "client_message_id": client_message_id,
                        "reason": raw_text[:1000],
                    },
                },
            )
            upd_s, ticket_obj, routed_q_id = await self._try_complete_p0_escalation(
                verified,
                upd_s,
                reason=raw_text[:1000],
                correlation_id=corr,
                p0_dedupe_key=p0_dedupe_key,
                client_message_id=client_message_id,
            )
            if ticket_obj is not None:
                sr = dict(sb.structured_response)
                sr["ticket_id"] = ticket_obj.id
                sr["ticket_number"] = ticket_obj.ticket_number
                sr["routed_queue_id"] = routed_q_id
                sr["escalation_state"] = "TICKET_LINKED"
                sb = ChatMessage(
                    id=sb.id,
                    chat_session_id=sb.chat_session_id,
                    customer_id=sb.customer_id,
                    sender_type=sb.sender_type,
                    response_type=sb.response_type,
                    raw_text=sb.raw_text,
                    normalized_text=sb.normalized_text,
                    locale=sb.locale,
                    client_message_id=sb.client_message_id,
                    structured_response=sr,
                    metadata=sb.metadata,
                    created_at=sb.created_at,
                )
            return upd_s, sb, (not created)

        # Tier 3: Detect explicit entity IDs in utterance & check conflict with active session context
        explicit_refs = _EXPLICIT_ENTITY_RE.findall(raw_text)
        validated_ctx = dict(session.validated_context)
        if explicit_refs:
            ref_id = explicit_refs[0]
            prefix = ref_id.split("-")[0].split("_")[0].lower()
            guessed_type = _DOMAIN_ENTITY_PREFIX.get(prefix, EntityType.ORDER)
            if validated_ctx.get("entity_id") and validated_ctx.get("entity_id") != ref_id:
                # Verify ownership first before acknowledging whether target exists (fail-closed 404 on foreign ID)
                owned_new = await self._identity.verify_entity_ownership(verified.actor_id, guessed_type, ref_id)
                if not owned_new:
                    raise EntityNotFoundError("Requested entity is unavailable")
                bot_msg = ChatMessage(
                    id=str(uuid.uuid4()),
                    chat_session_id=session.id,
                    customer_id=verified.actor_id,
                    sender_type=ChatSenderType.BOT,
                    response_type=ChatMessageResponseType.CLARIFICATION,
                    raw_text=(
                        f"You are currently viewing {validated_ctx.get('entity_id')}, "
                        f"but mentioned {ref_id}. Would you like to switch context to {ref_id}?"
                    ),
                    normalized_text="",
                    locale=used_locale,
                    client_message_id=None,
                    structured_response={
                        "conflict_detected": True,
                        "current_entity_id": validated_ctx.get("entity_id"),
                        "mentioned_entity_type": guessed_type.value,
                        "mentioned_entity_id": ref_id,
                    },
                    metadata={"intent": "CONTEXT_CONFLICT"},
                    created_at=now,
                )
                upd, bmsg, created = await self.repo.append_message_pair_idempotent(
                    cust_msg,
                    bot_msg,
                    session_id=session.id,
                    expected_row_version=expected_row_version or session.row_version,
                    detected_locale=used_locale,
                    updated_at=now,
                )
                return upd, bmsg, (not created)
            elif not validated_ctx.get("entity_id"):
                validated_ctx = await self._verify_and_build_context(
                    verified.actor_id, guessed_type.value, ref_id
                )

        # Evaluate published rules (or quick-action shortcut)
        rules = await self.repo.list_intent_rules(status=ChatIntentRuleStatus.PUBLISHED.value, limit=200)
        intent_res: Dict[str, Any]
        if selected_quick_action and selected_quick_action in ALLOWLISTED_CHAT_HANDLERS:
            h = ALLOWLISTED_CHAT_HANDLERS[selected_quick_action]
            intent_res = {
                "matched": True,
                "intent_id": f"QUICK_ACTION_{selected_quick_action.upper()}",
                "rule_code": "QUICK_ACTION",
                "rule_version": 1,
                "allowed_handler": selected_quick_action,
                "required_entity_type": h.get("required_entity"),
                "safety_triggered": selected_quick_action == "safety.immediate_escalate",
                "negated": False,
                "ambiguous": False,
                "confidence": 1.0,
            }
        else:
            intent_res = match_deterministic_intent(raw_text, rules)

        new_status = session.status.value
        safety_flag = session.safety_escalated
        pending_action = session.pending_action
        confirmation_state = session.confirmation_state
        resp_type = ChatMessageResponseType.SELF_SERVICE_STATUS
        bot_text = ""
        struct_resp: Dict[str, Any] = {
            "intent": intent_res,
            "quick_actions": self.compute_quick_actions(validated_ctx),
        }

        if intent_res.get("safety_triggered"):
            safety_flag = True
            new_status = ChatSessionStatus.ESCALATED.value
            resp_type = ChatMessageResponseType.SAFETY_ESCALATION
            bot_text = (
                "Your safety concern is urgent. I am immediately escalating this to our Food Safety & Compliance team "
                "with 24x7 P0 priority."
            )
            struct_resp["safety_escalated"] = True
            struct_resp["priority"] = Priority.P0.value
            struct_resp["handoff_ready"] = True
        elif not intent_res.get("matched") or intent_res.get("ambiguous"):
            # Try Knowledge Base published retrieval before clarification/handoff fallback
            kb_hits: List[Dict[str, Any]] = []
            if self._kb is not None and not intent_res.get("negated"):
                articles = await self._kb.search_published(principal, query=raw_text[:80], limit=3)
                kb_hits = [
                    {
                        "id": a.id,
                        "slug": a.slug,
                        "title": a.title,
                        "summary": a.summary or a.body[:160],
                    }
                    for a in articles
                ]
            if kb_hits and not intent_res.get("negated"):
                resp_type = ChatMessageResponseType.KNOWLEDGE_HELP
                bot_text = f"I found help articles related to your question: {kb_hits[0]['title']}. Did this help?"
                struct_resp["kb_articles"] = kb_hits
                struct_resp["helpful_prompt"] = True
            else:
                resp_type = ChatMessageResponseType.CLARIFICATION
                bot_text = (
                    "I want to be careful and make sure I understand your request accurately. "
                    "Please choose one of the verified options below or talk to a human agent."
                )
                struct_resp["clarification_reason"] = (
                    "NEGATION_DETECTED" if intent_res.get("negated") else "AMBIGUOUS_OR_UNMATCHED"
                )
        else:
            handler_id = str(intent_res["allowed_handler"])
            hmeta = ALLOWLISTED_CHAT_HANDLERS[handler_id]
            req_ent = hmeta.get("required_entity")
            lines_ctx = list(validated_ctx.get("lines") or [])
            distinct_partners_ctx = {str(li.get("partner_id")) for li in lines_ctx if li.get("partner_id")}
            multi_partner_ambiguous = (
                validated_ctx.get("entity_type") == "ORDER"
                and len(distinct_partners_ctx) > 1
                and not validated_ctx.get("line_id")
                and hmeta["classification"] == "CONSEQUENTIAL"
                and handler_id not in {"safety.immediate_escalate", "order.cancel_request"}
            )
            matched_lines: List[Dict[str, Any]] = []
            if multi_partner_ambiguous:
                low_text = raw_text.lower()
                for li in lines_ctx:
                    terms = [
                        str(li.get("product_name") or "").lower(),
                        str(li.get("brand_name") or "").lower(),
                        str(li.get("sku_code") or li.get("sku") or "").lower(),
                    ]
                    if any(t and len(t) >= 3 and t in low_text for t in terms):
                        matched_lines.append(li)
            if multi_partner_ambiguous and len({li.get("partner_id") for li in matched_lines}) != 1:
                resp_type = ChatMessageResponseType.CLARIFICATION
                bot_text = (
                    "This order contains items from multiple partner brands. "
                    "Please clarify which specific item or brand your complaint is about before I proceed."
                )
                struct_resp["clarification_reason"] = "AMBIGUOUS_MULTI_PARTNER_ORDER"
                struct_resp["clarification_options"] = [
                    {
                        "line_id": li.get("line_id"),
                        "product_id": li.get("product_id"),
                        "product_name": li.get("product_name"),
                        "brand_name": li.get("brand_name"),
                        "partner_id": li.get("partner_id"),
                    }
                    for li in lines_ctx
                ]
            elif req_ent and req_ent in {"ORDER", "PAYMENT", "CHALLENGE", "DIAGNOSTIC_BOOKING", "DEVICE"} and not validated_ctx.get("entity_id"):
                resp_type = ChatMessageResponseType.GUIDED_STEP
                bot_text = f"Please select which {req_ent.lower()} you are referring to before I check this."
                struct_resp["required_entity_type"] = req_ent
            elif hmeta["classification"] == "READ_ONLY":
                try:
                    msg, data = await self._run_read_only_handler(
                        verified.actor_id,
                        handler_id,
                        validated_ctx,
                        raw_text=raw_text,
                    )
                    resp_type = ChatMessageResponseType.SELF_SERVICE_STATUS
                    bot_text = msg
                    struct_resp["data"] = data
                    if isinstance(data, dict) and "marketplace_search" in data:
                        struct_resp["marketplace_search"] = data["marketplace_search"]
                except CanonicalContractUnavailableError as exc:
                    resp_type = ChatMessageResponseType.HUMAN_HANDOFF
                    bot_text = f"Live data is temporarily unavailable ({exc.message}). I can raise a support ticket for you."
                    struct_resp["availability"] = CanonicalAvailabilityState.MANUAL_REVIEW_ONLY.value
            else:
                # Consequential handler: stage Confirmation Card, NEVER auto-execute!
                if handler_id == "order.cancel_request" and validated_ctx.get("status") not in {"PAID", "PACKED"}:
                    resp_type = ChatMessageResponseType.HUMAN_HANDOFF
                    bot_text = (
                        f"Order {validated_ctx.get('entity_id')} is currently {validated_ctx.get('status')}, "
                        "so automatic cancellation is blocked. Confirm if you want me to open a support review ticket."
                    )
                    handler_id = "complaint.create_confirmed"
                    hmeta = ALLOWLISTED_CHAT_HANDLERS[handler_id]

                nonce = "conf-" + uuid.uuid4().hex
                payload_summary = {
                    "handler_id": handler_id,
                    "entity_type": validated_ctx.get("entity_type"),
                    "entity_id": validated_ctx.get("entity_id"),
                    "domain_category": validated_ctx.get("domain_category") or DomainCategory.GENERAL.value,
                    "reason": raw_text[:240],
                    "customer_id": verified.actor_id,
                }
                phash = canonical_json_hash(payload_summary)
                pending_action = payload_summary
                confirmation_state = {
                    "confirmation_nonce": nonce,
                    "payload_hash": phash,
                    "session_epoch": verified.session_epoch,
                    "context_version": session.row_version,
                    "expires_at": _future_iso(now, _MAX_CONFIRMATION_TTL_SECONDS),
                    "consumed": False,
                }
                new_status = ChatSessionStatus.AWAITING_CONFIRMATION.value
                resp_type = ChatMessageResponseType.CONFIRMATION_REQUEST
                bot_text = (
                    f"Please confirm that you want to proceed with '{handler_id}' for "
                    f"{validated_ctx.get('entity_id') or 'your account'}."
                )
                struct_resp["confirmation"] = {
                    "confirmation_nonce": nonce,
                    "handler_id": handler_id,
                    "entity_id": validated_ctx.get("entity_id"),
                    "expires_at": confirmation_state["expires_at"],
                }

        bot_msg = ChatMessage(
            id=str(uuid.uuid4()),
            chat_session_id=session.id,
            customer_id=verified.actor_id,
            sender_type=ChatSenderType.BOT,
            response_type=resp_type,
            raw_text=bot_text,
            normalized_text="",
            locale=used_locale,
            client_message_id=None,
            structured_response=struct_resp,
            metadata={"intent_id": intent_res.get("intent_id")},
            created_at=now,
        )
        upd_session, stored_bot, created = await self.repo.append_message_pair_idempotent(
            cust_msg,
            bot_msg,
            session_id=session.id,
            expected_row_version=expected_row_version or session.row_version,
            new_status=new_status,
            detected_locale=used_locale,
            safety_escalated=safety_flag,
            validated_context=validated_ctx,
            pending_action=pending_action,
            confirmation_state=confirmation_state,
            updated_at=now,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_MESSAGE_PROCESSED",
                entity_type="CHAT_SESSION",
                entity_id=session.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"response_type": resp_type.value, "handler_id": intent_res.get("allowed_handler")},
            ),
        )
        return upd_session, stored_bot, (not created)

    async def confirm_action(
        self,
        principal: Optional[SupportPrincipal],
        session_id: str,
        *,
        confirmation_nonce: str,
        confirmed: bool,
        expected_row_version: Optional[int] = None,
        correlation_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        validate_safe_id(session_id, "session_id")
        validate_safe_id(confirmation_nonce, "confirmation_nonce")
        session = await self.repo.get_session(session_id)
        verified = self._require_customer_session_access(principal, session)
        assert session is not None

        conf = session.confirmation_state or {}
        pending = session.pending_action or {}
        if not conf or not pending:
            raise IdempotencyConflictError("No pending confirmation state exists (already consumed or cleared)")
        if conf.get("consumed"):
            raise IdempotencyConflictError("Confirmation nonce was already consumed")
        if conf.get("confirmation_nonce") != confirmation_nonce:
            raise ValidationError("Invalid confirmation_nonce for current session action")
        if conf.get("session_epoch") != verified.session_epoch:
            raise SessionInvalidError("Account session changed since confirmation was staged")
        now = self._now()
        if conf.get("expires_at") and _parse_iso(now) > _parse_iso(str(conf["expires_at"])):
            await self.repo.update_session_state(
                session.id,
                expected_row_version=expected_row_version or session.row_version,
                status=ChatSessionStatus.ACTIVE.value,
                clear_pending_action=True,
                clear_confirmation_state=True,
                updated_at=now,
            )
            raise ValidationError("Confirmation window expired; please retry the request")

        # Mark consumed before side effects to prevent concurrent double execution
        upd = await self.repo.update_session_state(
            session.id,
            expected_row_version=expected_row_version or session.row_version,
            status=ChatSessionStatus.ACTIVE.value,
            clear_pending_action=True,
            clear_confirmation_state=True,
            updated_at=now,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_ACTION_CONFIRMED" if confirmed else "CHAT_ACTION_DECLINED",
                entity_type="CHAT_SESSION",
                entity_id=session.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"handler_id": pending.get("handler_id"), "confirmed": confirmed},
            ),
        )

        if not confirmed:
            return {"status": "DECLINED", "session_id": upd.id, "row_version": upd.row_version}

        handler_id = str(pending.get("handler_id") or "")
        entity_type_str = pending.get("entity_type")
        entity_id = pending.get("entity_id")
        if entity_type_str and entity_id:
            owned = await self._identity.verify_entity_ownership(
                verified.actor_id, EntityType(str(entity_type_str)), str(entity_id)
            )
            if not owned:
                raise EntityNotFoundError("Entity ownership verification failed")

        # Execute ticket creation & transcript linking
        ticket, _ = await self.create_or_link_ticket(
            verified,
            session_id,
            category_id=None,
            subject=f"Support request via chat: {handler_id}",
            description=str(pending.get("reason") or f"Customer confirmed {handler_id}"),
            idempotency_key=f"chat-conf-{confirmation_nonce}",
            correlation_id=correlation_id,
        )

        action_result: Optional[Dict[str, Any]] = None
        if handler_id == "order.cancel_request" and entity_id and self._resolution is not None:
            try:
                intent = await self._resolution.submit_customer_cancel_request(
                    verified,
                    ticket.id,
                    order_id=str(entity_id),
                    reason=str(pending.get("reason") or "Customer confirmed cancellation in chat"),
                    command_key=f"chat-cancel-{confirmation_nonce}",
                    correlation_id=correlation_id,
                )
                action_result = {
                    "resolution_action_id": intent.id,
                    "execution_state": intent.execution_state.value,
                    "approval_state": intent.approval_state.value,
                }
            except Exception as exc:
                action_result = {"fallback_to_ticket": True, "reason": str(exc)}

        return {
            "status": "CONFIRMED",
            "session_id": upd.id,
            "ticket_id": ticket.id,
            "ticket_number": ticket.ticket_number,
            "handler_id": handler_id,
            "action_result": action_result,
        }

    async def get_history(
        self,
        principal: Optional[SupportPrincipal],
        session_id: str,
        *,
        limit: int = 100,
    ) -> List[ChatMessage]:
        validate_safe_id(session_id, "session_id")
        session = await self.repo.get_session(session_id)
        self._require_customer_session_access(principal, session)
        return await self.repo.list_messages(session_id, limit=limit)

    async def escalate_to_human(
        self,
        principal: Optional[SupportPrincipal],
        session_id: str,
        *,
        reason: str = "Customer requested human support",
        idempotency_key: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> Tuple[ChatSession, Any]:
        validate_safe_id(session_id, "session_id")
        session = await self.repo.get_session(session_id)
        verified = self._require_customer_session_access(principal, session)
        assert session is not None
        messages = await self.repo.list_messages(session.id, limit=25)
        is_safety = session.safety_escalated or ("safety" in reason.lower()) or ("poison" in reason.lower())
        eff_idem = idempotency_key or (f"chat-p0-{session.id}" if is_safety else f"handoff-{session.id}")
        ticket, _ = await self.create_or_link_ticket(
            verified,
            session.id,
            subject="Urgent Food Safety / Escalated Chat" if is_safety else "Human Support Handoff from Chat",
            description=reason,
            force_p0_safety=is_safety,
            idempotency_key=eff_idem,
            correlation_id=correlation_id,
        )
        routed_q_id: Optional[str] = getattr(ticket, "assigned_queue_id", None)
        if is_safety and routed_q_id is None:
            routed_q_id = await self._route_safety_ticket(ticket, correlation_id=correlation_id or uuid.uuid4().hex)
            if routed_q_id is not None:
                refetched = await self._tickets.repository.get_ticket(ticket.id)
                if refetched is not None:
                    ticket = refetched
        handoff = {
            "reason": reason,
            "safety_escalated": is_safety,
            "validated_context": session.validated_context,
            "collected_fields": session.collected_fields,
            "transcript_count": len(messages),
            "ticket_id": ticket.id,
            "ticket_number": ticket.ticket_number,
            "routed_queue_id": routed_q_id,
            "escalation_state": "TICKET_LINKED",
        }
        latest = await self.repo.get_session(session.id)
        assert latest is not None
        now = self._now()
        upd = await self.repo.update_session_state(
            session.id,
            expected_row_version=latest.row_version,
            status=ChatSessionStatus.ESCALATED.value,
            linked_ticket_id=ticket.id,
            safety_escalated=is_safety,
            handoff_payload=handoff,
            clear_pending_action=True,
            clear_confirmation_state=True,
            updated_at=now,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_ESCALATED_TO_HUMAN",
                entity_type="CHAT_SESSION",
                entity_id=session.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"ticket_id": ticket.id, "safety": is_safety},
                ticket_id=ticket.id,
            ),
        )
        return upd, ticket

    async def create_or_link_ticket(
        self,
        principal: Optional[SupportPrincipal],
        session_id: str,
        *,
        category_id: Optional[str] = None,
        subject: Optional[str] = None,
        description: Optional[str] = None,
        existing_ticket_id: Optional[str] = None,
        force_p0_safety: bool = False,
        idempotency_key: str,
        correlation_id: Optional[str] = None,
    ) -> Tuple[Any, bool]:
        validate_safe_id(session_id, "session_id")
        validate_safe_id(idempotency_key, "idempotency_key")
        session = await self.repo.get_session(session_id)
        verified = self._require_customer_session_access(principal, session)
        assert session is not None

        if existing_ticket_id is not None:
            validate_safe_id(existing_ticket_id, "existing_ticket_id")
            existing = await self._tickets.repository.get_ticket(existing_ticket_id)
            if existing is None or existing.customer_id != verified.actor_id:
                raise EntityNotFoundError("Ticket not found")
            messages = await self.repo.list_messages(session.id, limit=20)
            transcript = "\n".join(f"[{m.sender_type.value}] {m.raw_text}" for m in messages[-10:])
            if transcript:
                await self._tickets.post_message(
                    verified,
                    existing.id,
                    f"Linked chat transcript ({session.id}):\n{transcript}",
                    visibility=MessageVisibility.CUSTOMER_PUBLIC,
                    client_message_id=f"chatlink-{session.id}-{len(messages)}",
                    channel="FLUTTER_APP",
                    correlation_id=correlation_id,
                )
            await self.repo.update_session_state(
                session.id,
                expected_row_version=session.row_version,
                status=ChatSessionStatus.ESCALATED.value,
                linked_ticket_id=existing.id,
                updated_at=self._now(),
            )
            return existing, False

        prior_closed_ticket: Optional[Any] = None
        if session.linked_ticket_id:
            t = await self._tickets.repository.get_ticket(session.linked_ticket_id)
            if t is not None and t.customer_id == verified.actor_id:
                is_closed = t.status == TicketStatus.CLOSED
                if force_p0_safety or session.safety_escalated:
                    if not is_closed:
                        if t.priority != Priority.P0 or t.domain_category != DomainCategory.FOOD_SAFETY or t.severity != Severity.CRITICAL:
                            safety_cat_id = category_id or await self._resolve_default_category_id("FOOD_SAFETY")
                            for _attempt in range(2):
                                cur_t = await self._tickets.repository.get_ticket(t.id)
                                if cur_t is None or cur_t.status == TicketStatus.CLOSED:
                                    prior_closed_ticket = cur_t
                                    t = None
                                    break
                                if (
                                    cur_t.priority == Priority.P0
                                    and cur_t.domain_category == DomainCategory.FOOD_SAFETY
                                    and cur_t.severity == Severity.CRITICAL
                                ):
                                    t = cur_t
                                    break
                                try:
                                    t = await self._tickets.repository.reclassify_ticket(
                                        cur_t.id,
                                        category_id=safety_cat_id,
                                        subcategory_id=None,
                                        domain_category=DomainCategory.FOOD_SAFETY.value,
                                        priority=Priority.P0,
                                        severity=Severity.CRITICAL,
                                        safety_critical=True,
                                        expected_row_version=cur_t.row_version,
                                        correlation_id=correlation_id or uuid.uuid4().hex,
                                        audit_entry=build_audit_entry(
                                            principal=verified,
                                            action="TICKET_P0_SAFETY_ESCALATED",
                                            entity_type="TICKET",
                                            entity_id=cur_t.id,
                                            correlation_id=correlation_id or uuid.uuid4().hex,
                                            ticket_id=cur_t.id,
                                            diff={
                                                "from_priority": cur_t.priority.value,
                                                "to_priority": Priority.P0.value,
                                                "from_domain": cur_t.domain_category.value,
                                                "to_domain": DomainCategory.FOOD_SAFETY.value,
                                                "chat_session_id": session.id,
                                            },
                                        ),
                                        outbox_payload={
                                            "ticket_id": cur_t.id,
                                            "event": "TICKET_P0_SAFETY_ESCALATED",
                                            "chat_session_id": session.id,
                                        },
                                        classification={"engine": "DETERMINISTIC_SAFETY"},
                                    )
                                    break
                                except ConcurrencyConflictError:
                                    if _attempt == 1:
                                        raise
                        if t is not None:
                            if description:
                                msg_cid = f"chat-p0-msg-{idempotency_key}"
                                try:
                                    await self._tickets.post_message(
                                        verified,
                                        t.id,
                                        f"Urgent safety update from chat ({session.id}): {description[:2000]}",
                                        visibility=MessageVisibility.CUSTOMER_PUBLIC,
                                        client_message_id=msg_cid,
                                        channel="FLUTTER_APP",
                                        correlation_id=correlation_id,
                                    )
                                except IdempotencyConflictError:
                                    pass
                            sla_engine = getattr(self._tickets, "sla_engine", None)
                            if sla_engine is not None and hasattr(sla_engine, "ensure_ticket_slas"):
                                await sla_engine.ensure_ticket_slas(t, correlation_id=correlation_id)
                            refetched_t = await self._tickets.repository.get_ticket(t.id)
                            return (refetched_t or t), False
                    else:
                        prior_closed_ticket = t
                else:
                    return t, False

        vctx = session.validated_context or {}
        links_list: List[TicketEntityLink] = []
        if prior_closed_ticket is not None:
            for existing_link in getattr(prior_closed_ticket, "entity_links", ()) or ():
                links_list.append(existing_link)
        if vctx.get("entity_type") and vctx.get("entity_id"):
            cand_link = TicketEntityLink(
                entity_type=EntityType(str(vctx["entity_type"])),
                entity_id=str(vctx["entity_id"]),
                partner_id=vctx.get("partner_id"),
            )
            if not any(l.entity_type == cand_link.entity_type and l.entity_id == cand_link.entity_id for l in links_list):
                links_list.append(cand_link)
        links: Tuple[TicketEntityLink, ...] = tuple(links_list)
        dom_str = str(vctx.get("domain_category") or DomainCategory.GENERAL.value)
        if force_p0_safety or session.safety_escalated:
            dom = DomainCategory.FOOD_SAFETY
            prio = Priority.P0
            sev = Severity.CRITICAL
            cat_id = category_id or await self._resolve_default_category_id("FOOD_SAFETY")
        else:
            dom = DomainCategory(dom_str)
            prio = Priority.P2
            sev = Severity.MEDIUM
            cat_id = category_id or await self._resolve_default_category_id(dom.value)

        messages = await self.repo.list_messages(session.id, limit=20)
        transcript = "\n".join(f"[{m.sender_type.value}] {m.raw_text}" for m in messages[-10:])
        req = TicketCreateRequest(
            customer_id=verified.actor_id,
            category_id=cat_id,
            domain_category=dom,
            subject=(subject or "Customer Support Chat Request")[:255],
            description=((description or "Escalated from chat") + (f"\n\nTranscript:\n{transcript}" if transcript else ""))[:9500],
            source_channel=SourceChannel.FLUTTER_APP,
            priority=prio,
            severity=sev,
            idempotency_key=idempotency_key,
            entity_links=links,
            metadata={"chat_session_id": session.id, "safety_escalated": (force_p0_safety or session.safety_escalated)},
        )
        ticket, created = await self._tickets.create_ticket(verified, req, correlation_id=correlation_id)
        if prior_closed_ticket is not None and self._phase1b is not None and hasattr(self._phase1b, "create_relationship"):
            rel = TicketRelationship(
                id=str(uuid.uuid4()),
                ticket_id=ticket.id,
                related_ticket_id=prior_closed_ticket.id,
                relation_type=RelationshipType.RECURRENCE,
                notes=f"Closed ticket follow-up escalated to P0 safety via chat {session.id}",
                created_by=verified.actor_id,
                created_at=self._now(),
            )
            await self._phase1b.create_relationship(
                rel,
                audit_entry=build_audit_entry(
                    principal=verified,
                    action="TICKET_P0_RECURRENCE_LINKED",
                    entity_type="TICKET_RELATIONSHIP",
                    entity_id=rel.id,
                    correlation_id=correlation_id or uuid.uuid4().hex,
                    ticket_id=ticket.id,
                    diff={"ticket_id": ticket.id, "related_ticket_id": prior_closed_ticket.id},
                ),
            )
        latest = await self.repo.get_session(session.id)
        assert latest is not None
        try:
            await self.repo.update_session_state(
                session.id,
                expected_row_version=latest.row_version,
                status=ChatSessionStatus.ESCALATED.value,
                linked_ticket_id=ticket.id,
                updated_at=self._now(),
            )
        except ConcurrencyConflictError:
            cur = await self.repo.get_session(session.id)
            if cur is None or cur.linked_ticket_id != ticket.id:
                raise
        return ticket, created

    async def _resolve_safety_queue_id(self) -> Optional[str]:
        p1b = self._phase1b
        if p1b is None:
            cat_svc = getattr(self._tickets, "category_service", None)
            p1b = getattr(cat_svc, "repository", None)
        if p1b is None:
            return None
        try:
            cats = await p1b.list_categories(active_only=True)
            for c in cats:
                is_safety_cat = getattr(c, "is_safety_critical", False) or (
                    getattr(c, "domain_category", None) == DomainCategory.FOOD_SAFETY
                )
                dq = getattr(c, "default_queue_id", None)
                if is_safety_cat and dq:
                    q = await p1b.get_queue(str(dq))
                    if q is not None and q.active:
                        return str(q.id)
            rules = await p1b.list_routing_rules(active_only=True)
            for r in sorted(rules, key=lambda x: x.priority):
                if getattr(r, "is_safety_override", False) and getattr(r, "target_queue_id", None):
                    q = await p1b.get_queue(str(r.target_queue_id))
                    if q is not None and q.active:
                        return str(q.id)
            queues = await p1b.list_queues(active_only=True)
            preferred_codes = ("SAFETY_COMPLIANCE", "FOOD_SAFETY", "SAFETY", "COMPLIANCE")
            for target_code in preferred_codes:
                for q in queues:
                    if str(q.code).strip().upper() == target_code:
                        return str(q.id)
            for q in queues:
                low = f"{q.code} {q.name}".lower()
                if "safety" in low or "compliance" in low:
                    return str(q.id)
        except Exception:
            return None
        return None

    async def _route_safety_ticket(self, ticket: Any, *, correlation_id: str) -> Optional[str]:
        safety_q_id = await self._resolve_safety_queue_id()
        if not safety_q_id:
            return None
        t_cur = await self._tickets.repository.get_ticket(ticket.id)
        if t_cur is None:
            return None
        if t_cur.assigned_queue_id == safety_q_id:
            return safety_q_id
        if self._assignments is None:
            return None
        svc_actor = SupportPrincipal(
            actor_id="chat-p0-escalator",
            actor_type=PrincipalType.INTERNAL_SERVICE,
            role=SupportRole.INTERNAL_SERVICE,
        )
        await self._assignments.assign_ticket(
            svc_actor,
            t_cur.id,
            expected_row_version=t_cur.row_version,
            queue_id=safety_q_id,
            reason="Automatic deterministic P0 safety and compliance queue routing",
            assignment_type="AUTOMATIC",
            is_automatic=True,
            allow_internal=True,
            correlation_id=correlation_id,
        )
        t_after = await self._tickets.repository.get_ticket(t_cur.id)
        if t_after is not None and t_after.assigned_queue_id == safety_q_id:
            return safety_q_id
        return None

    async def _try_complete_p0_escalation(
        self,
        verified: SupportPrincipal,
        session: ChatSession,
        *,
        reason: str,
        correlation_id: str,
        p0_dedupe_key: Optional[str] = None,
        client_message_id: Optional[str] = None,
    ) -> Tuple[ChatSession, Optional[Any], Optional[str]]:
        esc_suffix = f"-{client_message_id}" if client_message_id else ""
        dedupe_key = p0_dedupe_key or f"CHAT_P0_ESC:{session.id}"
        try:
            ticket, _ = await self.create_or_link_ticket(
                verified,
                session.id,
                subject="Urgent Food Safety / Compliance Complaint",
                description=reason,
                force_p0_safety=True,
                idempotency_key=f"chat-p0-{session.id}{esc_suffix}",
                correlation_id=correlation_id,
            )
            expected_safety_q = await self._resolve_safety_queue_id()
            routed_q_id = await self._route_safety_ticket(ticket, correlation_id=correlation_id)
            latest_t = await self._tickets.repository.get_ticket(ticket.id)
            if latest_t is not None:
                ticket = latest_t
            if ticket.priority != Priority.P0:
                cur_s = await self.repo.get_session(session.id)
                return (cur_s or session), None, None
            if expected_safety_q is not None and ticket.assigned_queue_id != expected_safety_q:
                # Safety routing interrupted or failed: keep recovery outbox item UNACKED.
                cur_s = await self.repo.get_session(session.id)
                return (cur_s or session), None, None
            latest_s = await self.repo.get_session(session.id)
            assert latest_s is not None
            handoff = dict(latest_s.handoff_payload or {})
            handoff.update(
                {
                    "safety_escalated": True,
                    "escalation_state": "TICKET_LINKED",
                    "priority": Priority.P0.value,
                    "ticket_id": ticket.id,
                    "ticket_number": ticket.ticket_number,
                    "routed_queue_id": routed_q_id or ticket.assigned_queue_id,
                }
            )
            try:
                upd_s = await self.repo.update_session_state(
                    session.id,
                    expected_row_version=latest_s.row_version,
                    status=ChatSessionStatus.ESCALATED.value,
                    linked_ticket_id=ticket.id,
                    safety_escalated=True,
                    handoff_payload=handoff,
                    clear_pending_action=True,
                    clear_confirmation_state=True,
                    updated_at=self._now(),
                    audit_entry=build_audit_entry(
                        principal=verified,
                        action="CHAT_P0_AUTO_ESCALATED",
                        entity_type="CHAT_SESSION",
                        entity_id=session.id,
                        correlation_id=correlation_id,
                        ticket_id=ticket.id,
                        diff={
                            "ticket_id": ticket.id,
                            "ticket_number": ticket.ticket_number,
                            "priority": ticket.priority.value,
                            "routed_queue_id": routed_q_id or ticket.assigned_queue_id,
                        },
                    ),
                )
            except ConcurrencyConflictError:
                refetched_s = await self.repo.get_session(session.id)
                assert refetched_s is not None
                upd_s = refetched_s
            await self.repo.ack_p0_escalation_outbox(dedupe_key, acked_at=self._now())
            if dedupe_key != f"CHAT_P0_ESC:{session.id}":
                await self.repo.ack_p0_escalation_outbox(
                    f"CHAT_P0_ESC:{session.id}", acked_at=self._now()
                )
            return upd_s, ticket, (routed_q_id or ticket.assigned_queue_id)
        except Exception:
            cur_s = await self.repo.get_session(session.id)
            return (cur_s or session), None, None

    async def reconcile_pending_p0_escalations(self, *, limit: int = 50) -> Dict[str, int]:
        """Durably recover any P0 safety chat complaints whose ticket creation or routing was interrupted."""
        pending = await self.repo.list_pending_p0_escalations(limit=limit)
        inspected = len(pending)
        escalated = 0
        failed = 0
        expected_safety_q = await self._resolve_safety_queue_id()
        for item in pending:
            sid = str(item["session_id"])
            sess = await self.repo.get_session(sid)
            if sess is None:
                continue
            dedupe_key = str(item["dedupe_key"])
            if sess.linked_ticket_id is not None:
                existing_t = await self._tickets.repository.get_ticket(sess.linked_ticket_id)
                if (
                    existing_t is not None
                    and existing_t.priority == Priority.P0
                    and existing_t.status != TicketStatus.CLOSED
                    and (expected_safety_q is None or existing_t.assigned_queue_id == expected_safety_q)
                ):
                    await self.repo.ack_p0_escalation_outbox(dedupe_key, acked_at=self._now())
                    continue
            cust_principal = SupportPrincipal(
                actor_id=sess.customer_id,
                actor_type=PrincipalType.CUSTOMER,
                role=SupportRole.CUSTOMER,
                session_epoch=sess.session_epoch,
            )
            payload = item.get("payload") or {}
            reason = str(payload.get("reason") or "Recovered urgent P0 safety complaint")
            cmsg_id = str(payload.get("client_message_id") or "") or None
            corr = str(item.get("correlation_id") or uuid.uuid4().hex)
            upd_s, ticket, _ = await self._try_complete_p0_escalation(
                cust_principal,
                sess,
                reason=reason,
                correlation_id=corr,
                p0_dedupe_key=dedupe_key,
                client_message_id=cmsg_id,
            )
            if (
                ticket is not None
                and ticket.priority == Priority.P0
                and upd_s.linked_ticket_id == ticket.id
                and (expected_safety_q is None or ticket.assigned_queue_id == expected_safety_q)
            ):
                escalated += 1
            else:
                failed += 1
        return {"inspected": inspected, "escalated": escalated, "failed": failed}

    async def _resolve_default_category_id(self, preferred_domain: str) -> str:
        # Look up an active customer-visible category in TicketService's category service/repo or Ticket repo fallback
        cat_svc = getattr(self._tickets, "category_service", None)
        if cat_svc is not None and hasattr(cat_svc, "repository"):
            cats = await cat_svc.repository.list_categories(active_only=True)
            for c in cats:
                if preferred_domain == "SAFETY_COMPLIANCE" and getattr(c, "is_safety_critical", False):
                    return str(c.id)
            for c in cats:
                if getattr(c, "domain_category", None) and c.domain_category.value == preferred_domain:
                    return str(c.id)
            if cats:
                return str(cats[0].id)
        return "cat-general"

    # ------------------------------------------------------------------
    # Admin Configuration, Flow Publication & Side-Effect-Free Simulation
    # ------------------------------------------------------------------
    async def create_intent_rule(
        self,
        principal: Optional[SupportPrincipal],
        *,
        rule_code: str,
        intent_id: str,
        locale_patterns: Dict[str, Any],
        allowed_handler: str,
        entity_hints: Sequence[str] = (),
        required_entity_type: Optional[str] = None,
        required_slots: Sequence[str] = (),
        requires_clarification: bool = False,
        safety_flag: bool = False,
        priority: int = 50,
        target_flow_id: Optional[str] = None,
        confidence_floor: float = 0.5,
        correlation_id: Optional[str] = None,
    ) -> ChatIntentRule:
        verified = require_human_principal(principal)
        require_roles(verified, CHAT_ADMIN_EDIT_ROLES)
        now = self._now()
        rule = ChatIntentRule(
            id=str(uuid.uuid4()),
            rule_code=rule_code,
            intent_id=intent_id,
            version=1,
            status=ChatIntentRuleStatus.DRAFT,
            locale_patterns=dict(locale_patterns),
            entity_hints=tuple(entity_hints),
            required_entity_type=required_entity_type,
            required_slots=tuple(required_slots),
            allowed_handler=allowed_handler,
            requires_clarification=requires_clarification,
            safety_flag=safety_flag,
            priority=priority,
            target_flow_id=target_flow_id,
            confidence_floor=confidence_floor,
            row_version=1,
            created_by=verified.actor_id,
            created_at=now,
            updated_at=now,
        )
        return await self.repo.create_intent_rule(
            rule,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_INTENT_RULE_CREATED",
                entity_type="CHAT_INTENT_RULE",
                entity_id=rule.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"rule_code": rule.rule_code, "handler": rule.allowed_handler},
            ),
        )

    async def publish_intent_rule(
        self,
        principal: Optional[SupportPrincipal],
        rule_id: str,
        *,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> ChatIntentRule:
        verified = require_human_principal(principal)
        require_roles(verified, CHAT_ADMIN_PUBLISH_ROLES)
        validate_safe_id(rule_id, "rule_id")
        return await self.repo.publish_intent_rule(
            rule_id,
            published_by=verified.actor_id,
            published_at=self._now(),
            expected_row_version=expected_row_version,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_INTENT_RULE_PUBLISHED",
                entity_type="CHAT_INTENT_RULE",
                entity_id=rule_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"status": "PUBLISHED"},
            ),
        )

    async def retire_intent_rule(
        self,
        principal: Optional[SupportPrincipal],
        rule_id: str,
        *,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> ChatIntentRule:
        verified = require_human_principal(principal)
        require_roles(verified, CHAT_ADMIN_PUBLISH_ROLES)
        validate_safe_id(rule_id, "rule_id")
        return await self.repo.retire_intent_rule(
            rule_id,
            updated_at=self._now(),
            expected_row_version=expected_row_version,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_INTENT_RULE_RETIRED",
                entity_type="CHAT_INTENT_RULE",
                entity_id=rule_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"status": "RETIRED"},
            ),
        )

    async def list_intent_rules(
        self,
        principal: Optional[SupportPrincipal],
        *,
        status: Optional[str] = None,
        locale: Optional[str] = None,
        limit: int = 100,
    ) -> List[ChatIntentRule]:
        verified = require_human_principal(principal)
        require_roles(verified, CHAT_ADMIN_EDIT_ROLES)
        return await self.repo.list_intent_rules(status=status, locale=locale, limit=limit)

    async def create_flow(
        self,
        principal: Optional[SupportPrincipal],
        *,
        flow_code: str,
        name: str,
        domain_category: DomainCategory,
        draft_graph: Dict[str, Any],
        default_category_id: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> ChatFlowDefinition:
        verified = require_human_principal(principal)
        require_roles(verified, CHAT_ADMIN_EDIT_ROLES)
        now = self._now()
        flow = ChatFlowDefinition(
            id=str(uuid.uuid4()),
            flow_code=flow_code,
            name=name,
            domain_category=domain_category,
            default_category_id=default_category_id,
            status=ChatIntentRuleStatus.DRAFT,
            draft_graph=dict(draft_graph),
            row_version=1,
            created_by=verified.actor_id,
            created_at=now,
            updated_at=now,
        )
        return await self.repo.create_flow_definition(
            flow,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_FLOW_CREATED",
                entity_type="CHAT_FLOW",
                entity_id=flow.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"flow_code": flow.flow_code},
            ),
        )

    async def update_flow_draft(
        self,
        principal: Optional[SupportPrincipal],
        flow_id: str,
        *,
        draft_graph: Dict[str, Any],
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> ChatFlowDefinition:
        verified = require_human_principal(principal)
        require_roles(verified, CHAT_ADMIN_EDIT_ROLES)
        validate_safe_id(flow_id, "flow_id")
        validate_flow_graph(draft_graph)
        if not hasattr(self.repo, "update_flow_draft"):
            raise ValidationError("Flow draft update not supported by repository")
        return await getattr(self.repo, "update_flow_draft")(
            flow_id,
            draft_graph=draft_graph,
            expected_row_version=expected_row_version,
            updated_at=self._now(),
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_FLOW_DRAFT_UPDATED",
                entity_type="CHAT_FLOW",
                entity_id=flow_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"updated": True},
            ),
        )

    async def publish_flow(
        self,
        principal: Optional[SupportPrincipal],
        flow_id: str,
        *,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> Tuple[ChatFlowDefinition, Any]:
        verified = require_human_principal(principal)
        require_roles(verified, CHAT_ADMIN_PUBLISH_ROLES)
        validate_safe_id(flow_id, "flow_id")
        return await self.repo.publish_flow(
            flow_id,
            published_by=verified.actor_id,
            published_at=self._now(),
            expected_row_version=expected_row_version,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CHAT_FLOW_PUBLISHED",
                entity_type="CHAT_FLOW",
                entity_id=flow_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"published": True},
            ),
        )

    async def list_flows(
        self,
        principal: Optional[SupportPrincipal],
        *,
        domain_category: Optional[str] = None,
        status: Optional[str] = None,
        limit: int = 100,
    ) -> List[ChatFlowDefinition]:
        verified = require_human_principal(principal)
        require_roles(verified, CHAT_ADMIN_EDIT_ROLES)
        return await self.repo.list_flow_definitions(
            domain_category=domain_category, status=status, limit=limit
        )

    async def simulate_conversation(
        self,
        principal: Optional[SupportPrincipal],
        *,
        utterance: str,
        include_drafts: bool = False,
        validated_context: Optional[Dict[str, Any]] = None,
        flow_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        """Strictly side-effect-free simulation of intent matching, safety checks, quick actions & flow step."""
        verified = require_human_principal(principal)
        require_roles(verified, CHAT_ADMIN_EDIT_ROLES)
        validate_non_empty_text(utterance, "utterance", max_len=2000)

        rules = await self.repo.list_intent_rules(status=None if include_drafts else ChatIntentRuleStatus.PUBLISHED.value, limit=200)
        sim_rules = []
        for r in rules:
            if include_drafts and r.status == ChatIntentRuleStatus.DRAFT:
                # Temporarily evaluate draft rules in memory ONLY (zero persistence change)
                sim_rules.append(
                    ChatIntentRule(
                        id=r.id,
                        rule_code=r.rule_code,
                        intent_id=r.intent_id,
                        version=r.version,
                        status=ChatIntentRuleStatus.PUBLISHED,
                        locale_patterns=r.locale_patterns,
                        entity_hints=r.entity_hints,
                        required_entity_type=r.required_entity_type,
                        required_slots=r.required_slots,
                        allowed_handler=r.allowed_handler,
                        requires_clarification=r.requires_clarification,
                        safety_flag=r.safety_flag,
                        priority=r.priority,
                        target_flow_id=r.target_flow_id,
                        confidence_floor=r.confidence_floor,
                    )
                )
            elif r.status == ChatIntentRuleStatus.PUBLISHED:
                sim_rules.append(r)

        intent_res = match_deterministic_intent(utterance, sim_rules)
        flow_preview: Optional[Dict[str, Any]] = None
        if flow_id is not None:
            validate_safe_id(flow_id, "flow_id")
            fdef = await self.repo.get_flow_definition(flow_id)
            if fdef is not None:
                flow_preview = {
                    "flow_id": fdef.id,
                    "start_node": fdef.draft_graph.get("start_node"),
                    "node_count": len(fdef.draft_graph.get("nodes") or {}),
                }
        return {
            "simulation": True,
            "side_effects_executed": False,
            "intent_match": intent_res,
            "quick_actions_preview": self.compute_quick_actions(validated_context or {}),
            "flow_preview": flow_preview,
        }

    async def list_handoffs(
        self,
        principal: Optional[SupportPrincipal],
        *,
        status: Optional[str] = None,
        ticket_id: Optional[str] = None,
        limit: int = 50,
    ) -> List[ChatSession]:
        verified = require_human_principal(principal)
        require_roles(verified, INTERNAL_AGENT_ROLES)
        if verified.partner_ids or "PARTICIPANT_SCOPED" in verified.team_scopes:
            raise AuthorizationDeniedError("Partner-scoped or participant-scoped agents cannot list global chat handoffs")
        return await self.repo.list_sessions_for_handoff(status=status, ticket_id=ticket_id, limit=limit)
