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
    validate_safe_id,
)
from customer_support.domain.phase4c_callbacks import (
    CallbackHistoryEntry,
    CallbackRequest,
    HumanSupportChannelConfig,
    is_within_operating_hours,
    mask_contact_display,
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
        identity_provider: Optional[CustomerIdentityProvider] = None,
        actor_provider: Optional[ActorAuthorizationProvider] = None,
        clock: Callable[[], datetime] = _utc_now,
    ) -> None:
        self.repo = repo
        self._tickets = ticket_service
        self._chat = chat_service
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
        channels: Dict[str, Any] = {}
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
                channels[cfg.channel_type.value] = {
                    "channel_type": cfg.channel_type.value,
                    "enabled": cfg.enabled,
                    "advertised": cfg.enabled,
                    "within_operating_hours": in_hours,
                    "operating_timezone": cfg.operating_timezone,
                    "operating_hours": cfg.operating_hours,
                    "sla_target_seconds": cfg.sla_target_seconds,
                    "preferred_window_is_advisory": True,
                    "confirmed_appointment_guaranteed": False,
                    "safety_bypass_available": True,
                }
        return {
            "customer_id": verified.actor_id,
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
    async def create_callback_request(
        self,
        principal: Optional[SupportPrincipal],
        *,
        contact_ref: str,
        contact_masked_hint: Optional[str] = None,
        explicit_consent_confirmed: bool,
        preferred_window_start: Optional[str] = None,
        preferred_window_end: Optional[str] = None,
        customer_timezone: str = "Asia/Kolkata",
        ticket_id: Optional[str] = None,
        chat_session_id: Optional[str] = None,
        domain_category: DomainCategory = DomainCategory.GENERAL,
        priority: Priority = Priority.P2,
        is_safety_urgent: bool = False,
        issue_summary: Optional[str] = None,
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

        win_st, win_en = self._validate_window(preferred_window_start, preferred_window_end, customer_timezone)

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
        elif linked_ticket_id is None:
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

        now_dt = self._now_dt()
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
                "customer_timezone": customer_timezone,
                "is_safety_urgent": is_safety_urgent,
                "issue_summary": issue_summary or "",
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
            diff={"callback_number": cb_num, "contact_masked": contact_masked, "safety_urgent": is_safety_urgent},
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
            cb, hist, audit_entry=audit, outbox_entry=outbox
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
        preferred_window_start: str,
        preferred_window_end: str,
        customer_timezone: str,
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
        win_st, win_en = self._validate_window(preferred_window_start, preferred_window_end, customer_timezone)
        now_iso = self._now_dt().isoformat()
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
                diff={"window_start": win_st, "window_end": win_en},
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
        now_iso = self._now_dt().isoformat()
        cfg = HumanSupportChannelConfig(
            channel_type=ctype,
            enabled=enabled,
            operating_timezone=operating_timezone,
            operating_hours=operating_hours,
            holidays=holidays,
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
                diff={"enabled": enabled, "sla_target_seconds": sla_target_seconds},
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
        verified = require_human_principal(principal)
        require_roles(verified, INTERNAL_AGENT_ROLES)
        if verified.partner_ids or "PARTICIPANT_SCOPED" in verified.team_scopes:
            raise AuthorizationDeniedError("Scoped partner/participant actors cannot list global customer callbacks")
        return await self.repo.list_callbacks(
            status=status,
            ticket_id=ticket_id,
            assigned_agent_id=assigned_agent_id,
            limit=limit,
        )

    async def assign_callback(
        self,
        principal: Optional[SupportPrincipal],
        callback_id: str,
        *,
        assigned_agent_id: str,
        assigned_queue_id: Optional[str] = None,
        scheduled_window_start: Optional[str] = None,
        scheduled_window_end: Optional[str] = None,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> CallbackRequest:
        verified = require_human_principal(principal)
        require_roles(verified, CALLBACK_ASSIGN_ROLES)
        if verified.partner_ids:
            raise AuthorizationDeniedError("Partner-scoped actors cannot assign platform callbacks")
        validate_safe_id(callback_id, "callback_id")
        validate_safe_id(assigned_agent_id, "assigned_agent_id")
        cb = await self.repo.get_callback(callback_id)
        if cb is None:
            raise EntityNotFoundError("Callback request not found")
        if cb.status in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}:
            raise ConcurrencyConflictError(f"Cannot assign callback in {cb.status.value} state")
        if self._actors is not None:
            ok = await self._actors.validate_assignee(
                assigned_agent_id, assigned_queue_id or "default", None
            )
            if not ok:
                raise AuthorizationDeniedError("Assignee agent is not authorized or inactive")
        win_st, win_en = self._validate_window(
            scheduled_window_start, scheduled_window_end, cb.customer_timezone
        )
        new_status = CallbackStatus.SCHEDULED.value if win_st else CallbackStatus.ASSIGNED.value
        now_iso = self._now_dt().isoformat()
        hist = CallbackHistoryEntry(
            id="cbev_" + uuid.uuid4().hex[:14],
            callback_id=cb.id,
            event_type="SCHEDULED" if win_st else "ASSIGNED",
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            from_status=cb.status.value,
            to_status=new_status,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            notes_sanitized=f"assigned_agent_id={assigned_agent_id}",
            occurred_at=now_iso,
        )
        return await self.repo.update_callback(
            cb.id,
            expected_row_version=expected_row_version,
            status=new_status,
            assigned_queue_id=assigned_queue_id,
            assigned_agent_id=assigned_agent_id,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            updated_at=now_iso,
            history_entry=hist,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CALLBACK_ASSIGNED",
                entity_type="CALLBACK_REQUEST",
                entity_id=cb.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                ticket_id=cb.ticket_id,
                diff={"assigned_agent_id": assigned_agent_id, "status": new_status},
            ),
        )

    async def record_callback_attempt(
        self,
        principal: Optional[SupportPrincipal],
        callback_id: str,
        *,
        outcome: CallbackAttemptOutcome,
        notes: Optional[str] = None,
        next_window_start: Optional[str] = None,
        next_window_end: Optional[str] = None,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> CallbackRequest:
        verified = require_human_principal(principal)
        require_roles(verified, INTERNAL_AGENT_ROLES)
        if verified.partner_ids or "PARTICIPANT_SCOPED" in verified.team_scopes:
            raise AuthorizationDeniedError("Partner/participant-scoped actors cannot log customer telephone callbacks")
        validate_safe_id(callback_id, "callback_id")
        cb = await self.repo.get_callback(callback_id)
        if cb is None:
            raise EntityNotFoundError("Callback request not found")
        if cb.status in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}:
            raise ConcurrencyConflictError(f"Callback is already finalized in {cb.status.value} state")
        cb_cfg = await self.repo.get_channel_config(HumanChannelType.CALLBACK_REQUEST.value)
        max_attempts = cb_cfg.max_attempts if cb_cfg is not None else 3
        if cb.attempt_count >= max_attempts:
            raise ConcurrencyConflictError(f"Maximum callback attempts ({max_attempts}) reached")

        win_st, win_en = self._validate_window(next_window_start, next_window_end, cb.customer_timezone)
        now_iso = self._now_dt().isoformat()
        next_attempt_num = cb.attempt_count + 1
        if outcome == CallbackAttemptOutcome.COMPLETED:
            new_status = CallbackStatus.COMPLETED.value
            comp_iso: Optional[str] = now_iso
        elif win_st is not None:
            new_status = CallbackStatus.SCHEDULED.value
            comp_iso = None
        else:
            new_status = CallbackStatus.ATTEMPTED.value
            comp_iso = None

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
            occurred_at=now_iso,
        )
        return await self.repo.update_callback(
            cb.id,
            expected_row_version=expected_row_version,
            status=new_status,
            preferred_window_start=win_st,
            preferred_window_end=win_en,
            increment_attempt=True,
            last_attempt_outcome=outcome.value,
            completed_at=comp_iso,
            updated_at=now_iso,
            history_entry=hist,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CALLBACK_ATTEMPT_RECORDED",
                entity_type="CALLBACK_REQUEST",
                entity_id=cb.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                ticket_id=cb.ticket_id,
                diff={"attempt_number": next_attempt_num, "outcome": outcome.value, "to_status": new_status},
            ),
        )
