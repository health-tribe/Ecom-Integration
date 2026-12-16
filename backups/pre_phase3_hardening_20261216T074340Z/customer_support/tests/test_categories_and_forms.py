"""Phase 1B tests for Categories (CAT-01..CAT-08) and Declarative Dynamic Forms."""
import asyncio
import pytest

from customer_support.domain.categories.service import (
    CategoryService,
    seed_reference_categories_for_tests,
)
from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    PrincipalType,
    Priority,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
)
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _ops() -> SupportPrincipal:
    return SupportPrincipal(
        actor_id="ops-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.OPERATIONS_ADMIN,
    )


def _cust(cid: str = "cust-1") -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=cid,
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )


def _setup_stack():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)
    cat_svc = CategoryService(repo1b)
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-1", EntityType.ORDER, "ord-100")
    ident.register_entity("cust-1", EntityType.ORDER_LINE, "line-1")
    ident.register_entity("cust-1", EntityType.SHIPMENT, "shp-1")
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(
        policy_id="pol-std",
        policy_version_id="pol-v1",
        version=1,
        rules={"reopen_allowed": True},
        category_id="cat_damaged",
    )
    t_svc = TicketService(
        repo,
        identity_provider=ident,
        policy_provider=pol,
        category_service=cat_svc,
    )
    return repo, repo1b, cat_svc, pol, t_svc


def test_duplicate_code_circular_hierarchy_and_seed_categories():
    _, _, cat_svc, _, _ = _setup_stack()
    ops = _ops()

    async def _run():
        # Seed reference categories across all required domains (non-brand-specific)
        seeded = seed_reference_categories_for_tests(cat_svc)
        assert len(seeded) >= 13
        created_ids = []
        for item in seeded:
            c = await cat_svc.create_category(ops, **item)
            created_ids.append(c.id)
        assert len(created_ids) == len(seeded)

        # CAT-02: Duplicate code rejected
        with pytest.raises(ValidationError):
            await cat_svc.create_category(
                ops,
                code="ORDER_ISSUE",
                name="Duplicate",
                domain_category=DomainCategory.COMMERCE,
                default_priority=Priority.P2,
                default_severity=Severity.MEDIUM,
            )

        # CAT-01: Circular parent-child A -> B -> C -> A rejected
        a = await cat_svc.create_category(
            ops,
            code="HIER_A",
            name="A",
            domain_category=DomainCategory.GENERAL,
            default_priority=Priority.P3,
            default_severity=Severity.LOW,
        )
        b = await cat_svc.create_category(
            ops,
            code="HIER_B",
            name="B",
            parent_id=a.id,
            domain_category=DomainCategory.GENERAL,
            default_priority=Priority.P3,
            default_severity=Severity.LOW,
        )
        c = await cat_svc.create_category(
            ops,
            code="HIER_C",
            name="C",
            parent_id=b.id,
            domain_category=DomainCategory.GENERAL,
            default_priority=Priority.P3,
            default_severity=Severity.LOW,
        )
        with pytest.raises(ValidationError):
            await cat_svc.update_category(ops, a.id, parent_id=c.id)

    asyncio.run(_run())


def test_internal_visibility_inactive_preservation_and_delete_protection():
    _, _, cat_svc, pol, t_svc = _setup_stack()
    ops = _ops()
    cust = _cust("cust-1")

    async def _run():
        pub = await cat_svc.create_category(
            ops,
            category_id="cat_pub",
            code="PUBLIC_HELP",
            name="Public Help",
            domain_category=DomainCategory.GENERAL,
            default_priority=Priority.P3,
            default_severity=Severity.LOW,
        )
        internal = await cat_svc.create_category(
            ops,
            category_id="cat_int",
            code="INTERNAL_AUDIT_CAT",
            name="Internal Escalation",
            domain_category=DomainCategory.TECHNICAL,
            default_priority=Priority.P1,
            default_severity=Severity.HIGH,
            is_customer_visible=False,
            is_internal_only=True,
        )
        pol.register_policy(
            policy_id="pol-g",
            policy_version_id="pol-g-v1",
            version=1,
            rules={},
            category_id=pub.id,
        )
        pol.register_policy(
            policy_id="pol-i",
            policy_version_id="pol-i-v1",
            version=1,
            rules={},
            category_id=internal.id,
        )

        # CAT-05: Customer list excludes internal-only category
        vis = await cat_svc.list_customer_categories(cust)
        assert [c.id for c in vis] == [pub.id]
        with pytest.raises(AuthorizationDeniedError):
            await t_svc.create_ticket(
                cust,
                TicketCreateRequest(
                    customer_id="cust-1",
                    category_id=internal.id,
                    domain_category=DomainCategory.TECHNICAL,
                    subject="Trying internal",
                    description="Blocked",
                    source_channel=SourceChannel.FLUTTER_APP,
                    priority=Priority.P2,
                    severity=Severity.LOW,
                    idempotency_key="ik-int-1",
                ),
            )

        # Valid customer ticket created
        t, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id=pub.id,
                domain_category=DomainCategory.GENERAL,
                subject="Need help",
                description="General question",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P3,
                severity=Severity.LOW,
                idempotency_key="ik-pub-1",
            ),
        )

        # CAT-07: Historical category referenced by ticket cannot be deleted
        with pytest.raises(PolicyViolationError):
            await cat_svc.delete_category(ops, pub.id)

        # CAT-03 + CAT-04: Deactivate category; new ticket rejected, old ticket preserves history
        await cat_svc.deactivate_category(ops, pub.id)
        with pytest.raises(ValidationError):
            await t_svc.create_ticket(
                cust,
                TicketCreateRequest(
                    customer_id="cust-1",
                    category_id=pub.id,
                    domain_category=DomainCategory.GENERAL,
                    subject="After deactivation",
                    description="Should fail",
                    source_channel=SourceChannel.FLUTTER_APP,
                    priority=Priority.P3,
                    severity=Severity.LOW,
                    idempotency_key="ik-pub-2",
                ),
            )
        reloaded = await t_svc.get_admin_ticket(ops, t.id)
        assert reloaded.category_id == pub.id

    asyncio.run(_run())


