"""Human Support Channels & Callback Request Service (Python 3.9)."""
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, FrozenSet, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    CallbackAttemptOutcome,
    CallbackStatus,
    DomainCategory,
    EntityType,
    HumanChannelType,
    Priority,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    ConcurrencyConflictError,
    EntityNotFoundError,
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
from customer_support.domain.phase4c_callbacks import (
    DEFAULT_CALLBACK_WINDOWS,
    CallbackHistoryEntry,
    CallbackRequest,
    HumanSupportChannelConfig,
    compute_callback_operational_flags,
    compute_callback_schedule_metadata,
    is_window_within_configured_hours,
    is_within_operating_hours,
    mask_contact_display,
    validate_callback_windows,
    validate_canonical_contact_ref,
    validate_iana_timezone,
    validate_operating_hours,
)
from customer_support.integrations.contracts import (
    ActorAuthorizationProvider,
    CustomerIdentityProvider,
    FailClosedIdentityProvider,
)
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    require_customer,
    require_human_principal,
    require_roles,
)
from customer_support.persistence.callback_repositories import CallbackRepository


CHANNEL_CONFIG_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.SUPER_ADMIN,
    }
)

CALLBACK_ASSIGN_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.SUPER_ADMIN,
    }
)

CALLBACK_OPERATOR_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.CUSTOMER_CARE,
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.SUPER_ADMIN,
    }
)

_TERMINAL_CALLBACK_OUTCOMES = frozenset(
    {
        CallbackAttemptOutcome.COMPLETED,
        CallbackAttemptOutcome.CUSTOMER_DECLINED_FURTHER_ASSISTANCE,
    }
)


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _parse_iso(ts: str) -> datetime:
    cleaned = ts.replace("Z", "+00:00")
    dt = datetime.fromisoformat(cleaned)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt


