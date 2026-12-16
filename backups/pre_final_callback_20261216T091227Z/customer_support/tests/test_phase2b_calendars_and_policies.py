"""Phase 2B Business Calendar, DST, Timezone, SLA Policy & Versioning Tests (Python 3.9)."""
import asyncio
from datetime import datetime, timezone
import pytest

from customer_support.domain.enums import (
    DomainCategory,
    PolicyLifecycleStatus,
    Priority,
    Severity,
    SlaTimerType,
    SupportRole,
    PrincipalType,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.phase2b_models import BusinessCalendar, SlaPolicy
from customer_support.domain.sla.calendar import compute_deadline_utc, elapsed_business_seconds, parse_utc
from customer_support.domain.sla.service import SlaPolicyService
from customer_support.integrations.contracts import FailClosedActorAuthorizationProvider
from customer_support.integrations.reference_adapters import InMemoryReferenceActorProvider
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _ops(actor_id="ops-1", partner_ids=frozenset()):
    return SupportPrincipal(
        actor_id=actor_id,
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.OPERATIONS_ADMIN,
        partner_ids=partner_ids,
        session_epoch="se-1",
    )


def _care():
    return SupportPrincipal(
        actor_id="care-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.CUSTOMER_CARE,
        session_epoch="se-2",
    )


def test_business_calendar_timezones_weekends_holidays_exceptions_and_dst():
    # Split shifts in Asia/Kolkata: 09:00-13:00 & 14:00-18:00 (8 business hours/day = 28,800s)
    wh_ist = {
        "mon": [("09:00", "13:00"), ("14:00", "18:00")],
        "tue": [("09:00", "13:00"), ("14:00", "18:00")],
        "wed": [("09:00", "13:00"), ("14:00", "18:00")],
        "thu": [("09:00", "13:00"), ("14:00", "18:00")],
        "fri": [("09:00", "13:00"), ("14:00", "18:00")],
        "sat": [],
        "sun": [],
    }
    # Start Fri 2026-12-18 16:00 IST (= 10:30 UTC), +4h SLA:
    # Fri 16:00-18:00 = 2h; Sat & Sun closed; Mon 2026-12-21 is a holiday;
    # Tue 2026-12-22 09:00-11:00 IST = remaining 2h -> Tue 2026-12-22 11:00 IST (= 05:30 UTC)
    dl = compute_deadline_utc(
        parse_utc("2026-12-18T10:30:00Z"),
        4 * 3600,
        timezone_name="Asia/Kolkata",
        working_hours=wh_ist,
        holidays=("2026-12-21",),
        exceptions=({"date": "2026-12-22", "closed": False, "working_hours": [["09:00", "12:00"]]},),
    )
    assert dl == parse_utc("2026-12-22T05:30:00Z")

    elapsed = elapsed_business_seconds(
        parse_utc("2026-12-18T10:30:00Z"),
        dl,
        timezone_name="Asia/Kolkata",
        working_hours=wh_ist,
        holidays=("2026-12-21",),
        exceptions=({"date": "2026-12-22", "closed": False, "working_hours": [["09:00", "12:00"]]},),
    )
    assert elapsed == 4 * 3600

    # Exception closed overrides regular working day
    dl_ex_closed = compute_deadline_utc(
        parse_utc("2026-12-18T10:30:00Z"),
        4 * 3600,
        timezone_name="Asia/Kolkata",
        working_hours=wh_ist,
        exceptions=({"date": "2026-12-21", "closed": True},),
    )
    assert dl_ex_closed == parse_utc("2026-12-22T05:30:00Z")

    # DST Spring Forward (America/New_York 2026-03-08: 02:00 -> 03:00 skipped, 00:00-04:00 local = 3 real UTC hours!)
    wh_ny = {d: [("00:00", "04:00")] for d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun")}
    el_spring = elapsed_business_seconds(
        parse_utc("2026-03-08T05:00:00Z"),
        parse_utc("2026-03-08T08:00:00Z"),
        timezone_name="America/New_York",
        working_hours=wh_ny,
    )
    assert el_spring == 3 * 3600

    # Ambiguous Fall Back local window (2026-11-01 01:00-02:00 spans both 01:00 EDT->EST passes; [01:15, 01:45] stays bounded)
    el_fall = elapsed_business_seconds(
        parse_utc("2026-11-01T04:00:00Z"),
        parse_utc("2026-11-01T09:00:00Z"),
        timezone_name="America/New_York",
        working_hours=wh_ny,
    )
    assert el_fall == 5 * 3600

    # Nonexistent local gap times on Spring Forward (2026-03-08 02:00-03:00 skipped -> clamp to 07:00Z!)
    el_gap_prefix = elapsed_business_seconds(
        parse_utc("2026-03-08T06:00:00Z"),
        parse_utc("2026-03-08T08:00:00Z"),
        timezone_name="America/New_York",
        working_hours={d: [("01:00", "02:15")] for d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun")},
    )
    assert el_gap_prefix == 3600  # full 01:00..02:00 EST hour preserved
    el_gap_suffix = elapsed_business_seconds(
        parse_utc("2026-03-08T06:00:00Z"),
        parse_utc("2026-03-08T08:00:00Z"),
        timezone_name="America/New_York",
        working_hours={d: [("02:15", "04:00")] for d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun")},
    )
    assert el_gap_suffix == 3600  # full 03:00..04:00 EDT hour preserved
    el_gap_inside = elapsed_business_seconds(
        parse_utc("2026-03-08T05:00:00Z"),
        parse_utc("2026-03-08T09:00:00Z"),
        timezone_name="America/New_York",
        working_hours={d: [("02:15", "02:45")] for d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun")},
    )
    assert el_gap_inside == 0

    # Continuous 24x7 ignores weekends & holidays
    dl_24x7 = compute_deadline_utc(
        parse_utc("2026-12-18T10:30:00Z"),
        4 * 3600,
        timezone_name="Asia/Kolkata",
        working_hours={},
        holidays=("2026-12-18",),
        continuous_clock=True,
    )
    assert dl_24x7 == parse_utc("2026-12-18T14:30:00Z")

    # Invalid configurations fail strictly
    with pytest.raises(ValidationError):
        BusinessCalendar(id="c1", code="BAD_TZ", version=1, name="Bad", timezone="Mars/Phobos", working_hours=wh_ist)
    with pytest.raises(ValidationError):
        BusinessCalendar(
            id="c2",
            code="OVERLAP",
            version=1,
            name="Overlap",
            timezone="UTC",
            working_hours={"mon": [("09:00", "13:00"), ("12:30", "17:00")]},
        )
    with pytest.raises(ValidationError):
        SlaPolicy(
            id="p-bad-p0",
            code="BAD_P0",
            version=1,
            name="Bad P0",
            status=PolicyLifecycleStatus.DRAFT,
            priority=Priority.P0,
            calendar_id="c1",
            continuous_clock=False,
            timers_seconds={"FIRST_RESPONSE": 900},
        )
    with pytest.raises(ValidationError):
        SlaPolicy(
            id="p-bad-pause",
            code="BAD_PAUSE",
            version=1,
            name="Bad Pause",
            status=PolicyLifecycleStatus.DRAFT,
            priority=Priority.P0,
            continuous_clock=True,
            pause_rules={"pause_on_waiting_customer": True},
            timers_seconds={"FIRST_RESPONSE": 900},
        )


def test_sla_policy_draft_immutability_pinning_rbac_and_simulation():
    t_repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2b_repo = SQLitePhase2BRepository(t_repo)

    fixed_now = [datetime(2026, 12, 16, 4, 0, 0, tzinfo=timezone.utc)]
    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)

    # First check fail-closed canonical assignee validation for escalation rule
    pol_svc_fc = SlaPolicyService(
        p2b_repo,
        phase1b_repo=p1b_repo,
        actor_provider=FailClosedActorAuthorizationProvider(),
        clock=lambda: fixed_now[0],
    )
    pol_svc = SlaPolicyService(
        p2b_repo,
        phase1b_repo=p1b_repo,
        actor_provider=actor_auth,
        clock=lambda: fixed_now[0],
    )

    async def _run():
        ops = _ops()
        care = _care()
        p1_admin = _ops(actor_id="ops-p1", partner_ids=frozenset({"partner-1"}))

        # Unauthorized roles blocked from config creation
        with pytest.raises(AuthorizationDeniedError):
            await pol_svc.create_calendar(
                care,
                code="CAL_IST",
                name="IST",
                timezone_name="Asia/Kolkata",
                working_hours={"mon": [("09:00", "18:00")]},
            )
        with pytest.raises(AuthorizationDeniedError):
            await pol_svc.create_calendar(
                p1_admin,
                code="CAL_PLAT",
                name="Platform Cal",
                timezone_name="UTC",
                is_continuous_24x7=True,
                partner_id=None,
            )

        cal_v1 = await pol_svc.create_calendar(
            ops,
            code="CAL_IST",
            name="IST Standard",
            timezone_name="Asia/Kolkata",
            working_hours={
                d: [("09:00", "18:00")]
                for d in ("mon", "tue", "wed", "thu", "fri")
            },
        )
        assert cal_v1.version == 1

        # Create partner-specific US calendar for partner-2
        cal_p2 = await pol_svc.create_calendar(
            ops,
            code="CAL_P2_US",
            name="Partner 2 US East",
            timezone_name="America/New_York",
            working_hours={d: [("09:00", "17:00")] for d in ("mon", "tue", "wed", "thu", "fri")},
            partner_id="partner-2",
        )
        assert cal_p2.partner_id == "partner-2"

        # Create DRAFT P2 policy -> invisible to resolve_applicable_policy until PUBLISHED
        p2_draft = await pol_svc.create_policy(
            ops,
            code="POL_P2",
            name="P2 Standard",
            priority=Priority.P2,
            calendar_id=cal_v1.id,
            timers_seconds={"FIRST_RESPONSE": 3600, "RESOLUTION": 14400, "CUSTOMER_UPDATE": 7200},
            pause_rules={"pause_on_waiting_customer": True},
        )
        assert p2_draft.status == PolicyLifecycleStatus.DRAFT
        assert await pol_svc.resolve_applicable_policy(priority=Priority.P2) is None

        # Simulate without side effects
        sim = await pol_svc.simulate_policy(ops, p2_draft.id, started_at_utc="2026-12-16T04:00:00Z")
        assert sim["side_effects"] is False
        assert sim["projections"]["FIRST_RESPONSE"]["target_seconds"] == 3600

        # Add escalation rule while DRAFT -> allowed; fail-closed actor auth rejects unverified target_actor_id!
        with pytest.raises(AuthorizationDeniedError):
            await pol_svc_fc.create_escalation_rule(
                ops,
                policy_id=p2_draft.id,
                timer_type=SlaTimerType.RESOLUTION,
                level=1,
                threshold_seconds=900,
                target_actor_id="unverified-actor",
                notify_roles=("SUPPORT_SUPERVISOR",),
            )
        await pol_svc.create_escalation_rule(
            ops,
            policy_id=p2_draft.id,
            timer_type=SlaTimerType.RESOLUTION,
            level=1,
            threshold_seconds=900,
            notify_roles=("SUPPORT_SUPERVISOR",),
        )

        # Publish v1 -> cannot edit published version OR add/mutate escalation rules once published!
        p2_pub = await pol_svc.publish_policy(ops, p2_draft.id, expected_row_version=1)
        assert p2_pub.status == PolicyLifecycleStatus.PUBLISHED
        with pytest.raises(PolicyViolationError):
            await pol_svc.update_draft_policy(ops, p2_pub.id, expected_row_version=p2_pub.row_version, name="Tamper")
        with pytest.raises(PolicyViolationError):
            await pol_svc.create_escalation_rule(
                ops,
                policy_id=p2_pub.id,
                timer_type=SlaTimerType.FIRST_RESPONSE,
                level=1,
                threshold_seconds=300,
                notify_roles=("SUPPORT_SUPERVISOR",),
            )

        # DB trigger enforces calendar & published policy immutability directly at persistence layer
        conn = t_repo._connect()
        try:
            with pytest.raises(Exception):
                conn.execute("UPDATE business_calendars SET timezone = 'UTC' WHERE id = ?", (cal_v1.id,))
            conn.rollback()
            with pytest.raises(Exception):
                conn.execute("UPDATE sla_policies SET warning_ratio_pct = 10 WHERE id = ?", (p2_pub.id,))
            conn.rollback()
        finally:
            if conn.in_transaction:
                conn.rollback()
            t_repo._close_if_needed(conn)

        # Resolve returns v1; creating & publishing cal_v2 + pol_v2 does NOT mutate pol_v1
        cal_v2 = await pol_svc.create_calendar(
            ops,
            code="CAL_IST",
            name="IST Updated",
            timezone_name="Asia/Kolkata",
            working_hours={"mon": [("10:00", "17:00")]},
        )
        assert cal_v2.version == 2
        p2_v2 = await pol_svc.create_policy(
            ops,
            code="POL_P2",
            name="P2 Extended",
            priority=Priority.P2,
            calendar_id=cal_v2.id,
            timers_seconds={"FIRST_RESPONSE": 1800, "RESOLUTION": 7200},
        )
        await pol_svc.publish_policy(ops, p2_v2.id, expected_row_version=1)
        p2_v1_reloaded = await p2b_repo.get_sla_policy(p2_pub.id)
        assert p2_v1_reloaded is not None and p2_v1_reloaded.calendar_version == 1

        # Retire v2 -> resolve returns v1 again cleanly
        await pol_svc.retire_policy(ops, p2_v2.id, expected_row_version=2)
        active = await pol_svc.resolve_applicable_policy(priority=Priority.P2)
        assert active is not None and active.id == p2_pub.id

    asyncio.run(_run())
