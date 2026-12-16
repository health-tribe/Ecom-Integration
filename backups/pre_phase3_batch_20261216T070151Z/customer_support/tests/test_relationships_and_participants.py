"""Phase 1B tests for Ticket Relationships and Participants (Cross-Customer, Canonical Validation, Immediate Revocation & RBAC)."""
import asyncio
import pytest

from customer_support.domain.enums import (
    ActionType,
    ApprovalDecision,
    AttachmentVisibility,
    DomainCategory,
    EntityType,
    MessageVisibility,
    ParticipantRole,
    PrincipalType,
    Priority,
    RelationshipType,
    ScanStatus,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    FinancialSafetyError,
    IdempotencyConflictError,
    OwnershipMismatchError,
    ValidationError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
    canonical_json_hash,
)
from customer_support.domain.tickets.assignments import (
    ParticipantService,
    RelationshipService,
)
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.contracts import (
    FailClosedTechnicalIncidentBridge,
)
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceIncidentBridge,
    InMemoryReferencePolicyProvider,
)
from customer_support.middleware.authorization import (
    filter_visible_messages,
    require_attachment_access,
    require_financial_approval_permission,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _sup() -> SupportPrincipal:
    return SupportPrincipal(actor_id="sup-1", actor_type=PrincipalType.ADMIN, role=SupportRole.SUPPORT_SUPERVISOR)


def _agent(aid: str = "agent-1") -> SupportPrincipal:
    return SupportPrincipal(actor_id=aid, actor_type=PrincipalType.ADMIN, role=SupportRole.CUSTOMER_CARE)


def _cust(cid: str) -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=cid,
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )


def test_relationship_cycles_cross_customer_and_duplicates():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(policy_id="pol-1", policy_version_id="pv-1", version=1, rules={}, category_id="cat1")

    inc_bridge = InMemoryReferenceIncidentBridge(allow_test_reference=True)
    inc_bridge.register_incident("PLATFORM", "inc-99", status="OPEN")
    t_svc = TicketService(repo, identity_provider=ident, policy_provider=pol)
    rel_svc_fail_closed = RelationshipService(repo, repo1b)
    rel_svc = RelationshipService(repo, repo1b, incident_bridge=inc_bridge)
    sup = _sup()

    async def _run():
        t1, _ = await t_svc.create_ticket(
            _cust("cust-1"),
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat1", domain_category=DomainCategory.GENERAL,
                subject="T1", description="D1", source_channel=SourceChannel.WEB,
                priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="ik-r1",
            ),
        )
        t2, _ = await t_svc.create_ticket(
            _cust("cust-1"),
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat1", domain_category=DomainCategory.GENERAL,
                subject="T2 dup", description="D2", source_channel=SourceChannel.WEB,
                priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="ik-r2",
            ),
        )
        t2b, _ = await t_svc.create_ticket(
            _cust("cust-1"),
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat1", domain_category=DomainCategory.GENERAL,
                subject="T2b child", description="D2b", source_channel=SourceChannel.WEB,
                priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="ik-r2b",
            ),
        )
        t3_other, _ = await t_svc.create_ticket(
            _cust("cust-2"),
            TicketCreateRequest(
                customer_id="cust-2", category_id="cat1", domain_category=DomainCategory.GENERAL,
                subject="T3 other cust", description="D3", source_channel=SourceChannel.WEB,
                priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="ik-r3",
            ),
        )

        # Self-referencing relationship rejected
        with pytest.raises(ValidationError):
            await rel_svc.create_relationship(
                sup, t1.id, related_ticket_id=t1.id, relation_type=RelationshipType.RELATED
            )

        # Cross-customer PARENT, CHILD, DUPLICATE, RECURRENCE, RELATED are ALL forbidden
        for rel_type in (
            RelationshipType.PARENT,
            RelationshipType.CHILD,
            RelationshipType.DUPLICATE,
            RelationshipType.RECURRENCE,
            RelationshipType.RELATED,
        ):
            with pytest.raises(OwnershipMismatchError):
                await rel_svc.create_relationship(
                    sup, t1.id, related_ticket_id=t3_other.id, relation_type=rel_type
                )

        # Same-customer hierarchy t1 -> t2 -> t2b works, cycle t2b -> t1 rejected
        await rel_svc.create_relationship(
            sup, t1.id, related_ticket_id=t2.id, relation_type=RelationshipType.PARENT
        )
        await rel_svc.create_relationship(
            sup, t2.id, related_ticket_id=t2b.id, relation_type=RelationshipType.PARENT
        )
        with pytest.raises(ValidationError):
            await rel_svc.create_relationship(
                sup, t2b.id, related_ticket_id=t1.id, relation_type=RelationshipType.PARENT
            )

        # Duplicate exact relationship rejected
        with pytest.raises(IdempotencyConflictError):
            await rel_svc.create_relationship(
                sup, t1.id, related_ticket_id=t2.id, relation_type=RelationshipType.PARENT
            )

        # Duplicate relationship does NOT delete t2; customer still sees all own tickets
        await rel_svc.create_relationship(
            sup, t2.id, related_ticket_id=t1.id, relation_type=RelationshipType.DUPLICATE
        )
        cust1_list = await t_svc.list_customer_tickets(_cust("cust-1"))
        assert {item["id"] for item in cust1_list} == {t1.id, t2.id, t2b.id}

        # Cross-customer relationship disclosure prevented
        with pytest.raises(AuthorizationDeniedError):
            await rel_svc.list_relationships(_cust("cust-1"), t1.id)

        # Cross-customer MASS_INCIDENT_ROOT requires incident_ref and canonical incident verification
        with pytest.raises(ValidationError):
            await rel_svc.create_relationship(
                sup, t1.id, related_ticket_id=t3_other.id, relation_type=RelationshipType.MASS_INCIDENT_ROOT
            )
        # Missing canonical incident contract fails closed (503)
        with pytest.raises(CanonicalContractUnavailableError):
            await rel_svc_fail_closed.create_relationship(
                sup, t1.id, related_ticket_id=t3_other.id, relation_type=RelationshipType.MASS_INCIDENT_ROOT, incident_ref="inc-99"
            )
        # Unknown incident_ref rejected (404)
        with pytest.raises(EntityNotFoundError):
            await rel_svc.create_relationship(
                sup, t1.id, related_ticket_id=t3_other.id, relation_type=RelationshipType.MASS_INCIDENT_ROOT, incident_ref="inc-unknown"
            )
        await rel_svc.create_relationship(
            sup, t1.id, related_ticket_id=t3_other.id, relation_type=RelationshipType.MASS_INCIDENT_ROOT, incident_ref="inc-99"
        )
        rels = await rel_svc.list_relationships(sup, t1.id)
        assert any(r.incident_ref == "inc-99" for r in rels)

    asyncio.run(_run())