class HumanSupportService:
    """Manages human channel availability (CALLBACK_REQUEST, LIVE_AGENT_CHAT) and callback lifecycle."""

    def __init__(
        self,
        *,
        repo: CallbackRepository,
        ticket_service: Any,
        chat_service: Any = None,
        assignment_service: Any = None,
        identity_provider: Optional[CustomerIdentityProvider] = None,
        actor_provider: Optional[ActorAuthorizationProvider] = None,
        clock: Callable[[], datetime] = _utc_now,
    ) -> None:
        self.repo = repo
        self._tickets = ticket_service
        self._chat = chat_service
        self._assignments = assignment_service or getattr(ticket_service, "assignment_service", None)
        self._identity: CustomerIdentityProvider = identity_provider or FailClosedIdentityProvider()
        self._actors = actor_provider
        self._clock = clock

    def _now_dt(self) -> datetime:
        dt = self._clock()
        return dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)

    def _require_customer_callback_access(
        self, principal: Optional[SupportPrincipal], cb: Optional[CallbackRequest]
    ) -> SupportPrincipal:
        verified = require_customer(principal)
        if cb is None:
            raise EntityNotFoundError("Callback request not found")
        if cb.customer_id != verified.actor_id:
            raise EntityNotFoundError("Callback request not found")
        if not verified.session_epoch or verified.session_epoch != cb.session_epoch:
            raise SessionInvalidError("Session epoch changed; re-authenticate to manage callbacks")
        return verified

    def _validate_window(
        self,
        start_iso: Optional[str],
        end_iso: Optional[str],
        tz_name: str,
    ) -> Tuple[Optional[str], Optional[str]]:
        validate_iana_timezone(tz_name, "customer_timezone")
        if (start_iso is None) != (end_iso is None):
            raise ValidationError("Both preferred_window_start and preferred_window_end must be provided together")
        if start_iso is None or end_iso is None:
            return None, None
        st = _parse_iso(start_iso)
        en = _parse_iso(end_iso)
        if st >= en:
            raise ValidationError("preferred_window_start must be strictly before preferred_window_end")
        return st.isoformat(), en.isoformat()

    async def _resolve_slot_or_window(
        self,
        cb_cfg: HumanSupportChannelConfig,
        *,
        preferred_slot_id: Optional[str],
        start_iso: Optional[str],
        end_iso: Optional[str],
        tz_name: str,
        now_dt: datetime,
        allow_any_available: bool = True,
        exclude_callback_id: Optional[str] = None,
    ) -> Tuple[Optional[str], Optional[str], Optional[str], Optional[str], Optional[int]]:
        """Validate slot_id / window strictly against backend operating policy and capacity."""
        validate_iana_timezone(tz_name, "customer_timezone")
        active_counts = await self.repo.count_active_callbacks_by_slot(
            exclude_callback_id=exclude_callback_id
        )
        meta = compute_callback_schedule_metadata(cb_cfg, now_dt, active_counts=active_counts)

        if preferred_slot_id is not None:
            sid = validate_safe_id(preferred_slot_id, "preferred_slot_id")
            if sid.endswith(":ANY_AVAILABLE"):
                if not allow_any_available:
                    raise ValidationError("Any available window is an advisory customer preference, not a scheduling slot")
                for opt in meta["any_available_options"]:
                    if opt["slot_id"] == sid:
                        if not opt["available"]:
                            raise ConcurrencyConflictError("All callback windows on the requested date are unavailable or full")
                        return opt["start_iso"], opt["end_iso"], opt["slot_id"], "ANY_AVAILABLE", None
                raise ValidationError(f"Callback date for '{sid}' is not a valid eligible working day")

            for slot in meta["eligible_slots"]:
                if slot["slot_id"] == sid:
                    if not slot["available"]:
                        if slot.get("unavailable_reason") == "CAPACITY_FULL":
                            raise ConcurrencyConflictError("Selected callback window has reached configured capacity")
                        raise ValidationError(f"Callback slot '{sid}' is unavailable ({slot.get('unavailable_reason')})")
                    return (
                        slot["start_iso"],
                        slot["end_iso"],
                        slot["slot_id"],
                        slot["slot_code"],
                        int(slot["capacity"]),
                    )
            raise ValidationError(f"Invalid, expired, holiday, or non-working callback slot '{sid}'")

        win_st, win_en = self._validate_window(start_iso, end_iso, tz_name)
        if win_st is None or win_en is None:
            return None, None, None, None, None

        st_dt = _parse_iso(win_st)
        en_dt = _parse_iso(win_en)
        if en_dt <= now_dt:
            raise ValidationError("Selected callback window has already expired")
        ok_hours, reason = is_window_within_configured_hours(
            st_dt,
            en_dt,
            tz_name=cb_cfg.operating_timezone,
            operating_hours=cb_cfg.operating_hours,
            holidays=cb_cfg.holidays,
        )
        if not ok_hours:
            raise ValidationError(
                f"Selected callback window is outside configured operating hours ({reason})"
            )

        st_utc_iso = st_dt.astimezone(timezone.utc).isoformat()
        en_utc_iso = en_dt.astimezone(timezone.utc).isoformat()
        for opt in meta["any_available_options"]:
            if opt["start_iso"] == st_utc_iso and opt["end_iso"] == en_utc_iso:
                if not allow_any_available:
                    raise ValidationError("Any available window cannot be used as a concrete scheduling slot")
                if not opt["available"]:
                    raise ConcurrencyConflictError("No available callback windows remain on the selected date")
                return opt["start_iso"], opt["end_iso"], opt["slot_id"], "ANY_AVAILABLE", None

        st_utc_cmp = _parse_iso(st_utc_iso)
        en_utc_cmp = _parse_iso(en_utc_iso)
        for slot in meta["eligible_slots"]:
            slot_s = _parse_iso(slot["start_iso"])
            slot_e = _parse_iso(slot["end_iso"])
            if slot_s <= st_utc_cmp and en_utc_cmp <= slot_e:
                if not slot["available"]:
                    if slot.get("unavailable_reason") == "CAPACITY_FULL":
                        raise ConcurrencyConflictError("Selected callback window has reached configured capacity")
                    raise ValidationError(f"Callback window is unavailable ({slot.get('unavailable_reason')})")
                return (
                    slot["start_iso"],
                    slot["end_iso"],
                    slot["slot_id"],
                    slot["slot_code"],
                    int(slot["capacity"]),
                )

        raise ValidationError(
            "Requested callback timestamps must fall within a single eligible configured operating window"
        )

    # ------------------------------------------------------------------
    # Customer Channel Visibility & Disabled Live-Agent Chat Preservation
    # ------------------------------------------------------------------
    async def get_customer_human_channels(
        self,
        principal: Optional[SupportPrincipal],
        *,
        is_safety_urgent: bool = False,
    ) -> Dict[str, Any]:
        verified = require_customer(principal)
        now_dt = self._now_dt()
        configs = await self.repo.list_channel_configs()
        active_counts = await self.repo.count_active_callbacks_by_slot()
        channels: Dict[str, Any] = {}
        cb_tz = "Asia/Kolkata"
        for cfg in configs:
            in_hours = is_within_operating_hours(
                now_dt,
                tz_name=cfg.operating_timezone,
                operating_hours=cfg.operating_hours,
                holidays=cfg.holidays,
            )
            if cfg.channel_type == HumanChannelType.LIVE_AGENT_CHAT:
                channels[cfg.channel_type.value] = {
                    "channel_type": cfg.channel_type.value,
                    "enabled": cfg.enabled,
                    "advertised": (cfg.enabled and in_hours),
                    "immediate_connection_available": False if not cfg.enabled else in_hours,
                    "status": "AVAILABLE" if (cfg.enabled and in_hours) else "DISABLED",
                    "fallback_channel": HumanChannelType.CALLBACK_REQUEST.value,
                }
            else:
                cb_tz = cfg.operating_timezone
                sched_meta = compute_callback_schedule_metadata(cfg, now_dt, active_counts=active_counts)
                channels[cfg.channel_type.value] = {
                    "channel_type": cfg.channel_type.value,
                    "enabled": cfg.enabled,
                    "advertised": cfg.enabled,
                    "within_operating_hours": in_hours,
                    "operating_timezone": cfg.operating_timezone,
                    "opening_time": sched_meta["opening_time"],
                    "closing_time": sched_meta["closing_time"],
                    "working_days": sched_meta["working_days"],
                    "operating_hours": cfg.operating_hours,
                    "holidays": list(cfg.holidays),
                    "callback_windows": list(cfg.callback_windows or DEFAULT_CALLBACK_WINDOWS),
                    "any_available_supported": True,
                    "eligible_slots": sched_meta["eligible_slots"],
                    "any_available_options": sched_meta["any_available_options"],
                    "next_working_day_iso": sched_meta["next_working_day_iso"],
                    "sla_target_seconds": cfg.sla_target_seconds,
                    "preferred_window_is_advisory": True,
                    "confirmed_appointment_guaranteed": False,
                    "safety_bypass_available": True,
                }
        return {
            "customer_id": verified.actor_id,
            "timezone": cb_tz,
            "is_safety_urgent": is_safety_urgent,
            "safety_intake_unblocked": True,
            "channels": channels,
        }

    async def request_live_agent_chat(
        self,
        principal: Optional[SupportPrincipal],
        *,
        chat_session_id: Optional[str] = None,
        ticket_id: Optional[str] = None,
        reason: str = "Customer requested live agent",
        is_safety_urgent: bool = False,
        correlation_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_customer(principal)
        if not verified.session_epoch:
            raise SessionInvalidError("session_epoch is required")

        if chat_session_id is not None:
            validate_safe_id(chat_session_id, "chat_session_id")
            if self._chat is not None:
                sess = await self._chat.repo.get_session(chat_session_id)
                if sess is None or sess.customer_id != verified.actor_id:
                    raise EntityNotFoundError("Chat session not found")
                if verified.session_epoch != sess.session_epoch:
                    raise SessionInvalidError("Session epoch mismatch")

        if ticket_id is not None:
            validate_safe_id(ticket_id, "ticket_id")
            t = await self._tickets.repository.get_ticket(ticket_id)
            if t is None or t.customer_id != verified.actor_id:
                raise EntityNotFoundError("Ticket not found")

        live_cfg = await self.repo.get_channel_config(HumanChannelType.LIVE_AGENT_CHAT.value)
        if live_cfg is None or not live_cfg.enabled:
            # Never fabricate agent connection; preserve existing context and offer callback + safety ticket
            safety_ticket = None
            if is_safety_urgent and self._chat is not None and chat_session_id is not None:
                _, safety_ticket = await self._chat.escalate_to_human(
                    verified,
                    chat_session_id,
                    reason=f"URGENT_SAFETY: {reason}",
                    correlation_id=correlation_id,
                )
            cb_cfg = await self.repo.get_channel_config(HumanChannelType.CALLBACK_REQUEST.value)
            return {
                "channel_type": HumanChannelType.LIVE_AGENT_CHAT.value,
                "status": "DISABLED",
                "immediate_connection_available": False,
                "context_preserved": True,
                "chat_session_id": chat_session_id,
                "ticket_id": getattr(safety_ticket, "id", None) or ticket_id,
                "recommended_channel": HumanChannelType.CALLBACK_REQUEST.value if (cb_cfg and cb_cfg.enabled) else "TICKET",
                "callback_enabled": bool(cb_cfg and cb_cfg.enabled),
            }

        raise CanonicalContractUnavailableError(
            "Real-time live agent chat transport is deferred outside standalone backend"
        )

    # ------------------------------------------------------------------
    # Customer Callback Lifecycle
    # ------------------------------------------------------------------
    def _require_internal_callback_reader(
        self, principal: Optional[SupportPrincipal]
    ) -> SupportPrincipal:
        verified = require_human_principal(principal)
        require_roles(verified, INTERNAL_AGENT_ROLES)
        if verified.partner_ids or "PARTICIPANT_SCOPED" in verified.team_scopes:
            raise AuthorizationDeniedError("Scoped partner/participant actors cannot access platform callbacks")
        return verified

    def _require_internal_callback_operator(
        self, principal: Optional[SupportPrincipal]
    ) -> SupportPrincipal:
        verified = require_human_principal(principal)
        require_roles(verified, CALLBACK_OPERATOR_ROLES)
        if verified.partner_ids or "PARTICIPANT_SCOPED" in verified.team_scopes:
            raise AuthorizationDeniedError("Scoped partner/participant actors cannot mutate platform callbacks")
        return verified

    async def create_callback_request(
        self,
        principal: Optional[SupportPrincipal],
        *,
        contact_ref: str,
        contact_masked_hint: Optional[str] = None,
        explicit_consent_confirmed: bool,
        preferred_window_start: Optional[str] = None,
        preferred_window_end: Optional[str] = None,
        preferred_slot_id: Optional[str] = None,
        customer_timezone: str = "Asia/Kolkata",
        ticket_id: Optional[str] = None,
        chat_session_id: Optional[str] = None,
        domain_category: DomainCategory = DomainCategory.GENERAL,
        priority: Priority = Priority.P2,
        is_safety_urgent: bool = False,
        issue_summary: Optional[str] = None,
        source_surface: str = "CUSTOMER_CARE",
        create_ticket: bool = True,
        enquiry_only: bool = False,
        idempotency_key: str,
        correlation_id: Optional[str] = None,
    ) -> Tuple[CallbackRequest, bool, Optional[Any]]:
        verified = require_customer(principal)
        if not verified.session_epoch:
            raise SessionInvalidError("session_epoch is required for callback requests")
        if explicit_consent_confirmed is not True:
            raise ValidationError("Explicit confirmation to contact customer is required")
        validate_safe_id(idempotency_key, "idempotency_key")
        norm_contact_ref = validate_canonical_contact_ref(contact_ref)

        # Verify contact ownership & canonical account state strictly fail-closed
        account_ok = await self._identity.verify_entity_ownership(
            verified.actor_id, EntityType.ACCOUNT, verified.actor_id
        )
        if not account_ok:
            raise OwnershipMismatchError("Customer account verification failed")
        ok_ref, resolved_mask = await self._identity.verify_contact_ref(
            verified.actor_id, norm_contact_ref
        )
        if not ok_ref:
            raise EntityNotFoundError("Verified contact reference unavailable")
        contact_masked = mask_contact_display(resolved_mask or contact_masked_hint or norm_contact_ref)

        cb_cfg = await self.repo.get_channel_config(HumanChannelType.CALLBACK_REQUEST.value)
        if cb_cfg is None or not cb_cfg.enabled:
            raise ConcurrencyConflictError("Callback request channel is currently disabled")

        now_dt = self._now_dt()
        win_st, win_en, slot_id, slot_code, cap_limit = await self._resolve_slot_or_window(
            cb_cfg,
            preferred_slot_id=preferred_slot_id,
            start_iso=preferred_window_start,
            end_iso=preferred_window_end,
            tz_name=customer_timezone,
            now_dt=now_dt,
            allow_any_available=True,
        )

        linked_ticket_id = ticket_id
        linked_ticket_obj: Optional[Any] = None
        if linked_ticket_id is not None:
            validate_safe_id(linked_ticket_id, "ticket_id")
            linked_ticket_obj = await self._tickets.repository.get_ticket(linked_ticket_id)
            if linked_ticket_obj is None or linked_ticket_obj.customer_id != verified.actor_id:
                raise EntityNotFoundError("Ticket not found")

        if chat_session_id is not None:
            validate_safe_id(chat_session_id, "chat_session_id")
            if self._chat is not None:
                sess = await self._chat.repo.get_session(chat_session_id)
                if sess is None or sess.customer_id != verified.actor_id:
                    raise EntityNotFoundError("Chat session not found")
                if sess.session_epoch != verified.session_epoch:
                    raise SessionInvalidError("Session epoch changed; cannot reuse stale chat session")
                if sess.linked_ticket_id:
                    if linked_ticket_id and linked_ticket_id != sess.linked_ticket_id:
                        raise ValidationError("Provided ticket_id conflicts with chat session linked ticket")
                    linked_ticket_id = sess.linked_ticket_id
                    linked_ticket_obj = await self._tickets.repository.get_ticket(linked_ticket_id)
                else:
                    # Escalate existing chat session through canonical ChatService.escalate_to_human (no parallel complaint system!)
                    _, linked_ticket_obj = await self._chat.escalate_to_human(
                        verified,
                        chat_session_id,
                        reason=issue_summary or ("P0 safety callback escalation" if is_safety_urgent else "Customer requested callback"),
                        idempotency_key=f"cb-chat-{idempotency_key}",
                        correlation_id=correlation_id,
                    )
                    linked_ticket_id = linked_ticket_obj.id
        elif linked_ticket_id is None and (is_safety_urgent or (create_ticket and not enquiry_only)):
            # Reuse canonical TicketService intake for new callback issues (zero parallel complaint table!)
            eff_prio = Priority.P0 if is_safety_urgent else priority
            eff_dom = DomainCategory.FOOD_SAFETY if is_safety_urgent else domain_category
            eff_sev = Severity.CRITICAL if is_safety_urgent else Severity.MEDIUM
            cat_id = await self._resolve_default_cat_id("FOOD_SAFETY" if is_safety_urgent else eff_dom.value)
            t_req = TicketCreateRequest(
                customer_id=verified.actor_id,
                category_id=cat_id,
                domain_category=eff_dom,
                subject=(issue_summary or "Customer Callback Request")[:255],
                description=(issue_summary or "Customer requested telephone callback")[:4000],
                source_channel=SourceChannel.FLUTTER_APP,
                priority=eff_prio,
                severity=eff_sev,
                idempotency_key=f"cb-tkt-{idempotency_key}",
                metadata={"via_human_channel": HumanChannelType.CALLBACK_REQUEST.value, "is_safety_urgent": is_safety_urgent},
            )
            linked_ticket_obj, _ = await self._tickets.create_ticket(
                verified, t_req, correlation_id=correlation_id
            )
            linked_ticket_id = linked_ticket_obj.id

        norm_surface = validate_safe_id((source_surface or "CUSTOMER_CARE").strip().upper(), "source_surface")[:40]
        now_iso = now_dt.isoformat()
        sla_due_iso = (now_dt + timedelta(seconds=600 if is_safety_urgent else cb_cfg.sla_target_seconds)).isoformat()
        cb_id = "cb_" + uuid.uuid4().hex[:14]
        cb_num = f"CB-{now_dt.strftime('%Y%m%d')}-{uuid.uuid4().hex[:6].upper()}"
        eff_priority = Priority.P0 if is_safety_urgent else priority
        eff_domain = DomainCategory.FOOD_SAFETY if is_safety_urgent else domain_category

        phash = canonical_json_hash(
            {
                "customer_id": verified.actor_id,
                "contact_ref": norm_contact_ref,
                "ticket_id": linked_ticket_id,
                "chat_session_id": chat_session_id,
                "preferred_window_start": win_st,
                "preferred_window_end": win_en,
                "preferred_slot_id": slot_id,
                "customer_timezone": customer_timezone,
                "is_safety_urgent": is_safety_urgent,
                "issue_summary": issue_summary or "",
                "enquiry_only": enquiry_only or not create_ticket,
            }
        )
        cb = CallbackRequest(
            id=cb_id,
            callback_number=cb_num,
            customer_id=verified.actor_id,
            session_epoch=verified.session_epoch,
            contact_ref=norm_contact_ref,
            contact_masked=contact_masked,
            status=CallbackStatus.REQUESTED,
            ticket_id=linked_ticket_id,
            chat_session_id=chat_session_id,
            domain_category=eff_domain,
            priority=eff_priority,
            is_safety_urgent=is_safety_urgent,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            preferred_slot_id=slot_id,
            preferred_slot_code=slot_code,
            customer_timezone=customer_timezone,
            issue_summary=issue_summary,
            explicit_consent_confirmed=True,
            assigned_queue_id=None,
            assigned_agent_id=None,
            attempt_count=0,
            last_attempt_outcome=None,
            sla_due_at=sla_due_iso,
            idempotency_key=idempotency_key,
            payload_hash=phash,
            source_surface=norm_surface,
            next_action="ESCALATE_SAFETY" if (is_safety_urgent and not linked_ticket_id) else "DIAL",
            row_version=1,
            created_at=now_iso,
            updated_at=now_iso,
        )
        hist = CallbackHistoryEntry(
            id="cbev_" + uuid.uuid4().hex[:14],
            callback_id=cb_id,
            event_type="CREATED",
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            from_status=None,
            to_status=CallbackStatus.REQUESTED.value,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            notes_sanitized=f"contact={contact_masked}; safety_urgent={is_safety_urgent}",
            occurred_at=now_iso,
        )
        corr = correlation_id or uuid.uuid4().hex
        audit = build_audit_entry(
            principal=verified,
            action="CALLBACK_REQUESTED",
            entity_type="CALLBACK_REQUEST",
            entity_id=cb_id,
            correlation_id=corr,
            ticket_id=linked_ticket_id,
            diff={"callback_number": cb_num, "contact_masked": contact_masked, "safety_urgent": is_safety_urgent, "preferred_slot_id": slot_id},
        )
        outbox = {
            "id": uuid.uuid4().hex,
            "aggregate_type": "CALLBACK_REQUEST",
            "aggregate_id": cb_id,
            "event_type": "CALLBACK_REQUESTED",
            "dedupe_key": f"CB_REQ:{cb_id}",
            "correlation_id": corr,
            "payload": {"callback_id": cb_id, "ticket_id": linked_ticket_id, "safety_urgent": is_safety_urgent},
            "created_at": now_iso,
        }
        stored, created = await self.repo.create_or_get_callback(
            cb, hist, slot_capacity_limit=cap_limit, audit_entry=audit, outbox_entry=outbox
        )
        return stored, created, linked_ticket_obj

    async def _resolve_default_cat_id(self, preferred_domain: str) -> str:
        cat_svc = getattr(self._tickets, "category_service", None)
        if cat_svc is not None and hasattr(cat_svc, "repository"):
            cats = await cat_svc.repository.list_categories(active_only=True)
            for c in cats:
                if preferred_domain == "FOOD_SAFETY" and getattr(c, "is_safety_critical", False):
                    return c.id
            for c in cats:
                dc = getattr(c, "domain_category", None)
                if dc is not None and dc.value == preferred_domain:
                    return c.id
            if cats:
                return cats[0].id
        return "cat-general"

    async def get_customer_callback(
        self, principal: Optional[SupportPrincipal], callback_id: str
    ) -> Tuple[CallbackRequest, List[CallbackHistoryEntry]]:
        validate_safe_id(callback_id, "callback_id")
        cb = await self.repo.get_callback(callback_id)
        self._require_customer_callback_access(principal, cb)
        assert cb is not None
        hist = await self.repo.list_callback_history(callback_id)
        return cb, hist

    async def list_customer_verified_contacts(
        self,
        principal: Optional[SupportPrincipal],
        *,
        expected_session_epoch: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_customer(principal, expected_session_epoch=expected_session_epoch)
        contacts = await self._identity.list_verified_contacts(verified.actor_id)
        return {"items": contacts, "canonical_verified": True}

    async def list_customer_callbacks(
        self, principal: Optional[SupportPrincipal], *, status: Optional[str] = None, limit: int = 50
    ) -> List[CallbackRequest]:
        verified = require_customer(principal)
        return await self.repo.list_callbacks(customer_id=verified.actor_id, status=status, limit=limit)

    async def reschedule_customer_callback(
        self,
        principal: Optional[SupportPrincipal],
        callback_id: str,
        *,
        preferred_window_start: Optional[str] = None,
        preferred_window_end: Optional[str] = None,
        preferred_slot_id: Optional[str] = None,
        customer_timezone: str = "Asia/Kolkata",
        expected_row_version: int,
        reason: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> CallbackRequest:
        validate_safe_id(callback_id, "callback_id")
        cb = await self.repo.get_callback(callback_id)
        verified = self._require_customer_callback_access(principal, cb)
        assert cb is not None
        if cb.status in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}:
            raise ConcurrencyConflictError(f"Cannot reschedule callback in {cb.status.value} state")
        cb_cfg = await self.repo.get_channel_config(HumanChannelType.CALLBACK_REQUEST.value)
        if cb_cfg is None or not cb_cfg.enabled:
            raise ConcurrencyConflictError("Callback request channel is currently disabled")
        now_dt = self._now_dt()
        win_st, win_en, slot_id, slot_code, cap_limit = await self._resolve_slot_or_window(
            cb_cfg,
            preferred_slot_id=preferred_slot_id,
            start_iso=preferred_window_start,
            end_iso=preferred_window_end,
            tz_name=customer_timezone,
            now_dt=now_dt,
            allow_any_available=True,
            exclude_callback_id=cb.id,
        )
        if win_st is None or win_en is None:
            raise ValidationError("Reschedule requires preferred_slot_id or preferred_window_start/preferred_window_end")
        now_iso = now_dt.isoformat()
        new_status = CallbackStatus.SCHEDULED.value if cb.status in {CallbackStatus.ASSIGNED, CallbackStatus.SCHEDULED} else cb.status.value
        hist = CallbackHistoryEntry(
            id="cbev_" + uuid.uuid4().hex[:14],
            callback_id=cb.id,
            event_type="RESCHEDULED",
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            from_status=cb.status.value,
            to_status=new_status,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            notes_sanitized=reason[:300] if reason else "Customer updated preferred callback window",
            occurred_at=now_iso,
        )
        return await self.repo.update_callback(
            cb.id,
            expected_row_version=expected_row_version,
            status=new_status,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            preferred_slot_id=slot_id,
            preferred_slot_code=slot_code,
            slot_capacity_limit=cap_limit,
            customer_timezone=customer_timezone,
            updated_at=now_iso,
            history_entry=hist,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CALLBACK_RESCHEDULED",
                entity_type="CALLBACK_REQUEST",
                entity_id=cb.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                ticket_id=cb.ticket_id,
                diff={"window_start": win_st, "window_end": win_en, "preferred_slot_id": slot_id},
            ),
        )

    async def cancel_customer_callback(
        self,
        principal: Optional[SupportPrincipal],
        callback_id: str,
        *,
        expected_row_version: int,
        reason: str = "Cancelled by customer",
        correlation_id: Optional[str] = None,
    ) -> CallbackRequest:
        validate_safe_id(callback_id, "callback_id")
        cb = await self.repo.get_callback(callback_id)
        verified = self._require_customer_callback_access(principal, cb)
        assert cb is not None
        if cb.status == CallbackStatus.CANCELLED:
            return cb
        if cb.status == CallbackStatus.COMPLETED:
            raise ConcurrencyConflictError("Completed callback cannot be cancelled")
        now_iso = self._now_dt().isoformat()
        hist = CallbackHistoryEntry(
            id="cbev_" + uuid.uuid4().hex[:14],
            callback_id=cb.id,
            event_type="CANCELLED",
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            from_status=cb.status.value,
            to_status=CallbackStatus.CANCELLED.value,
            notes_sanitized=reason[:300],
            occurred_at=now_iso,
        )
        # Note: ticket_id status stays strictly untouched & independent!
        return await self.repo.update_callback(
            cb.id,
            expected_row_version=expected_row_version,
            status=CallbackStatus.CANCELLED.value,
            cancelled_at=now_iso,
            cancel_reason=reason[:300],
            updated_at=now_iso,
            history_entry=hist,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CALLBACK_CANCELLED",
                entity_type="CALLBACK_REQUEST",
                entity_id=cb.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                ticket_id=cb.ticket_id,
                diff={"reason": reason[:120]},
            ),
        )

    # ------------------------------------------------------------------
    # Admin Configuration, Assignment & Callback Attempts
    # ------------------------------------------------------------------
    async def list_admin_channel_configs(
        self, principal: Optional[SupportPrincipal]
    ) -> List[HumanSupportChannelConfig]:
        verified = require_human_principal(principal)
        require_roles(verified, INTERNAL_AGENT_ROLES)
        if verified.partner_ids or "PARTICIPANT_SCOPED" in verified.team_scopes:
            raise AuthorizationDeniedError("Partner-scoped actors cannot view global human channel config")
        return await self.repo.list_channel_configs()

    async def update_channel_config(
        self,
        principal: Optional[SupportPrincipal],
        channel_type: str,
        *,
        enabled: bool,
        operating_timezone: str,
        operating_hours: Dict[str, Any],
        holidays: Tuple[str, ...] = (),
        callback_windows: Optional[Tuple[Dict[str, Any], ...]] = None,
        sla_target_seconds: int = 1800,
        max_attempts: int = 3,
        expected_row_version: Optional[int] = None,
        correlation_id: Optional[str] = None,
    ) -> HumanSupportChannelConfig:
        verified = require_human_principal(principal)
        require_roles(verified, CHANNEL_CONFIG_ROLES)
        if verified.partner_ids:
            raise AuthorizationDeniedError("Partner-scoped actors cannot alter platform human channels")
        try:
            ctype = HumanChannelType(channel_type.strip().upper())
        except ValueError as exc:
            raise ValidationError(f"Unsupported channel_type '{channel_type}'") from exc
        validate_operating_hours(operating_hours)
        existing = await self.repo.get_channel_config(ctype.value)
        norm_windows = (
            validate_callback_windows(callback_windows)
            if callback_windows is not None
            else (existing.callback_windows if existing is not None else DEFAULT_CALLBACK_WINDOWS)
        )
        now_iso = self._now_dt().isoformat()
        cfg = HumanSupportChannelConfig(
            channel_type=ctype,
            enabled=enabled,
            operating_timezone=operating_timezone,
            operating_hours=operating_hours,
            holidays=holidays,
            callback_windows=norm_windows,
            sla_target_seconds=sla_target_seconds,
            max_attempts=max_attempts,
            updated_by=verified.actor_id,
            updated_at=now_iso,
        )
        return await self.repo.upsert_channel_config(
            cfg,
            expected_row_version=expected_row_version,
            audit_entry=build_audit_entry(
                principal=verified,
                action="HUMAN_CHANNEL_CONFIG_UPDATED",
                entity_type="HUMAN_CHANNEL_CONFIG",
                entity_id=ctype.value,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"enabled": enabled, "sla_target_seconds": sla_target_seconds, "operating_timezone": operating_timezone},
            ),
        )

    async def list_admin_callbacks(
        self,
        principal: Optional[SupportPrincipal],
        *,
        status: Optional[str] = None,
        ticket_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        limit: int = 50,
    ) -> List[CallbackRequest]:
        self._require_internal_callback_reader(principal)
        return await self.repo.list_callbacks(
            status=status,
            ticket_id=ticket_id,
            assigned_agent_id=assigned_agent_id,
            limit=limit,
        )

    async def search_admin_callbacks(
        self,
        principal: Optional[SupportPrincipal],
        *,
        view: str = "ALL_OPEN",
        status: Optional[str] = None,
        priority: Optional[str] = None,
        domain_category: Optional[str] = None,
        source_surface: Optional[str] = None,
        assigned_queue_id: Optional[str] = None,
        assigned_team_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        slot_code: Optional[str] = None,
        preferred_date: Optional[str] = None,
        is_safety_urgent: Optional[bool] = None,
        has_ticket: Optional[bool] = None,
        ticket_id: Optional[str] = None,
        q: Optional[str] = None,
        sort_by: str = "URGENCY_SLA",
        limit: int = 50,
        offset: int = 0,
    ) -> Dict[str, Any]:
        verified = self._require_internal_callback_reader(principal)
        cb_cfg = await self.repo.get_channel_config(HumanChannelType.CALLBACK_REQUEST.value)
        max_att = cb_cfg.max_attempts if cb_cfg is not None else 3
        tz_name = cb_cfg.operating_timezone if cb_cfg is not None else "Asia/Kolkata"
        if ticket_id is not None:
            validate_safe_id(ticket_id, "ticket_id")
        res = await self.repo.search_admin_callbacks(
            actor_id=verified.actor_id,
            view=view,
            status=status,
            priority=priority,
            domain_category=domain_category,
            source_surface=source_surface,
            assigned_queue_id=assigned_queue_id,
            assigned_team_id=assigned_team_id,
            assigned_agent_id=assigned_agent_id,
            slot_code=slot_code,
            preferred_date=preferred_date,
            is_safety_urgent=is_safety_urgent,
            has_ticket=has_ticket,
            ticket_id=ticket_id,
            q=q,
            sort_by=sort_by,
            limit=limit,
            offset=offset,
            now_utc=self._now_dt(),
            max_attempts_default=max_att,
            tz_name=tz_name,
        )
        res["cb_cfg"] = cb_cfg
        return res

    async def get_admin_callback_detail(
        self,
        principal: Optional[SupportPrincipal],
        callback_id: str,
    ) -> Tuple[CallbackRequest, List[CallbackHistoryEntry], Optional[Any], Optional[HumanSupportChannelConfig]]:
        self._require_internal_callback_reader(principal)
        validate_safe_id(callback_id, "callback_id")
        cb = await self.repo.get_callback(callback_id)
        if cb is None:
            raise EntityNotFoundError("Callback request not found")
        hist = await self.repo.list_callback_history(callback_id)
        linked_ticket = await self._tickets.repository.get_ticket(cb.ticket_id) if cb.ticket_id else None
        cb_cfg = await self.repo.get_channel_config(HumanChannelType.CALLBACK_REQUEST.value)
        return cb, hist, linked_ticket, cb_cfg

    async def reveal_authorized_contact(
        self,
        principal: Optional[SupportPrincipal],
        callback_id: str,
        *,
        reason: str,
        correlation_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = self._require_internal_callback_operator(principal)
        clean_reason = validate_non_empty_text(reason, "reason", max_len=240)
        if len(clean_reason) < 5:
            raise ValidationError("Explicit operational reason (>=5 chars) is required to view contact details")
        validate_safe_id(callback_id, "callback_id")
        cb = await self.repo.get_callback(callback_id)
        if cb is None:
            raise EntityNotFoundError("Callback request not found")
        resolved_phone: Optional[str] = None
        resolver = getattr(self._identity, "resolve_contact_for_authorized_agent", None)
        if callable(resolver):
            resolved_phone = await resolver(cb.customer_id, cb.contact_ref)
        now_iso = self._now_dt().isoformat()
        corr = correlation_id or uuid.uuid4().hex
        hist = CallbackHistoryEntry(
            id="cbev_" + uuid.uuid4().hex[:14],
            callback_id=cb.id,
            event_type="CONTACT_REVEALED",
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            from_status=cb.status.value,
            to_status=cb.status.value,
            call_mode="MANUAL_TEL" if resolved_phone else "CONTACT_REF_LOOKUP",
            notes_sanitized=f"reason={clean_reason[:180]}",
            occurred_at=now_iso,
        )
        audit = build_audit_entry(
            principal=verified,
            action="CALLBACK_CONTACT_REVEALED",
            entity_type="CALLBACK_REQUEST",
            entity_id=cb.id,
            correlation_id=corr,
            ticket_id=cb.ticket_id,
            diff={"reason": clean_reason[:120], "tel_available": bool(resolved_phone)},
        )
        await self.repo.append_callback_audit_event(hist, audit)
        return {
            "callback_id": cb.id,
            "contact_ref": cb.contact_ref,
            "contact_masked": cb.contact_masked,
            "phone_e164": resolved_phone,
            "tel_uri": f"tel:{resolved_phone}" if resolved_phone else None,
            "manual_dial_only": True,
            "automated_dialer_enabled": False,
            "audited": True,
        }

    async def assign_callback(
        self,
        principal: Optional[SupportPrincipal],
        callback_id: str,
        *,
        assigned_agent_id: str,
        assigned_queue_id: Optional[str] = None,
        assigned_team_id: Optional[str] = None,
        assignment_reason: Optional[str] = None,
        next_action: Optional[str] = None,
        scheduled_window_start: Optional[str] = None,
        scheduled_window_end: Optional[str] = None,
        scheduled_slot_id: Optional[str] = None,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> CallbackRequest:
        verified = self._require_internal_callback_operator(principal)
        validate_safe_id(callback_id, "callback_id")
        validate_safe_id(assigned_agent_id, "assigned_agent_id")
        cb = await self.repo.get_callback(callback_id)
        if cb is None:
            raise EntityNotFoundError("Callback request not found")
        is_self_claim = cb.assigned_agent_id is None and assigned_agent_id == verified.actor_id
        if verified.role not in CALLBACK_ASSIGN_ROLES and not is_self_claim:
            raise AuthorizationDeniedError(
                "Only Supervisors or Admins can assign/reassign callbacks to other agents"
            )
        is_reassignment = cb.assigned_agent_id is not None and cb.assigned_agent_id != assigned_agent_id
        if is_reassignment and (not assignment_reason or len(assignment_reason.strip()) < 3):
            raise ValidationError("Reassignment reason (>=3 chars) is required when changing callback owner")
        if cb.status in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}:
            raise ConcurrencyConflictError(f"Cannot assign callback in {cb.status.value} state")
        if assigned_team_id is not None:
            validate_safe_id(assigned_team_id, "assigned_team_id")
        if self._actors is not None:
            ok = await self._actors.validate_assignee(
                assigned_agent_id, assigned_queue_id or "default", None
            )
            if not ok:
                raise AuthorizationDeniedError("Assignee agent is not authorized or inactive")
        cb_cfg = await self.repo.get_channel_config(HumanChannelType.CALLBACK_REQUEST.value)
        now_dt = self._now_dt()
        if cb_cfg is not None:
            win_st, win_en, sched_sid, sched_code, cap_limit = await self._resolve_slot_or_window(
                cb_cfg,
                preferred_slot_id=scheduled_slot_id,
                start_iso=scheduled_window_start,
                end_iso=scheduled_window_end,
                tz_name=cb.customer_timezone,
                now_dt=now_dt,
                allow_any_available=False,
                exclude_callback_id=cb.id,
            )
        else:
            win_st, win_en = self._validate_window(
                scheduled_window_start, scheduled_window_end, cb.customer_timezone
            )
            sched_sid, sched_code, cap_limit = None, None, None
        new_status = CallbackStatus.SCHEDULED.value if win_st else CallbackStatus.ASSIGNED.value
        now_iso = now_dt.isoformat()
        ev_type = "REASSIGNED" if is_reassignment else ("SCHEDULED" if win_st else "ASSIGNED")
        reason_clean = assignment_reason.strip()[:240] if assignment_reason else None
        hist = CallbackHistoryEntry(
            id="cbev_" + uuid.uuid4().hex[:14],
            callback_id=cb.id,
            event_type=ev_type,
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            from_status=cb.status.value,
            to_status=new_status,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            assigned_queue_id=assigned_queue_id or cb.assigned_queue_id,
            assigned_agent_id=assigned_agent_id,
            next_action=next_action or "DIAL",
            notes_sanitized=f"assigned_agent_id={assigned_agent_id}" + (f"; reason={reason_clean}" if reason_clean else ""),
            occurred_at=now_iso,
        )
        return await self.repo.update_callback(
            cb.id,
            expected_row_version=expected_row_version,
            status=new_status,
            assigned_queue_id=assigned_queue_id,
            assigned_agent_id=assigned_agent_id,
            assigned_team_id=assigned_team_id,
            assignment_reason=reason_clean,
            next_action=next_action or "DIAL",
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            scheduled_slot_id=sched_sid,
            scheduled_slot_code=sched_code,
            slot_capacity_limit=cap_limit,
            updated_at=now_iso,
            history_entry=hist,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CALLBACK_REASSIGNED" if is_reassignment else "CALLBACK_ASSIGNED",
                entity_type="CALLBACK_REQUEST",
                entity_id=cb.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                ticket_id=cb.ticket_id,
                diff={
                    "previous_agent_id": cb.assigned_agent_id,
                    "assigned_agent_id": assigned_agent_id,
                    "assigned_team_id": assigned_team_id,
                    "status": new_status,
                    "scheduled_slot_id": sched_sid,
                    "reason": reason_clean,
                },
            ),
        )

    async def bulk_assign_callbacks(
        self,
        principal: Optional[SupportPrincipal],
        *,
        items: List[Dict[str, Any]],
        assigned_agent_id: str,
        assigned_queue_id: Optional[str] = None,
        assigned_team_id: Optional[str] = None,
        reason: str,
        correlation_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_human_principal(principal)
        require_roles(verified, CALLBACK_ASSIGN_ROLES)
        if verified.partner_ids or "PARTICIPANT_SCOPED" in verified.team_scopes:
            raise AuthorizationDeniedError("Scoped partner/participant actors cannot bulk-assign callbacks")
        if not reason or len(reason.strip()) < 3:
            raise ValidationError("Audit reason (>=3 chars) is required for bulk callback assignment")
        if not items or len(items) > 100:
            raise ValidationError("Bulk callback assignment must include 1 to 100 callbacks")
        corr = correlation_id or uuid.uuid4().hex
        outcomes: List[Dict[str, Any]] = []
        succeeded = 0
        conflicts = 0
        failed = 0
        for entry in items:
            cid = str(entry.get("callback_id") or "")
            ver = int(entry.get("expected_row_version") or 0)
            try:
                upd = await self.assign_callback(
                    verified,
                    cid,
                    assigned_agent_id=assigned_agent_id,
                    assigned_queue_id=assigned_queue_id,
                    assigned_team_id=assigned_team_id,
                    assignment_reason=f"[BULK_ASSIGN] {reason.strip()}",
                    expected_row_version=ver,
                    correlation_id=corr,
                )
                outcomes.append({"callback_id": cid, "status": "SUCCESS", "new_row_version": upd.row_version})
                succeeded += 1
            except ConcurrencyConflictError as exc:
                outcomes.append({"callback_id": cid, "status": "CONFLICT", "message": exc.message})
                conflicts += 1
            except EntityNotFoundError as exc:
                outcomes.append({"callback_id": cid, "status": "NOT_FOUND", "message": exc.message})
                failed += 1
            except Exception as exc:
                outcomes.append({"callback_id": cid, "status": "INVALID", "message": str(exc)})
                failed += 1
        return {
            "correlation_id": corr,
            "requested": len(items),
            "succeeded": succeeded,
            "conflicts": conflicts,
            "failed": failed,
            "outcomes": outcomes,
        }

    async def _escalate_or_create_safety_ticket(
        self,
        verified: SupportPrincipal,
        *,
        customer_id: str,
        existing_ticket_id: Optional[str],
        reason: str,
        callback_id: str,
        correlation_id: str,
    ) -> Any:
        now_iso = self._now_dt().isoformat()
        cat_id = await self._resolve_default_cat_id("FOOD_SAFETY")
        safety_q_id: Optional[str] = None
        asgn_svc = self._assignments or getattr(self._tickets, "assignment_service", None)
        if asgn_svc is not None:
            for q in await asgn_svc.repo.list_queues():
                if getattr(q, "domain_category", None) == DomainCategory.FOOD_SAFETY or q.code == "FOOD_SAFETY":
                    safety_q_id = q.id
                    break

        existing = await self._tickets.repository.get_ticket(existing_ticket_id) if existing_ticket_id else None
        if existing is not None and existing.status.value != "CLOSED":
            target_t = existing
            if existing.priority != Priority.P0 or existing.domain_category != DomainCategory.FOOD_SAFETY:
                target_t = await self._tickets.repository.reclassify_ticket(
                    existing.id,
                    category_id=cat_id,
                    domain_category=DomainCategory.FOOD_SAFETY,
                    priority=Priority.P0,
                    severity=Severity.CRITICAL,
                    expected_row_version=existing.row_version,
                    updated_at=now_iso,
                    audit_entry=build_audit_entry(
                        principal=verified,
                        action="CALLBACK_P0_SAFETY_ESCALATED",
                        entity_type="TICKET",
                        entity_id=existing.id,
                        ticket_id=existing.id,
                        correlation_id=correlation_id,
                        diff={"callback_id": callback_id, "previous_priority": existing.priority.value, "new_priority": "P0", "reason": reason[:240]},
                    ),
                )
            if safety_q_id and target_t.assigned_queue_id != safety_q_id and asgn_svc is not None:
                await asgn_svc.assign_ticket(
                    verified,
                    target_t.id,
                    queue_id=safety_q_id,
                    agent_id=None,
                    expected_row_version=target_t.row_version,
                    assignment_type="AUTO_SAFETY_CALLBACK",
                    reason="P0 safety escalation during customer callback",
                )
                target_t = await self._tickets.repository.get_ticket(target_t.id) or target_t
            return target_t

        t_req = TicketCreateRequest(
            customer_id=customer_id,
            category_id=cat_id,
            domain_category=DomainCategory.FOOD_SAFETY,
            subject=f"P0 Safety Callback Escalation: {reason[:120]}",
            description=reason[:4000],
            source_channel=SourceChannel.AGENT_PHONE,
            priority=Priority.P0,
            severity=Severity.CRITICAL,
            idempotency_key=f"cb-p0-{callback_id}-{uuid.uuid4().hex[:8]}",
            metadata={"via_callback_id": callback_id, "p0_safety_escalated": True},
        )
        new_t, _ = await self._tickets.create_ticket(verified, t_req, correlation_id=correlation_id)
        if safety_q_id and new_t.assigned_queue_id != safety_q_id and asgn_svc is not None:
            await asgn_svc.assign_ticket(
                verified,
                new_t.id,
                queue_id=safety_q_id,
                agent_id=None,
                expected_row_version=new_t.row_version,
                assignment_type="AUTO_SAFETY_CALLBACK",
                reason="P0 safety escalation during customer callback",
            )
            new_t = await self._tickets.repository.get_ticket(new_t.id) or new_t
        return new_t

    async def link_or_create_ticket_from_callback(
        self,
        principal: Optional[SupportPrincipal],
        callback_id: str,
        *,
        mode: str,
        ticket_id: Optional[str] = None,
        subject: Optional[str] = None,
        description: Optional[str] = None,
        domain_category: DomainCategory = DomainCategory.GENERAL,
        priority: Priority = Priority.P2,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> Tuple[CallbackRequest, Any]:
        verified = self._require_internal_callback_operator(principal)
        validate_safe_id(callback_id, "callback_id")
        cb = await self.repo.get_callback(callback_id)
        if cb is None:
            raise EntityNotFoundError("Callback request not found")
        corr = correlation_id or uuid.uuid4().hex
        now_iso = self._now_dt().isoformat()
        mode_norm = (mode or "LINK_EXISTING").strip().upper()
        target_ticket: Any = None
        new_prio: Optional[str] = None
        new_dom: Optional[str] = None
        new_safety: Optional[bool] = None
        ev_type = "TICKET_LINKED"
        action_name = "CALLBACK_TICKET_LINKED"
        next_act = "LINK_TICKET"

        if mode_norm == "LINK_EXISTING":
            if not ticket_id:
                raise ValidationError("ticket_id is required when mode=LINK_EXISTING")
            validate_safe_id(ticket_id, "ticket_id")
            target_ticket = await self._tickets.repository.get_ticket(ticket_id)
            if target_ticket is None:
                raise EntityNotFoundError("Ticket not found")
            if target_ticket.customer_id != cb.customer_id:
                raise OwnershipMismatchError("Cannot link callback to a ticket belonging to another customer")
        elif mode_norm == "CREATE_TICKET":
            cat_id = await self._resolve_default_cat_id(domain_category.value)
            t_req = TicketCreateRequest(
                customer_id=cb.customer_id,
                category_id=cat_id,
                domain_category=domain_category,
                subject=(subject or cb.issue_summary or f"Follow-up from {cb.callback_number}")[:255],
                description=(description or cb.issue_summary or "Follow-up ticket created during callback handling")[:4000],
                source_channel=SourceChannel.AGENT_PHONE,
                priority=priority,
                severity=Severity.HIGH if priority in {Priority.P0, Priority.P1} else Severity.MEDIUM,
                idempotency_key=f"cb-link-create-{cb.id}-{cb.row_version}",
                metadata={"via_callback_id": cb.id},
            )
            target_ticket, _ = await self._tickets.create_ticket(verified, t_req, correlation_id=corr)
            ev_type = "FOLLOW_UP_TICKET_CREATED"
            action_name = "CALLBACK_FOLLOW_UP_TICKET_CREATED"
        elif mode_norm == "ESCALATE_SAFETY":
            reason_txt = (description or subject or cb.issue_summary or "Safety signal reported during customer callback").strip()
            target_ticket = await self._escalate_or_create_safety_ticket(
                verified,
                customer_id=cb.customer_id,
                existing_ticket_id=cb.ticket_id,
                reason=reason_txt,
                callback_id=cb.id,
                correlation_id=corr,
            )
            new_prio = Priority.P0.value
            new_dom = DomainCategory.FOOD_SAFETY.value
            new_safety = True
            ev_type = "SAFETY_ESCALATED"
            action_name = "CALLBACK_SAFETY_ESCALATED"
            next_act = "ESCALATE_SAFETY"
        else:
            raise ValidationError(f"Unsupported ticket link mode '{mode}'")

        hist = CallbackHistoryEntry(
            id="cbev_" + uuid.uuid4().hex[:14],
            callback_id=cb.id,
            event_type=ev_type,
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            from_status=cb.status.value,
            to_status=cb.status.value,
            linked_ticket_id=target_ticket.id,
            next_action=next_act,
            notes_sanitized=f"linked_ticket_id={target_ticket.id}; mode={mode_norm}",
            occurred_at=now_iso,
        )
        upd_cb = await self.repo.update_callback(
            cb.id,
            expected_row_version=expected_row_version,
            ticket_id=target_ticket.id,
            priority=new_prio,
            domain_category=new_dom,
            is_safety_urgent=new_safety,
            next_action=next_act,
            enquiry_closed_without_ticket=False,
            updated_at=now_iso,
            history_entry=hist,
            audit_entry=build_audit_entry(
                principal=verified,
                action=action_name,
                entity_type="CALLBACK_REQUEST",
                entity_id=cb.id,
                correlation_id=corr,
                ticket_id=target_ticket.id,
                diff={"mode": mode_norm, "linked_ticket_id": target_ticket.id, "safety_urgent": bool(new_safety)},
            ),
        )
        return upd_cb, target_ticket

    async def list_callbacks_for_ticket(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> List[Dict[str, Any]]:
        verified = require_human_principal(principal)
        validate_safe_id(ticket_id, "ticket_id")
        if verified.role in INTERNAL_AGENT_ROLES and (verified.partner_ids or "PARTICIPANT_SCOPED" in verified.team_scopes):
            return []
        if verified.role.value in {"PARTNER_ADMIN", "PARTNER_AGENT"}:
            return []
        t = await self._tickets.repository.get_ticket(ticket_id)
        if t is None:
            return []
        if verified.role == SupportRole.CUSTOMER and t.customer_id != verified.actor_id:
            return []
        pairs = await self.repo.list_callbacks_by_ticket(ticket_id, include_history=True)
        now_dt = self._now_dt()
        out: List[Dict[str, Any]] = []
        for cb, hist in pairs:
            flags = compute_callback_operational_flags(cb, now_dt)
            row_dict: Dict[str, Any] = {
                "id": cb.id,
                "callback_number": cb.callback_number,
                "status": cb.status.value,
                "priority": cb.priority.value,
                "domain_category": cb.domain_category.value,
                "is_safety_urgent": cb.is_safety_urgent,
                "attempt_count": cb.attempt_count,
                "last_attempt_outcome": cb.last_attempt_outcome,
                "preferred_window_start": cb.preferred_window_start,
                "preferred_window_end": cb.preferred_window_end,
                "scheduled_slot_code": cb.scheduled_slot_code or cb.preferred_slot_code,
                "sla_due_at": cb.sla_due_at,
                "is_overdue": flags["is_overdue"],
                "next_action": flags["derived_next_action"],
                "created_at": cb.created_at,
                "updated_at": cb.updated_at,
                "completed_at": cb.completed_at,
                "cancelled_at": cb.cancelled_at,
            }
            if verified.role != SupportRole.CUSTOMER:
                row_dict["assigned_agent_id"] = cb.assigned_agent_id
                row_dict["assigned_queue_id"] = cb.assigned_queue_id
                row_dict["contact_masked"] = cb.contact_masked
                row_dict["attempts"] = [
                    {
                        "id": h.id,
                        "event_type": h.event_type,
                        "attempt_number": h.attempt_number,
                        "attempt_outcome": h.attempt_outcome.value if h.attempt_outcome else None,
                        "duration_seconds": h.duration_seconds,
                        "disposition": h.disposition,
                        "notes_sanitized": h.notes_sanitized,
                        "occurred_at": h.occurred_at,
                    }
                    for h in hist
                ]
            else:
                # Customers only see safe non-internal attempt count/status milestones
                row_dict["attempts"] = [
                    {
                        "event_type": h.event_type,
                        "attempt_number": h.attempt_number,
                        "attempt_outcome": h.attempt_outcome.value if h.attempt_outcome else None,
                        "occurred_at": h.occurred_at,
                    }
                    for h in hist
                    if h.event_type != "CONTACT_REVEALED"
                ]
            out.append(row_dict)
        return out

    async def record_callback_attempt(
        self,
        principal: Optional[SupportPrincipal],
        callback_id: str,
        *,
        outcome: CallbackAttemptOutcome,
        notes: Optional[str] = None,
        duration_seconds: Optional[int] = None,
        disposition: Optional[str] = None,
        next_action: Optional[str] = None,
        call_mode: Optional[str] = None,
        close_as_enquiry: bool = False,
        link_ticket_id: Optional[str] = None,
        create_follow_up_ticket: bool = False,
        follow_up_subject: Optional[str] = None,
        escalate_to_safety: bool = False,
        next_window_start: Optional[str] = None,
        next_window_end: Optional[str] = None,
        next_slot_id: Optional[str] = None,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> CallbackRequest:
        verified = self._require_internal_callback_operator(principal)
        validate_safe_id(callback_id, "callback_id")
        if outcome == CallbackAttemptOutcome.OTHER and (not notes or len(notes.strip()) < 5):
            raise ValidationError("Explanation notes (>=5 chars) are required when outcome is OTHER")
        if duration_seconds is not None and (duration_seconds < 0 or duration_seconds > 86400):
            raise ValidationError("duration_seconds must be between 0 and 86400")
        cb = await self.repo.get_callback(callback_id)
        if cb is None:
            raise EntityNotFoundError("Callback request not found")
        if cb.status in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}:
            raise ConcurrencyConflictError(f"Callback is already finalized in {cb.status.value} state")
        cb_cfg = await self.repo.get_channel_config(HumanChannelType.CALLBACK_REQUEST.value)
        max_attempts = cb_cfg.max_attempts if cb_cfg is not None else 3
        if cb.attempt_count >= max_attempts:
            raise ConcurrencyConflictError(f"Maximum callback attempts ({max_attempts}) reached")

        now_dt = self._now_dt()
        is_urgent_call = cb.is_safety_urgent or escalate_to_safety
        if (
            cb_cfg is not None
            and not is_urgent_call
            and not is_within_operating_hours(
                now_dt,
                tz_name=cb_cfg.operating_timezone,
                operating_hours=cb_cfg.operating_hours,
                holidays=cb_cfg.holidays,
            )
        ):
            raise ValidationError("Normal callback execution is restricted to configured operating hours")

        if cb_cfg is not None and (next_slot_id is not None or next_window_start is not None or next_window_end is not None):
            win_st, win_en, sched_sid, sched_code, cap_limit = await self._resolve_slot_or_window(
                cb_cfg,
                preferred_slot_id=next_slot_id,
                start_iso=next_window_start,
                end_iso=next_window_end,
                tz_name=cb.customer_timezone,
                now_dt=now_dt,
                allow_any_available=False,
                exclude_callback_id=cb.id,
            )
        else:
            win_st, win_en = self._validate_window(next_window_start, next_window_end, cb.customer_timezone)
            sched_sid, sched_code, cap_limit = None, None, None

        now_iso = now_dt.isoformat()
        corr = correlation_id or uuid.uuid4().hex
        next_attempt_num = cb.attempt_count + 1
        eff_ticket_id: Optional[str] = cb.ticket_id
        new_prio: Optional[str] = None
        new_dom: Optional[str] = None
        new_safety: Optional[bool] = None

        if escalate_to_safety:
            safety_t = await self._escalate_or_create_safety_ticket(
                verified,
                customer_id=cb.customer_id,
                existing_ticket_id=eff_ticket_id,
                reason=notes or cb.issue_summary or "Safety emergency reported during callback",
                callback_id=cb.id,
                correlation_id=corr,
            )
            eff_ticket_id = safety_t.id
            new_prio = Priority.P0.value
            new_dom = DomainCategory.FOOD_SAFETY.value
            new_safety = True
        elif link_ticket_id:
            validate_safe_id(link_ticket_id, "link_ticket_id")
            lt = await self._tickets.repository.get_ticket(link_ticket_id)
            if lt is None:
                raise EntityNotFoundError("Linked ticket not found")
            if lt.customer_id != cb.customer_id:
                raise OwnershipMismatchError("Cannot link callback to another customer's ticket")
            eff_ticket_id = lt.id
        elif create_follow_up_ticket and eff_ticket_id is None:
            cat_id = await self._resolve_default_cat_id(cb.domain_category.value)
            t_req = TicketCreateRequest(
                customer_id=cb.customer_id,
                category_id=cat_id,
                domain_category=cb.domain_category,
                subject=(follow_up_subject or cb.issue_summary or f"Callback Follow-up {cb.callback_number}")[:255],
                description=(notes or cb.issue_summary or "Follow-up ticket opened during customer callback")[:4000],
                source_channel=SourceChannel.AGENT_PHONE,
                priority=cb.priority,
                severity=Severity.HIGH if cb.priority in {Priority.P0, Priority.P1} else Severity.MEDIUM,
                idempotency_key=f"cb-att-tkt-{cb.id}-{next_attempt_num}",
                metadata={"via_callback_id": cb.id, "attempt_number": next_attempt_num},
            )
            created_t, _ = await self._tickets.create_ticket(verified, t_req, correlation_id=corr)
            eff_ticket_id = created_t.id

        if outcome in _TERMINAL_CALLBACK_OUTCOMES or (outcome in {CallbackAttemptOutcome.CONNECTED, CallbackAttemptOutcome.ANSWERED} and close_as_enquiry):
            new_status = CallbackStatus.COMPLETED.value
            comp_iso: Optional[str] = now_iso
            derived_next = next_action or "NONE"
            closed_no_tkt = eff_ticket_id is None
        elif win_st is not None:
            new_status = CallbackStatus.SCHEDULED.value
            comp_iso = None
            derived_next = next_action or "FOLLOW_UP_CALL"
            closed_no_tkt = None
        else:
            new_status = CallbackStatus.ATTEMPTED.value
            comp_iso = None
            derived_next = next_action or ("ESCALATE_SAFETY" if escalate_to_safety else "FOLLOW_UP_CALL")
            closed_no_tkt = None

        norm_mode = (call_mode or "MANUAL_LOG").strip().upper()[:32]
        norm_disp = (disposition or ("GENERAL_ENQUIRY_RESOLVED" if close_as_enquiry else outcome.value)).strip().upper()[:64]
        hist = CallbackHistoryEntry(
            id="cbev_" + uuid.uuid4().hex[:14],
            callback_id=cb.id,
            event_type="ATTEMPT_RECORDED",
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            from_status=cb.status.value,
            to_status=new_status,
            attempt_number=next_attempt_num,
            attempt_outcome=outcome,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            notes_sanitized=notes[:300] if notes else None,
            duration_seconds=duration_seconds,
            disposition=norm_disp,
            next_action=derived_next,
            call_mode=norm_mode,
            linked_ticket_id=eff_ticket_id if eff_ticket_id != cb.ticket_id else None,
            assigned_queue_id=cb.assigned_queue_id,
            assigned_agent_id=cb.assigned_agent_id,
            occurred_at=now_iso,
        )
        return await self.repo.update_callback(
            cb.id,
            expected_row_version=expected_row_version,
            status=new_status,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            scheduled_slot_id=sched_sid,
            scheduled_slot_code=sched_code,
            slot_capacity_limit=cap_limit,
            increment_attempt=True,
            last_attempt_outcome=outcome.value,
            ticket_id=eff_ticket_id if eff_ticket_id != cb.ticket_id else None,
            priority=new_prio,
            domain_category=new_dom,
            is_safety_urgent=new_safety,
            last_call_mode=norm_mode,
            last_duration_seconds=duration_seconds,
            last_disposition=norm_disp,
            next_action=derived_next,
            enquiry_closed_without_ticket=closed_no_tkt,
            completed_at=comp_iso,
            updated_at=now_iso,
            history_entry=hist,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CALLBACK_ATTEMPT_RECORDED",
                entity_type="CALLBACK_REQUEST",
                entity_id=cb.id,
                correlation_id=corr,
                ticket_id=eff_ticket_id,
                diff={
                    "attempt_number": next_attempt_num,
                    "outcome": outcome.value,
                    "to_status": new_status,
                    "disposition": norm_disp,
                    "call_mode": norm_mode,
                    "duration_seconds": duration_seconds,
                    "escalated_to_safety": escalate_to_safety,
                    "enquiry_closed_without_ticket": bool(closed_no_tkt),
                },
            ),
        )
