"""Phase 2B SLA Policy, Business Calendar, and Independent Timer Engine (Python 3.9)."""
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, FrozenSet, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    DomainCategory,
    MessageVisibility,
    PolicyLifecycleStatus,
    Priority,
    SenderType,
    Severity,
    SlaEventType,
    SlaState,
    SlaTimerType,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import (
    AuditLogEntry,
    PartnerCaseContract,
    SupportPrincipal,
    Ticket,
    validate_safe_id,
)
from customer_support.domain.phase2b_models import (
    BusinessCalendar,
    EscalationRule,
    SlaEvent,
    SlaInstance,
    SlaPolicy,
)
from customer_support.domain.sla.calendar import (
    compute_deadline_utc,
    elapsed_business_seconds,
    format_utc,
    parse_utc,
    validate_iana_timezone,
)
from customer_support.integrations.contracts import (
    ActorAuthorizationProvider,
    FailClosedActorAuthorizationProvider,
)
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    PARTNER_ROLES,
    require_human_principal,
    require_partner,
    require_roles,
)
from customer_support.persistence.phase1b_repositories import Phase1BRepository
from customer_support.persistence.phase2b_repositories import Phase2BRepository
from customer_support.persistence.repositories import TicketRepository


SLA_CONFIG_ADMIN_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.COMPLIANCE_OFFICER,
        SupportRole.SUPER_ADMIN,
    }
)

SLA_READ_ROLES: FrozenSet[SupportRole] = INTERNAL_AGENT_ROLES


def _default_utc_clock() -> datetime:
    return datetime.now(timezone.utc)


