"""Isolated Local Reference Customer Support Server + Seed Fixture for Flutter (Phase 5B) & Web Admin (Phase 5A).

Runs strictly locally on 127.0.0.1 using customer_support/'s reference SQLite & InMemory adapters.
Does NOT modify customer_support/ or shopify/, makes zero AWS/staging/production calls.
"""
import asyncio
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import sys
from typing import Any, Callable, Dict, Optional

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from fastapi import Depends, FastAPI, Header, HTTPException, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from customer_support.api.router import create_support_router
from customer_support.domain.automation.ingestion import EventIngestionService
from customer_support.domain.automation.rules import AutomationRuleService
from customer_support.domain.automation.worker import AutomationAndRecoveryWorker
from customer_support.domain.categories.service import CategoryService
from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    Priority,
    PrincipalType,
    QueueScope,
    Severity,
    SupportRole,
)
from customer_support.domain.evidence.service import EvidenceService
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.notifications.service import (
    NotificationDispatcher,
    NotificationTemplateService,
)
from customer_support.domain.partner_cases.service import PartnerSupportService
from customer_support.domain.phase4a.service import (
    FeedbackService,
    KnowledgeBaseService,
    ReportingService,
)
from customer_support.domain.phase4c.callback_service import HumanSupportService
from customer_support.domain.phase4c.service import ChatService
from customer_support.domain.queues.service import QueueService
from customer_support.domain.resolution.gateway import CommandGateway
from customer_support.domain.resolution.service import ResolutionService
from customer_support.domain.routing.service import RoutingEngine
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.tickets.assignments import (
    AssignmentService,
    ParticipantService,
    RelationshipService,
)
from customer_support.domain.tickets.service import TicketService
from customer_support.domain.admin_ops.service import AdminOpsService
from customer_support.integrations.evidence_sandbox import LocalSandboxEvidenceStorageProvider
from customer_support.integrations.notification_adapters import InMemoryNotificationDeliveryProvider
from customer_support.integrations.phase3a_adapters import (
    InMemoryPhase3AApprovalBridge,
    InMemoryPhase3ACommerceActionBridge,
    InMemoryPhase3APaymentFinancialBridge,
    InMemoryPhase3ARewardsWalletBridge,
)
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceCatalogAttributionProvider,
    InMemoryReferenceFulfilmentResolver,
    InMemoryReferenceHistoricalRoutingBridge,
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceIncidentBridge,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePolicyProvider,
    InMemoryReferenceRewardsWalletBridge,
    InMemoryReferenceShipmentTrackingBridge,
)
from customer_support.middleware.context_resolver import ContextResolver
from customer_support.middleware.partner_resolver import PartnerResolver
from customer_support.persistence.sqlite_callbacks import SQLiteCallbackRepository
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_phase3a import SQLitePhase3ARepository
from customer_support.persistence.sqlite_phase3b import SQLitePhase3BRepository
from customer_support.persistence.sqlite_phase3c import SQLitePhase3CRepository
from customer_support.persistence.sqlite_phase4a import SQLitePhase4ARepository
from customer_support.persistence.sqlite_phase4c import SQLitePhase4CRepository
from customer_support.persistence.sqlite_admin_ops import SQLiteAdminOpsRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def build_local_reference_app(
    db_path: Path,
    sandbox_dir: Path,
    port: int,
    *,
    clock: Optional[Callable[[], datetime]] = None,
) -> FastAPI:
    for _env_key in ("HT_ENV", "APP_ENV", "FLAVOR", "ENVIRONMENT"):
        _val = (os.environ.get(_env_key) or "").strip().lower()
        if _val in {"prod", "production", "staging", "stage"}:
            raise RuntimeError(
                f"QA local reference support server cannot start in {_env_key}={_val!r}"
            )

    db_path.parent.mkdir(parents=True, exist_ok=True)
    sandbox_dir.mkdir(parents=True, exist_ok=True)

    core = SQLiteReferenceTicketRepository(str(db_path), allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p2b = SQLitePhase2BRepository(core)
    p2c = SQLitePhase2CRepository(core)
    p3a = SQLitePhase3ARepository(core)
    p3b = SQLitePhase3BRepository(core)
    p3c = SQLitePhase3CRepository(core)
    p4a = SQLitePhase4ARepository(core)
    p4c = SQLitePhase4CRepository(core)
    cb_repo = SQLiteCallbackRepository(core)
    admin_ops_repo = SQLiteAdminOpsRepository(core)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    cat_attr = InMemoryReferenceCatalogAttributionProvider(allow_test_reference=True)
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    partners = InMemoryReferencePartnerProvider(allow_test_reference=True)
    actors = InMemoryReferenceActorProvider(allow_test_reference=True)
    incidents = InMemoryReferenceIncidentBridge(allow_test_reference=True)
    routing_br = InMemoryReferenceHistoricalRoutingBridge(allow_test_reference=True)
    fulfil = InMemoryReferenceFulfilmentResolver(allow_test_reference=True)
    ship = InMemoryReferenceShipmentTrackingBridge(allow_test_reference=True)
    class _HookableQaPaymentBridge(InMemoryPhase3APaymentFinancialBridge):
        """Local QA bridge notifying persisted commerce order state on executed refunds."""

        def __init__(self, *, allow_test_reference: bool = False) -> None:
            super().__init__(allow_test_reference=allow_test_reference)
            self.on_refund_executed: Optional[Callable[[Dict[str, Any]], None]] = None

        async def execute_customer_refund(
            self,
            command_key: str,
            order_id: Optional[str],
            payment_id: str,
            amount: str,
            currency: str,
            payload_hash: str,
        ) -> Dict[str, Any]:
            was_cached = command_key in self._executed_by_command
            res = await super().execute_customer_refund(
                command_key, order_id, payment_id, amount, currency, payload_hash
            )
            if (
                not was_cached
                and res.get("status") == "SUCCEEDED"
                and self.on_refund_executed is not None
            ):
                self.on_refund_executed(
                    {
                        "command_key": command_key,
                        "order_id": order_id,
                        "payment_id": payment_id,
                        "amount": amount,
                        "currency": currency,
                        "result": dict(res),
                    }
                )
            return res

    pay_br = _HookableQaPaymentBridge(allow_test_reference=True)
    com_br = InMemoryPhase3ACommerceActionBridge(allow_test_reference=True)
    rew_br = InMemoryPhase3ARewardsWalletBridge(allow_test_reference=True)
    appr_br = InMemoryPhase3AApprovalBridge(allow_test_reference=True)
    chat_rew = InMemoryReferenceRewardsWalletBridge(allow_test_reference=True)
    class _HttpSandboxStorageProvider(LocalSandboxEvidenceStorageProvider):
        def __init__(self, root: Path, *, http_port: int, allow_test_reference: bool = False) -> None:
            super().__init__(root, allow_test_reference=allow_test_reference)
            self._http_port = http_port

        async def create_presigned_upload(
            self, object_key: str, mime_type: str, max_bytes: int, sha256: str
        ) -> Dict[str, Any]:
            contract = await super().create_presigned_upload(object_key, mime_type, max_bytes, sha256)
            key = str(contract.get("object_key") or object_key).lstrip("/")
            contract["upload_url"] = f"http://127.0.0.1:{self._http_port}/local-storage/{key}"
            contract["method"] = "PUT"
            return contract

    storage = _HttpSandboxStorageProvider(
        sandbox_dir,
        http_port=port,
        allow_test_reference=True,
    )
    notif_prov = InMemoryNotificationDeliveryProvider(allow_test_reference=True)

    # Register synthetic test tokens & verified contacts
    cust1 = SupportPrincipal(
        actor_id="cust-demo-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-cust-1",
    )
    cust2 = SupportPrincipal(
        actor_id="cust-demo-2",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-cust-2",
    )
    ops1 = SupportPrincipal(
        actor_id="ops-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.OPERATIONS_ADMIN,
    )
    sup1 = SupportPrincipal(
        actor_id="sup-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.SUPPORT_SUPERVISOR,
    )
    fin1 = SupportPrincipal(
        actor_id="fin-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.FINANCE_ADMIN,
    )
    comp1 = SupportPrincipal(
        actor_id="comp-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.COMPLIANCE_OFFICER,
    )
    care1 = SupportPrincipal(
        actor_id="care-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.CUSTOMER_CARE,
    )
    tech1 = SupportPrincipal(
        actor_id="tech-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.TECHNICAL_ADMIN,
    )
    super1 = SupportPrincipal(
        actor_id="super-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.SUPER_ADMIN,
    )
    partner1 = SupportPrincipal(
        actor_id="partner-admin-1",
        actor_type=PrincipalType.PARTNER,
        role=SupportRole.PARTNER_ADMIN,
        partner_ids=frozenset({"partner-1"}),
    )
    partner_forme = SupportPrincipal(
        actor_id="partner-forme-admin-1",
        actor_type=PrincipalType.PARTNER,
        role=SupportRole.PARTNER_ADMIN,
        partner_ids=frozenset({"partner-forme"}),
    )
    principals = {
        "Bearer cust-token-1": cust1,
        "Bearer cust-token-2": cust2,
        "Bearer care-token-1": care1,
        "Bearer ops-token-1": ops1,
        "Bearer sup-token-1": sup1,
        "Bearer fin-token-1": fin1,
        "Bearer comp-token-1": comp1,
        "Bearer tech-token-1": tech1,
        "Bearer super-token-1": super1,
        "Bearer partner-token-1": partner1,
        "Bearer partner-forme-token-1": partner_forme,
    }
    for tok, pr in principals.items():
        ident.register_token(tok.replace("Bearer ", ""), pr)
    actors.register_actor("care-1", SupportRole.CUSTOMER_CARE)
    actors.register_actor("ops-1", SupportRole.OPERATIONS_ADMIN)
    actors.register_actor("sup-1", SupportRole.SUPPORT_SUPERVISOR)
    actors.register_actor("fin-1", SupportRole.FINANCE_ADMIN)
    actors.register_actor("comp-1", SupportRole.COMPLIANCE_OFFICER)
    actors.register_actor("tech-1", SupportRole.TECHNICAL_ADMIN)
    actors.register_actor("super-1", SupportRole.SUPER_ADMIN)
    actors.register_actor("partner-admin-1", SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-1"}))
    actors.register_actor("partner-forme-admin-1", SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-forme"}))
    actors.register_assignee("care-1", "default")
    actors.register_assignee("ops-1", "default")
    actors.register_assignee("sup-1", "default")
    actors.register_assignee("ops-1", "q-safety")
    actors.register_assignee("sup-1", "q-safety")

    ident.register_contact("cust-demo-1", "cref-cust-demo-1", "•••• 4821")
    ident.register_contact("cust-demo-2", "cref-cust-demo-2", "•••• 9910")

    for et, eid in (
        (EntityType.ORDER, "ord-deliv-1"),
        (EntityType.ORDER, "ord-dmg-1"),
        (EntityType.PAYMENT, "pay-1"),
        (EntityType.REWARD_TX, "rew-1"),
        (EntityType.WALLET, "wallet-cust-demo-1"),
        (EntityType.CHALLENGE, "chal-1"),
    ):
        ident.register_entity("cust-demo-1", et, eid)
    ident.register_entity("cust-demo-2", EntityType.ORDER, "ord-cust2-1")

    cat_attr.register_attribution(
        EntityType.ORDER,
        "ord-deliv-1",
        brand_id="brand-purefuel",
        brand_name="PureFuel Nutrition",
        product_id="prod-whey-1",
        product_name="PureFuel Whey Isolate 1kg",
        sku_id="SKU-WHEY-1",
        batch_number="BATCH-PF-2026A",
        partner_id="partner-1",
        fulfilment_provider="SHOPIFY",
        shipment_id="ship-deliv-1",
    )
    cat_attr.register_attribution(
        EntityType.ORDER,
        "ord-dmg-1",
        brand_id="brand-hydrosip",
        brand_name="HydroSip Gear",
        product_id="prod-sip-1",
        product_name="HydroSip Steel Flask",
        sku_id="SKU-SIP-1",
        batch_number="BATCH-HS-11",
        partner_id="partner-1",
        fulfilment_provider="SHOPIFY",
        shipment_id="ship-dmg-1",
    )
    partners.register_partner("partner-1", name="PureFuel Wellness", active=True)
    partners.register_partner("partner-forme", name="FORME Nutrition", active=True)
    pol.register_policy(
        policy_id="pol-default",
        policy_version_id="pol-default-v1",
        version=1,
        rules={"auto": True},
        category_id=None,
    )
    orders.register_order(
        "cust-demo-1",
        "ord-deliv-1",
        order_reference="#HT-5001",
        total_paid="1299.00",
        remaining_refundable="1299.00",
        lines=[{"line_id": "ln-d1", "sku": "SKU-WHEY-1", "qty": 1, "partner_id": "partner-1"}],
    )
    orders._orders[("cust-demo-1", "ord-deliv-1")]["status"] = "DELIVERED"
    orders._orders[("cust-demo-1", "ord-deliv-1")]["partner_id"] = "partner-1"
    orders.register_order(
        "cust-demo-1",
        "ord-dmg-1",
        order_reference="#HT-5002",
        total_paid="699.00",
        remaining_refundable="699.00",
        lines=[{"line_id": "ln-d2", "sku": "SKU-SIP-1", "qty": 1, "partner_id": "partner-1"}],
    )
    orders._orders[("cust-demo-1", "ord-dmg-1")]["status"] = "DELIVERED"
    orders._orders[("cust-demo-1", "ord-dmg-1")]["partner_id"] = "partner-1"
    pay_br.register_payment(
        "cust-demo-1",
        payment_id="pay-1",
        order_id="ord-deliv-1",
        amount="1299.00",
        remaining_refundable="1299.00",
        currency="INR",
    )
    chat_rew.register_wallet("cust-demo-1", balance="500", currency="COINS")
    chat_rew.register_challenge("cust-demo-1", "chal-1", status="IN_PROGRESS", progress_pct=60)
    partners.register_order_attribution("ord-deliv-1", partner_id="partner-1", provider="SHOPIFY", connection_id="conn-1")
    partners.register_order_attribution("ord-dmg-1", partner_id="partner-1", provider="SHOPIFY", connection_id="conn-1")

    sla_pol = SlaPolicyService(p2b, phase1b_repo=p1b, actor_provider=actors)
    sla_eng = SlaEngine(p2b, sla_pol, core, phase1b_repo=p1b)
    cat_svc = CategoryService(p1b)
    q_svc = QueueService(p1b, actor_provider=actors)
    routing = RoutingEngine(p1b, queue_service=q_svc)
    assign_svc = AssignmentService(core, p1b, actor_provider=actors)
    partner_svc = PartnerSupportService(core, p1b, partner_registry=partners, sla_engine=sla_eng)
    rel_svc = RelationshipService(core, p1b, incident_bridge=incidents)
    part_svc = ParticipantService(core, p1b, actor_provider=actors, identity_provider=ident)
    ev_svc = EvidenceService(p3b, core, storage, partner_case_repo=p1b)
    tpl_svc = NotificationTemplateService(p3c)
    notif_disp = NotificationDispatcher(p3c, core, notif_prov)
    t_svc = TicketService(
        core, ident, pol, category_service=cat_svc, partner_case_service=partner_svc,
        participant_service=part_svc, sla_engine=sla_eng, phase3a_repo=p3a, evidence_service=ev_svc,
        catalog_attribution_provider=cat_attr, order_provider=orders,
    )
    admin_ops_svc = AdminOpsService(
        admin_ops_repo,
        assignment_service=assign_svc,
        ticket_repo=core,
    )
    gw = CommandGateway(payment_bridge=pay_br, commerce_bridge=com_br, rewards_bridge=rew_br)
    res_svc = ResolutionService(
        p3a, core, gw, order_provider=orders, identity_provider=ident,
        partner_registry=partners, actor_provider=actors, approval_bridge=appr_br,
        ticket_service=t_svc, partner_case_repo=p1b,
    )
    ing_svc = EventIngestionService(p2c)
    auto_rule_svc = AutomationRuleService(p2c)
    auto_worker = AutomationAndRecoveryWorker(
        p2c, core, sla_engine=sla_eng, phase1b_repo=p1b,
        policy_provider=pol, identity_provider=ident, assignment_service=assign_svc,
        partner_case_service=partner_svc, notification_dispatcher=notif_disp,
        resolution_service=res_svc, partner_resolver=partners,
    )
    p_resolver = PartnerResolver(partner_registry=partners, historical_routing=routing_br, fulfilment_resolver=fulfil)
    ctx_res = ContextResolver(
        ticket_repo=core, phase1b_repo=p1b, category_service=cat_svc,
        identity_provider=ident, order_provider=orders, partner_resolver=p_resolver,
        shipment_bridge=ship, payment_bridge=pay_br, rewards_bridge=chat_rew,
        incident_bridge=incidents,
    )
    kb_svc = KnowledgeBaseService(p4a)
    fb_svc = FeedbackService(p4a, core)
    rep_svc = ReportingService(p4a, core)
    chat_svc = ChatService(
        repo=p4c, ticket_service=t_svc, knowledge_service=kb_svc, resolution_service=res_svc,
        assignment_service=assign_svc, phase1b_repo=p1b,
        identity_provider=ident, order_provider=orders, shipment_bridge=ship,
        payment_bridge=pay_br, rewards_bridge=chat_rew,
    )
    auto_worker.chat_service = chat_svc
    hs_kwargs: Dict[str, Any] = {
        "repo": cb_repo,
        "ticket_service": t_svc,
        "chat_service": chat_svc,
        "assignment_service": assign_svc,
        "identity_provider": ident,
        "actor_provider": actors,
    }
    if clock is not None:
        hs_kwargs["clock"] = clock
    hs_svc = HumanSupportService(**hs_kwargs)

    # Seed reference fixtures idempotently if DB is empty, and always wire in-memory policy oracle for persisted categories
    async def _seed_once() -> None:
        if not await p2b.list_calendars():
            cal = await sla_pol.create_calendar(
                ops1, code="STD-IST", name="Standard IST", timezone_name="Asia/Kolkata",
                working_hours={d: [("09:00", "18:00")] for d in ("mon", "tue", "wed", "thu", "fri", "sat")} | {"sun": []},
            )
            p2_pol = await sla_pol.create_policy(
                ops1, code="P2-STD", name="Standard P2", priority=Priority.P2, calendar_id=cal.id,
                continuous_clock=False, timers_seconds={"FIRST_RESPONSE": 3600, "RESOLUTION": 7200},
            )
            await sla_pol.publish_policy(ops1, p2_pol.id, expected_row_version=p2_pol.row_version)
            p1_pol = await sla_pol.create_policy(
                ops1, code="P1-STD", name="Standard P1", priority=Priority.P1, calendar_id=cal.id,
                continuous_clock=False, timers_seconds={"FIRST_RESPONSE": 1800, "RESOLUTION": 7200},
            )
            await sla_pol.publish_policy(ops1, p1_pol.id, expected_row_version=p1_pol.row_version)
            p3_pol = await sla_pol.create_policy(
                ops1, code="P3-STD", name="Standard P3", priority=Priority.P3, calendar_id=cal.id,
                continuous_clock=False, timers_seconds={"FIRST_RESPONSE": 7200, "RESOLUTION": 14400},
            )
            await sla_pol.publish_policy(ops1, p3_pol.id, expected_row_version=p3_pol.row_version)
            p0_pol = await sla_pol.create_policy(
                ops1, code="P0-SAFETY", name="Urgent Safety P0", priority=Priority.P0, domain_category=DomainCategory.FOOD_SAFETY,
                calendar_id=cal.id, continuous_clock=True, timers_seconds={"FIRST_RESPONSE": 600, "RESOLUTION": 3600},
            )
            await sla_pol.publish_policy(ops1, p0_pol.id, expected_row_version=p0_pol.row_version)

            for code, name, dom, prio, sev, safe, ev_req, schema in (
                ("COMMERCE", "Order or missing item issue", DomainCategory.COMMERCE, Priority.P2, Severity.MEDIUM, False, False, None),
                ("DELIVERY", "Delivered but not received", DomainCategory.DELIVERY, Priority.P2, Severity.MEDIUM, False, False, None),
                ("DAMAGED", "Item damaged or defective", DomainCategory.PRODUCT, Priority.P2, Severity.MEDIUM, False, True, {"schema_id": "schema-damaged", "version": 1, "evidence_required": True, "fields": [{"name": "damage_type", "label": "Type of damage", "field_type": "SINGLE_SELECT", "required": True, "options": ["Broken seal", "Leaked", "Cracked container"]}]}),
                ("PAYMENT", "Payment or refund issue", DomainCategory.PAYMENTS, Priority.P1, Severity.HIGH, False, False, None),
                ("REWARD", "Rewards or challenge issue", DomainCategory.REWARDS, Priority.P2, Severity.MEDIUM, False, False, None),
                ("FOOD_SAFETY", "Food safety / expired product", DomainCategory.FOOD_SAFETY, Priority.P0, Severity.CRITICAL, True, False, None),
                ("OTHER", "Other issue", DomainCategory.GENERAL, Priority.P3, Severity.LOW, False, False, None),
            ):
                await cat_svc.create_category(
                    ops1, code=code, name=name, domain_category=dom,
                    default_priority=prio, default_severity=sev, default_policy_id="pol-default",
                    is_safety_critical=safe, evidence_required=ev_req, form_schema=schema,
                )

            a1 = await kb_svc.create_draft(
                ops1, slug="tracking", title="Where can I track my order?",
                body="Open Orders or Help Centre -> Track my order to inspect latest shipment status.",
                summary="Track active deliveries and shipments.",
                domain_category=DomainCategory.DELIVERY,
            )
            await kb_svc.publish_article(sup1, a1.id, expected_row_version=a1.row_version)
            a2 = await kb_svc.create_draft(
                ops1, slug="callback", title="How do callback requests work?",
                body="Select Talk to Human -> Request a callback with a preferred window and consent.",
                summary="Learn how customer callbacks and advisory windows work.",
                domain_category=DomainCategory.GENERAL,
            )
            await kb_svc.publish_article(sup1, a2.id, expected_row_version=a2.row_version)

        if not await p1b.list_queues():
            q_def = await q_svc.create_queue(
                ops1,
                code="GENERAL",
                name="General Operations Queue",
                scope=QueueScope.PLATFORM,
                queue_id="default",
            )
            for ag_id in ("care-1", "ops-1", "sup-1"):
                await q_svc.upsert_member(ops1, q_def.id, agent_id=ag_id)

        # Ensure copied golden QA DB also reflects the authoritative Asia/Kolkata 09:00-18:00 launch default
        cb_cfg_existing = await cb_repo.get_channel_config("CALLBACK_REQUEST")
        if cb_cfg_existing is not None and cb_cfg_existing.updated_by == "LAUNCH_DEFAULT":
            from customer_support.domain.phase4c_callbacks import (
                DEFAULT_CALLBACK_WINDOWS,
                default_callback_operating_hours,
            )
            await hs_svc.update_channel_config(
                ops1,
                "CALLBACK_REQUEST",
                enabled=cb_cfg_existing.enabled,
                operating_timezone="Asia/Kolkata",
                operating_hours=default_callback_operating_hours(),
                holidays=cb_cfg_existing.holidays,
                callback_windows=DEFAULT_CALLBACK_WINDOWS,
                sla_target_seconds=cb_cfg_existing.sla_target_seconds,
                max_attempts=cb_cfg_existing.max_attempts,
                expected_row_version=cb_cfg_existing.row_version,
            )
        existing_queues = {q.code: q for q in await p1b.list_queues()}
        if "SAFETY_COMPLIANCE" not in existing_queues:
            q_safe = await q_svc.create_queue(
                ops1,
                code="SAFETY_COMPLIANCE",
                name="Food Safety & Compliance Queue",
                scope=QueueScope.PLATFORM,
                queue_id="q-safety",
            )
            for ag_id in ("ops-1", "sup-1"):
                await q_svc.upsert_member(ops1, q_safe.id, agent_id=ag_id)

        if not await p1b.get_partner_profile("partner-1"):
            await partner_svc.upsert_partner_profile(
                ops1,
                partner_id="partner-1",
                partner_name="PureFuel Wellness",
            )
        if not await p1b.get_partner_profile("partner-forme"):
            await partner_svc.upsert_partner_profile(
                ops1,
                partner_id="partner-forme",
                partner_name="FORME Nutrition",
            )

        if not await p3a.list_resolution_policies():
            await res_svc.create_policy(
                fin1,
                code="RES-STD-1",
                name="Standard Resolution Policy",
                initial_config={
                    "max_refund_amount": "2000.00",
                    "auto_approve_max_amount": "50.00",
                    "maker_checker_required": True,
                    "closure_window_days": 7,
                },
            )

        for cat in await p1b.list_categories():
            pol.register_policy(
                policy_id="pol-default",
                policy_version_id="pol-default-v1",
                version=1,
                rules={"auto": True},
                category_id=cat.id,
            )

    asyncio.run(_seed_once())

    def resolve_principal(authorization: Optional[str] = Header(default=None)) -> SupportPrincipal:
        if not authorization:
            raise HTTPException(status_code=401, detail="Authentication required")
        pr = principals.get(authorization.strip())
        if pr is None:
            raise HTTPException(status_code=401, detail="Invalid synthetic token")
        return pr

    router = create_support_router(
        t_svc,
        principal_dependency=resolve_principal,
        category_service=cat_svc,
        queue_service=q_svc,
        routing_engine=routing,
        assignment_service=assign_svc,
        partner_service=partner_svc,
        relationship_service=rel_svc,
        participant_service=part_svc,
        context_resolver=ctx_res,
        sla_policy_service=sla_pol,
        sla_engine=sla_eng,
        event_ingestion_service=ing_svc,
        automation_rule_service=auto_rule_svc,
        automation_worker=auto_worker,
        resolution_service=res_svc,
        evidence_service=ev_svc,
        notification_template_service=tpl_svc,
        notification_dispatcher=notif_disp,
        knowledge_service=kb_svc,
        feedback_service=fb_svc,
        reporting_service=rep_svc,
        chat_service=chat_svc,
        human_support_service=hs_svc,
        admin_ops_service=admin_ops_svc,
        require_sla=True,
    )
    app = FastAPI(title="Health Tribe Local Reference Support Server")
    app.state.qa_support_refs = {
        "ident": ident,
        "orders": orders,
        "cat_attr": cat_attr,
        "partners": partners,
        "pol": pol,
        "principals": principals,
        "fulfil": fulfil,
        "ship": ship,
        "pay_br": pay_br,
        "com_br": com_br,
        "rew_br": rew_br,
        "chat_rew": chat_rew,
        "partner_svc": partner_svc,
        "p1b": p1b,
        "p3a": p3a,
        "ops1": ops1,
        "fin1": fin1,
        "hs_svc": hs_svc,
        "cb_repo": cb_repo,
        "res_svc": res_svc,
        "t_svc": t_svc,
    }
    raw_allowed = (os.environ.get("HT_QA_ALLOWED_ORIGINS") or "").strip()
    allowed_origins = (
        [o.strip() for o in raw_allowed.split(",") if o.strip()]
        if raw_allowed
        else [
            "http://127.0.0.1:4173",
            "http://localhost:4173",
            "http://127.0.0.1:4175",
            "http://localhost:4175",
            "http://192.168.1.16:4173",
            "http://127.0.0.1:5173",
            "http://localhost:5173",
        ]
    )
    app.add_middleware(
        CORSMiddleware,
        allow_origins=allowed_origins,
        allow_origin_regex=None,
        allow_credentials=False,
        allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
        allow_headers=[
            "Authorization",
            "Cache-Control",
            "Content-Type",
            "Accept",
            "Idempotency-Key",
            "X-Requested-With",
        ],
    )
    app.include_router(router)

    @app.get("/health")
    async def health_check() -> Dict[str, Any]:
        return {
            "status": "ok",
            "mode": "local_reference",
            "db_path": str(db_path),
            "port": port,
        }

    @app.put("/local-storage/{object_path:path}")
    async def local_storage_put(object_path: str, request: Request) -> Dict[str, Any]:
        # Local sandbox object storage receiver (strictly rejects Authorization Bearer leakage)
        if request.headers.get("authorization"):
            raise HTTPException(status_code=400, detail="Bearer token must not be sent to storage")
        data = await request.body()
        ver = storage.upload_bytes_simulated(object_path, data)
        return {"stored": object_path, "version": ver, "size": len(data)}

    return app


if __name__ == "__main__":
    import uvicorn

    port = int(os.environ.get("HT_SUPPORT_PORT", "8765"))
    db_file = Path(os.environ.get("HT_SUPPORT_REF_DB", str(REPO_ROOT / "backups/local_reference_support/support_reference.db")))
    sbx_dir = Path(os.environ.get("HT_SUPPORT_SANDBOX_DIR", str(REPO_ROOT / "backups/local_reference_support/sandbox")))
    application = build_local_reference_app(db_file, sbx_dir, port)
    print(f"LOCAL_SUPPORT_SERVER: http://127.0.0.1:{port} DB={db_file}")
    uvicorn.run(application, host="127.0.0.1", port=port, log_level="warning")