def test_participants_canonical_validation_immediate_revocation_and_inr_safety():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-1", EntityType.ORDER, "ord-p1")
    ident.register_entity("cust-1", EntityType.ACCOUNT, "cust-1")

    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(policy_id="pol-1", policy_version_id="pv-1", version=1, rules={"requires_approval": True}, category_id="cat1")

    actor_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    actor_prov.register_actor("partner-1-rep", SupportRole.PARTNER_AGENT, partner_ids=frozenset({"partner-1"}))
    actor_prov.register_actor("partner-2-rep", SupportRole.PARTNER_AGENT, partner_ids=frozenset({"partner-2"}))
    actor_prov.register_actor("comp-1", SupportRole.COMPLIANCE_OFFICER)
    actor_prov.register_actor("agent-1", SupportRole.CUSTOMER_CARE)
    actor_prov.register_actor("spec-other", SupportRole.TECHNICAL_ADMIN, partner_ids=frozenset({"partner-other"}))
    actor_prov.register_actor("spec-global", SupportRole.TECHNICAL_ADMIN)

    part_svc_fail_closed = ParticipantService(repo, repo1b)
    part_svc = ParticipantService(repo, repo1b, actor_provider=actor_prov, identity_provider=ident)
    t_svc = TicketService(
        repo,
        identity_provider=ident,
        policy_provider=pol,
        participant_service=part_svc,
    )
    sup = _sup()
    agent = _agent("agent-1")

    async def _run():
        t, _ = await t_svc.create_ticket(
            _cust("cust-1"),
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat1", domain_category=DomainCategory.COMMERCE,
                subject="Participant test", description="Body", source_channel=SourceChannel.WEB,
                priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="ik-ptp-1",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-p1", partner_id="partner-1"),
                ),
            ),
        )

        # Default fail-closed actor/identity providers reject adding participants when backend missing
        with pytest.raises(AuthorizationDeniedError):
            await part_svc_fail_closed.add_participant(
                sup, t.id, actor_id="spec-global", participant_role=ParticipantRole.INTERNAL_SPECIALIST
            )
        with pytest.raises(CanonicalContractUnavailableError):
            await part_svc_fail_closed.add_participant(
                sup, t.id, actor_id="cust-1", participant_role=ParticipantRole.CUSTOMER
            )

        # Conflict with canonical partner scope REJECTED: partner-other specialist cannot join partner-1 ticket!
        with pytest.raises(AuthorizationDeniedError):
            await part_svc.add_participant(
                sup, t.id, actor_id="spec-other", participant_role=ParticipantRole.INTERNAL_SPECIALIST
            )

        spec_other_principal = SupportPrincipal(
            actor_id="spec-other",
            actor_type=PrincipalType.ADMIN,
            role=SupportRole.TECHNICAL_ADMIN,
            partner_ids=frozenset({"partner-other"}),
        )
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.get_admin_ticket(spec_other_principal, t.id)
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.list_messages(spec_other_principal, t.id)
        with pytest.raises(AuthorizationDeniedError):
            require_attachment_access(
                spec_other_principal, t, AttachmentVisibility.PARTNER_SHARED, ScanStatus.CLEAN, partner_id="partner-1"
            )

        # Canonical role & identity validation rejects ghost actor, mismatched role, or mismatched partner
        with pytest.raises(AuthorizationDeniedError):
            await part_svc.add_participant(
                sup, t.id, actor_id="ghost-actor", participant_role=ParticipantRole.INTERNAL_SPECIALIST
            )
        with pytest.raises(AuthorizationDeniedError):
            await part_svc.add_participant(
                sup, t.id, actor_id="agent-1", participant_role=ParticipantRole.COMPLIANCE_OFFICER
            )
        with pytest.raises(AuthorizationDeniedError):
            await part_svc.add_participant(
                sup, t.id, actor_id="partner-2-rep", participant_role=ParticipantRole.PARTNER_REPRESENTATIVE, partner_id="partner-1"
            )

        # Customer and regular agent RBAC boundaries on add_participant
        with pytest.raises(AuthorizationDeniedError):
            await part_svc.add_participant(
                _cust("cust-1"), t.id, actor_id="agent-1", participant_role=ParticipantRole.WATCHER
            )
        with pytest.raises(AuthorizationDeniedError):
            await part_svc.add_participant(
                agent, t.id, actor_id="comp-1", participant_role=ParticipantRole.COMPLIANCE_OFFICER
            )

        # Unrelated partner denied PARTICIPANT_REPRESENTATIVE
        with pytest.raises(AuthorizationDeniedError):
            await part_svc.add_participant(
                sup, t.id, actor_id="partner-2-rep", participant_role=ParticipantRole.PARTNER_REPRESENTATIVE, partner_id="partner-2"
            )

        # Valid partner participant has can_view_internal_notes forced False
        p_partner = await part_svc.add_participant(
            sup,
            t.id,
            actor_id="partner-1-rep",
            participant_role=ParticipantRole.PARTNER_REPRESENTATIVE,
            partner_id="partner-1",
            can_view_internal_notes=True,
        )
        assert p_partner.can_view_internal_notes is False

        # Customer participant verified against CustomerIdentityProvider
        cust_part = await part_svc.add_participant(
            sup, t.id, actor_id="cust-1", participant_role=ParticipantRole.CUSTOMER, can_view_internal_notes=True
        )
        assert cust_part.can_view_internal_notes is False

        await t_svc.post_message(sup, t.id, "Public customer update", visibility=MessageVisibility.CUSTOMER_PUBLIC)
        await t_svc.post_message(sup, t.id, "Secret internal clinical note", visibility=MessageVisibility.INTERNAL_ONLY)
        all_msgs = await t_svc.list_messages(sup, t.id)
        assert [m.body for m in filter_visible_messages(_cust("cust-1"), t, all_msgs)] == ["Public customer update"]

        # Immediate revocation & strict intersection for genuinely platform-wide ticket-scoped specialist
        spec_global = SupportPrincipal(
            actor_id="spec-global",
            actor_type=PrincipalType.ADMIN,
            role=SupportRole.TECHNICAL_ADMIN,
            partner_ids=frozenset(),
            team_scopes=frozenset({"PARTICIPANT_SCOPED"}),
        )
        # Before active participant: denied ticket access and filtered out of ticket list
        assert await t_svc.list_admin_tickets(spec_global) == []
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.get_admin_ticket(spec_global, t.id)
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.list_messages(spec_global, t.id)

        # Grant active INTERNAL_SPECIALIST participant (can_view_internal_notes=False, can_reply=True)
        p_spec = await part_svc.add_participant(
            sup,
            t.id,
            actor_id="spec-global",
            participant_role=ParticipantRole.INTERNAL_SPECIALIST,
            can_view_internal_notes=False,
            can_reply=True,
        )
        assert [row.id for row in await t_svc.list_admin_tickets(spec_global)] == [t.id]
        assert (await t_svc.get_admin_ticket(spec_global, t.id)).id == t.id
        # Effective permissions = canonical ∩ participant flags: INTERNAL_ONLY stripped, internal post blocked!
        spec_msgs = await t_svc.list_messages(spec_global, t.id)
        assert [m.body for m in spec_msgs] == ["Public customer update"]
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.post_message(spec_global, t.id, "Should not post internal", visibility=MessageVisibility.INTERNAL_ONLY)
        await t_svc.post_message(spec_global, t.id, "Specialist reply", visibility=MessageVisibility.CUSTOMER_PUBLIC)

        # Participant membership still NEVER grants CLINICAL_RESTRICTED or financial approval
        with pytest.raises(AuthorizationDeniedError):
            require_attachment_access(
                spec_global, t, AttachmentVisibility.CLINICAL_RESTRICTED, ScanStatus.CLEAN
            )

        # Revoke spec-global -> immediate revocation of all ticket-specific read/reply access!
        await part_svc.revoke_participant(sup, t.id, p_spec.id)
        assert await t_svc.list_admin_tickets(spec_global) == []
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.get_admin_ticket(spec_global, t.id)
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.list_messages(spec_global, t.id)
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.post_message(spec_global, t.id, "After revoke", visibility=MessageVisibility.CUSTOMER_PUBLIC)

        # Read-only participant narrowing (can_reply=False blocks reply even for Customer Care agent)
        p_watch = await part_svc.add_participant(
            sup, t.id, actor_id="agent-1", participant_role=ParticipantRole.WATCHER,
            can_view_internal_notes=False, can_reply=False,
        )
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.post_message(agent, t.id, "Read-only watcher cannot reply", visibility=MessageVisibility.CUSTOMER_PUBLIC)
        await part_svc.revoke_participant(sup, t.id, p_watch.id)

        # INR financial intent validation & unauthorized approval rejection
        for bad_amt, bad_cur in [("-50.00", "INR"), ("0.00", "INR"), ("10.123", "INR"), ("50.00", "inr")]:
            with pytest.raises(ValidationError):
                await t_svc.propose_resolution_intent(
                    agent, t.id, action_type=ActionType.CUSTOMER_REFUND, command_key=f"cmd-{bad_amt}-{bad_cur}",
                    payload={"reason": "test"}, amount=bad_amt, currency=bad_cur,
                )
        with pytest.raises(ValidationError):
            await t_svc.propose_resolution_intent(
                agent, t.id, action_type=ActionType.CUSTOMER_REFUND, command_key="cmd-no-amt", payload={"reason": "missing"},
            )

        inr_intent = await t_svc.propose_resolution_intent(
            agent, t.id, action_type=ActionType.CUSTOMER_REFUND, command_key="cmd-inr-ok",
            payload={"reason": "damaged"}, amount="499.00", currency="INR",
        )
        assert inr_intent.amount == "499.00" and inr_intent.currency == "INR"

        unauthorized_approvers = [
            _cust("cust-1"),
            agent,
            spec_global,
            SupportPrincipal(actor_id="ops-1", actor_type=PrincipalType.ADMIN, role=SupportRole.OPERATIONS_ADMIN),
            SupportPrincipal(actor_id="tech-1", actor_type=PrincipalType.ADMIN, role=SupportRole.TECHNICAL_ADMIN),
            SupportPrincipal(actor_id="comp-1", actor_type=PrincipalType.ADMIN, role=SupportRole.COMPLIANCE_OFFICER),
            SupportPrincipal(actor_id="p1-admin", actor_type=PrincipalType.PARTNER, role=SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-1"})),
            SupportPrincipal(actor_id="svc-1", actor_type=PrincipalType.INTERNAL_SERVICE, role=SupportRole.INTERNAL_SERVICE),
        ]
        for unauth in unauthorized_approvers:
            with pytest.raises(AuthorizationDeniedError):
                t_svc.record_approval_decision(
                    unauth, inr_intent, decision=ApprovalDecision.APPROVED, payload_hash=inr_intent.payload_hash
                )
        # Tampered hash or maker-checker rejected; second FINANCE_ADMIN approves
        fin = SupportPrincipal(actor_id="fin-1", actor_type=PrincipalType.ADMIN, role=SupportRole.FINANCE_ADMIN)
        with pytest.raises(FinancialSafetyError):
            require_financial_approval_permission(fin, inr_intent, payload_hash=canonical_json_hash({"tampered": True}))
        rec = t_svc.record_approval_decision(
            fin, inr_intent, decision=ApprovalDecision.APPROVED, payload_hash=inr_intent.payload_hash
        )
        assert rec.decision == ApprovalDecision.APPROVED

        # Participant removal + audit check
        revoked_p = await part_svc.revoke_participant(sup, t.id, p_partner.id)
        assert revoked_p.revoked_at is not None and revoked_p.revoked_by == sup.actor_id
        assert await part_svc.list_participants(sup, t.id, include_revoked=False) == [cust_part]
        assert len(await part_svc.list_participants(sup, t.id, include_revoked=True)) == 4
        audits = await t_svc.list_audit_log(sup, ticket_id=t.id)
        actions = {a.action for a in audits}
        assert "TICKET_PARTICIPANT_ADDED" in actions
        assert "TICKET_PARTICIPANT_REVOKED" in actions

    asyncio.run(_run())
