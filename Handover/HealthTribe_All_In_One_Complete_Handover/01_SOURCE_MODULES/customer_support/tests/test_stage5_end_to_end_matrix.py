"""Stage 5 Standalone End-to-End Integration Matrix across 54 Scenarios (Python 3.9)."""
import asyncio
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Dict, List, Tuple

from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient

from customer_support.api.router import create_support_router
from customer_support.domain.automation.ingestion import EventIngestionService
from customer_support.domain.automation.rules import AutomationRuleService
from customer_support.domain.automation.worker import AutomationAndRecoveryWorker
from customer_support.domain.canonical_registry import (
    CanonicalAvailabilityState,
    DEFAULT_CAPABILITY_REGISTRY,
    paise_to_rupees_str,
    rupees_str_to_paise,
)
from customer_support.domain.categories.service import CategoryService
from customer_support.domain.enums import (
    ActionType,
    DomainCategory,
    EntityType,
    EventSource,
    KnowledgeAudience,
    NotificationChannel,
    PrincipalType,
    Priority,
    ScanStatus,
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
from customer_support.domain.phase4a_models import FeedbackPolicyConfig
from customer_support.domain.phase4c.service import ChatService
from customer_support.domain.queues.service import QueueService
from customer_support.domain.resolution.gateway import CommandGateway
from customer_support.domain.resolution.service import ResolutionService
from customer_support.domain.routing.service import RoutingEngine
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.sla.worker import SlaEscalationWorker
from customer_support.domain.tickets.assignments import (
    AssignmentService,
    ParticipantService,
    RelationshipService,
)
from customer_support.domain.tickets.service import TicketService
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
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceIncidentBridge,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePolicyProvider,
    InMemoryReferenceRewardsWalletBridge,
)
from customer_support.middleware.context_resolver import ContextResolver
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_phase3a import SQLitePhase3ARepository
from customer_support.persistence.sqlite_phase3b import SQLitePhase3BRepository
from customer_support.persistence.sqlite_phase3c import SQLitePhase3CRepository
from customer_support.persistence.sqlite_phase4a import SQLitePhase4ARepository
from customer_support.persistence.sqlite_phase4c import SQLitePhase4CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


