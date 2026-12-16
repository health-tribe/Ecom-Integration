"""Phase 1A domain model, multi-domain entity, and validation tests."""
import pytest

from customer_support.domain.enums import (
    ActionType,
    DomainCategory,
    EntityType,
    MessageVisibility,
    PrincipalType,
    Priority,
    SenderType,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import ValidationError
from customer_support.domain.models import (
    PolicyVersionRef,
    ResolutionIntent,
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
    TicketMessage,
    canonical_json_hash,
)


def test_valid_principals_and_invalid_construction():
    cust = SupportPrincipal(
        actor_id="cust-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )
    assert cust.actor_id == "cust-1"

    with pytest.raises(ValidationError):
        SupportPrincipal(
            actor_id="cust-1",
            actor_type=PrincipalType.CUSTOMER,
            role=SupportRole.CUSTOMER,
            session_epoch=None,
        )

    with pytest.raises(ValidationError):
        SupportPrincipal(
            actor_id="partner-user-1",
            actor_type=PrincipalType.PARTNER,
            role=SupportRole.PARTNER_ADMIN,
            partner_ids=frozenset(),
        )

    with pytest.raises(ValidationError):
        SupportPrincipal(
            actor_id="bad actor id with spaces",
            actor_type=PrincipalType.ADMIN,
            role=SupportRole.CUSTOMER_CARE,
        )


def test_orderless_ticket_and_multi_domain_entities():
    orderless = TicketCreateRequest(
        customer_id="cust-1",
        category_id="cat-general",
        domain_category=DomainCategory.GENERAL,
        subject="Need guidance on wellness subscription",
        description="How do I pause my plan?",
        source_channel=SourceChannel.FLUTTER_APP,
        priority=Priority.P4,
        severity=Severity.LOW,
        idempotency_key="idem-orderless-1",
        entity_links=(),
    )
    assert orderless.entity_links == ()
    assert len(orderless.payload_hash()) == 64

    multi_domain_links = (
        TicketEntityLink(entity_type=EntityType.PAYMENT, entity_id="pay-101"),
        TicketEntityLink(entity_type=EntityType.REWARD_TX, entity_id="rew-202"),
        TicketEntityLink(entity_type=EntityType.CHALLENGE, entity_id="chg-303"),
        TicketEntityLink(entity_type=EntityType.DIAGNOSTIC_BOOKING, entity_id="diag-404"),
        TicketEntityLink(entity_type=EntityType.DEVICE, entity_id="dev-505"),
        TicketEntityLink(entity_type=EntityType.ACCOUNT, entity_id="cust-1"),
        TicketEntityLink(entity_type=EntityType.SHIPMENT, entity_id="ship-606", partner_id="p-1"),
    )
    req = TicketCreateRequest(
        customer_id="cust-1",
        category_id="cat-payment",
        domain_category=DomainCategory.PAYMENTS,
        subject="Payment debited without order",
        description="Amount debited twice",
        source_channel=SourceChannel.FLUTTER_APP,
        priority=Priority.P1,
        severity=Severity.HIGH,
        idempotency_key="idem-pay-1",
        entity_links=multi_domain_links,
    )
    assert len(req.entity_links) == 7


def test_invalid_ticket_request_and_resolution_money_validation():
    with pytest.raises(ValidationError):
        TicketCreateRequest(
            customer_id="cust-1",
            category_id="cat-1",
            domain_category=DomainCategory.GENERAL,
            subject="   ",
            description="Valid body",
            source_channel=SourceChannel.WEB,
            priority=Priority.P3,
            severity=Severity.LOW,
            idempotency_key="idem-1",
        )

    with pytest.raises(ValidationError):
        ResolutionIntent(
            id="res-1",
            ticket_id="t-1",
            policy_version_id="pv-1",
            action_type=ActionType.CUSTOMER_REFUND,
            command_key="cmd-1",
            proposed_by="agent-1",
            payload={"reason": "damaged"},
            payload_hash=canonical_json_hash({"reason": "damaged"}),
            amount="100.123",
            currency="INR",
        )

    with pytest.raises(ValidationError):
        ResolutionIntent(
            id="res-2",
            ticket_id="t-1",
            policy_version_id="pv-1",
            action_type=ActionType.CUSTOMER_REFUND,
            command_key="cmd-2",
            proposed_by="agent-1",
            payload={},
            payload_hash=canonical_json_hash({}),
            amount="100.00",
            currency=None,
        )


def test_message_visibility_and_policy_ref_validation():
    with pytest.raises(ValidationError):
        TicketMessage(
            id="m-1",
            ticket_id="t-1",
            sender_id="p-user",
            sender_type=SenderType.PARTNER,
            visibility=MessageVisibility.CUSTOMER_PUBLIC,
            partner_case_id="pc-1",
            body="Private partner thread",
            created_at="2026-12-15T00:00:00Z",
        )

    with pytest.raises(ValidationError):
        PolicyVersionRef(
            policy_id="pol-1",
            policy_version_id="pv-1",
            version=0,
            checksum="a" * 64,
        )
