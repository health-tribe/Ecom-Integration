"""Phase 3C Notification Templates, Independent Outbox Consumer, Retries/DLQ & Deep Links (Python 3.9)."""
from datetime import datetime, timedelta, timezone
import os
import re
import uuid
from typing import Any, Callable, Dict, List, Optional, Tuple

from customer_support.domain.enums import (
    MessageVisibility,
    NotificationChannel,
    NotificationDeliveryState,
    PrincipalType,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    ReferenceAdapterMisuseError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.phase3c_models import (
    NotificationDelivery,
    NotificationTemplate,
    render_safe_template,
    sanitize_notification_context,
    sign_deep_link_token,
    validate_safe_template,
    verify_deep_link_token,
)
from customer_support.integrations.contracts import (
    FailClosedNotificationDeliveryProvider,
    NotificationDeliveryProvider,
)
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import INTERNAL_AGENT_ROLES, PARTNER_ROLES, require_roles
from customer_support.persistence.phase2c_repositories import Phase2CRepository
from customer_support.persistence.phase3c_repositories import Phase3CRepository
from customer_support.persistence.repositories import TicketRepository


NOTIFICATION_OUTBOX_CONSUMER = "NOTIFICATION_DISPATCHER"
_TEST_DEEP_LINK_SECRET = b"ht-support-test-reference-deep-link-secret"
_SECRET_LEAK_RE = re.compile(r"(Bearer\s+\S+|shpat_\S+|password\S*|token=\S+)", re.IGNORECASE)
_EMAIL_LEAK_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")

TEMPLATE_ADMIN_ROLES = frozenset({
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.SUPER_ADMIN,
})

DELIVERY_REPLAY_ROLES = frozenset({
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.SUPER_ADMIN,
})

OUTBOX_EVENT_TO_TEMPLATE: Dict[str, Tuple[str, NotificationChannel, str, str]] = {
    # event_type -> (template_code, channel, recipient_kind, target_screen)
    "TICKET_CREATED": ("TKT_CREATED", NotificationChannel.IN_APP_PUSH, "CUSTOMER", "TICKET_DETAIL"),
    "TICKET_ASSIGNED": ("TKT_ASSIGNED", NotificationChannel.IN_APP, "AGENT", "ADMIN_TICKET_DETAIL"),
    "MESSAGE_POSTED": ("TKT_REPLY", NotificationChannel.IN_APP_PUSH, "CUSTOMER", "TICKET_THREAD"),
    "ATTACHMENT_CONFIRMED": ("EVIDENCE_RECEIVED", NotificationChannel.IN_APP, "AGENT", "TICKET_ATTACHMENTS"),
    "ATTACHMENT_SCAN_COMPLETED": ("EVIDENCE_SCANNED", NotificationChannel.IN_APP, "AGENT", "TICKET_ATTACHMENTS"),
    "support.partner_case.created": ("PARTNER_CASE_ALERT", NotificationChannel.PARTNER_EMAIL_LINK, "PARTNER", "PARTNER_CASE_DETAIL"),
    "support.partner_case.acknowledged": ("PARTNER_ACKED", NotificationChannel.IN_APP, "AGENT", "ADMIN_TICKET_DETAIL"),
    "SLA_WARNING": ("SLA_WARN_INTERNAL", NotificationChannel.IN_APP, "AGENT", "ADMIN_TICKET_SLAS"),
    "SLA_BREACHED": ("SLA_ESCALATION_ALERT", NotificationChannel.IN_APP, "AGENT", "ADMIN_TICKET_SLAS"),
    "SLA_ESCALATED": ("SLA_ESCALATION_ALERT", NotificationChannel.IN_APP, "AGENT", "ADMIN_TICKET_SLAS"),
    "RESOLUTION_ACTION_PROPOSED": ("APPROVAL_NEEDED", NotificationChannel.IN_APP, "SUPERVISOR", "ADMIN_APPROVAL_QUEUE"),
    "RESOLUTION_ACTION_APPROVED": ("APPROVAL_DECIDED", NotificationChannel.IN_APP, "AGENT", "ADMIN_RESOLUTION"),
    "RESOLUTION_ACTION_REJECTED": ("APPROVAL_DECIDED", NotificationChannel.IN_APP, "AGENT", "ADMIN_RESOLUTION"),
    "CANCELLATION_SUBMITTED": ("CANCEL_SUBMITTED", NotificationChannel.IN_APP_PUSH, "CUSTOMER", "TICKET_DETAIL"),
    "CANCELLATION_CONFIRMED": ("CANCEL_CONFIRMED", NotificationChannel.IN_APP_PUSH, "CUSTOMER", "TICKET_DETAIL"),
    "REFUND_COMPLETED": ("REFUND_CONFIRMED", NotificationChannel.IN_APP_PUSH, "CUSTOMER", "TICKET_DETAIL"),
    "TICKET_STATUS_CHANGED": ("TKT_STATUS_UPDATE", NotificationChannel.IN_APP_PUSH, "CUSTOMER", "TICKET_DETAIL"),
}


def _format_utc(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _parse_utc(raw: str) -> datetime:
    text = raw.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    return datetime.fromisoformat(text).astimezone(timezone.utc)


def _sanitize_error(exc: Exception) -> str:
    msg = f"{type(exc).__name__}: {exc}"
    msg = _SECRET_LEAK_RE.sub("[REDACTED]", msg)
    msg = _EMAIL_LEAK_RE.sub("[REDACTED_EMAIL]", msg)
    return msg[:300]


def _default_system_principal() -> SupportPrincipal:
    return SupportPrincipal(
        actor_id="notification-dispatcher",
        actor_type=PrincipalType.INTERNAL_SERVICE,
        role=SupportRole.INTERNAL_SERVICE,
    )


async def seed_reference_templates_for_tests(
    repo: Phase3CRepository,
    *,
    now_utc: str = "2026-12-16T12:00:00Z",
) -> None:
    """Seed reference notification templates across all 14+ lifecycle & financial triggers."""
    specs: List[Tuple[str, NotificationChannel, Optional[str], str]] = [
        ("TKT_CREATED", NotificationChannel.IN_APP_PUSH, "Support request {{ticket_number}} received", "We received your request {{ticket_number}}. Open: {{deep_link}}"),
        ("TKT_ASSIGNED", NotificationChannel.IN_APP, "Ticket {{ticket_number}} assigned", "Assigned ticket {{ticket_number}} (priority {{priority}})."),
        ("TKT_REPLY", NotificationChannel.IN_APP_PUSH, "New reply on {{ticket_number}}", "A new update was posted on {{ticket_number}}. View: {{deep_link}}"),
        ("EVIDENCE_RECEIVED", NotificationChannel.IN_APP, "Evidence uploaded on {{ticket_number}}", "Attachment uploaded for review ({{ticket_id}})."),
        ("EVIDENCE_SCANNED", NotificationChannel.IN_APP, "Evidence scan complete", "Attachment scan completed on {{ticket_id}}."),
        ("PARTNER_CASE_ALERT", NotificationChannel.PARTNER_EMAIL_LINK, "Partner action required ({{ticket_number}})", "Partner subcase {{partner_case_id}} requires review: {{deep_link}}"),
        ("PARTNER_ACKED", NotificationChannel.IN_APP, "Partner acknowledged {{partner_case_id}}", "Partner acknowledged subcase {{partner_case_id}} on {{ticket_number}}."),
        ("SLA_WARN_INTERNAL", NotificationChannel.IN_APP, "SLA warning on {{ticket_number}}", "SLA approaching breach on {{ticket_number}} ({{priority}})."),
        ("SLA_ESCALATION_ALERT", NotificationChannel.IN_APP, "SLA escalation on {{ticket_number}}", "SLA breached/escalated on {{ticket_number}}."),
        ("APPROVAL_NEEDED", NotificationChannel.IN_APP, "Approval needed ({{action_type}})", "Action requires maker-checker approval on {{ticket_number}}."),
        ("APPROVAL_DECIDED", NotificationChannel.IN_APP, "Approval decision recorded", "Approval decision recorded for {{ticket_number}}."),
        ("CANCEL_SUBMITTED", NotificationChannel.IN_APP_PUSH, "Cancellation update for {{ticket_number}}", "Cancellation request submitted. Track: {{deep_link}}"),
        ("CANCEL_CONFIRMED", NotificationChannel.IN_APP_PUSH, "Cancellation confirmed for {{ticket_number}}", "Cancellation confirmed. Details: {{deep_link}}"),
        ("REFUND_CONFIRMED", NotificationChannel.IN_APP_PUSH, "Refund confirmed for {{ticket_number}}", "Your refund update is available. View: {{deep_link}}"),
        ("TKT_STATUS_UPDATE", NotificationChannel.IN_APP_PUSH, "Update on {{ticket_number}}", "Status updated to {{status_label}}. Open: {{deep_link}}"),
        ("AUTOMATION_UPDATE", NotificationChannel.IN_APP, "Update on {{ticket_number}}", "Ticket {{ticket_number}} updated via workflow."),
    ]
    for idx, (code, chan, subj, body) in enumerate(specs, start=1):
        await repo.upsert_template(
            NotificationTemplate(
                id=f"tpl_{code.lower()}_{idx}",
                code=code,
                locale="en-IN",
                version=1,
                channel=chan,
                subject_template=subj,
                body_template=body,
                active=True,
                created_at=now_utc,
            )
        )


class NotificationTemplateService:
    """Manages versioned, non-executable notification templates."""

    def __init__(
        self,
        repo: Phase3CRepository,
        *,
        clock: Optional[Callable[[], datetime]] = None,
    ) -> None:
        self.repo = repo
        self.clock = clock or (lambda: datetime.now(timezone.utc))

    async def upsert_template(
        self,
        principal: Optional[SupportPrincipal],
        *,
        code: str,
        locale: str = "en-IN",
        version: int = 1,
        channel: NotificationChannel,
        subject_template: Optional[str],
        body_template: str,
        active: bool = True,
        correlation_id: Optional[str] = None,
    ) -> NotificationTemplate:
        verified = require_roles(principal, TEMPLATE_ADMIN_ROLES)
        clean_code = code.strip().upper()
        if not clean_code or version < 1:
            raise ValidationError("Valid template code and version >= 1 required")
        validate_safe_template(subject_template, label="subject_template")
        validate_safe_template(body_template, label="body_template")
        if not body_template.strip():
            raise ValidationError("body_template cannot be empty")
        now_str = _format_utc(self.clock())
        tpl = NotificationTemplate(
            id=f"tpl_{uuid.uuid4().hex[:12]}",
            code=clean_code,
            locale=locale.strip(),
            version=version,
            channel=channel,
            subject_template=subject_template,
            body_template=body_template,
            active=active,
            created_at=now_str,
        )
        return await self.repo.upsert_template(
            tpl,
            audit_entry=build_audit_entry(
                principal=verified,
                action="NOTIFICATION_TEMPLATE_UPSERTED",
                entity_type="NOTIFICATION_TEMPLATE",
                entity_id=tpl.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"code": clean_code, "locale": locale, "version": version, "channel": channel.value},
            ),
        )

    async def list_templates(
        self,
        principal: Optional[SupportPrincipal],
        *,
        active_only: bool = False,
    ) -> List[NotificationTemplate]:
        require_roles(principal, INTERNAL_AGENT_ROLES)
        return await self.repo.list_templates(active_only=active_only)


class NotificationDispatcher:
    """Consumes outbox independently, enqueues deduplicated deliveries, dispatches safely & validates deep links."""

    def __init__(
        self,
        repo: Phase3CRepository,
        ticket_repo: TicketRepository,
        delivery_provider: Optional[NotificationDeliveryProvider] = None,
        *,
        deep_link_secret: Optional[bytes] = None,
        deep_link_ttl_seconds: int = 86400,
        base_backoff_seconds: int = 30,
        max_attempts: int = 4,
        clock: Optional[Callable[[], datetime]] = None,
    ) -> None:
        env = (os.environ.get("HT_ENV") or os.environ.get("ENVIRONMENT") or "").strip().lower()
        in_prod = env in {"prod", "production", "staging"}
        if in_prod:
            if delivery_provider is not None and getattr(delivery_provider, "is_test_only", False) is True:
                raise ReferenceAdapterMisuseError(
                    "Test-only NotificationDeliveryProvider is forbidden in staging/production"
                )
            if not deep_link_secret or len(deep_link_secret) < 16:
                raise CanonicalContractUnavailableError(
                    "Production NotificationDispatcher requires explicit >=16-byte deep_link_secret"
                )
        self.repo = repo
        self.ticket_repo = ticket_repo
        self.provider = delivery_provider or FailClosedNotificationDeliveryProvider()
        self.secret = deep_link_secret or _TEST_DEEP_LINK_SECRET
        self.deep_link_ttl_seconds = deep_link_ttl_seconds
        self.base_backoff_seconds = base_backoff_seconds
        self.max_attempts = max_attempts
        self.clock = clock or (lambda: datetime.now(timezone.utc))

    def _mint_deep_link(
        self,
        *,
        ticket_id: str,
        recipient_type: str,
        recipient_id: str,
        target_screen: str,
        partner_case_id: Optional[str] = None,
        partner_id: Optional[str] = None,
    ) -> Tuple[str, str]:
        now_dt = self.clock()
        exp_str = _format_utc(now_dt + timedelta(seconds=self.deep_link_ttl_seconds))
        claims: Dict[str, Any] = {
            "tid": ticket_id,
            "rtype": recipient_type,
            "rid": recipient_id,
            "scr": target_screen,
            "exp": exp_str,
        }
        if partner_case_id is not None:
            claims["pcid"] = partner_case_id
        if partner_id is not None:
            claims["pid"] = partner_id
        tok = sign_deep_link_token(claims, secret=self.secret)
        return tok, f"app://support/open/{tok}"

    async def enqueue_for_ticket(
        self,
        principal: Optional[SupportPrincipal],
        *,
        ticket_id: str,
        template_code: str,
        channel: str = "IN_APP",
        dedupe_key: str,
        context: Optional[Dict[str, Any]] = None,
        partner_case_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        recipient_type: str = "CUSTOMER",
        recipient_id: Optional[str] = None,
        target_screen: str = "TICKET_DETAIL",
        locale: str = "en-IN",
        lease_guard: Optional[Tuple[str, int]] = None,
        correlation_id: Optional[str] = None,
    ) -> NotificationDelivery:
        """Enqueue a zero-PII notification delivery (callable directly or by AutomationAndRecoveryWorker)."""
        verified = principal or _default_system_principal()
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")

        resolved_channel = NotificationChannel(channel.strip().upper())
        tpl = await self.repo.get_active_template(
            code=template_code.strip().upper(),
            channel=resolved_channel.value,
            locale=locale,
        )
        if tpl is None:
            tpl = await self.repo.get_active_template(
                code="TKT_STATUS_UPDATE",
                channel=NotificationChannel.IN_APP_PUSH.value,
                locale=locale,
            )
            if tpl is None:
                # Auto-create minimal safe fallback template record ONLY for unknown template_code lookup in reference tests if seeded,
                # otherwise fail closed rather than fabricating templates silently!
                raise CanonicalContractUnavailableError(
                    f"No active notification template configured for '{template_code}/{resolved_channel.value}'"
                )

        if recipient_id is None:
            if recipient_type == "CUSTOMER":
                eff_recipient_id = ticket.customer_id
            elif recipient_type == "PARTNER":
                eff_recipient_id = partner_id or "partner-unassigned"
            else:
                eff_recipient_id = ticket.assigned_agent_id or "queue-triage"
        else:
            eff_recipient_id = recipient_id

        prefix = {"CUSTOMER": "usr", "PARTNER": "ptr", "AGENT": "agt", "SUPERVISOR": "sup"}.get(
            recipient_type, "usr"
        )
        recipient_ref = f"{prefix}:{eff_recipient_id}"

        tok, deep_url = self._mint_deep_link(
            ticket_id=ticket.id,
            recipient_type=recipient_type,
            recipient_id=eff_recipient_id,
            target_screen=target_screen,
            partner_case_id=partner_case_id,
            partner_id=partner_id,
        )
        safe_ctx = sanitize_notification_context(dict(context or {}))
        safe_ctx["ticket_number"] = ticket.ticket_number
        safe_ctx["ticket_id"] = ticket.id
        safe_ctx["status"] = ticket.status.value
        safe_ctx.setdefault("status_label", ticket.status.value.replace("_", " ").title())
        safe_ctx["priority"] = ticket.priority.value
        safe_ctx["deep_link"] = deep_url
        if partner_case_id is not None:
            safe_ctx["partner_case_id"] = partner_case_id

        now_str = _format_utc(self.clock())
        deliv = NotificationDelivery(
            id=f"ndlv_{uuid.uuid4().hex[:14]}",
            ticket_id=ticket.id,
            partner_case_id=partner_case_id,
            template_id=tpl.id,
            channel=tpl.channel,
            recipient_ref=recipient_ref,
            recipient_type=recipient_type,
            recipient_id=eff_recipient_id,
            partner_id=partner_id,
            state=NotificationDeliveryState.PENDING,
            dedupe_key=dedupe_key.strip(),
            attempts=0,
            max_attempts=self.max_attempts,
            next_attempt_at=now_str,
            provider_message_id=None,
            sanitized_error=None,
            deep_link_token=tok,
            metadata=safe_ctx,
            created_at=now_str,
            sent_at=None,
            updated_at=now_str,
        )
        saved, _created = await self.repo.enqueue_delivery(
            deliv,
            audit_entry=build_audit_entry(
                principal=verified,
                action="NOTIFICATION_ENQUEUED",
                entity_type="NOTIFICATION_DELIVERY",
                entity_id=deliv.id,
                ticket_id=ticket.id,
                partner_id=partner_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"template_code": tpl.code, "channel": tpl.channel.value, "recipient_ref": recipient_ref},
            ),
            lease_guard=lease_guard,
        )
        return saved

    async def process_outbox_notifications(
        self,
        phase2c_repo: Phase2CRepository,
        *,
        limit: int = 100,
    ) -> Dict[str, int]:
        """Independently consume event_outbox via NOTIFICATION_DISPATCHER cursor (DEF-2C-02)."""
        now_str = _format_utc(self.clock())
        rows = await phase2c_repo.list_due_outbox_for_consumer(
            NOTIFICATION_OUTBOX_CONSUMER,
            event_types=tuple(OUTBOX_EVENT_TO_TEMPLATE.keys()),
            now_utc=now_str,
            limit=limit,
        )
        enqueued = 0
        skipped = 0
        failed = 0
        sys_p = _default_system_principal()

        for row in rows:
            try:
                spec = OUTBOX_EVENT_TO_TEMPLATE.get(row.event_type)
                if spec is None:
                    await phase2c_repo.mark_outbox_consumer_processed(
                        row.id, consumer_name=NOTIFICATION_OUTBOX_CONSUMER, processed_at=now_str
                    )
                    skipped += 1
                    continue

                # Never notify customers about INTERNAL_ONLY messages!
                if row.event_type == "MESSAGE_POSTED" and str(row.payload.get("visibility") or "") == MessageVisibility.INTERNAL_ONLY.value:
                    await phase2c_repo.mark_outbox_consumer_processed(
                        row.id, consumer_name=NOTIFICATION_OUTBOX_CONSUMER, processed_at=now_str
                    )
                    skipped += 1
                    continue

                tpl_code, chan, rtype, screen = spec
                tid = str(row.payload.get("ticket_id") or row.aggregate_id)
                ticket = await self.ticket_repo.get_ticket(tid)
                if ticket is None:
                    await phase2c_repo.mark_outbox_consumer_processed(
                        row.id, consumer_name=NOTIFICATION_OUTBOX_CONSUMER, processed_at=now_str
                    )
                    skipped += 1
                    continue

                await self.enqueue_for_ticket(
                    sys_p,
                    ticket_id=tid,
                    template_code=tpl_code,
                    channel=chan.value,
                    dedupe_key=f"OUTBOX_NTF:{row.id}",
                    context=dict(row.payload),
                    partner_case_id=row.payload.get("partner_case_id"),
                    partner_id=row.payload.get("partner_id"),
                    recipient_type=rtype,
                    target_screen=screen,
                    correlation_id=row.correlation_id,
                )
                await phase2c_repo.mark_outbox_consumer_processed(
                    row.id, consumer_name=NOTIFICATION_OUTBOX_CONSUMER, processed_at=now_str
                )
                enqueued += 1
            except Exception as exc:
                failed += 1
                next_try = _format_utc(self.clock() + timedelta(seconds=self.base_backoff_seconds))
                await phase2c_repo.record_outbox_consumer_failure(
                    row.id,
                    consumer_name=NOTIFICATION_OUTBOX_CONSUMER,
                    now_utc=now_str,
                    next_attempt_at=next_try,
                    last_error=_sanitize_error(exc),
                    max_attempts=5,
                )
        return {"inspected": len(rows), "enqueued": enqueued, "skipped": skipped, "failed": failed}

    async def dispatch_pending_deliveries(
        self,
        *,
        limit: int = 50,
    ) -> Dict[str, int]:
        """Attempt delivery of due notifications; isolate transient/permanent failures cleanly (zero state rollback)."""
        now_dt = self.clock()
        now_str = _format_utc(now_dt)
        due = await self.repo.list_due_deliveries(now_utc=now_str, limit=limit)
        sent = 0
        retried = 0
        dead_lettered = 0
        sys_p = _default_system_principal()

        for item in due:
            tpl = await self.repo.get_template(item.template_id)
            subj = render_safe_template(tpl.subject_template or "", item.metadata) if tpl and tpl.subject_template else None
            body = render_safe_template(tpl.body_template, item.metadata) if tpl else f"Update on ticket {item.ticket_id}"
            try:
                res = await self.provider.send(
                    item.dedupe_key,
                    item.channel.value,
                    item.recipient_ref,
                    subj,
                    body,
                    dict(item.metadata),
                )
                msg_id = str(res.get("provider_message_id") or f"sent-{uuid.uuid4().hex[:8]}")
                await self.repo.mark_delivery_sent(
                    item.id,
                    provider_message_id=msg_id,
                    sent_at=_format_utc(self.clock()),
                    audit_entry=build_audit_entry(
                        principal=sys_p,
                        action="NOTIFICATION_DELIVERY_SENT",
                        entity_type="NOTIFICATION_DELIVERY",
                        entity_id=item.id,
                        ticket_id=item.ticket_id,
                        partner_id=item.partner_id,
                        correlation_id=uuid.uuid4().hex,
                        diff={"provider_message_id": msg_id, "channel": item.channel.value},
                    ),
                )
                sent += 1
            except Exception as exc:
                sanitized = _sanitize_error(exc)
                permanent = isinstance(exc, (ValueError, ValidationError)) or "PERMANENT" in str(exc).upper()
                next_try = (
                    None
                    if permanent
                    else _format_utc(
                        self.clock() + timedelta(seconds=self.base_backoff_seconds * (2 ** item.attempts))
                    )
                )
                updated = await self.repo.mark_delivery_failed(
                    item.id,
                    permanent=permanent,
                    sanitized_error=sanitized,
                    next_attempt_at=next_try,
                    updated_at=_format_utc(self.clock()),
                    audit_entry=build_audit_entry(
                        principal=sys_p,
                        action="NOTIFICATION_DELIVERY_FAILED",
                        entity_type="NOTIFICATION_DELIVERY",
                        entity_id=item.id,
                        ticket_id=item.ticket_id,
                        partner_id=item.partner_id,
                        correlation_id=uuid.uuid4().hex,
                        diff={"permanent": permanent, "error": sanitized, "attempts": item.attempts + 1},
                    ),
                )
                if updated.state == NotificationDeliveryState.DEAD_LETTER:
                    dead_lettered += 1
                else:
                    retried += 1
        return {"attempted": len(due), "sent": sent, "retried": retried, "dead_lettered": dead_lettered}

    async def list_deliveries(
        self,
        principal: Optional[SupportPrincipal],
        *,
        ticket_id: Optional[str] = None,
        state: Optional[NotificationDeliveryState] = None,
        limit: int = 100,
    ) -> List[NotificationDelivery]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        partner_filter = next(iter(verified.partner_ids)) if len(verified.partner_ids) == 1 else None
        rows = await self.repo.list_deliveries(
            ticket_id=ticket_id,
            state=state.value if state is not None else None,
            partner_id=partner_filter,
            limit=limit,
        )
        if len(verified.partner_ids) > 1:
            rows = [r for r in rows if r.partner_id in verified.partner_ids]
        return rows

    async def replay_delivery(
        self,
        principal: Optional[SupportPrincipal],
        delivery_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> NotificationDelivery:
        verified = require_roles(principal, DELIVERY_REPLAY_ROLES)
        cur = await self.repo.get_delivery(delivery_id)
        if cur is None:
            raise EntityNotFoundError("Delivery record not found")
        if verified.partner_ids and cur.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for notification replay")
        return await self.repo.replay_delivery(
            delivery_id,
            now_utc=_format_utc(self.clock()),
            audit_entry=build_audit_entry(
                principal=verified,
                action="NOTIFICATION_DELIVERY_REPLAYED",
                entity_type="NOTIFICATION_DELIVERY",
                entity_id=delivery_id,
                ticket_id=cur.ticket_id,
                partner_id=cur.partner_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"dedupe_key": cur.dedupe_key},
            ),
        )

    async def verify_deep_link(
        self,
        principal: Optional[SupportPrincipal],
        token: str,
    ) -> Dict[str, Any]:
        """Validate deep-link signature, expiry & canonical recipient ownership (M06)."""
        if principal is None:
            raise AuthorizationDeniedError("Authentication required to open support deep link")
        claims = verify_deep_link_token(token, secret=self.secret)
        exp_raw = str(claims.get("exp") or "")
        if not exp_raw or self.clock() > _parse_utc(exp_raw):
            raise AuthorizationDeniedError("Deep link expired")

        rtype = str(claims.get("rtype") or "")
        rid = str(claims.get("rid") or "")
        tid = str(claims.get("tid") or "")
        pid = claims.get("pid")

        ticket = await self.ticket_repo.get_ticket(tid)
        if ticket is None:
            raise EntityNotFoundError("Target ticket not found")

        if principal.role == SupportRole.CUSTOMER:
            if rtype != "CUSTOMER" or ticket.customer_id != principal.actor_id or rid != principal.actor_id:
                raise AuthorizationDeniedError("Deep link belongs to a different customer account")
        elif principal.role in PARTNER_ROLES:
            if rtype != "PARTNER" or not pid or str(pid) not in principal.partner_ids:
                raise AuthorizationDeniedError("Deep link partner scope mismatch")
        elif principal.role in INTERNAL_AGENT_ROLES:
            if principal.partner_ids:
                linked = {ln.partner_id for ln in ticket.entity_links if ln.partner_id}
                if not linked.intersection(principal.partner_ids):
                    raise AuthorizationDeniedError("Deep link partner scope denied")
        else:
            raise AuthorizationDeniedError("Principal not authorized for deep-link navigation")

        return {
            "ticket_id": ticket.id,
            "partner_case_id": claims.get("pcid"),
            "target_screen": str(claims.get("scr") or "TICKET_DETAIL"),
            "recipient_type": rtype,
        }