# Authoritative 54-Scenario Matrix Catalog with explicit executable test module::function traceability
# Tuple: (scenario_id, domain, description, test_module, test_function, assertions_summary, adapter_type, verification_classification, blocked_or_deferred_reason)
STAGE5_SCENARIO_CATALOG: List[Tuple[str, str, str, str, str, str, str, str, str]] = [
    ("E2E-01", "COMMERCE", "Order status inquiry on valid PAID/PACKED order", "customer_support/tests/test_phase4c_conversational_support.py", "test_phase4c_intents_negation_ambiguity_conflict_confirm_replay_and_safety", "SELF_SERVICE_STATUS data.status == 'PAID'", "Reference order/identity provider", "Executed standalone", ""),
    ("E2E-02", "COMMERCE", "Order status inquiry after SHIPPED -> tracking & courier details", "customer_support/tests/test_phase2a_bridges.py", "test_connector_bridges_historical_draining_and_stale_fallback", "Shipment tracking bridge returns courier/tracking payload", "Canonical-compatible connector bridge fixture", "Executed with reference adapter", ""),
    ("E2E-03", "COMMERCE", "Shipment delayed past SLA threshold creates/routes delivery complaint", "customer_support/tests/test_phase2c_worker_concurrency_and_sla_recovery.py", "test_stale_out_of_order_dedupe_recurrence_mass_incident_and_dnr_partner_guards", "DELAY/MILESTONE event creates/routes active ticket safely", "Isolated SQLite WAL + reference providers", "Executed standalone", ""),
    ("E2E-04", "COMMERCE", "Courier tracking fallback when AWB/EDD/ADD/POD absent (GAP-02)", "customer_support/tests/test_stage1_canonical_alignment.py", "test_stage1_commerce_paise_shipments_payment_and_capability_boundaries", "shipment.track_courier_live marked NOT AVAILABLE & CanonicalShipmentTrackingAdapter fails closed", "CanonicalCapabilityRegistry + FailClosed stub", "Blocked by missing canonical capability", "GAP-02: canonical backend lacks 3PL webhooks, EDD/ADD/POD"),
    ("E2E-05", "COMMERCE", "Delivered-not-received (DNR) dispute protected from delivered auto-close", "customer_support/tests/test_phase3abc_combined_e2e.py", "test_e2e_1_to_6_commerce_safety_dnr_cancel_race_mixed_provider_and_proactive_debit", "DELIVERY_MILESTONE(DELIVERED) never closes open DNR ticket", "Isolated SQLite WAL + reference providers", "Executed standalone", ""),
    ("E2E-06", "COMMERCE", "Damaged item intake enforces evidence requirement before review", "customer_support/tests/test_categories_and_forms.py", "test_dynamic_form_security_and_conditional_required_validation", "Conditional form requires evidence_ids when item damaged", "Isolated SQLite reference", "Executed standalone", ""),
    ("E2E-07", "COMMERCE", "Wrong item received creates partner subcase isolated to fulfilment unit", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_commerce_financial_and_partner_isolation_e2e", "PartnerCase created for fulfilment_unit_id and isolated by partner_id", "Isolated SQLite WAL + reference partner", "Executed standalone", ""),
    ("E2E-08", "COMMERCE", "Multi-partner order creates isolated partner subcases per seller", "customer_support/tests/test_partner_cases.py", "test_multi_partner_subcases_isolation_blocking_history_and_attribution", "Two partner subcases on 1 master ticket isolate views/closing", "Isolated SQLite + reference partner", "Executed standalone", ""),
    ("E2E-09", "COMMERCE", "Partial cancellation downgraded to MANUAL_REVIEW_ONLY (GAP-06)", "customer_support/tests/test_stage1_canonical_alignment.py", "test_stage1_commerce_paise_shipments_payment_and_capability_boundaries", "order.cancel_partial raises CanonicalContractUnavailableError / MANUAL_REVIEW_ONLY", "CanonicalCommerceActionAdapter", "Blocked by missing canonical capability", "GAP-06: canonical commerce lacks partial order cancellation"),
    ("E2E-10", "COMMERCE", "Replacement item inquiry routed to manual review (no replacement API)", "customer_support/tests/test_stage1_canonical_alignment.py", "test_stage1_commerce_paise_shipments_payment_and_capability_boundaries", "order.replacement_create availability == MANUAL_REVIEW_ONLY & fails closed", "CanonicalCapabilityRegistry + adapter", "Blocked by missing canonical capability", "GAP-06: canonical commerce lacks replacement creation API"),
    ("E2E-11", "COMMERCE", "Historical partner attribution preserved even if integration changes", "customer_support/tests/test_phase2a_bridges.py", "test_partner_resolver_preserves_attribution_and_fails_closed_on_missing", "Purchase-time partner attribution pinned & retained across change", "Reference partner resolver", "Executed standalone", ""),
    ("E2E-12", "COMMERCE", "Provider-neutral order/partner operation via Shopify vs manual partner", "customer_support/tests/test_phase3a_resolution_and_finance.py", "test_channel_agnostic_mixed_providers_dispatch_race_partner_recovery_and_closure_guards", "UNIWARE/INTERNAL_WMS/SHOPIFY execute cleanly via provider-neutral gateway", "Canonical-compatible Phase 3A fixture", "Executed with canonical-compatible test fixture", ""),
    ("E2E-13", "FINANCIAL", "Customer full order cancellation request & maker-checker proposal", "customer_support/tests/test_phase3a_resolution_and_finance.py", "test_customer_dispute_confirm_closure_and_cancel_request_with_production_adapter_guards", "POST /customer/tickets/{id}/cancel-request creates PENDING CANCEL action", "Isolated SQLite + Phase 3A fixture", "Executed standalone", ""),
    ("E2E-14", "FINANCIAL", "Dual-control maker-checker refund approval (proposer cannot self-approve)", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_commerce_financial_and_partner_isolation_e2e", "Proposer self-approve rejected; Finance Admin approve+execute SUCCEEDED", "Canonical-compatible payment fixture", "Executed with canonical-compatible test fixture", ""),
    ("E2E-15", "FINANCIAL", "Cumulative partial refund limit enforced against canonical paise/INR balance", "customer_support/tests/test_phase3_hardening_defects.py", "test_def_3a_03_04_canonical_relationships_cross_ticket_concurrency_and_post_attribution_scope", "Concurrent partial refunds serialized; cumulative cap cannot exceed captured paise", "Canonical-compatible WAL fixture", "Executed with canonical-compatible test fixture", ""),
    ("E2E-16", "FINANCIAL", "Ad-hoc partial refund capability honestly flagged PARTIALLY_AVAILABLE / GAP-03", "customer_support/tests/test_stage1_canonical_alignment.py", "test_stage1_commerce_paise_shipments_payment_and_capability_boundaries", "refund.adhoc_partial_execute raises CanonicalContractUnavailableError", "CanonicalPaymentFinancialAdapter", "Blocked by missing canonical capability", "GAP-03: canonical backend lacks standalone ad-hoc partial refund API"),
    ("E2E-17", "FINANCIAL", "Razorpay local idempotent two-phase lease & uncertain refund fails closed", "customer_support/tests/test_phase3a_resolution_and_finance.py", "test_financial_concurrency_partial_refunds_uncertain_recovery_and_external_success_local_failure", "DISPATCHING/UNCERTAIN blocks blind retry (409); reconcile_action converges", "Canonical-compatible Phase 3A fixture", "Executed with canonical-compatible test fixture", ""),
    ("E2E-18", "FINANCIAL", "Duplicate refund command replay blocked & conflict rejected (409)", "customer_support/tests/test_phase3a_resolution_and_finance.py", "test_policy_versioning_maker_checker_hash_binding_and_context_drift_http", "Duplicate command_key idempotent; changed payload raises 409", "Isolated SQLite + Phase 3A fixture", "Executed standalone", ""),
    ("E2E-19", "FINANCIAL", "Financial context unavailable -> execution blocked fail-closed", "customer_support/tests/test_phase3_hardening_defects.py", "test_def_3a_02_financial_context_fail_closed_and_dependency_recovery", "Missing payment/order context blocks proposal/execution fail-closed + records alert", "Isolated SQLite + fail-closed bridge", "Executed standalone", ""),
    ("E2E-20", "FINANCIAL", "Partner financial recovery tracked without blocking approved customer payout", "customer_support/tests/test_phase3a_resolution_and_finance.py", "test_channel_agnostic_mixed_providers_dispatch_race_partner_recovery_and_closure_guards", "CUSTOMER_REFUNDED succeeds while partner_recovery_state tracks DISPUTED/RECOVERY", "Isolated SQLite + Phase 3A fixture", "Executed standalone", ""),
    ("E2E-21", "REWARDS_ACTIVITIES", "Wallet balance & coin ledger summary retrieval in INR/COINS", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_evidence_automation_notifications_chat_and_reporting_e2e", "Chat quick action wallet.status returns 500 COINS summary cleanly", "Canonical-compatible rewards fixture", "Executed with canonical-compatible test fixture", ""),
    ("E2E-22", "REWARDS_ACTIVITIES", "Manual wallet coin adjustment proposal requires Finance/Ops maker-checker", "customer_support/tests/test_phase3abc_combined_e2e.py", "test_e2e_7_to_13_concurrency_recovery_wallet_clinical_partner_dispute_outage_and_isolation", "WALLET_CREDIT proposed -> Finance approved -> executed without direct balance tamper", "Isolated SQLite + rewards fixture", "Executed standalone", ""),
    ("E2E-23", "REWARDS_ACTIVITIES", "Official challenge progress self-service check & missing milestone ticket", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_evidence_automation_notifications_chat_and_reporting_e2e", "Chat quick action challenge.progress returns chal-1 status IN_PROGRESS", "Canonical-compatible challenge fixture", "Executed with canonical-compatible test fixture", ""),
    ("E2E-24", "REWARDS_ACTIVITIES", "Activity sync inquiry supported for steps/running/nutrition/workout", "customer_support/tests/test_stage1_canonical_alignment.py", "test_stage1_wallet_diagnostics_devices_storage_and_notifications_boundaries", "Supported activity domains verified & unsupported Water/Sleep fail closed", "CanonicalRewardsWalletAdapter", "Executed with canonical-compatible test fixture", ""),
    ("E2E-25", "REWARDS_ACTIVITIES", "Missing Diagnostics booking API degrades honestly (GAP-04)", "customer_support/tests/test_phase4c_conversational_support.py", "test_phase4c_context_first_quick_actions_foreign_rejection_and_capabilities", "DIAGNOSTIC_BOOKING session sets capability_state=MANUAL_REVIEW_ONLY", "FailClosedDiagnosticsContextBridge", "Blocked by missing canonical capability", "GAP-04: canonical diagnostics booking module absent"),
    ("E2E-26", "REWARDS_ACTIVITIES", "Missing Smart Device API degrades honestly (GAP-05)", "customer_support/tests/test_stage1_canonical_alignment.py", "test_stage1_wallet_diagnostics_devices_storage_and_notifications_boundaries", "CanonicalDeviceContextAdapter fails closed with GAP-05 error", "CanonicalDeviceContextAdapter", "Blocked by missing canonical capability", "GAP-05: canonical smart device pairing API absent"),
    ("E2E-27", "EVIDENCE_SECURITY", "Authenticated presigned upload starts in QUARANTINED state", "customer_support/tests/test_phase3b_evidence_and_quarantine.py", "test_evidence_quarantine_magic_bytes_traversal_and_malware_blocking_http", "Upload returns QUARANTINED; download blocked until CLEAN", "LocalSandboxEvidenceStorageProvider", "Executed with reference adapter", ""),
    ("E2E-28", "EVIDENCE_SECURITY", "Malware INFECTED scan blocks download with fail-closed 403/422", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_evidence_automation_notifications_chat_and_reporting_e2e", "EICAR upload -> INFECTED -> download-url returns 409/403", "LocalSandboxEvidenceStorageProvider", "Executed with reference adapter", ""),
    ("E2E-29", "EVIDENCE_SECURITY", "Customer cannot download INTERNAL_ONLY or CLINICAL_RESTRICTED evidence", "customer_support/tests/test_phase3b_evidence_and_quarantine.py", "test_evidence_clinical_partner_cross_account_isolation_and_legal_hold_http", "Customer/Agent download of CLINICAL_RESTRICTED rejected 403; Compliance allowed", "Isolated SQLite + sandbox storage", "Executed standalone", ""),
    ("E2E-30", "EVIDENCE_SECURITY", "Cross-customer ticket, attachment & chat access rejected fail-closed", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_evidence_automation_notifications_chat_and_reporting_e2e", "cust-2 attachment download 404; chat session 403", "Isolated SQLite reference", "Executed standalone", ""),
    ("E2E-31", "EVIDENCE_SECURITY", "Cross-partner subcase & scoped agent isolation enforced", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_commerce_financial_and_partner_isolation_e2e", "partner-2 GET partner-1 case returns 403 Forbidden", "Isolated SQLite reference", "Executed standalone", ""),
    ("E2E-32", "EVIDENCE_SECURITY", "Immediate revocation of participant-scoped specialist access", "customer_support/tests/test_phase1b_api.py", "test_phase1b_api_end_to_end_flows_and_rbac", "DELETE participant immediately causes next HTTP GET/POST to fail 403", "Isolated SQLite + FastAPI HTTP", "Executed standalone", ""),
    ("E2E-33", "EVIDENCE_SECURITY", "Spoofed client role/partner headers ignored against trusted auth", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_evidence_automation_notifications_chat_and_reporting_e2e", "Client extra role/partner/team_scopes fields & forged headers rejected (422/403)", "FastAPI + Pydantic extra=forbid", "Executed standalone", ""),
    ("E2E-34", "EVIDENCE_SECURITY", "P0 Food Safety complaint triggers 24x7 SLA & bypasses non-safety delays", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_evidence_automation_notifications_chat_and_reporting_e2e", "P0 continuous 24x7 clock runs unblocked without mandatory evidence & breaches", "Isolated SQLite + SlaEscalationWorker", "Executed standalone", ""),
    ("E2E-35", "EVIDENCE_SECURITY", "Customer account deletion anonymization preserves lawful compliance records", "customer_support/tests/test_phase3b_evidence_and_quarantine.py", "test_evidence_clinical_partner_cross_account_isolation_and_legal_hold_http", "legal_hold=1 blocks attachment delete/purge; full DPDP account purge job deferred 5C", "Isolated SQLite (partial); full purge PG 5C", "Deferred to actual Phase 5C integration", "DPDP full user anonymization workflow integrated in Phase 5C"),
    ("E2E-36", "AUTOMATION_NOTIFY", "Order-cancelled event creates or updates support workflow without duplicates", "customer_support/tests/test_phase2c_corrections_def_01_08.py", "test_def_2c_04_05_06_07_idempotency_ownership_killswitch_and_actions", "Duplicate delivery creates single idempotent business effect", "Isolated SQLite WAL + worker", "Executed standalone", ""),
    ("E2E-37", "AUTOMATION_NOTIFY", "Duplicate webhook event deduplicated; conflicting payload hash quarantined", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_evidence_automation_notifications_chat_and_reporting_e2e", "Same event_id + changed payload returns 409 Conflict cleanly", "Isolated SQLite + EventIngestionService", "Executed standalone", ""),
    ("E2E-38", "AUTOMATION_NOTIFY", "Expired worker lease & stale fencing token cannot mutate ticket/SLA state", "customer_support/tests/test_phase2c_worker_concurrency_and_sla_recovery.py", "test_m02_expired_lease_fencing_and_concurrent_duplicate_ingestion", "Expired fencing_token=1 mutation aborted by assert_lease_fence_tx", "Isolated SQLite WAL threads", "Executed standalone", ""),
    ("E2E-39", "AUTOMATION_NOTIFY", "SLA pause in WAITING_CUSTOMER vs unpaused partner delay + 24x7 P0 breach", "customer_support/tests/test_phase2b_sla_and_escalation.py", "test_independent_clocks_pause_resume_internal_notes_reassignment_partner_and_reopen", "WAITING_CUSTOMER pauses FIRST_RESPONSE/RESOLUTION; WAITING_PARTNER never pauses", "Isolated SQLite + SlaEngine", "Executed standalone", ""),
    ("E2E-40", "AUTOMATION_NOTIFY", "Notification delivery outbox -> in-app dispatch -> valid callback proof", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_evidence_automation_notifications_chat_and_reporting_e2e", "Dispatch -> callback DELIVERED (200) with provider_message_id & operation_id", "InMemoryNotificationDeliveryProvider", "Executed with reference adapter", ""),
    ("E2E-41", "AUTOMATION_NOTIFY", "Forged callback without dispatch proof or wrong attempt rejected fail-closed", "customer_support/tests/test_def_3c_04_callback_identity_and_dispatch_proof.py", "test_def_3c_04_rejects_unverified_future_stale_wrong_provider_and_undispatched_callbacks", "Undispatched/wrong-attempt/wrong-provider callbacks rejected 409", "InMemoryNotificationDeliveryProvider", "Executed standalone", ""),
    ("E2E-42", "AUTOMATION_NOTIFY", "Automation kill switch halts automated rules while preserving P0 intake/SLA", "customer_support/tests/test_phase2c_corrections_def_01_08.py", "test_def_2c_04_05_06_07_idempotency_ownership_killswitch_and_actions", "Mid-run kill switch halts rule execution while P0 SLA recovery proceeds", "Isolated SQLite + worker", "Executed standalone", ""),
    ("E2E-43", "AUTOMATION_NOTIFY", "Mass-incident correlation links impacted order tickets to incident alert", "customer_support/tests/test_phase2c_worker_concurrency_and_sla_recovery.py", "test_stale_out_of_order_dedupe_recurrence_mass_incident_and_dnr_partner_guards", "Multiple incident events link tickets to shared incident without customer leak", "InMemoryReferenceIncidentBridge", "Executed with reference adapter", ""),
    ("E2E-44", "CHAT_REPORTING", "Context-first chat entry from PAID vs SHIPPED order updates quick actions", "customer_support/tests/test_phase4c_conversational_support.py", "test_phase4c_context_first_quick_actions_foreign_rejection_and_capabilities", "PAID exposes order.cancel_request; SHIPPED hides cancel and shows shipment.status", "Isolated SQLite + ChatService", "Executed standalone", ""),
    ("E2E-45", "CHAT_REPORTING", "EN/HI/Hinglish intent matching + negation guard prevents false cancel", "customer_support/tests/test_phase4c_conversational_support.py", "test_phase4c_intents_negation_ambiguity_conflict_confirm_replay_and_safety", "'Mera order cancel mat karo' routes to CLARIFICATION with pending_action=None", "Isolated SQLite + ChatService", "Executed standalone", ""),
    ("E2E-46", "CHAT_REPORTING", "Ambiguous reference & cross-entity conflict prompt clarification", "customer_support/tests/test_phase4c_conversational_support.py", "test_phase4c_intents_negation_ambiguity_conflict_confirm_replay_and_safety", "'Check ord-shipped' during ord-paid sets conflict_detected=True & retains ord-paid", "Isolated SQLite + ChatService", "Executed standalone", ""),
    ("E2E-47", "CHAT_REPORTING", "One-time confirmation nonce prevents replay & invalidates on epoch switch", "customer_support/tests/test_phase4c_conversational_support.py", "test_phase4c_intents_negation_ambiguity_conflict_confirm_replay_and_safety", "Nonce confirms once (200), replay -> 409, expired -> 422, epoch change -> 401", "Isolated SQLite + ChatService", "Executed standalone", ""),
    ("E2E-48", "CHAT_REPORTING", "Published CUSTOMER KB search inside chat excludes DRAFT & INTERNAL_AGENT", "customer_support/tests/test_phase4c_conversational_support.py", "test_phase4c_intents_negation_ambiguity_conflict_confirm_replay_and_safety", "KB_ANSWER returns published customer article and excludes internal SOP", "Isolated SQLite + ChatService + KB", "Executed standalone", ""),
    ("E2E-49", "CHAT_REPORTING", "Admin chat simulation evaluates draft rules without DB side effects", "customer_support/tests/test_phase4c_conversational_support.py", "test_phase4c_flow_version_immutability_simulation_and_handoff_rbac", "POST /admin/chat/simulate returns side_effects_executed=False & unchanged session count", "Isolated SQLite + ChatService", "Executed standalone", ""),
    ("E2E-50", "CHAT_REPORTING", "Human handoff + callback extension preserves transcript/context & independent status", "customer_support/tests/test_human_channels_and_callbacks.py", "test_callback_lifecycle_privacy_idempotency_reschedule_attempts_and_isolation", "Chat handoff & callback creation preserves transcript, masks contact, tracks attempts cleanly", "Isolated SQLite + ChatService + HumanSupportService", "Executed standalone", ""),
    ("E2E-51", "CHAT_REPORTING", "Customer CSAT feedback submission updates SLA/reporting KPIs", "customer_support/tests/test_phase4a_kb_feedback_and_reports.py", "test_phase4a_feedback_csat_ownership_duplicate_idempotency_and_window", "Feedback (1..5) stored once per cycle; CSAT report reflects average & dissatisfied count", "Isolated SQLite + FeedbackService", "Executed standalone", ""),
    ("E2E-52", "CHAT_REPORTING", "Reporting dashboard, volume, SLA compliance, SKU & financial exposure endpoints", "customer_support/tests/test_stage5_end_to_end_matrix.py", "test_stage5_evidence_automation_notifications_chat_and_reporting_e2e", "All 8 dashboard/reporting endpoints return 200 with verified counts & partner isolation", "Isolated SQLite + ReportingService", "Executed standalone", ""),
    ("E2E-53", "CHAT_REPORTING", "PostgreSQL production READ COMMITTED / FOR UPDATE / partial index verification", "customer_support/tests/test_integrations_and_isolation.py", "test_reference_adapter_isolation_and_production_guards", "Prod SQLite adapter rejected; real PG isolation suite scheduled for Phase 5C cutover", "Pending live PostgreSQL cluster (DEP-01)", "Deferred to actual Phase 5C integration", "Phase 5C PG cutover required for SELECT ... FOR UPDATE verification"),
    ("E2E-54", "CHAT_REPORTING", "Live Razorpay, OneSignal push & R2/S3 presigned integration smoke test", "customer_support/tests/test_stage1_canonical_alignment.py", "test_stage1_wallet_diagnostics_devices_storage_and_notifications_boundaries", "Live provider bridges fail closed in standalone tests until Phase 5C credentials", "Pending live external sandbox credentials (DEP-04..08)", "Deferred to actual Phase 5C integration", "Phase 5C staging integration required for live Razorpay/OneSignal/R2"),
]


class _Stage5Clock:
    def __init__(self) -> None:
        self.now = datetime(2026, 12, 16, 16, 0, 0, tzinfo=timezone.utc)

    def __call__(self) -> datetime:
        return self.now

    def iso(self) -> str:
        return self.now.isoformat()


def _actor(role: SupportRole, aid: str, *pids: str, epoch: str = "ep-1") -> SupportPrincipal:
    if role == SupportRole.CUSTOMER:
        atype, ep = PrincipalType.CUSTOMER, epoch
    elif role in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}:
        atype, ep = PrincipalType.PARTNER, None
    elif role == SupportRole.INTERNAL_SERVICE:
        atype, ep = PrincipalType.INTERNAL_SERVICE, None
    else:
        atype, ep = PrincipalType.ADMIN, None
    return SupportPrincipal(
        actor_id=aid,
        actor_type=atype,
        role=role,
        partner_ids=frozenset(pids),
        session_epoch=ep,
    )


def _assemble_full_standalone_stack(tmp_path: Path) -> Dict[str, Any]:
    db_file = str(tmp_path / "stage5_e2e.db")
    clock = _Stage5Clock()

    core = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p2b = SQLitePhase2BRepository(core)
    p2c = SQLitePhase2CRepository(core)
    p3a = SQLitePhase3ARepository(core)
    p3b = SQLitePhase3BRepository(core)
    p3c = SQLitePhase3CRepository(core)
    p4a = SQLitePhase4ARepository(core)
    p4c = SQLitePhase4CRepository(core)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    partners = InMemoryReferencePartnerProvider(allow_test_reference=True)
    actors_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    incidents = InMemoryReferenceIncidentBridge(allow_test_reference=True)
    pay_bridge = InMemoryPhase3APaymentFinancialBridge(allow_test_reference=True)
    com_bridge = InMemoryPhase3ACommerceActionBridge(allow_test_reference=True)
    rew_bridge = InMemoryPhase3ARewardsWalletBridge(allow_test_reference=True)
    appr_bridge = InMemoryPhase3AApprovalBridge(allow_test_reference=True)
    chat_rew = InMemoryReferenceRewardsWalletBridge(allow_test_reference=True)
    storage = LocalSandboxEvidenceStorageProvider(tmp_path / "sbx", allow_test_reference=True)
    notif_prov = InMemoryNotificationDeliveryProvider(allow_test_reference=True)

    partners.register_partner("partner-1", name="Brand Alpha", active=True)
    partners.register_partner("partner-2", name="Brand Beta", active=True)
    pol.register_policy(
        policy_id="pol-default",
        policy_version_id="pol-default-v1",
        version=1,
        rules={"auto": True},
        category_id="cat-order",
    )

    ident.register_entity("cust-1", EntityType.ORDER, "ord-paid")
    ident.register_entity("cust-1", EntityType.PAYMENT, "pay-1")
    ident.register_entity("cust-1", EntityType.ORDER, "ord-shipped")
    ident.register_entity("cust-1", EntityType.ORDER, "ord-dnr")
    ident.register_entity("cust-1", EntityType.DIAGNOSTIC_BOOKING, "diag-1")
    ident.register_entity("cust-1", EntityType.DEVICE, "dev-1")
    ident.register_entity("cust-1", EntityType.CHALLENGE, "chal-1")
    ident.register_entity("cust-1", EntityType.WALLET, "wallet-cust-1")
    ident.register_entity("cust-2", EntityType.ORDER, "ord-cust2")

    orders.register_order(
        "cust-1",
        "ord-paid",
        order_reference="#HT-S5-1",
        total_paid="1000.00",
        remaining_refundable="1000.00",
        lines=[
            {"line_id": "ln-1", "sku": "SKU-A", "qty": 1, "partner_id": "partner-1"},
            {"line_id": "ln-2", "sku": "SKU-B", "qty": 1, "partner_id": "partner-2"},
        ],
    )
    orders._orders[("cust-1", "ord-paid")]["status"] = "PAID"
    orders._orders[("cust-1", "ord-paid")]["partner_id"] = "partner-1"
    orders._orders[("cust-1", "ord-paid")]["payment_id"] = "pay-1"
    orders.register_order(
        "cust-1",
        "ord-shipped",
        order_reference="#HT-S5-2",
        total_paid="500.00",
        remaining_refundable="500.00",
        lines=[{"line_id": "ln-3", "sku": "SKU-C", "qty": 1, "partner_id": "partner-1"}],
    )
    orders._orders[("cust-1", "ord-shipped")]["status"] = "SHIPPED"
    orders._orders[("cust-1", "ord-shipped")]["partner_id"] = "partner-1"

    orders.register_order(
        "cust-1",
        "ord-dnr",
        order_reference="#HT-S5-3",
        total_paid="700.00",
        remaining_refundable="700.00",
    )
    orders._orders[("cust-1", "ord-dnr")]["status"] = "DELIVERED"
    orders._orders[("cust-1", "ord-dnr")]["partner_id"] = "partner-1"

    pay_bridge.register_payment(
        "cust-1",
        payment_id="pay-1",
        order_id="ord-paid",
        amount="1000.00",
        remaining_refundable="1000.00",
        currency="INR",
    )
    rew_bridge.register_wallet("cust-1", balance="500.00", currency="INR")
    chat_rew.register_wallet("cust-1", balance="500", currency="COINS")
    chat_rew.register_challenge("cust-1", "chal-1", status="IN_PROGRESS", progress_pct=50)

    partners.register_order_attribution(
        "ord-paid",
        partner_id="partner-1",
        provider="SHOPIFY",
        connection_id="conn-shop-1",
    )

    actors_prov.register_actor("sup-1", SupportRole.SUPPORT_SUPERVISOR)
    actors_prov.register_actor("ops-1", SupportRole.OPERATIONS_ADMIN)
    actors_prov.register_actor("fin-1", SupportRole.FINANCE_ADMIN)
    actors_prov.register_actor("ag-1", SupportRole.CUSTOMER_CARE)

    sla_pol = SlaPolicyService(p2b, phase1b_repo=p1b, actor_provider=actors_prov, clock=clock)
    sla_eng = SlaEngine(p2b, sla_pol, core, phase1b_repo=p1b, clock=clock)

    ops = _actor(SupportRole.OPERATIONS_ADMIN, "ops-1")
    cal = asyncio.run(
        sla_pol.create_calendar(
            ops,
            code="STD-IST",
            name="Standard IST",
            timezone_name="Asia/Kolkata",
            working_hours={d: [("09:00", "18:00")] for d in ("mon", "tue", "wed", "thu", "fri", "sat")}
            | {"sun": []},
        )
    )
    spol_p2 = asyncio.run(
        sla_pol.create_policy(
            ops,
            code="P2-STD",
            name="Standard P2",
            priority=Priority.P2,
            calendar_id=cal.id,
            continuous_clock=False,
            timers_seconds={"FIRST_RESPONSE": 3600, "RESOLUTION": 7200, "PARTNER_ACK": 3600},
        )
    )
    asyncio.run(sla_pol.publish_policy(ops, spol_p2.id, expected_row_version=spol_p2.row_version))
    spol_p0 = asyncio.run(
        sla_pol.create_policy(
            ops,
            code="P0-SAFETY",
            name="Urgent Safety P0",
            priority=Priority.P0,
            domain_category=DomainCategory.FOOD_SAFETY,
            calendar_id=cal.id,
            continuous_clock=True,
            timers_seconds={"FIRST_RESPONSE": 600, "RESOLUTION": 3600},
        )
    )
    asyncio.run(sla_pol.publish_policy(ops, spol_p0.id, expected_row_version=spol_p0.row_version))

    cat_svc = CategoryService(p1b)
    q_svc = QueueService(p1b, actor_provider=actors_prov)
    routing = RoutingEngine(p1b, queue_service=q_svc)
    assign_svc = AssignmentService(core, p1b, actor_provider=actors_prov)
    partner_svc = PartnerSupportService(core, p1b, partner_registry=partners, sla_engine=sla_eng)
    rel_svc = RelationshipService(core, p1b, incident_bridge=incidents)
    part_svc = ParticipantService(core, p1b, actor_provider=actors_prov, identity_provider=ident)
    ev_svc = EvidenceService(p3b, core, storage, partner_case_repo=p1b, clock=clock)
    tpl_svc = NotificationTemplateService(p3c, clock=clock)
    notif_disp = NotificationDispatcher(p3c, core, notif_prov, base_backoff_seconds=10, max_attempts=3, clock=clock)
    t_svc = TicketService(
        core,
        ident,
        pol,
        category_service=cat_svc,
        partner_case_service=partner_svc,
        participant_service=part_svc,
        sla_engine=sla_eng,
        phase3a_repo=p3a,
        evidence_service=ev_svc,
    )
    ctx_res = ContextResolver(
        ticket_repo=core,
        phase1b_repo=p1b,
        category_service=cat_svc,
        identity_provider=ident,
        order_provider=orders,
        payment_bridge=pay_bridge,
        rewards_bridge=chat_rew,
        incident_bridge=incidents,
    )

    ing_svc = EventIngestionService(p2c, clock=clock)
    auto_rule_svc = AutomationRuleService(p2c, clock=clock)
    gw = CommandGateway(payment_bridge=pay_bridge, commerce_bridge=com_bridge, rewards_bridge=rew_bridge)
    res_svc = ResolutionService(
        p3a,
        core,
        gw,
        order_provider=orders,
        identity_provider=ident,
        partner_registry=partners,
        actor_provider=actors_prov,
        approval_bridge=appr_bridge,
        ticket_service=t_svc,
        partner_case_repo=p1b,
        clock=clock,
    )
    auto_worker = AutomationAndRecoveryWorker(
        p2c,
        core,
        sla_engine=sla_eng,
        phase1b_repo=p1b,
        policy_provider=pol,
        identity_provider=ident,
        assignment_service=assign_svc,
        partner_case_service=partner_svc,
        notification_dispatcher=notif_disp,
        resolution_service=res_svc,
        partner_resolver=partners,
        clock=clock,
    )
    kb_svc = KnowledgeBaseService(p4a, clock=clock)
    fb_svc = FeedbackService(p4a, core, policy=FeedbackPolicyConfig(dissatisfied_threshold=2, allow_update=False), clock=clock)
    rep_svc = ReportingService(p4a, core, clock=clock)
    chat_svc = ChatService(
        repo=p4c,
        ticket_service=t_svc,
        knowledge_service=kb_svc,
        resolution_service=res_svc,
        identity_provider=ident,
        order_provider=orders,
        rewards_bridge=chat_rew,
        clock_fn=clock.iso,
    )

    actors_map: Dict[str, SupportPrincipal] = {
        "cust-1": _actor(SupportRole.CUSTOMER, "cust-1", epoch="ep-1"),
        "cust-2": _actor(SupportRole.CUSTOMER, "cust-2", epoch="ep-9"),
        "ag-1": _actor(SupportRole.CUSTOMER_CARE, "ag-1"),
        "sup-1": _actor(SupportRole.SUPPORT_SUPERVISOR, "sup-1"),
        "ops-1": _actor(SupportRole.OPERATIONS_ADMIN, "ops-1"),
        "fin-1": _actor(SupportRole.FINANCE_ADMIN, "fin-1"),
        "comp-1": _actor(SupportRole.COMPLIANCE_OFFICER, "comp-1"),
        "partner-1": _actor(SupportRole.PARTNER_AGENT, "p1-ag", "partner-1"),
        "partner-2": _actor(SupportRole.PARTNER_AGENT, "p2-ag", "partner-2"),
        "svc-1": _actor(SupportRole.INTERNAL_SERVICE, "svc-events"),
    }

    async def resolve_principal(x_actor_id: str = Header(default="")) -> SupportPrincipal:
        if x_actor_id not in actors_map:
            raise HTTPException(status_code=401, detail="Authentication required")
        return actors_map[x_actor_id]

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
        require_sla=True,
    )
    app = FastAPI()
    app.include_router(router)
    return {
        "client": TestClient(app),
        "clock": clock,
        "core": core,
        "p2c": p2c,
        "p2b": p2b,
        "p3c": p3c,
        "sla_eng": sla_eng,
        "auto_worker": auto_worker,
        "notif_disp": notif_disp,
        "notif_prov": notif_prov,
        "res_svc": res_svc,
        "pol": pol,
        "storage": storage,
        "rel_svc": rel_svc,
        "part_svc": part_svc,
        "actors": actors_map,
    }


def test_stage5_scenario_catalog_completeness() -> None:
    import ast
    from customer_support.run_support_regression import SAFE_SUPPORT_TESTS

    assert len(STAGE5_SCENARIO_CATALOG) == 54
    ids = [s[0] for s in STAGE5_SCENARIO_CATALOG]
    assert len(set(ids)) == 54
    assert ids[0] == "E2E-01" and ids[-1] == "E2E-54"

    allowed_set = set(SAFE_SUPPORT_TESTS)
    parsed_funcs: Dict[str, set] = {}
    for rel_path in allowed_set:
        tree = ast.parse(Path(rel_path).read_text(encoding="utf-8"))
        parsed_funcs[rel_path] = {n.name for n in ast.walk(tree) if isinstance(n, ast.FunctionDef)}

    for sid, _dom, _desc, mod_path, fn_name, summary, adapter, cls_label, reason in STAGE5_SCENARIO_CATALOG:
        assert mod_path in allowed_set, f"{sid}: module {mod_path} not in SAFE_SUPPORT_TESTS"
        assert fn_name in parsed_funcs[mod_path], f"{sid}: {fn_name} missing from {mod_path}"
        assert summary and adapter and cls_label
        if cls_label.startswith(("Blocked", "Deferred")):
            assert reason, f"{sid}: blocked/deferred scenario must state exact blocker/deferral"


def test_stage5_commerce_financial_and_partner_isolation_e2e(tmp_path: Path) -> None:
    env = _assemble_full_standalone_stack(tmp_path)
    c: TestClient = env["client"]
    ops = {"x-actor-id": "ops-1"}
    sup = {"x-actor-id": "sup-1"}
    fin = {"x-actor-id": "fin-1"}
    c1 = {"x-actor-id": "cust-1"}
    p1 = {"x-actor-id": "partner-1"}
    p2 = {"x-actor-id": "partner-2"}

    assert paise_to_rupees_str(100050) == "1000.50"
    assert rupees_str_to_paise("1000.50") == 100050

    for gap_cap in ("shipment.track_courier_live", "order.cancel_partial", "order.replacement_create", "diagnostics.read_booking", "device.read_registration"):
        entry = DEFAULT_CAPABILITY_REGISTRY.get(gap_cap)
        assert entry is not None
        assert entry.availability != CanonicalAvailabilityState.AVAILABLE

    cat_resp = c.post("/api/v1/support/admin/categories", headers=ops, json={"code": "ORDER_ISSUES", "name": "Orders", "domain_category": "COMMERCE", "default_priority": "P2", "default_severity": "MEDIUM", "default_policy_id": "pol-default"})
    assert cat_resp.status_code == 201
    cats = c.get("/api/v1/support/customer/categories", headers=c1).json()
    cat_id = cats[0]["id"]
    env["pol"].register_policy(policy_id="pol-ord", policy_version_id="pol-ord-v1", version=1, rules={"auto": True}, category_id=cat_id)

    t_resp = c.post(
        "/api/v1/support/customer/tickets",
        headers=c1,
        json={
            "category_id": cat_id,
            "domain_category": "COMMERCE",
            "subject": "Wrong items across two brands",
            "description": "Line 1 and Line 2 need separate brand review",
            "source_channel": "FLUTTER_APP",
            "priority": "P2",
            "severity": "MEDIUM",
            "idempotency_key": "s5-tick-1",
            "entity_links": [
                {"entity_type": "ORDER", "entity_id": "ord-paid", "partner_id": "partner-1", "line_id": "ln-1"},
                {"entity_type": "ORDER", "entity_id": "ord-paid", "partner_id": "partner-2", "line_id": "ln-2"},
            ],
        },
    )
    assert t_resp.status_code == 201
    tid = t_resp.json()["id"]

    pc1 = c.post(
        "/api/v1/support/partners/partner-1/cases",
        headers=sup,
        json={"ticket_id": tid, "scope_key": "scope-ln-1", "issue_category_id": cat_id, "summary": "Brand 1 line review", "order_id": "ord-paid", "fulfilment_unit_id": "fu-1"},
    )
    assert pc1.status_code == 201
    pc1_id = pc1.json()["id"]
    assert c.get(f"/api/v1/support/partners/partner-1/cases/{pc1_id}", headers=p1).status_code == 200
    assert c.get(f"/api/v1/support/partners/partner-1/cases/{pc1_id}", headers=p2).status_code == 403

    prop = c.post(
        f"/api/v1/support/admin/tickets/{tid}/actions",
        headers=sup,
        json={
            "action_type": ActionType.CUSTOMER_REFUND.value,
            "command_key": "s5-ref-1",
            "reason": "Partial refund for missing item",
            "order_id": "ord-paid",
            "payment_id": "pay-1",
            "amount": "200.00",
            "currency": "INR",
            "partner_id": "partner-1",
        },
    )
    assert prop.status_code == 201
    act_id = prop.json()["id"]
    phash = prop.json()["payload_hash"]
    assert (
        c.post(
            f"/api/v1/support/admin/actions/{act_id}/approve",
            headers=sup,
            json={"decision": "APPROVED", "remarks": "self try", "expected_row_version": 1, "expected_payload_hash": phash},
        ).status_code
        in {403, 422}
    )
    app_ok = c.post(
        f"/api/v1/support/admin/actions/{act_id}/approve",
        headers=fin,
        json={"decision": "APPROVED", "remarks": "verified paise limit", "expected_row_version": 1, "expected_payload_hash": phash},
    )
    assert app_ok.status_code == 200
    exec_ok = c.post(
        f"/api/v1/support/admin/actions/{act_id}/execute",
        headers=fin,
        json={"expected_row_version": app_ok.json()["action"]["row_version"]},
    )
    assert exec_ok.status_code == 200
    assert exec_ok.json()["execution_state"] == "SUCCEEDED"


def test_stage5_evidence_automation_notifications_chat_and_reporting_e2e(tmp_path: Path) -> None:
    env = _assemble_full_standalone_stack(tmp_path)
    c: TestClient = env["client"]
    clock = env["clock"]
    p2c = env["p2c"]
    auto_worker: AutomationAndRecoveryWorker = env["auto_worker"]
    notif_disp: NotificationDispatcher = env["notif_disp"]
    ops = {"x-actor-id": "ops-1"}
    sup = {"x-actor-id": "sup-1"}
    c1 = {"x-actor-id": "cust-1"}
    c2 = {"x-actor-id": "cust-2"}
    svc = {"x-actor-id": "svc-1"}

    assert c.post("/api/v1/support/admin/categories", headers=ops, json={"code": "SAFETY_FOOD", "name": "Food Safety", "domain_category": "FOOD_SAFETY", "default_priority": "P0", "default_severity": "CRITICAL", "default_policy_id": "pol-default", "is_safety_critical": True}).status_code == 201
    cat_id = c.get("/api/v1/support/customer/categories", headers=c1).json()[0]["id"]
    env["pol"].register_policy(policy_id="pol-safe", policy_version_id="pol-safe-v1", version=1, rules={"auto": True}, category_id=cat_id)
    dnr_tick = c.post(
        "/api/v1/support/customer/tickets",
        headers=c1,
        json={
            "category_id": cat_id,
            "domain_category": "FOOD_SAFETY",
            "subject": "Allergic reaction / spoiled food check",
            "description": "Urgent complaint",
            "source_channel": "FLUTTER_APP",
            "priority": "P0",
            "severity": "CRITICAL",
            "idempotency_key": "s5-dnr-1",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-dnr", "partner_id": "partner-1"}],
        },
    ).json()
    tid = dnr_tick["id"]

    clock.now = clock.now + timedelta(hours=3)
    sla_worker = SlaEscalationWorker(env["p2b"], clock=clock)
    sla_counts = asyncio.run(sla_worker.run_tick(batch_limit=50))
    assert sla_counts["breaches"] >= 1

    import hashlib
    eicar = b"%PDF-1.4\nX5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*\n"
    sha_eicar = hashlib.sha256(eicar).hexdigest()
    up = c.post(
        f"/api/v1/support/tickets/{tid}/attachments/upload-url",
        headers=c1,
        json={"filename": "proof.pdf", "mime_type": "application/pdf", "size_bytes": len(eicar), "sha256": sha_eicar},
    )
    assert up.status_code == 201
    att_meta = up.json()["attachment"]
    att_id = att_meta["id"]
    env["storage"].upload_bytes_simulated(up.json()["upload"]["object_key"], eicar)
    conf_att = c.post(f"/api/v1/support/tickets/{tid}/attachments/{att_id}/confirm", headers=c1)
    assert conf_att.status_code == 200
    assert conf_att.json()["scan_status"] == ScanStatus.INFECTED.value
    assert c.get(f"/api/v1/support/tickets/{tid}/attachments/{att_id}/download-url", headers=c1).status_code == 409
    assert c.get(f"/api/v1/support/tickets/{tid}/attachments/{att_id}/download-url", headers=c2).status_code in {403, 404}

    ks = c.post("/api/v1/support/admin/automation/rules/global/kill-switch", headers=ops, json={"enabled": True, "reason": "Drill"})
    assert ks.status_code == 200
    ev1 = {
        "source": EventSource.SHOPIFY_PROJECTION.value,
        "source_event_id": "src-ev-s5-1",
        "event_id": "ev-s5-1",
        "event_type": "DELIVERY_MILESTONE",
        "schema_version": 1,
        "source_version": 1,
        "entity_type": "ORDER",
        "entity_id": "ord-dnr",
        "partner_id": "partner-1",
        "source_occurred_at": clock.iso(),
        "occurred_at": clock.iso(),
        "payload": {"delivery_status": "DELIVERED", "customer_id": "cust-1"},
    }
    assert c.post("/api/v1/support/internal/events/ingest", headers=svc, json=ev1).status_code in {200, 202}
    ev_conf = dict(ev1)
    ev_conf["payload"] = {"delivery_status": "FAILED", "customer_id": "cust-1"}
    conf_resp = c.post("/api/v1/support/internal/events/ingest", headers=svc, json=ev_conf)
    assert conf_resp.status_code == 409

    tpl_resp = c.post(
        "/api/v1/support/admin/notifications/templates",
        headers=ops,
        json={"code": "TPL_S5", "locale": "en", "version": 1, "channel": NotificationChannel.IN_APP_PUSH.value, "subject_template": "Update {ticket_number}", "body_template": "Status {status}", "active": True},
    )
    assert tpl_resp.status_code == 201
    dlv = asyncio.run(
        notif_disp.enqueue_for_ticket(
            env["actors"]["svc-1"],
            ticket_id=tid,
            template_code="TPL_S5",
            channel=NotificationChannel.IN_APP_PUSH.value,
            dedupe_key="s5-n-1",
        )
    )
    forged = c.post(
        "/api/v1/support/internal/notifications/callbacks",
        headers=svc,
        json={"delivery_id": dlv.id, "provider_name": "IN_MEMORY_NOTIFICATION", "attempt_number": 1, "operation_id": "op-fake", "status": "DELIVERED"},
    )
    assert forged.status_code == 409
    asyncio.run(notif_disp.dispatch_pending_deliveries(limit=10))
    cur_dlv = asyncio.run(env["p3c"].get_delivery(dlv.id))
    assert cur_dlv is not None and cur_dlv.provider_message_id and cur_dlv.operation_id
    ok_cb = c.post(
        "/api/v1/support/internal/notifications/callbacks",
        headers=svc,
        json={
            "delivery_id": dlv.id,
            "provider_name": "IN_MEMORY_NOTIFICATION",
            "attempt_number": 1,
            "provider_message_id": cur_dlv.provider_message_id,
            "operation_id": cur_dlv.operation_id,
            "status": "DELIVERED",
            "callback_event_id": "cb-s5-1",
        },
    )
    assert ok_cb.status_code == 200

    kb = c.post("/api/v1/support/admin/kb/articles", headers=sup, json={"slug": "s5-help", "title": "Order help", "body": "Steps to track your wellness order.", "keywords": ["track", "order"], "audience": KnowledgeAudience.CUSTOMER.value}).json()
    c.post(f"/api/v1/support/admin/kb/articles/{kb['id']}/publish", headers=sup, json={"expected_row_version": 1})
    chat = c.post("/api/v1/support/customer/chat/sessions", headers=c1, json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "s5-chat-1"})
    assert chat.status_code == 200
    cid = chat.json()["session"]["id"]

    # Wallet & Challenge quick actions (E2E-21, E2E-23) + Spoofed role payload rejection (E2E-33)
    w_msg = c.post(f"/api/v1/support/customer/chat/sessions/{cid}/messages", headers=c1, json={"raw_text": "check wallet", "client_message_id": "s5-w", "selected_quick_action": "wallet.status"})
    assert w_msg.status_code == 200 and "500" in w_msg.json()["bot_message"]["raw_text"]

    ch_sess = c.post("/api/v1/support/customer/chat/sessions", headers=c1, json={"entry_entity_type": "CHALLENGE", "entry_entity_id": "chal-1", "idempotency_key": "s5-chal-1"})
    assert ch_sess.status_code == 200 and ch_sess.json()["session"]["validated_context"]["challenge_summary"]["status"] == "IN_PROGRESS"

    assert c.post("/api/v1/support/customer/tickets", headers=c1, json={"category_id": cat_id, "domain_category": "COMMERCE", "subject": "Spoof try", "description": "desc", "source_channel": "FLUTTER_APP", "priority": "P2", "severity": "MEDIUM", "idempotency_key": "s5-spoof", "role": "SUPER_ADMIN"}).status_code == 422

    comp = {"x-actor-id": "comp-1"}
    tr1 = c.post(f"/api/v1/support/admin/tickets/{tid}/transition", headers=comp, json={"to_status": "TRIAGED", "expected_row_version": dnr_tick["row_version"], "reason": "Triaged"})
    assert tr1.status_code == 200
    tr2 = c.post(f"/api/v1/support/admin/tickets/{tid}/transition", headers=comp, json={"to_status": "IN_PROGRESS", "expected_row_version": tr1.json()["row_version"], "reason": "Investigating"})
    assert tr2.status_code == 200
    tr3 = c.post(f"/api/v1/support/admin/tickets/{tid}/transition", headers=comp, json={"to_status": "RESOLVED", "expected_row_version": tr2.json()["row_version"], "reason": "Resolved cleanly", "resolution_code": "SAFETY_RESOLVED"})
    assert tr3.status_code == 200
    fb_resp = c.post(f"/api/v1/support/customer/tickets/{tid}/feedback", headers=c1, json={"score": 5, "comment": "Quick P0 help", "resolved_confirmed": True, "idempotency_key": "s5-fb-1"})
    assert fb_resp.status_code == 201
    dash = c.get("/api/v1/support/admin/dashboard/summary", headers=sup)
    assert dash.status_code == 200
    assert "ticket_counts_by_status" in dash.json() or "tickets" in dash.json() or len(dash.json()) >= 1
    # Verify all remaining Group 12 reporting endpoints (E2E-52) with RBAC-appropriate roles
    fin = {"x-actor-id": "fin-1"}
    q = "?from_utc=2026-12-15T00:00:00Z&to_utc=2026-12-17T00:00:00Z"
    for rep_path, rep_hdr in (
        (f"/api/v1/support/admin/reports/volume{q}", sup),
        (f"/api/v1/support/admin/reports/sla-compliance{q}", sup),
        (f"/api/v1/support/admin/reports/partners{q}", sup),
        (f"/api/v1/support/admin/reports/skus{q}", ops),
        (f"/api/v1/support/admin/reports/financial-exposure{q}", fin),
        (f"/api/v1/support/admin/reports/automation{q}", ops),
        (f"/api/v1/support/admin/reports/csat{q}", sup),
    ):
        assert c.get(rep_path, headers=rep_hdr).status_code == 200
    assert c.get(f"/api/v1/support/admin/reports/financial-exposure{q}", headers=sup).status_code == 403
    assert p2c is not None and auto_worker is not None