def _compute_warning_time(
    start_dt: datetime,
    target_seconds: int,
    remaining_seconds: int,
    warning_ratio_pct: int,
    calendar: Optional[BusinessCalendar],
    continuous_clock: bool,
) -> Optional[str]:
    elapsed_already = max(0, target_seconds - remaining_seconds)
    warn_target_total = max(1, (target_seconds * warning_ratio_pct) // 100)
    secs_until_warn = warn_target_total - elapsed_already
    if secs_until_warn <= 0:
        return format_utc(start_dt)
    tz_name = calendar.timezone if calendar else "UTC"
    wh = calendar.working_hours if calendar else {}
    hols = calendar.holidays if calendar else ()
    excs = calendar.exceptions if calendar else ()
    warn_dt = compute_deadline_utc(
        start_dt,
        secs_until_warn,
        timezone_name=tz_name,
        working_hours=wh,
        holidays=hols,
        exceptions=excs,
        continuous_clock=continuous_clock or (calendar is not None and calendar.is_continuous_24x7),
    )
    return format_utc(warn_dt)


def _compute_deadline_str(
    start_dt: datetime,
    remaining_seconds: int,
    calendar: Optional[BusinessCalendar],
    continuous_clock: bool,
) -> str:
    tz_name = calendar.timezone if calendar else "UTC"
    wh = calendar.working_hours if calendar else {}
    hols = calendar.holidays if calendar else ()
    excs = calendar.exceptions if calendar else ()
    dl = compute_deadline_utc(
        start_dt,
        remaining_seconds,
        timezone_name=tz_name,
        working_hours=wh,
        holidays=hols,
        exceptions=excs,
        continuous_clock=continuous_clock or (calendar is not None and calendar.is_continuous_24x7),
    )
    return format_utc(dl)


class SlaPolicyService:
    """Manages versioned business calendars, SLA policies, escalation rules & simulations."""

    def __init__(
        self,
        repo: Phase2BRepository,
        *,
        phase1b_repo: Optional[Phase1BRepository] = None,
        actor_provider: Optional[ActorAuthorizationProvider] = None,
        clock: Callable[[], datetime] = _default_utc_clock,
    ) -> None:
        self.repo = repo
        self.phase1b_repo = phase1b_repo
        self.actor_auth: ActorAuthorizationProvider = (
            actor_provider or FailClosedActorAuthorizationProvider()
        )
        self.clock = clock

    def _assert_config_scope(
        self, verified: SupportPrincipal, partner_id: Optional[str]
    ) -> None:
        if verified.partner_ids:
            if not partner_id or partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError(
                    "Partner-scoped administrators cannot manage platform or foreign partner SLA configuration"
                )

    async def create_calendar(
        self,
        principal: Optional[SupportPrincipal],
        *,
        code: str,
        name: str,
        timezone_name: str,
        working_hours: Optional[Dict[str, List[Tuple[str, str]]]] = None,
        holidays: Tuple[str, ...] = (),
        exceptions: Tuple[Dict[str, Any], ...] = (),
        is_continuous_24x7: bool = False,
        partner_id: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> BusinessCalendar:
        verified = require_roles(principal, SLA_CONFIG_ADMIN_ROLES)
        self._assert_config_scope(verified, partner_id)
        latest = await self.repo.get_calendar_by_code(code)
        next_version = (latest.version + 1) if latest is not None else 1
        now = format_utc(self.clock())
        cal = BusinessCalendar(
            id="cal_" + uuid.uuid4().hex[:12],
            code=code,
            version=next_version,
            name=name,
            timezone=timezone_name,
            working_hours=dict(working_hours or {}),
            holidays=tuple(holidays),
            exceptions=tuple(dict(e) for e in exceptions),
            is_continuous_24x7=is_continuous_24x7,
            partner_id=partner_id,
            active=True,
            created_by=verified.actor_id,
            created_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="BUSINESS_CALENDAR_CREATED",
            entity_type="BUSINESS_CALENDAR",
            entity_id=cal.id,
            correlation_id=correlation_id or uuid.uuid4().hex,
            partner_id=partner_id,
            diff={"code": code, "version": next_version, "timezone": timezone_name},
        )
        return await self.repo.create_calendar(cal, audit_entry=audit)

    async def list_calendars(
        self,
        principal: Optional[SupportPrincipal],
        *,
        partner_id: Optional[str] = None,
    ) -> List[BusinessCalendar]:
        verified = require_roles(principal, SLA_READ_ROLES)
        if verified.partner_ids:
            if partner_id and partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner scope denied")
            cals = await self.repo.list_calendars(partner_id=partner_id)
            return [c for c in cals if c.partner_id in verified.partner_ids or c.partner_id is None]
        return await self.repo.list_calendars(partner_id=partner_id)

    async def create_policy(
        self,
        principal: Optional[SupportPrincipal],
        *,
        code: str,
        name: str,
        timers_seconds: Dict[str, int],
        warning_ratio_pct: int = 75,
        priority: Optional[Priority] = None,
        severity: Optional[Severity] = None,
        domain_category: Optional[DomainCategory] = None,
        category_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        calendar_id: Optional[str] = None,
        continuous_clock: bool = False,
        pause_rules: Optional[Dict[str, bool]] = None,
        recurrence_rules: Optional[Dict[str, Any]] = None,
        approval_required: bool = False,
        escalation_policy_ref: Optional[str] = None,
        effective_from: Optional[str] = None,
        effective_until: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> SlaPolicy:
        verified = require_roles(principal, SLA_CONFIG_ADMIN_ROLES)
        self._assert_config_scope(verified, partner_id)

        cal_ver: Optional[int] = None
        if calendar_id is not None:
            cal = await self.repo.get_calendar(calendar_id)
            if cal is None or not cal.active:
                raise ValidationError("Referenced business calendar not found or inactive")
            if cal.partner_id and partner_id and cal.partner_id != partner_id:
                raise ValidationError("Partner policy cannot reference a different partner's calendar")
            cal_ver = cal.version

        latest = await self.repo.get_sla_policy_by_code(code)
        next_version = (latest.version + 1) if latest is not None else 1
        now = format_utc(self.clock())

        policy = SlaPolicy(
            id="slap_" + uuid.uuid4().hex[:12],
            code=code,
            version=next_version,
            name=name,
            status=PolicyLifecycleStatus.DRAFT,
            timers_seconds=dict(timers_seconds),
            warning_ratio_pct=warning_ratio_pct,
            priority=priority,
            severity=severity,
            domain_category=domain_category,
            category_id=category_id,
            partner_id=partner_id,
            calendar_id=calendar_id,
            calendar_version=cal_ver,
            continuous_clock=continuous_clock,
            pause_rules=dict(pause_rules or {}),
            recurrence_rules=dict(recurrence_rules or {}),
            approval_required=approval_required,
            escalation_policy_ref=escalation_policy_ref,
            effective_from=effective_from,
            effective_until=effective_until,
            row_version=1,
            created_by=verified.actor_id,
            created_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="SLA_POLICY_CREATED",
            entity_type="SLA_POLICY",
            entity_id=policy.id,
            correlation_id=correlation_id or uuid.uuid4().hex,
            partner_id=partner_id,
            diff={"code": code, "version": next_version, "status": "DRAFT"},
        )
        return await self.repo.create_sla_policy(policy, audit_entry=audit)

    async def update_draft_policy(
        self,
        principal: Optional[SupportPrincipal],
        policy_id: str,
        *,
        expected_row_version: int,
        name: Optional[str] = None,
        timers_seconds: Optional[Dict[str, int]] = None,
        warning_ratio_pct: Optional[int] = None,
        pause_rules: Optional[Dict[str, bool]] = None,
        recurrence_rules: Optional[Dict[str, Any]] = None,
        calendar_id: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> SlaPolicy:
        verified = require_roles(principal, SLA_CONFIG_ADMIN_ROLES)
        current = await self.repo.get_sla_policy(policy_id)
        if current is None:
            raise EntityNotFoundError("SLA policy not found")
        self._assert_config_scope(verified, current.partner_id)
        if current.status != PolicyLifecycleStatus.DRAFT:
            raise PolicyViolationError(
                "Published or retired SLA policy versions are immutable; create a new version instead"
            )
        new_cal_id = calendar_id if calendar_id is not None else current.calendar_id
        new_cal_ver = current.calendar_version
        if calendar_id is not None:
            cal = await self.repo.get_calendar(calendar_id)
            if cal is None or not cal.active:
                raise ValidationError("Referenced business calendar not found or inactive")
            new_cal_ver = cal.version

        updated = SlaPolicy(
            id=current.id,
            code=current.code,
            version=current.version,
            name=name or current.name,
            status=PolicyLifecycleStatus.DRAFT,
            timers_seconds=timers_seconds or current.timers_seconds,
            warning_ratio_pct=warning_ratio_pct if warning_ratio_pct is not None else current.warning_ratio_pct,
            priority=current.priority,
            severity=current.severity,
            domain_category=current.domain_category,
            category_id=current.category_id,
            partner_id=current.partner_id,
            calendar_id=new_cal_id,
            calendar_version=new_cal_ver,
            continuous_clock=current.continuous_clock,
            pause_rules=pause_rules if pause_rules is not None else current.pause_rules,
            recurrence_rules=recurrence_rules if recurrence_rules is not None else current.recurrence_rules,
            approval_required=current.approval_required,
            escalation_policy_ref=current.escalation_policy_ref,
            effective_from=current.effective_from,
            effective_until=current.effective_until,
            row_version=current.row_version,
            created_by=current.created_by,
            created_at=current.created_at,
        )
        audit = build_audit_entry(
            principal=verified,
            action="SLA_POLICY_UPDATED_DRAFT",
            entity_type="SLA_POLICY",
            entity_id=current.id,
            correlation_id=correlation_id or uuid.uuid4().hex,
            partner_id=current.partner_id,
            diff={"version": current.version},
        )
        return await self.repo.update_sla_policy(
            updated, expected_row_version=expected_row_version, audit_entry=audit
        )

    async def publish_policy(
        self,
        principal: Optional[SupportPrincipal],
        policy_id: str,
        *,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> SlaPolicy:
        verified = require_roles(principal, SLA_CONFIG_ADMIN_ROLES)
        current = await self.repo.get_sla_policy(policy_id)
        if current is None:
            raise EntityNotFoundError("SLA policy not found")
        self._assert_config_scope(verified, current.partner_id)
        if current.status != PolicyLifecycleStatus.DRAFT:
            raise PolicyViolationError("Only DRAFT SLA policies can be published")
        now = format_utc(self.clock())
        published = SlaPolicy(
            id=current.id,
            code=current.code,
            version=current.version,
            name=current.name,
            status=PolicyLifecycleStatus.PUBLISHED,
            timers_seconds=current.timers_seconds,
            warning_ratio_pct=current.warning_ratio_pct,
            priority=current.priority,
            severity=current.severity,
            domain_category=current.domain_category,
            category_id=current.category_id,
            partner_id=current.partner_id,
            calendar_id=current.calendar_id,
            calendar_version=current.calendar_version,
            continuous_clock=current.continuous_clock,
            pause_rules=current.pause_rules,
            recurrence_rules=current.recurrence_rules,
            approval_required=current.approval_required,
            escalation_policy_ref=current.escalation_policy_ref,
            effective_from=current.effective_from,
            effective_until=current.effective_until,
            row_version=current.row_version,
            created_by=current.created_by,
            published_by=verified.actor_id,
            published_at=now,
            created_at=current.created_at,
        )
        audit = build_audit_entry(
            principal=verified,
            action="SLA_POLICY_PUBLISHED",
            entity_type="SLA_POLICY",
            entity_id=current.id,
            correlation_id=correlation_id or uuid.uuid4().hex,
            partner_id=current.partner_id,
            diff={"code": current.code, "version": current.version},
        )
        return await self.repo.update_sla_policy(
            published, expected_row_version=expected_row_version, audit_entry=audit
        )

    async def retire_policy(
        self,
        principal: Optional[SupportPrincipal],
        policy_id: str,
        *,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> SlaPolicy:
        verified = require_roles(principal, SLA_CONFIG_ADMIN_ROLES)
        current = await self.repo.get_sla_policy(policy_id)
        if current is None:
            raise EntityNotFoundError("SLA policy not found")
        self._assert_config_scope(verified, current.partner_id)
        if current.status == PolicyLifecycleStatus.RETIRED:
            raise PolicyViolationError("SLA policy is already retired")
        retired = SlaPolicy(
            id=current.id,
            code=current.code,
            version=current.version,
            name=current.name,
            status=PolicyLifecycleStatus.RETIRED,
            timers_seconds=current.timers_seconds,
            warning_ratio_pct=current.warning_ratio_pct,
            priority=current.priority,
            severity=current.severity,
            domain_category=current.domain_category,
            category_id=current.category_id,
            partner_id=current.partner_id,
            calendar_id=current.calendar_id,
            calendar_version=current.calendar_version,
            continuous_clock=current.continuous_clock,
            pause_rules=current.pause_rules,
            recurrence_rules=current.recurrence_rules,
            approval_required=current.approval_required,
            escalation_policy_ref=current.escalation_policy_ref,
            effective_from=current.effective_from,
            effective_until=current.effective_until,
            row_version=current.row_version,
            created_by=current.created_by,
            published_by=current.published_by,
            published_at=current.published_at,
            created_at=current.created_at,
        )
        audit = build_audit_entry(
            principal=verified,
            action="SLA_POLICY_RETIRED",
            entity_type="SLA_POLICY",
            entity_id=current.id,
            correlation_id=correlation_id or uuid.uuid4().hex,
            partner_id=current.partner_id,
            diff={"code": current.code, "version": current.version},
        )
        return await self.repo.update_sla_policy(
            retired, expected_row_version=expected_row_version, audit_entry=audit
        )

    async def list_policies(
        self,
        principal: Optional[SupportPrincipal],
        *,
        status: Optional[PolicyLifecycleStatus] = None,
        partner_id: Optional[str] = None,
    ) -> List[SlaPolicy]:
        verified = require_roles(principal, SLA_READ_ROLES)
        if verified.partner_ids:
            if partner_id and partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner scope denied")
            all_pols = await self.repo.list_sla_policies(status=status, partner_id=partner_id)
            return [p for p in all_pols if p.partner_id in verified.partner_ids or p.partner_id is None]
        return await self.repo.list_sla_policies(status=status, partner_id=partner_id)

    async def create_escalation_rule(
        self,
        principal: Optional[SupportPrincipal],
        *,
        policy_id: str,
        timer_type: SlaTimerType,
        level: int,
        threshold_seconds: int,
        target_queue_id: Optional[str] = None,
        target_partner_id: Optional[str] = None,
        target_actor_id: Optional[str] = None,
        notify_roles: Tuple[str, ...] = (),
        repeat_interval_seconds: Optional[int] = None,
        correlation_id: Optional[str] = None,
    ) -> EscalationRule:
        verified = require_roles(principal, SLA_CONFIG_ADMIN_ROLES)
        policy = await self.repo.get_sla_policy(policy_id)
        if policy is None:
            raise EntityNotFoundError("SLA policy not found")
        self._assert_config_scope(verified, policy.partner_id)
        if policy.status != PolicyLifecycleStatus.DRAFT:
            raise PolicyViolationError(
                "Published or retired SLA policies are immutable; escalation rules can only be added in DRAFT status"
            )
        if policy.partner_id and target_partner_id and policy.partner_id != target_partner_id:
            raise AuthorizationDeniedError("Escalation rule cannot target a different partner")
        if verified.partner_ids and target_partner_id and target_partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Target partner outside caller scope")

        if target_queue_id is not None and self.phase1b_repo is not None:
            q = await self.phase1b_repo.get_queue(target_queue_id)
            if q is None or not q.active:
                raise ValidationError("Target escalation queue not found or inactive")
            if q.partner_id and (target_partner_id or policy.partner_id) not in (None, q.partner_id):
                raise AuthorizationDeniedError("Target queue belongs to a different partner")
            eff_partner = target_partner_id or policy.partner_id
            if target_actor_id is not None:
                valid = await self.actor_auth.validate_assignee(
                    target_actor_id, q.id, eff_partner
                )
                if not valid:
                    raise AuthorizationDeniedError(
                        "Target escalation actor failed canonical eligibility verification"
                    )
        elif target_actor_id is not None:
            valid = await self.actor_auth.validate_assignee(
                target_actor_id, target_queue_id or "", target_partner_id or policy.partner_id
            )
            if not valid:
                raise AuthorizationDeniedError(
                    "Target escalation actor failed canonical eligibility verification"
                )

        rule = EscalationRule(
            id="escr_" + uuid.uuid4().hex[:12],
            policy_id=policy_id,
            timer_type=timer_type,
            level=level,
            threshold_seconds=threshold_seconds,
            target_queue_id=target_queue_id,
            target_partner_id=target_partner_id or policy.partner_id,
            target_actor_id=target_actor_id,
            notify_roles=tuple(notify_roles),
            repeat_interval_seconds=repeat_interval_seconds,
            active=True,
            created_by=verified.actor_id,
            created_at=format_utc(self.clock()),
        )
        audit = build_audit_entry(
            principal=verified,
            action="ESCALATION_RULE_CREATED",
            entity_type="ESCALATION_RULE",
            entity_id=rule.id,
            correlation_id=correlation_id or uuid.uuid4().hex,
            partner_id=rule.target_partner_id,
            diff={"policy_id": policy_id, "timer_type": timer_type.value, "level": level},
        )
        return await self.repo.create_escalation_rule(rule, audit_entry=audit)

    async def list_escalation_rules(
        self,
        principal: Optional[SupportPrincipal],
        *,
        policy_id: Optional[str] = None,
        timer_type: Optional[SlaTimerType] = None,
    ) -> List[EscalationRule]:
        verified = require_roles(principal, SLA_READ_ROLES)
        rules = await self.repo.list_escalation_rules(
            policy_id=policy_id, timer_type=timer_type
        )
        if verified.partner_ids:
            return [
                r
                for r in rules
                if r.target_partner_id is None or r.target_partner_id in verified.partner_ids
            ]
        return rules

    async def simulate_policy(
        self,
        principal: Optional[SupportPrincipal],
        policy_id: str,
        *,
        started_at_utc: str,
    ) -> Dict[str, Any]:
        """Dry-run SLA warning and deadline projection with zero persistence side effects."""
        verified = require_roles(principal, SLA_READ_ROLES)
        policy = await self.repo.get_sla_policy(policy_id)
        if policy is None:
            raise EntityNotFoundError("SLA policy not found")
        if verified.partner_ids and policy.partner_id and policy.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Policy outside caller partner scope")
        cal = (
            await self.repo.get_calendar(policy.calendar_id)
            if policy.calendar_id is not None
            else None
        )
        start_dt = parse_utc(started_at_utc)
        projections: Dict[str, Any] = {}
        for tkey, secs in policy.timers_seconds.items():
            dl = _compute_deadline_str(start_dt, secs, cal, policy.continuous_clock)
            wn = _compute_warning_time(
                start_dt, secs, secs, policy.warning_ratio_pct, cal, policy.continuous_clock
            )
            projections[tkey] = {
                "target_seconds": secs,
                "warning_at": wn,
                "deadline_at": dl,
                "continuous_clock": policy.continuous_clock,
            }
        return {
            "policy_id": policy.id,
            "policy_version": policy.version,
            "status": policy.status.value,
            "calendar_timezone": cal.timezone if cal else "UTC",
            "simulated_start_utc": format_utc(start_dt),
            "projections": projections,
            "side_effects": False,
        }

    async def resolve_applicable_policy(
        self,
        *,
        priority: Priority,
        severity: Optional[Severity] = None,
        domain_category: Optional[DomainCategory] = None,
        category_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        explicit_policy_id: Optional[str] = None,
        as_of: Optional[datetime] = None,
        allow_retired_explicit: bool = False,
    ) -> Optional[SlaPolicy]:
        now = as_of or self.clock()
        if explicit_policy_id is not None:
            pol = await self.repo.get_sla_policy(explicit_policy_id)
            if pol is None:
                return None
            if pol.status == PolicyLifecycleStatus.PUBLISHED:
                return pol
            if allow_retired_explicit and pol.status == PolicyLifecycleStatus.RETIRED:
                return pol
            return None

        if as_of is not None:
            # Anchor recovery: evaluate policies that were already published on or before as_of (never later versions).
            published = [
                p
                for p in await self.repo.list_sla_policies()
                if p.status in {PolicyLifecycleStatus.PUBLISHED, PolicyLifecycleStatus.RETIRED}
                and p.published_at is not None
                and parse_utc(p.published_at) <= as_of
            ]
        else:
            published = await self.repo.list_sla_policies(status=PolicyLifecycleStatus.PUBLISHED)
        candidates: List[Tuple[int, int, SlaPolicy]] = []
        for pol in published:
            if pol.effective_from and now < parse_utc(pol.effective_from):
                continue
            if pol.effective_until and now > parse_utc(pol.effective_until):
                continue
            if pol.partner_id is not None and pol.partner_id != partner_id:
                continue
            if pol.category_id is not None and pol.category_id != category_id:
                continue
            if pol.domain_category is not None and pol.domain_category != domain_category:
                continue
            if pol.priority is not None and pol.priority != priority:
                continue
            if pol.severity is not None and pol.severity != severity:
                continue
            score = (
                (16 if pol.partner_id is not None else 0)
                + (8 if pol.category_id is not None else 0)
                + (4 if pol.domain_category is not None else 0)
                + (2 if pol.priority is not None else 0)
                + (1 if pol.severity is not None else 0)
            )
            candidates.append((score, pol.version, pol))
        if not candidates:
            return None
        candidates.sort(key=lambda item: (item[0], item[1]), reverse=True)
        return candidates[0][2]


class SlaEngine:
    """Manages independent SLA timer lifecycles on master tickets & partner subcases."""

    def __init__(
        self,
        repo: Phase2BRepository,
        policy_service: SlaPolicyService,
        ticket_repo: TicketRepository,
        *,
        phase1b_repo: Optional[Phase1BRepository] = None,
        clock: Callable[[], datetime] = _default_utc_clock,
    ) -> None:
        self.repo = repo
        self.policies = policy_service
        self.ticket_repo = ticket_repo
        self.phase1b_repo = phase1b_repo
        self.clock = clock

    async def _load_calendar_for_policy(self, policy: SlaPolicy) -> Optional[BusinessCalendar]:
        if policy.calendar_id is None:
            return None
        return await self.repo.get_calendar(policy.calendar_id)

    async def _start_single_timer(
        self,
        *,
        ticket: Ticket,
        partner_case_id: Optional[str],
        partner_id: Optional[str],
        timer_type: SlaTimerType,
        policy: SlaPolicy,
        calendar: Optional[BusinessCalendar],
        generation: int,
        actor_id: Optional[str],
        correlation_id: str,
        anchor_dt: Optional[datetime] = None,
    ) -> Optional[SlaInstance]:
        target_secs = policy.timers_seconds.get(timer_type.value)
        if not target_secs or target_secs <= 0:
            return None
        now_dt = anchor_dt or self.clock()
        now_str = format_utc(now_dt)
        continuous = policy.continuous_clock or (ticket.priority == Priority.P0)
        dl = _compute_deadline_str(now_dt, target_secs, calendar, continuous)
        wn = _compute_warning_time(
            now_dt,
            target_secs,
            target_secs,
            policy.warning_ratio_pct,
            calendar,
            continuous,
        )
        inst_id = "slai_" + uuid.uuid4().hex[:12]
        inst = SlaInstance(
            id=inst_id,
            ticket_id=ticket.id,
            partner_case_id=partner_case_id,
            partner_id=partner_id,
            timer_type=timer_type,
            policy_id=policy.id,
            policy_version=policy.version,
            calendar_id=calendar.id if calendar else None,
            calendar_version=calendar.version if calendar else None,
            continuous_clock=continuous,
            started_at=now_str,
            last_resumed_at=now_str,
            deadline_at=dl,
            warning_at=wn,
            paused_at=None,
            target_seconds=target_secs,
            remaining_seconds=target_secs,
            state=SlaState.RUNNING,
            generation=generation,
            escalation_level=0,
            cycle_count=1,
            row_version=1,
            updated_at=now_str,
        )
        ev = SlaEvent(
            id="slae_" + uuid.uuid4().hex[:12],
            instance_id=inst_id,
            ticket_id=ticket.id,
            partner_case_id=partner_case_id,
            event_type=SlaEventType.STARTED,
            idempotency_key=f"START:{inst_id}:{generation}",
            actor_id=actor_id,
            reason=f"SLA {timer_type.value} started under {policy.code} v{policy.version}",
            metadata={
                "policy_id": policy.id,
                "policy_version": policy.version,
                "calendar_version": calendar.version if calendar else None,
                "continuous_clock": continuous,
            },
            occurred_at=now_str,
        )
        outbox = {
            "id": str(uuid.uuid4()),
            "event_type": "SLA_STARTED",
            "dedupe_key": f"SLA_START:{inst_id}:{generation}",
            "correlation_id": correlation_id,
            "ticket_id": ticket.id,
            "partner_case_id": partner_case_id,
            "timer_type": timer_type.value,
            "deadline_at": dl,
        }
        saved, _created = await self.repo.create_sla_instance(
            inst, ev, outbox_payload=outbox
        )
        return saved

    async def _record_alert(
        self,
        *,
        action: str,
        ticket: Ticket,
        reason: str,
        correlation_id: str,
        dedupe_key: str,
        actor: Optional[SupportPrincipal] = None,
        partner_case_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        extra_diff: Optional[Dict[str, Any]] = None,
    ) -> None:
        diff: Dict[str, Any] = {
            "priority": ticket.priority.value,
            "domain_category": ticket.domain_category.value,
            "reason": reason,
        }
        if extra_diff:
            diff.update(extra_diff)
        alert = AuditLogEntry(
            id=str(uuid.uuid4()),
            actor_id=actor.actor_id if actor else "system",
            actor_type=actor.actor_type.value if actor else "SYSTEM",
            actor_role=actor.role.value if actor else "INTERNAL_SERVICE",
            action=action,
            entity_type="PARTNER_CASE" if partner_case_id else "TICKET",
            entity_id=partner_case_id or ticket.id,
            correlation_id=correlation_id,
            diff=diff,
            occurred_at=format_utc(self.clock()),
            ticket_id=ticket.id,
            partner_id=partner_id,
        )
        await self.repo.record_sla_alert(
            alert,
            outbox_payload={
                "id": str(uuid.uuid4()),
                "event_type": action,
                "dedupe_key": dedupe_key,
                "correlation_id": correlation_id,
                "ticket_id": ticket.id,
                "partner_case_id": partner_case_id,
                "priority": ticket.priority.value,
            },
        )

    async def _resolve_ticket_anchor_dt(
        self,
        ticket: Ticket,
        *,
        generation: int,
        timer_type: SlaTimerType,
        explicit_anchor: Optional[datetime] = None,
    ) -> Optional[datetime]:
        if explicit_anchor is not None:
            return explicit_anchor
        try:
            created_dt = parse_utc(ticket.created_at) if ticket.created_at else None
        except Exception:
            created_dt = None
        if generation == 1:
            if timer_type in {SlaTimerType.FIRST_RESPONSE, SlaTimerType.RESOLUTION}:
                return created_dt
            if timer_type == SlaTimerType.CUSTOMER_UPDATE:
                history = await self.ticket_repo.list_status_history(ticket.id)
                for h in history:
                    if h.to_status in {
                        TicketStatus.IN_PROGRESS,
                        TicketStatus.WAITING_PARTNER,
                        TicketStatus.RESOLUTION_PENDING,
                    }:
                        try:
                            return parse_utc(h.occurred_at)
                        except Exception:
                            return None
                return created_dt
        history = await self.ticket_repo.list_status_history(ticket.id)
        reopens = [
            h
            for h in history
            if h.from_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}
            and h.to_status == TicketStatus.IN_PROGRESS
        ]
        reopen_idx = generation - 2
        if 0 <= reopen_idx < len(reopens):
            try:
                return parse_utc(reopens[reopen_idx].occurred_at)
            except Exception:
                return None
        return None

    async def _initialize_ticket_timers_for_generation(
        self,
        ticket: Ticket,
        *,
        generation: int,
        existing_in_gen: List[SlaInstance],
        explicit_policy_id: Optional[str] = None,
        explicit_anchor_dt: Optional[datetime] = None,
        is_recovery: bool = False,
        actor: Optional[SupportPrincipal] = None,
        correlation_id: Optional[str] = None,
    ) -> List[SlaInstance]:
        corr = correlation_id or uuid.uuid4().hex
        is_safety = (
            ticket.priority == Priority.P0
            or ticket.domain_category == DomainCategory.FOOD_SAFETY
        )
        if not is_recovery and explicit_anchor_dt is None:
            base_anchor = self.clock()
        else:
            base_anchor = await self._resolve_ticket_anchor_dt(
                ticket,
                generation=generation,
                timer_type=SlaTimerType.RESOLUTION,
                explicit_anchor=explicit_anchor_dt,
            )
            if base_anchor is None:
                await self._record_alert(
                    action="SLA_RECOVERY_FAILED",
                    ticket=ticket,
                    reason=f"Cannot establish authoritative lifecycle timestamp anchor for generation {generation}",
                    correlation_id=corr,
                    dedupe_key=f"SLA_REC_FAIL:{ticket.id}:{generation}",
                    actor=actor,
                )
                return list(existing_in_gen)

        pinned_policy_id = existing_in_gen[0].policy_id if existing_in_gen else explicit_policy_id
        pol = await self.policies.resolve_applicable_policy(
            priority=ticket.priority,
            severity=ticket.severity,
            domain_category=ticket.domain_category,
            category_id=ticket.category_id,
            explicit_policy_id=pinned_policy_id,
            as_of=base_anchor if (is_recovery and pinned_policy_id is None) else None,
            allow_retired_explicit=pinned_policy_id is not None,
        )
        if pol is None:
            action = "SAFETY_SLA_POLICY_MISSING" if is_safety else "SLA_POLICY_MISSING"
            await self._record_alert(
                action=action,
                ticket=ticket,
                reason=(
                    "No published P0/safety SLA policy matched; safety intake preserved without fabricated deadline"
                    if is_safety
                    else f"No published SLA policy matched at lifecycle anchor for generation {generation}"
                ),
                correlation_id=corr,
                dedupe_key=f"{action}:{ticket.id}:{generation}",
                actor=actor,
            )
            return list(existing_in_gen)

        cal = await self._load_calendar_for_policy(pol)
        if not pol.continuous_clock and ticket.priority != Priority.P0 and cal is None:
            if is_safety:
                cal = None
            else:
                raise CanonicalContractUnavailableError(
                    "Referenced business calendar missing or unavailable for SLA policy"
                )
        if is_safety and pol.calendar_id is not None and not pol.continuous_clock and cal is None:
            await self._record_alert(
                action="SAFETY_SLA_CONFIG_FAILURE",
                ticket=ticket,
                reason="Safety policy calendar unavailable; running continuous fallback alert without fabricating target",
                correlation_id=corr,
                dedupe_key=f"SAFETY_SLA_CFG_FAIL:{ticket.id}:{generation}",
                actor=actor,
                extra_diff={"policy_id": pol.id, "calendar_id": pol.calendar_id},
            )

        existing_types = {i.timer_type for i in existing_in_gen}
        mandatory_types = [SlaTimerType.FIRST_RESPONSE, SlaTimerType.RESOLUTION]
        missing_mandatory_cfg = [
            tt.value
            for tt in mandatory_types
            if not pol.timers_seconds.get(tt.value)
        ]
        if missing_mandatory_cfg and not is_recovery:
            await self._record_alert(
                action="SLA_MANDATORY_TIMER_MISSING",
                ticket=ticket,
                reason="Matched SLA policy omits mandatory master timer configuration",
                correlation_id=corr,
                dedupe_key=f"SLA_MAND_MISSING:{ticket.id}:{generation}",
                actor=actor,
                extra_diff={"policy_id": pol.id, "missing_timers": missing_mandatory_cfg},
            )

        timer_types: List[SlaTimerType] = list(mandatory_types)
        in_active_work = ticket.status in {
            TicketStatus.IN_PROGRESS,
            TicketStatus.WAITING_PARTNER,
            TicketStatus.RESOLUTION_PENDING,
        }
        if not in_active_work and generation == 1:
            hist = await self.ticket_repo.list_status_history(ticket.id)
            in_active_work = any(
                h.to_status in {TicketStatus.IN_PROGRESS, TicketStatus.WAITING_PARTNER, TicketStatus.RESOLUTION_PENDING}
                for h in hist
            )
        if in_active_work and pol.timers_seconds.get(SlaTimerType.CUSTOMER_UPDATE.value):
            # CUSTOMER_UPDATE is intentionally optional when policy does not define it.
            timer_types.append(SlaTimerType.CUSTOMER_UPDATE)

        actor_id = actor.actor_id if actor else None
        results: List[SlaInstance] = list(existing_in_gen)
        for tt in timer_types:
            if tt in existing_types:
                continue
            if not is_recovery and explicit_anchor_dt is None:
                tt_anchor: Optional[datetime] = self.clock()
            else:
                tt_anchor = await self._resolve_ticket_anchor_dt(
                    ticket,
                    generation=generation,
                    timer_type=tt,
                    explicit_anchor=explicit_anchor_dt,
                )
            if tt_anchor is None:
                await self._record_alert(
                    action="SLA_RECOVERY_FAILED",
                    ticket=ticket,
                    reason=f"Missing lifecycle timestamp anchor for {tt.value} gen {generation}",
                    correlation_id=corr,
                    dedupe_key=f"SLA_REC_FAIL:{ticket.id}:{generation}:{tt.value}",
                    actor=actor,
                )
                continue
            inst = await self._start_single_timer(
                ticket=ticket,
                partner_case_id=None,
                partner_id=None,
                timer_type=tt,
                policy=pol,
                calendar=cal,
                generation=generation,
                actor_id=actor_id,
                correlation_id=corr,
                anchor_dt=tt_anchor,
            )
            if inst is not None:
                results.append(inst)
        return results

    async def start_ticket_slas(
        self,
        ticket: Ticket,
        *,
        policy_id: Optional[str] = None,
        generation: int = 1,
        actor: Optional[SupportPrincipal] = None,
        correlation_id: Optional[str] = None,
        anchor_dt: Optional[datetime] = None,
    ) -> List[SlaInstance]:
        """Start independent FIRST_RESPONSE, RESOLUTION, and optional CUSTOMER_UPDATE timers."""
        all_existing = await self.repo.list_sla_instances_for_ticket(ticket.id)
        gen_existing = [
            i for i in all_existing if i.partner_case_id is None and i.generation == generation
        ]
        return await self._initialize_ticket_timers_for_generation(
            ticket,
            generation=generation,
            existing_in_gen=gen_existing,
            explicit_policy_id=policy_id,
            explicit_anchor_dt=anchor_dt,
            is_recovery=False,
            actor=actor,
            correlation_id=correlation_id,
        )

    async def ensure_ticket_slas(
        self,
        ticket: Ticket,
        *,
        actor: Optional[SupportPrincipal] = None,
        correlation_id: Optional[str] = None,
    ) -> List[SlaInstance]:
        """Idempotent per-timer recovery preserving original generation, policy, and lifecycle anchors."""
        existing = await self.repo.list_sla_instances_for_ticket(ticket.id)
        master_existing = [i for i in existing if i.partner_case_id is None]
        target_gen = max((i.generation for i in master_existing), default=1)
        if ticket.status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}:
            return [i for i in master_existing if i.generation == target_gen]
        gen_existing = [i for i in master_existing if i.generation == target_gen]
        return await self._initialize_ticket_timers_for_generation(
            ticket,
            generation=target_gen,
            existing_in_gen=gen_existing,
            is_recovery=True,
            actor=actor,
            correlation_id=correlation_id,
        )

    async def record_sla_init_failure(
        self,
        ticket: Ticket,
        *,
        reason: str,
        actor: Optional[SupportPrincipal] = None,
        correlation_id: Optional[str] = None,
        partner_case_id: Optional[str] = None,
        partner_id: Optional[str] = None,
    ) -> None:
        """Persist durable operator alert when SLA initialization fails after ticket/case commit."""
        corr = correlation_id or uuid.uuid4().hex
        action = "PARTNER_SLA_INIT_FAILED" if partner_case_id else "SLA_INIT_FAILED"
        alert = AuditLogEntry(
            id=str(uuid.uuid4()),
            actor_id=actor.actor_id if actor else "system",
            actor_type=actor.actor_type.value if actor else "SYSTEM",
            actor_role=actor.role.value if actor else "INTERNAL_SERVICE",
            action=action,
            entity_type="PARTNER_CASE" if partner_case_id else "TICKET",
            entity_id=partner_case_id or ticket.id,
            correlation_id=corr,
            diff={"reason": reason, "priority": ticket.priority.value},
            occurred_at=format_utc(self.clock()),
            ticket_id=ticket.id,
            partner_id=partner_id,
        )
        await self.repo.record_sla_alert(
            alert,
            outbox_payload={
                "id": str(uuid.uuid4()),
                "event_type": action,
                "dedupe_key": f"{action}:{partner_case_id or ticket.id}:{corr}",
                "correlation_id": corr,
                "ticket_id": ticket.id,
                "partner_case_id": partner_case_id,
            },
        )

    async def _initialize_partner_case_timers(
        self,
        partner_case: Any,
        ticket: Ticket,
        *,
        generation: int,
        existing_in_gen: List[SlaInstance],
        explicit_policy_id: Optional[str] = None,
        is_recovery: bool = False,
        actor: Optional[SupportPrincipal] = None,
        correlation_id: Optional[str] = None,
    ) -> List[SlaInstance]:
        corr = correlation_id or uuid.uuid4().hex
        if not is_recovery:
            anchor_dt: Optional[datetime] = self.clock()
        else:
            try:
                anchor_dt = parse_utc(partner_case.created_at) if getattr(partner_case, "created_at", None) else None
            except Exception:
                anchor_dt = None
            if anchor_dt is None:
                await self._record_alert(
                    action="SLA_RECOVERY_FAILED",
                    ticket=ticket,
                    reason=f"Missing partner subcase created_at timestamp anchor for {partner_case.id}",
                    correlation_id=corr,
                    dedupe_key=f"SLA_REC_FAIL:{partner_case.id}:{generation}",
                    actor=actor,
                    partner_case_id=partner_case.id,
                    partner_id=partner_case.partner_id,
                )
                return list(existing_in_gen)

        eff_policy_id = (
            existing_in_gen[0].policy_id
            if existing_in_gen
            else (explicit_policy_id or getattr(partner_case, "sla_policy_ref", None))
        )
        pol = await self.policies.resolve_applicable_policy(
            priority=ticket.priority,
            severity=ticket.severity,
            domain_category=ticket.domain_category,
            category_id=partner_case.issue_category_id or ticket.category_id,
            partner_id=partner_case.partner_id,
            explicit_policy_id=eff_policy_id,
            as_of=anchor_dt if (is_recovery and eff_policy_id is None) else None,
            allow_retired_explicit=eff_policy_id is not None,
        )
        if pol is None:
            await self._record_alert(
                action="PARTNER_SLA_POLICY_MISSING",
                ticket=ticket,
                reason=f"No published SLA policy matched partner {partner_case.partner_id} subcase {partner_case.id}",
                correlation_id=corr,
                dedupe_key=f"PARTNER_SLA_MISSING:{partner_case.id}:{generation}",
                actor=actor,
                partner_case_id=partner_case.id,
                partner_id=partner_case.partner_id,
            )
            return list(existing_in_gen)

        cal = await self._load_calendar_for_policy(pol)
        if not pol.continuous_clock and ticket.priority != Priority.P0 and cal is None:
            raise CanonicalContractUnavailableError(
                "Referenced business calendar missing or unavailable for partner SLA policy"
            )

        existing_types = {i.timer_type for i in existing_in_gen}
        if not pol.timers_seconds.get(SlaTimerType.PARTNER_ACK.value) and not is_recovery:
            await self._record_alert(
                action="SLA_MANDATORY_TIMER_MISSING",
                ticket=ticket,
                reason="Matched partner SLA policy omits mandatory PARTNER_ACK duration",
                correlation_id=corr,
                dedupe_key=f"SLA_MAND_MISSING:{partner_case.id}:{generation}",
                actor=actor,
                partner_case_id=partner_case.id,
                partner_id=partner_case.partner_id,
                extra_diff={"policy_id": pol.id, "missing_timers": ["PARTNER_ACK"]},
            )

        actor_id = actor.actor_id if actor else None
        results: List[SlaInstance] = list(existing_in_gen)
        timer_candidates = [SlaTimerType.PARTNER_ACK]
        if pol.timers_seconds.get(SlaTimerType.PARTNER_RESPONSE.value):
            timer_candidates.append(SlaTimerType.PARTNER_RESPONSE)
        for tt in timer_candidates:
            if tt in existing_types:
                continue
            inst = await self._start_single_timer(
                ticket=ticket,
                partner_case_id=partner_case.id,
                partner_id=partner_case.partner_id,
                timer_type=tt,
                policy=pol,
                calendar=cal,
                generation=generation,
                actor_id=actor_id,
                correlation_id=corr,
                anchor_dt=anchor_dt,
            )
            if inst is not None:
                results.append(inst)
        return results

    async def start_partner_case_sla(
        self,
        partner_case: Any,
        ticket: Ticket,
        *,
        policy_id: Optional[str] = None,
        generation: int = 1,
        actor: Optional[SupportPrincipal] = None,
        correlation_id: Optional[str] = None,
    ) -> List[SlaInstance]:
        """Start independent PARTNER_ACK and optional PARTNER_RESPONSE timers for a subcase."""
        existing = await self.repo.list_sla_instances_for_ticket(
            ticket.id, partner_case_id=partner_case.id
        )
        gen_existing = [i for i in existing if i.generation == generation]
        return await self._initialize_partner_case_timers(
            partner_case,
            ticket,
            generation=generation,
            existing_in_gen=gen_existing,
            explicit_policy_id=policy_id,
            is_recovery=False,
            actor=actor,
            correlation_id=correlation_id,
        )

    async def ensure_partner_case_slas(
        self,
        partner_case: Any,
        ticket: Ticket,
        *,
        actor: Optional[SupportPrincipal] = None,
        correlation_id: Optional[str] = None,
    ) -> List[SlaInstance]:
        """Idempotent partial recovery for partner subcase SLAs preserving created_at anchor & policy."""
        existing = await self.repo.list_sla_instances_for_ticket(
            ticket.id, partner_case_id=partner_case.id
        )
        target_gen = max((i.generation for i in existing), default=1)
        status_val = getattr(partner_case.status, "value", str(partner_case.status))
        if status_val in {"RESOLVED", "CLOSED"}:
            return [i for i in existing if i.generation == target_gen]
        gen_existing = [i for i in existing if i.generation == target_gen]
        return await self._initialize_partner_case_timers(
            partner_case,
            ticket,
            generation=target_gen,
            existing_in_gen=gen_existing,
            is_recovery=True,
            actor=actor,
            correlation_id=correlation_id,
        )

    async def recover_ticket_reopen(
        self,
        ticket: Ticket,
        *,
        generation: int,
        anchor_dt: datetime,
        actor: Optional[SupportPrincipal] = None,
        correlation_id: Optional[str] = None,
    ) -> List[SlaInstance]:
        """Idempotently start or partially repair a reopened SLA generation anchored to reopen time."""
        if generation < 1:
            raise ValidationError("SLA generation must be >= 1")
        if ticket.status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}:
            return []
        instances = await self.repo.list_sla_instances_for_ticket(ticket.id)
        master_instances = [i for i in instances if i.partner_case_id is None]
        gen_existing = [i for i in master_instances if i.generation == generation]
        pinned_policy_id: Optional[str] = None
        for i in sorted(master_instances, key=lambda x: x.generation):
            pinned_policy_id = i.policy_id
            break
        return await self._initialize_ticket_timers_for_generation(
            ticket,
            generation=generation,
            existing_in_gen=gen_existing,
            explicit_policy_id=pinned_policy_id,
            explicit_anchor_dt=anchor_dt,
            is_recovery=True,
            actor=actor,
            correlation_id=correlation_id,
        )

    async def _pause_instance(
        self,
        inst: SlaInstance,
        *,
        actor_id: Optional[str],
        reason: str,
        correlation_id: str,
        occurred_at: Optional[datetime] = None,
    ) -> SlaInstance:
        if inst.state not in {SlaState.RUNNING, SlaState.AT_RISK}:
            return inst
        now_dt = occurred_at if occurred_at is not None else self.clock()
        now_str = format_utc(now_dt)
        cal = await self.repo.get_calendar(inst.calendar_id) if inst.calendar_id else None
        resumed_dt = parse_utc(inst.last_resumed_at or inst.started_at)
        elapsed = elapsed_business_seconds(
            resumed_dt,
            now_dt,
            timezone_name=cal.timezone if cal else "UTC",
            working_hours=cal.working_hours if cal else {},
            holidays=cal.holidays if cal else (),
            exceptions=cal.exceptions if cal else (),
            continuous_clock=inst.continuous_clock,
        )
        rem = max(0, inst.remaining_seconds - elapsed)
        updated = SlaInstance(
            id=inst.id,
            ticket_id=inst.ticket_id,
            partner_case_id=inst.partner_case_id,
            partner_id=inst.partner_id,
            timer_type=inst.timer_type,
            policy_id=inst.policy_id,
            policy_version=inst.policy_version,
            calendar_id=inst.calendar_id,
            calendar_version=inst.calendar_version,
            continuous_clock=inst.continuous_clock,
            started_at=inst.started_at,
            last_resumed_at=inst.last_resumed_at,
            deadline_at=inst.deadline_at,
            warning_at=inst.warning_at,
            paused_at=now_str,
            target_seconds=inst.target_seconds,
            remaining_seconds=rem,
            warning_triggered_at=inst.warning_triggered_at,
            breached_at=inst.breached_at,
            state=SlaState.PAUSED,
            generation=inst.generation,
            escalation_level=inst.escalation_level,
            cycle_count=inst.cycle_count,
            completed_at=None,
            row_version=inst.row_version,
            updated_at=now_str,
        )
        ev = SlaEvent(
            id="slae_" + uuid.uuid4().hex[:12],
            instance_id=inst.id,
            ticket_id=inst.ticket_id,
            partner_case_id=inst.partner_case_id,
            event_type=SlaEventType.PAUSED,
            idempotency_key=f"PAUSE:{inst.id}:rv{inst.row_version}",
            actor_id=actor_id,
            reason=reason,
            metadata={"remaining_seconds": rem},
            occurred_at=now_str,
        )
        outbox = {
            "id": str(uuid.uuid4()),
            "event_type": "SLA_PAUSED",
            "dedupe_key": f"SLA_PAUSE:{inst.id}:rv{inst.row_version}",
            "correlation_id": correlation_id,
            "ticket_id": inst.ticket_id,
            "timer_type": inst.timer_type.value,
        }
        saved, _ = await self.repo.transition_sla_instance(
            updated, ev, expected_row_version=inst.row_version, outbox_payload=outbox
        )
        return saved

    async def _resume_instance(
        self,
        inst: SlaInstance,
        policy: Optional[SlaPolicy],
        *,
        actor_id: Optional[str],
        reason: str,
        correlation_id: str,
        occurred_at: Optional[datetime] = None,
    ) -> SlaInstance:
        if inst.state != SlaState.PAUSED:
            return inst
        now_dt = occurred_at if occurred_at is not None else self.clock()
        now_str = format_utc(now_dt)
        cal = await self.repo.get_calendar(inst.calendar_id) if inst.calendar_id else None
        new_dl = _compute_deadline_str(now_dt, inst.remaining_seconds, cal, inst.continuous_clock)
        ratio = policy.warning_ratio_pct if policy else 75
        new_wn = (
            inst.warning_at
            if inst.warning_triggered_at
            else _compute_warning_time(
                now_dt,
                inst.target_seconds,
                inst.remaining_seconds,
                ratio,
                cal,
                inst.continuous_clock,
            )
        )
        resumed_state = SlaState.AT_RISK if inst.warning_triggered_at else SlaState.RUNNING
        updated = SlaInstance(
            id=inst.id,
            ticket_id=inst.ticket_id,
            partner_case_id=inst.partner_case_id,
            partner_id=inst.partner_id,
            timer_type=inst.timer_type,
            policy_id=inst.policy_id,
            policy_version=inst.policy_version,
            calendar_id=inst.calendar_id,
            calendar_version=inst.calendar_version,
            continuous_clock=inst.continuous_clock,
            started_at=inst.started_at,
            last_resumed_at=now_str,
            deadline_at=new_dl,
            warning_at=new_wn,
            paused_at=None,
            target_seconds=inst.target_seconds,
            remaining_seconds=inst.remaining_seconds,
            warning_triggered_at=inst.warning_triggered_at,
            breached_at=inst.breached_at,
            state=resumed_state,
            generation=inst.generation,
            escalation_level=inst.escalation_level,
            cycle_count=inst.cycle_count,
            completed_at=None,
            row_version=inst.row_version,
            updated_at=now_str,
        )
        ev = SlaEvent(
            id="slae_" + uuid.uuid4().hex[:12],
            instance_id=inst.id,
            ticket_id=inst.ticket_id,
            partner_case_id=inst.partner_case_id,
            event_type=SlaEventType.RESUMED,
            idempotency_key=f"RESUME:{inst.id}:rv{inst.row_version}",
            actor_id=actor_id,
            reason=reason,
            metadata={"new_deadline_at": new_dl},
            occurred_at=now_str,
        )
        outbox = {
            "id": str(uuid.uuid4()),
            "event_type": "SLA_RESUMED",
            "dedupe_key": f"SLA_RESUME:{inst.id}:rv{inst.row_version}",
            "correlation_id": correlation_id,
            "ticket_id": inst.ticket_id,
            "timer_type": inst.timer_type.value,
        }
        saved, _ = await self.repo.transition_sla_instance(
            updated, ev, expected_row_version=inst.row_version, outbox_payload=outbox
        )
        return saved

    async def _complete_instance(
        self,
        inst: SlaInstance,
        *,
        actor_id: Optional[str],
        reason: str,
        correlation_id: str,
        occurred_at: Optional[datetime] = None,
    ) -> SlaInstance:
        if inst.state in {SlaState.COMPLETED, SlaState.CANCELLED}:
            return inst
        # Preserve historical breach status record (completed_at is recorded; state stays BREACHED if already breached,
        # OR transitions RUNNING/AT_RISK/PAUSED -> COMPLETED so active partial unique index releases!).
        # Note: breached_at remains preserved on completed breached rows for immutable historical breach reporting.
        now_dt = occurred_at if occurred_at is not None else self.clock()
        now_str = format_utc(now_dt)
        updated = SlaInstance(
            id=inst.id,
            ticket_id=inst.ticket_id,
            partner_case_id=inst.partner_case_id,
            partner_id=inst.partner_id,
            timer_type=inst.timer_type,
            policy_id=inst.policy_id,
            policy_version=inst.policy_version,
            calendar_id=inst.calendar_id,
            calendar_version=inst.calendar_version,
            continuous_clock=inst.continuous_clock,
            started_at=inst.started_at,
            last_resumed_at=inst.last_resumed_at,
            deadline_at=inst.deadline_at,
            warning_at=inst.warning_at,
            paused_at=None,
            target_seconds=inst.target_seconds,
            remaining_seconds=0 if inst.state != SlaState.BREACHED else 0,
            warning_triggered_at=inst.warning_triggered_at,
            breached_at=inst.breached_at,
            state=SlaState.COMPLETED,
            generation=inst.generation,
            escalation_level=inst.escalation_level,
            cycle_count=inst.cycle_count,
            completed_at=now_str,
            row_version=inst.row_version,
            updated_at=now_str,
        )
        ev = SlaEvent(
            id="slae_" + uuid.uuid4().hex[:12],
            instance_id=inst.id,
            ticket_id=inst.ticket_id,
            partner_case_id=inst.partner_case_id,
            event_type=SlaEventType.COMPLETED,
            idempotency_key=f"COMPLETE:{inst.id}:{inst.generation}",
            actor_id=actor_id,
            reason=reason,
            metadata={"was_breached": inst.breached_at is not None, "breached_at": inst.breached_at},
            occurred_at=now_str,
        )
        outbox = {
            "id": str(uuid.uuid4()),
            "event_type": "SLA_COMPLETED",
            "dedupe_key": f"SLA_COMPLETE:{inst.id}:{inst.generation}",
            "correlation_id": correlation_id,
            "ticket_id": inst.ticket_id,
            "timer_type": inst.timer_type.value,
        }
        saved, _ = await self.repo.transition_sla_instance(
            updated, ev, expected_row_version=inst.row_version, outbox_payload=outbox
        )
        return saved

    async def _reset_customer_update_cycle(
        self,
        inst: SlaInstance,
        policy: Optional[SlaPolicy],
        *,
        actor_id: Optional[str],
        reason: str,
        correlation_id: str,
        occurred_at: Optional[datetime] = None,
    ) -> SlaInstance:
        if inst.state in {SlaState.COMPLETED, SlaState.CANCELLED}:
            return inst
        now_dt = occurred_at if occurred_at is not None else self.clock()
        now_str = format_utc(now_dt)
        cal = await self.repo.get_calendar(inst.calendar_id) if inst.calendar_id else None
        new_dl = _compute_deadline_str(now_dt, inst.target_seconds, cal, inst.continuous_clock)
        ratio = policy.warning_ratio_pct if policy else 75
        new_wn = _compute_warning_time(
            now_dt,
            inst.target_seconds,
            inst.target_seconds,
            ratio,
            cal,
            inst.continuous_clock,
        )
        next_cycle = inst.cycle_count + 1
        updated = SlaInstance(
            id=inst.id,
            ticket_id=inst.ticket_id,
            partner_case_id=inst.partner_case_id,
            partner_id=inst.partner_id,
            timer_type=inst.timer_type,
            policy_id=inst.policy_id,
            policy_version=inst.policy_version,
            calendar_id=inst.calendar_id,
            calendar_version=inst.calendar_version,
            continuous_clock=inst.continuous_clock,
            started_at=inst.started_at,
            last_resumed_at=now_str,
            deadline_at=new_dl,
            warning_at=new_wn,
            paused_at=None,
            target_seconds=inst.target_seconds,
            remaining_seconds=inst.target_seconds,
            warning_triggered_at=None,
            breached_at=inst.breached_at,  # preserve historical breach timestamp if any
            state=SlaState.RUNNING,
            generation=inst.generation,
            escalation_level=inst.escalation_level,
            cycle_count=next_cycle,
            completed_at=None,
            row_version=inst.row_version,
            updated_at=now_str,
        )
        ev = SlaEvent(
            id="slae_" + uuid.uuid4().hex[:12],
            instance_id=inst.id,
            ticket_id=inst.ticket_id,
            partner_case_id=inst.partner_case_id,
            event_type=SlaEventType.CYCLE_RESET,
            idempotency_key=f"CYCLE_RESET:{inst.id}:{next_cycle}",
            actor_id=actor_id,
            reason=reason,
            metadata={"cycle_count": next_cycle, "new_deadline_at": new_dl},
            occurred_at=now_str,
        )
        outbox = {
            "id": str(uuid.uuid4()),
            "event_type": "SLA_CYCLE_RESET",
            "dedupe_key": f"SLA_CYCLE:{inst.id}:{next_cycle}",
            "correlation_id": correlation_id,
            "ticket_id": inst.ticket_id,
            "cycle_count": next_cycle,
        }
        saved, _ = await self.repo.transition_sla_instance(
            updated, ev, expected_row_version=inst.row_version, outbox_payload=outbox
        )
        return saved

    async def on_ticket_transition(
        self,
        ticket: Ticket,
        *,
        from_status: TicketStatus,
        to_status: TicketStatus,
        actor: SupportPrincipal,
        reason: Optional[str] = None,
        correlation_id: Optional[str] = None,
        occurred_at: Optional[datetime] = None,
    ) -> None:
        """Apply transition rules: pause, resume, complete, or reopen generation + 1."""
        corr = correlation_id or uuid.uuid4().hex
        instances = await self.repo.list_sla_instances_for_ticket(ticket.id)
        master_instances = [i for i in instances if i.partner_case_id is None]

        # Reopening RESOLVED / CLOSED -> IN_PROGRESS starts a new SLA generation preserving history.
        if from_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED} and to_status == TicketStatus.IN_PROGRESS:
            max_gen = await self.repo.max_generation_for_ticket(ticket.id)
            pinned_policy_id = master_instances[0].policy_id if master_instances else None
            await self.start_ticket_slas(
                ticket,
                policy_id=pinned_policy_id,
                generation=max_gen + 1,
                actor=actor,
                correlation_id=corr,
                anchor_dt=occurred_at,
            )
            return

        if to_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}:
            for inst in master_instances:
                await self._complete_instance(
                    inst,
                    actor_id=actor.actor_id,
                    reason=reason or f"Ticket transitioned to {to_status.value}",
                    correlation_id=corr,
                    occurred_at=occurred_at,
                )
            return

        if to_status in {
            TicketStatus.IN_PROGRESS,
            TicketStatus.WAITING_PARTNER,
            TicketStatus.RESOLUTION_PENDING,
        }:
            has_update_timer = any(
                i.timer_type == SlaTimerType.CUSTOMER_UPDATE
                and i.state in {SlaState.RUNNING, SlaState.PAUSED, SlaState.AT_RISK, SlaState.BREACHED}
                for i in master_instances
            )
            if not has_update_timer and master_instances:
                pol = await self.repo.get_sla_policy(master_instances[0].policy_id)
                if pol is not None:
                    cal = await self._load_calendar_for_policy(pol)
                    await self._start_single_timer(
                        ticket=ticket,
                        partner_case_id=None,
                        partner_id=None,
                        timer_type=SlaTimerType.CUSTOMER_UPDATE,
                        policy=pol,
                        calendar=cal,
                        generation=max(i.generation for i in master_instances),
                        actor_id=actor.actor_id,
                        correlation_id=corr,
                        anchor_dt=occurred_at,
                    )

        if to_status == TicketStatus.WAITING_CUSTOMER:
            for inst in master_instances:
                if inst.continuous_clock:
                    continue
                pol = await self.repo.get_sla_policy(inst.policy_id)
                if pol and pol.pause_rules.get("pause_on_waiting_customer", False):
                    if inst.timer_type in {SlaTimerType.RESOLUTION, SlaTimerType.CUSTOMER_UPDATE}:
                        await self._pause_instance(
                            inst,
                            actor_id=actor.actor_id,
                            reason=reason or "Paused on WAITING_CUSTOMER",
                            correlation_id=corr,
                            occurred_at=occurred_at,
                        )
            return

        if to_status == TicketStatus.WAITING_PARTNER:
            # Partner delays NEVER automatically pause customer timers unless pinned policy explicitly permits.
            for inst in master_instances:
                if inst.continuous_clock:
                    continue
                pol = await self.repo.get_sla_policy(inst.policy_id)
                if pol and pol.pause_rules.get("pause_on_waiting_partner", False):
                    if inst.timer_type in {SlaTimerType.RESOLUTION, SlaTimerType.CUSTOMER_UPDATE}:
                        await self._pause_instance(
                            inst,
                            actor_id=actor.actor_id,
                            reason=reason or "Paused on WAITING_PARTNER per explicit policy",
                            correlation_id=corr,
                            occurred_at=occurred_at,
                        )
            return

        if from_status in {TicketStatus.WAITING_CUSTOMER, TicketStatus.WAITING_PARTNER} and to_status == TicketStatus.IN_PROGRESS:
            for inst in master_instances:
                if inst.state == SlaState.PAUSED:
                    pol = await self.repo.get_sla_policy(inst.policy_id)
                    await self._resume_instance(
                        inst,
                        pol,
                        actor_id=actor.actor_id,
                        reason=reason or f"Resumed on transition from {from_status.value}",
                        correlation_id=corr,
                        occurred_at=occurred_at,
                    )

    async def on_public_message(
        self,
        ticket: Ticket,
        *,
        sender_type: SenderType,
        visibility: MessageVisibility,
        actor: SupportPrincipal,
        partner_case_id: Optional[str] = None,
        qualifies_for_sla_response: bool = False,
        correlation_id: Optional[str] = None,
        occurred_at: Optional[datetime] = None,
    ) -> None:
        """INTERNAL_ONLY & customer msgs never satisfy SLA response; customer replies resume paused SLAs."""
        if visibility == MessageVisibility.INTERNAL_ONLY:
            return
        corr = correlation_id or uuid.uuid4().hex
        instances = await self.repo.list_sla_instances_for_ticket(ticket.id)

        is_qualifying_agent_or_approved_auto = visibility == MessageVisibility.CUSTOMER_PUBLIC and (
            sender_type == SenderType.AGENT
            or (sender_type == SenderType.SYSTEM and qualifies_for_sla_response)
        )
        if is_qualifying_agent_or_approved_auto:
            for inst in instances:
                if inst.partner_case_id is not None:
                    continue
                if inst.timer_type == SlaTimerType.FIRST_RESPONSE and inst.state not in {
                    SlaState.COMPLETED,
                    SlaState.CANCELLED,
                }:
                    await self._complete_instance(
                        inst,
                        actor_id=actor.actor_id,
                        reason=(
                            "Approved automated response sent"
                            if sender_type == SenderType.SYSTEM
                            else "Public agent response sent"
                        ),
                        correlation_id=corr,
                        occurred_at=occurred_at,
                    )
                elif inst.timer_type == SlaTimerType.CUSTOMER_UPDATE and inst.state not in {
                    SlaState.COMPLETED,
                    SlaState.CANCELLED,
                }:
                    pol = await self.repo.get_sla_policy(inst.policy_id)
                    await self._reset_customer_update_cycle(
                        inst,
                        pol,
                        actor_id=actor.actor_id,
                        reason="Customer update cycle reset after public reply",
                        correlation_id=corr,
                        occurred_at=occurred_at,
                    )

        elif sender_type == SenderType.CUSTOMER:
            for inst in instances:
                if inst.partner_case_id is None and inst.state == SlaState.PAUSED:
                    pol = await self.repo.get_sla_policy(inst.policy_id)
                    await self._resume_instance(
                        inst,
                        pol,
                        actor_id=actor.actor_id,
                        reason="Customer replied",
                        correlation_id=corr,
                        occurred_at=occurred_at,
                    )

        elif sender_type == SenderType.PARTNER and visibility == MessageVisibility.PARTNER_SHARED and partner_case_id is not None:
            for inst in instances:
                if inst.partner_case_id == partner_case_id and inst.timer_type in {
                    SlaTimerType.PARTNER_ACK,
                    SlaTimerType.PARTNER_RESPONSE,
                }:
                    await self._complete_instance(
                        inst,
                        actor_id=actor.actor_id,
                        reason="Partner response recorded",
                        correlation_id=corr,
                        occurred_at=occurred_at,
                    )

    async def on_partner_case_acknowledged(
        self,
        partner_case: Any,
        *,
        actor: SupportPrincipal,
        correlation_id: Optional[str] = None,
        occurred_at: Optional[datetime] = None,
    ) -> None:
        corr = correlation_id or uuid.uuid4().hex
        instances = await self.repo.list_sla_instances_for_ticket(
            partner_case.ticket_id, partner_case_id=partner_case.id
        )
        for inst in instances:
            if inst.timer_type == SlaTimerType.PARTNER_ACK:
                await self._complete_instance(
                    inst,
                    actor_id=actor.actor_id,
                    reason="Partner acknowledged subcase",
                    correlation_id=corr,
                    occurred_at=occurred_at,
                )

    async def on_partner_case_resolved(
        self,
        partner_case: Any,
        *,
        actor: SupportPrincipal,
        correlation_id: Optional[str] = None,
        occurred_at: Optional[datetime] = None,
    ) -> None:
        corr = correlation_id or uuid.uuid4().hex
        instances = await self.repo.list_sla_instances_for_ticket(
            partner_case.ticket_id, partner_case_id=partner_case.id
        )
        for inst in instances:
            await self._complete_instance(
                inst,
                actor_id=actor.actor_id,
                reason="Partner subcase resolved",
                correlation_id=corr,
                occurred_at=occurred_at,
            )

    async def _assert_participant_scoped_access(
        self, verified: SupportPrincipal, ticket: Ticket
    ) -> None:
        if "PARTICIPANT_SCOPED" not in verified.team_scopes:
            return
        if self.phase1b_repo is None:
            raise AuthorizationDeniedError(
                "Participant verification unavailable for scoped specialist access"
            )
        participants = await self.phase1b_repo.list_participants(ticket.id)
        for p in participants:
            if p.revoked_at is not None:
                continue
            if p.actor_id == verified.actor_id:
                return
        raise AuthorizationDeniedError("Scoped specialist is not an active ticket participant")

    @staticmethod
    def _redact_event_for_partner(ev: SlaEvent) -> SlaEvent:
        clean_meta = {
            k: v
            for k, v in ev.metadata.items()
            if k not in {"target_queue_id", "target_actor_id", "notify_roles"}
        }
        return SlaEvent(
            id=ev.id,
            instance_id=ev.instance_id,
            ticket_id=ev.ticket_id,
            partner_case_id=ev.partner_case_id,
            event_type=ev.event_type,
            escalation_level=ev.escalation_level,
            idempotency_key=ev.idempotency_key,
            actor_id=None,
            reason=ev.reason,
            metadata=clean_meta,
            occurred_at=ev.occurred_at,
        )

    async def list_ticket_slas(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> Dict[str, Any]:
        verified = require_human_principal(principal)
        validate_safe_id(ticket_id, "ticket_id")
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        if verified.role == SupportRole.CUSTOMER:
            raise AuthorizationDeniedError(
                "Internal escalation & SLA policy internals are not exposed directly on admin endpoints"
            )
        require_roles(verified, INTERNAL_AGENT_ROLES | PARTNER_ROLES)

        if verified.role in INTERNAL_AGENT_ROLES:
            await self._assert_participant_scoped_access(verified, ticket)

        instances = await self.repo.list_sla_instances_for_ticket(ticket_id)
        events = await self.repo.list_sla_events_for_ticket(ticket_id)
        alerts: List[AuditLogEntry] = []

        if verified.partner_ids or verified.role in PARTNER_ROLES:
            instances = [
                i
                for i in instances
                if i.partner_id is not None and i.partner_id in verified.partner_ids
            ]
            allowed_inst_ids = {i.id for i in instances}
            events = [
                self._redact_event_for_partner(e)
                for e in events
                if e.instance_id in allowed_inst_ids
            ]
        else:
            alerts = await self.repo.list_ticket_config_alerts(ticket_id)

        return {
            "ticket_id": ticket_id,
            "instances": instances,
            "events": events,
            "config_alerts": alerts,
        }

    async def list_partner_case_slas(
        self,
        principal: Optional[SupportPrincipal],
        partner_id: str,
        case_id: str,
    ) -> Dict[str, Any]:
        verified = require_partner(principal, partner_id)
        if self.phase1b_repo is None:
            raise EntityNotFoundError("Partner case repository unavailable")
        case = await self.phase1b_repo.get_partner_case(case_id)
        if case is None or case.partner_id != partner_id:
            raise EntityNotFoundError("Partner subcase not found")
        if verified.partner_ids and case.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied")

        instances = await self.repo.list_sla_instances_for_ticket(
            case.ticket_id, partner_case_id=case_id
        )
        events = await self.repo.list_sla_events_for_ticket(
            case.ticket_id, partner_case_id=case_id
        )
        if verified.role in PARTNER_ROLES:
            events = [self._redact_event_for_partner(e) for e in events]
        return {
            "ticket_id": case.ticket_id,
            "partner_case_id": case_id,
            "partner_id": partner_id,
            "instances": instances,
            "events": events,
        }

    async def list_sla_instances(
        self,
        principal: Optional[SupportPrincipal],
        *,
        state: Optional[SlaState] = None,
        partner_id: Optional[str] = None,
        timer_type: Optional[SlaTimerType] = None,
        limit: int = 100,
    ) -> List[SlaInstance]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        if "PARTICIPANT_SCOPED" in verified.team_scopes and self.phase1b_repo is None:
            raise AuthorizationDeniedError(
                "Scoped specialist cannot list global SLA instances without participant repository"
            )
        if verified.partner_ids:
            if partner_id and partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner scope denied")
            eff_partner = partner_id or (
                next(iter(verified.partner_ids)) if len(verified.partner_ids) == 1 else None
            )
        else:
            eff_partner = partner_id

        states = (
            (state,)
            if state is not None
            else (SlaState.RUNNING, SlaState.AT_RISK, SlaState.BREACHED, SlaState.PAUSED)
        )
        fetch_limit = (
            min(1000, limit * 5)
            if (verified.partner_ids or "PARTICIPANT_SCOPED" in verified.team_scopes)
            else limit
        )
        rows = await self.repo.list_sla_instances_by_state(
            states=states, partner_id=eff_partner, timer_type=timer_type, limit=fetch_limit
        )
        if verified.partner_ids:
            rows = [
                r
                for r in rows
                if r.partner_id is not None and r.partner_id in verified.partner_ids
            ]
        if "PARTICIPANT_SCOPED" in verified.team_scopes and self.phase1b_repo is not None:
            filtered: List[SlaInstance] = []
            cache: Dict[str, bool] = {}
            for r in rows:
                if r.ticket_id not in cache:
                    parts = await self.phase1b_repo.list_participants(r.ticket_id)
                    cache[r.ticket_id] = any(
                        p.revoked_at is None and p.actor_id == verified.actor_id for p in parts
                    )
                if cache[r.ticket_id]:
                    filtered.append(r)
            rows = filtered
        return rows[:limit]