def test_dynamic_form_security_and_conditional_required_validation():
    _, _, cat_svc, pol, t_svc = _setup_stack()
    ops = _ops()
    cust = _cust("cust-1")

    async def _run():
        # Reject executable Python/SQL payloads inside form schema
        with pytest.raises(ValidationError):
            await cat_svc.create_category(
                ops,
                code="BAD_FORM_PY",
                name="Bad Py",
                domain_category=DomainCategory.COMMERCE,
                default_priority=Priority.P2,
                default_severity=Severity.MEDIUM,
                form_schema={
                    "schema_id": "frm_bad",
                    "version": 1,
                    "fields": [
                        {
                            "name": "x",
                            "label": "X",
                            "field_type": "TEXT",
                            "visible_when": {"field": "a", "op": "EQ", "value": "eval('1+1')"},
                        }
                    ],
                },
            )
        with pytest.raises(ValidationError):
            await cat_svc.create_category(
                ops,
                code="BAD_FORM_SQL",
                name="Bad SQL",
                domain_category=DomainCategory.COMMERCE,
                default_priority=Priority.P2,
                default_severity=Severity.MEDIUM,
                form_schema={
                    "schema_id": "frm_bad_sql",
                    "version": 1,
                    "fields": [
                        {
                            "name": "x",
                            "label": "X",
                            "field_type": "TEXT",
                            "required_when": {"field": "a", "op": "EQ", "value": "SELECT * FROM tickets;"},
                        }
                    ],
                },
            )

        # CAT-08: Conditional required field + evidence + order-line select
        damaged = await cat_svc.create_category(
            ops,
            category_id="cat_damaged",
            code="DAMAGED_ITEM",
            name="Damaged Item",
            domain_category=DomainCategory.COMMERCE,
            default_priority=Priority.P1,
            default_severity=Severity.HIGH,
            evidence_required=True,
            form_schema={
                "schema_id": "frm_damaged",
                "version": 2,
                "evidence_required": True,
                "min_evidence_count": 1,
                "allowed_entity_types": ["ORDER", "ORDER_LINE"],
                "fields": [
                    {
                        "name": "issue_reason",
                        "label": "Issue Reason",
                        "field_type": "SINGLE_SELECT",
                        "required": True,
                        "options": ["CRUSHED", "EXPIRED"],
                    },
                    {
                        "name": "expiry_date",
                        "label": "Expiry Date",
                        "field_type": "DATE",
                        "visible_when": {"field": "issue_reason", "op": "EQ", "value": "EXPIRED"},
                        "required_when": {"field": "issue_reason", "op": "EQ", "value": "EXPIRED"},
                    },
                    {
                        "name": "line_ref",
                        "label": "Order Line",
                        "field_type": "ORDER_LINE_SELECT",
                        "required": True,
                    },
                ],
            },
        )
        assert damaged.form_schema_version == 2

        # Missing conditional expiry_date when issue_reason == EXPIRED -> rejected
        with pytest.raises(ValidationError):
            await t_svc.create_ticket(
                cust,
                TicketCreateRequest(
                    customer_id="cust-1",
                    category_id="cat_damaged",
                    domain_category=DomainCategory.COMMERCE,
                    subject="Expired bottle",
                    description="Expired on arrival",
                    source_channel=SourceChannel.FLUTTER_APP,
                    priority=Priority.P1,
                    severity=Severity.HIGH,
                    idempotency_key="ik-dmg-1",
                    entity_links=(
                        TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-100"),
                        TicketEntityLink(entity_type=EntityType.ORDER_LINE, entity_id="line-1", line_id="line-1"),
                    ),
                    metadata={
                        "form_data": {"issue_reason": "EXPIRED"},
                        "evidence_refs": ["ev_1"],
                    },
                ),
            )

        # Missing evidence_refs -> rejected
        with pytest.raises(ValidationError):
            await t_svc.create_ticket(
                cust,
                TicketCreateRequest(
                    customer_id="cust-1",
                    category_id="cat_damaged",
                    domain_category=DomainCategory.COMMERCE,
                    subject="Crushed box",
                    description="Box damaged",
                    source_channel=SourceChannel.FLUTTER_APP,
                    priority=Priority.P1,
                    severity=Severity.HIGH,
                    idempotency_key="ik-dmg-2",
                    entity_links=(
                        TicketEntityLink(entity_type=EntityType.ORDER_LINE, entity_id="line-1", line_id="line-1"),
                    ),
                    metadata={"form_data": {"issue_reason": "CRUSHED"}},
                ),
            )

        # Complete valid submission succeeds and pins form_schema_version
        ok, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_damaged",
                domain_category=DomainCategory.COMMERCE,
                subject="Expired bottle",
                description="Past date",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1,
                severity=Severity.HIGH,
                idempotency_key="ik-dmg-3",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.ORDER_LINE, entity_id="line-1", line_id="line-1"),
                ),
                metadata={
                    "form_data": {"issue_reason": "EXPIRED", "expiry_date": "2026-01-01"},
                    "evidence_refs": ["att-001"],
                },
            ),
        )
        assert ok.metadata.get("form_schema_version") == 2

    asyncio.run(_run())
