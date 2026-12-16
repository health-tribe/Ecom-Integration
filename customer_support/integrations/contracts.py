"""Provider-neutral domain integration Protocols and fail-closed defaults (Python 3.9)."""
from dataclasses import dataclass
from typing import Any, Dict, FrozenSet, List, Optional, Protocol, Tuple

from customer_support.domain.enums import EntityType
from customer_support.domain.errors import CanonicalContractUnavailableError
from customer_support.domain.models import PolicyVersionRef, SupportPrincipal


class CustomerIdentityProvider(Protocol):
    async def authenticate(self, token: str) -> Optional[SupportPrincipal]:
        ...

    async def verify_entity_ownership(
        self, customer_id: str, entity_type: EntityType, entity_id: str
    ) -> bool:
        ...

    async def verify_contact_ref(
        self, customer_id: str, contact_ref: str
    ) -> Tuple[bool, Optional[str]]:
        ...

    async def list_verified_contacts(
        self, customer_id: str
    ) -> List[Dict[str, Any]]:
        ...


class OrderContextProvider(Protocol):
    async def get_customer_order(
        self, customer_id: str, order_id: str
    ) -> Optional[Dict[str, Any]]:
        ...

    async def list_recent_orders(
        self, customer_id: str, limit: int = 10
    ) -> List[Dict[str, Any]]:
        ...


class FulfilmentUnitResolver(Protocol):
    async def resolve_units(
        self, order_id: str, line_ids: Optional[Tuple[str, ...]] = None
    ) -> List[Dict[str, Any]]:
        ...


class HistoricalRoutingBridge(Protocol):
    async def get_route(
        self, partner_id: str, partner_order_id: str
    ) -> Optional[Dict[str, Any]]:
        ...

    async def get_connection_state(
        self, partner_id: str, connection_id: str
    ) -> Optional[Dict[str, Any]]:
        ...

    async def list_provider_actions(
        self, partner_id: str, partner_order_id: str
    ) -> List[Dict[str, Any]]:
        ...


class ShipmentTrackingBridge(Protocol):
    async def get_shipments(
        self, partner_id: str, partner_order_id: str, refresh: bool = False
    ) -> List[Dict[str, Any]]:
        ...


class PaymentFinancialBridge(Protocol):
    async def get_payment_summary(
        self, customer_id: str, order_id: Optional[str], payment_id: Optional[str]
    ) -> Optional[Dict[str, Any]]:
        ...

    async def check_refundable_balance(
        self, order_id: str, requested_amount: str, currency: str
    ) -> Dict[str, Any]:
        ...

    async def execute_customer_refund(
        self,
        command_key: str,
        order_id: Optional[str],
        payment_id: str,
        amount: str,
        currency: str,
        payload_hash: str,
    ) -> Dict[str, Any]:
        ...

    async def reconcile_refund(self, command_key: str) -> Dict[str, Any]:
        ...

    async def record_partner_recovery_intent(
        self,
        command_key: str,
        partner_id: str,
        order_id: str,
        amount: str,
        currency: str,
    ) -> Dict[str, Any]:
        ...


class CommerceActionBridge(Protocol):
    async def request_canonical_approval(
        self,
        command_key: str,
        partner_id: str,
        order_id: str,
        kind: str,
        line_id: Optional[str],
        quantity: Optional[int],
        amount: Optional[str],
        restock: bool,
    ) -> Dict[str, Any]:
        ...

    async def execute_provider_action(
        self,
        partner_id: str,
        order_id: str,
        action_id: str,
        kind: str,
        actor_id: str,
    ) -> Dict[str, Any]:
        ...


class SupportApprovalBridge(Protocol):
    async def record_canonical_approval(
        self,
        *,
        command_key: str,
        action_id: str,
        action_type: str,
        ticket_id: str,
        order_id: Optional[str],
        partner_id: Optional[str],
        amount: Optional[str],
        currency: Optional[str],
        payload_hash: str,
        reviewer_id: str,
    ) -> Dict[str, Any]:
        ...

    async def verify_approval_integrity(
        self,
        *,
        command_key: str,
        payload_hash: str,
    ) -> bool:
        ...


class RewardsWalletBridge(Protocol):
    async def get_wallet_summary(self, customer_id: str) -> Dict[str, Any]:
        ...

    async def get_reward_transaction(
        self, customer_id: str, tx_id: str
    ) -> Optional[Dict[str, Any]]:
        ...

    async def get_challenge_progress(
        self, customer_id: str, challenge_id: str
    ) -> Optional[Dict[str, Any]]:
        ...

    async def apply_credit_adjustment(
        self,
        command_key: str,
        customer_id: str,
        amount: str,
        reason_code: str,
        approval_ref: str,
    ) -> Dict[str, Any]:
        ...


class DiagnosticsContextBridge(Protocol):
    async def get_booking(
        self, customer_id: str, booking_id: str, include_sensitive: bool = False
    ) -> Optional[Dict[str, Any]]:
        ...


class DeviceContextBridge(Protocol):
    async def get_device(
        self, customer_id: str, device_id: str
    ) -> Optional[Dict[str, Any]]:
        ...


class EvidenceStorageProvider(Protocol):
    async def create_presigned_upload(
        self, object_key: str, mime_type: str, max_bytes: int, sha256: str
    ) -> Dict[str, Any]:
        ...

    async def get_scan_status(self, object_key: str) -> str:
        ...

    async def create_presigned_download(
        self, object_key: str, ttl_seconds: int = 120
    ) -> str:
        ...

    async def delete_object(self, object_key: str) -> bool:
        ...


class NotificationDeliveryProvider(Protocol):
    async def send(
        self,
        dedupe_key: str,
        channel: str,
        recipient_ref: str,
        subject: Optional[str],
        body: str,
        metadata: Dict[str, Any],
    ) -> Dict[str, Any]:
        ...


class TechnicalIncidentBridge(Protocol):
    async def get_incident(
        self, partner_id: str, incident_id: str
    ) -> Optional[Dict[str, Any]]:
        ...

    async def get_operation_recovery(
        self, partner_id: str, operation_id: str
    ) -> Optional[Dict[str, Any]]:
        ...

    async def find_correlated_transactions(
        self, partner_id: str, correlation_id: str
    ) -> List[Dict[str, Any]]:
        ...


class ActorAuthorizationProvider(Protocol):
    async def resolve_principal(self, credentials: Any) -> Optional[SupportPrincipal]:
        ...

    async def validate_assignee(
        self, actor_id: str, queue_id: str, partner_id: Optional[str]
    ) -> bool:
        ...

    async def validate_actor_role(
        self,
        actor_id: str,
        participant_role: str,
        partner_id: Optional[str] = None,
        ticket_partner_ids: FrozenSet[str] = frozenset(),
    ) -> bool:
        ...


class PolicyVersionProvider(Protocol):
    async def get_active_policy(
        self, category_id: str, partner_id: Optional[str] = None
    ) -> Optional[PolicyVersionRef]:
        ...

    async def get_policy_version(
        self, policy_version_id: str
    ) -> Optional[PolicyVersionRef]:
        ...


class PartnerRegistryProvider(Protocol):
    async def get_partner(self, partner_id: str) -> Optional[Dict[str, Any]]:
        ...

    async def is_partner_active(self, partner_id: str) -> bool:
        ...

    async def get_order_partner_attribution(
        self, order_id: str, partner_id: Optional[str] = None
    ) -> Optional[Dict[str, Any]]:
        ...


# ---------------------------------------------------------------------------
# Phase 2B Deferred Interfaces (preserved for clean future SLA/Escalation wiring;
# NO runtime SLA timers, calendars, or escalation engine implemented in Phase 2A).
# ---------------------------------------------------------------------------


class BusinessCalendarProvider(Protocol):
    async def get_calendar(
        self, calendar_code: str, version: Optional[int] = None
    ) -> Optional[Dict[str, Any]]:
        ...


class SlaPolicyProvider(Protocol):
    async def get_active_sla_policy(
        self, priority: str, partner_id: Optional[str] = None
    ) -> Optional[Dict[str, Any]]:
        ...


class EscalationPolicyProvider(Protocol):
    async def get_escalation_rules(
        self, sla_policy_id: str, timer_type: str
    ) -> List[Dict[str, Any]]:
        ...


class FailClosedIdentityProvider:
    """Fail-closed default when canonical CustomerIdentityProvider is unavailable."""

    async def authenticate(self, token: str) -> Optional[SupportPrincipal]:
        raise CanonicalContractUnavailableError(
            "Canonical CustomerIdentityProvider is unavailable"
        )

    async def verify_entity_ownership(
        self, customer_id: str, entity_type: EntityType, entity_id: str
    ) -> bool:
        raise CanonicalContractUnavailableError(
            "Canonical entity ownership verification is unavailable"
        )

    async def verify_contact_ref(
        self, customer_id: str, contact_ref: str
    ) -> Tuple[bool, Optional[str]]:
        raise CanonicalContractUnavailableError(
            "Canonical contact reference verification is unavailable"
        )

    async def list_verified_contacts(
        self, customer_id: str
    ) -> List[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical verified contact listing is unavailable"
        )


class FailClosedOrderContextProvider:
    async def get_customer_order(
        self, customer_id: str, order_id: str
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical OrderContextProvider is unavailable"
        )

    async def list_recent_orders(
        self, customer_id: str, limit: int = 10
    ) -> List[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical OrderContextProvider is unavailable"
        )


class FailClosedPaymentFinancialBridge:
    async def get_payment_summary(
        self, customer_id: str, order_id: Optional[str], payment_id: Optional[str]
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical PaymentFinancialBridge is unavailable"
        )

    async def check_refundable_balance(
        self, order_id: str, requested_amount: str, currency: str
    ) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical PaymentFinancialBridge is unavailable"
        )

    async def execute_customer_refund(self, *args: Any, **kwargs: Any) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical PaymentFinancialBridge execution is unavailable"
        )

    async def reconcile_refund(self, command_key: str) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical PaymentFinancialBridge reconciliation is unavailable"
        )

    async def record_partner_recovery_intent(self, *args: Any, **kwargs: Any) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical PaymentFinancialBridge is unavailable"
        )


class FailClosedRewardsWalletBridge:
    async def get_wallet_summary(self, customer_id: str) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical RewardsWalletBridge is unavailable"
        )

    async def get_reward_transaction(
        self, customer_id: str, tx_id: str
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical RewardsWalletBridge is unavailable"
        )

    async def get_challenge_progress(
        self, customer_id: str, challenge_id: str
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical RewardsWalletBridge is unavailable"
        )

    async def apply_credit_adjustment(self, *args: Any, **kwargs: Any) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical RewardsWalletBridge adjustment is unavailable"
        )


class FailClosedDiagnosticsContextBridge:
    async def get_booking(
        self, customer_id: str, booking_id: str, include_sensitive: bool = False
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical DiagnosticsContextBridge is unavailable"
        )


class FailClosedDeviceContextBridge:
    async def get_device(
        self, customer_id: str, device_id: str
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical DeviceContextBridge is unavailable"
        )


class FailClosedEvidenceStorageProvider:
    async def create_presigned_upload(self, *args: Any, **kwargs: Any) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "EvidenceStorageProvider is unavailable"
        )

    async def get_scan_status(self, object_key: str) -> str:
        raise CanonicalContractUnavailableError(
            "EvidenceStorageProvider is unavailable"
        )

    async def create_presigned_download(
        self, object_key: str, ttl_seconds: int = 120
    ) -> str:
        raise CanonicalContractUnavailableError(
            "EvidenceStorageProvider is unavailable"
        )

    async def delete_object(self, object_key: str) -> bool:
        raise CanonicalContractUnavailableError(
            "EvidenceStorageProvider is unavailable"
        )


class FailClosedNotificationDeliveryProvider:
    async def send(self, *args: Any, **kwargs: Any) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "NotificationDeliveryProvider is unavailable"
        )


class FailClosedActorAuthorizationProvider:
    async def resolve_principal(self, credentials: Any) -> Optional[SupportPrincipal]:
        raise CanonicalContractUnavailableError(
            "Canonical ActorAuthorizationProvider is unavailable"
        )

    async def validate_assignee(
        self, actor_id: str, queue_id: str, partner_id: Optional[str]
    ) -> bool:
        return False

    async def validate_actor_role(
        self,
        actor_id: str,
        participant_role: str,
        partner_id: Optional[str] = None,
        ticket_partner_ids: FrozenSet[str] = frozenset(),
    ) -> bool:
        return False


class FailClosedTechnicalIncidentBridge:
    async def get_incident(
        self, partner_id: str, incident_id: str
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical TechnicalIncidentBridge is unavailable"
        )

    async def get_operation_recovery(
        self, partner_id: str, operation_id: str
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical TechnicalIncidentBridge recovery is unavailable"
        )

    async def find_correlated_transactions(
        self, partner_id: str, correlation_id: str
    ) -> List[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical TechnicalIncidentBridge correlation is unavailable"
        )


class FailClosedPolicyVersionProvider:
    async def get_active_policy(
        self, category_id: str, partner_id: Optional[str] = None
    ) -> Optional[PolicyVersionRef]:
        raise CanonicalContractUnavailableError(
            "PolicyVersionProvider is unavailable"
        )

    async def get_policy_version(
        self, policy_version_id: str
    ) -> Optional[PolicyVersionRef]:
        raise CanonicalContractUnavailableError(
            "PolicyVersionProvider is unavailable"
        )


class FailClosedPartnerRegistryProvider:
    async def get_partner(self, partner_id: str) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical PartnerRegistryProvider is unavailable"
        )

    async def is_partner_active(self, partner_id: str) -> bool:
        raise CanonicalContractUnavailableError(
            "Canonical PartnerRegistryProvider is unavailable"
        )

    async def get_order_partner_attribution(
        self, order_id: str, partner_id: Optional[str] = None
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical PartnerRegistryProvider attribution is unavailable"
        )


class FailClosedFulfilmentUnitResolver:
    async def resolve_units(
        self, order_id: str, line_ids: Optional[Tuple[str, ...]] = None
    ) -> List[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical FulfilmentUnitResolver is unavailable"
        )


class FailClosedHistoricalRoutingBridge:
    async def get_route(
        self, partner_id: str, partner_order_id: str
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical HistoricalRoutingBridge is unavailable"
        )

    async def get_connection_state(
        self, partner_id: str, connection_id: str
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical HistoricalRoutingBridge connection state is unavailable"
        )

    async def list_provider_actions(
        self, partner_id: str, partner_order_id: str
    ) -> List[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical HistoricalRoutingBridge actions are unavailable"
        )


class FailClosedShipmentTrackingBridge:
    async def get_shipments(
        self, partner_id: str, partner_order_id: str, refresh: bool = False
    ) -> List[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical ShipmentTrackingBridge is unavailable"
        )


class FailClosedCommerceActionBridge:
    async def request_canonical_approval(
        self, *args: Any, **kwargs: Any
    ) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical CommerceActionBridge approval is unavailable"
        )

    async def execute_provider_action(
        self, *args: Any, **kwargs: Any
    ) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical CommerceActionBridge execution is unavailable"
        )


class FailClosedSupportApprovalBridge:
    async def record_canonical_approval(self, *args: Any, **kwargs: Any) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Canonical SupportApprovalBridge is unavailable"
        )

    async def verify_approval_integrity(self, *args: Any, **kwargs: Any) -> bool:
        raise CanonicalContractUnavailableError(
            "Canonical SupportApprovalBridge is unavailable"
        )


class FailClosedBusinessCalendarProvider:
    async def get_calendar(
        self, calendar_code: str, version: Optional[int] = None
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "BusinessCalendarProvider belongs to Phase 2B and is unavailable"
        )


class FailClosedSlaPolicyProvider:
    async def get_active_sla_policy(
        self, priority: str, partner_id: Optional[str] = None
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "SlaPolicyProvider belongs to Phase 2B and is unavailable"
        )


class FailClosedEscalationPolicyProvider:
    async def get_escalation_rules(
        self, sla_policy_id: str, timer_type: str
    ) -> List[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "EscalationPolicyProvider belongs to Phase 2B and is unavailable"
        )


class CatalogAttributionProvider(Protocol):
    async def get_entity_attribution(
        self,
        entity_type: EntityType,
        entity_id: str,
        *,
        partner_id: Optional[str] = None,
        line_id: Optional[str] = None,
    ) -> Optional[Dict[str, Any]]: ...


class FailClosedCatalogAttributionProvider:
    async def get_entity_attribution(
        self,
        entity_type: EntityType,
        entity_id: str,
        *,
        partner_id: Optional[str] = None,
        line_id: Optional[str] = None,
    ) -> Optional[Dict[str, Any]]:
        raise CanonicalContractUnavailableError(
            "Canonical CatalogAttributionProvider is unavailable"
        )


@dataclass(frozen=True)
class S3EvidenceStorageConfig:
    """Production private S3 + malware scanner config separated from test sandboxes."""

    bucket_name: str
    region: str
    key_prefix: str = "support-evidence/"
    kms_key_arn: Optional[str] = None
    scanner_webhook_secret_ref: Optional[str] = None
    max_upload_bytes: int = 10 * 1024 * 1024
    presign_ttl_seconds: int = 300
    is_test_only: bool = False

    def validate_for_production(self) -> None:
        if not self.bucket_name.strip() or not self.region.strip():
            raise CanonicalContractUnavailableError("S3 bucket_name and region are required")
        if not self.kms_key_arn or not self.kms_key_arn.strip():
            raise CanonicalContractUnavailableError("KMS key reference is required for private evidence storage")
        if not self.scanner_webhook_secret_ref or not self.scanner_webhook_secret_ref.strip():
            raise CanonicalContractUnavailableError("Scanner webhook secret reference is required")


@dataclass(frozen=True)
class NotificationDeliveryConfig:
    """Production outbound gateway config (distinct from InMemoryNotificationDeliveryProvider)."""

    provider_name: str
    endpoint_url: str
    webhook_signing_secret_ref: str
    is_test_only: bool = False

    def validate_for_production(self) -> None:
        if not self.provider_name.strip():
            raise CanonicalContractUnavailableError("Notification provider_name is required")
        if not self.endpoint_url.startswith("https://"):
            raise CanonicalContractUnavailableError("Production notification gateway must use https://")
        if not self.webhook_signing_secret_ref.strip():
            raise CanonicalContractUnavailableError("Webhook signing secret reference is required")


@dataclass(frozen=True)
class DeepLinkSigningConfig:
    """Production KMS / HMAC secret configuration for customer deep-link tokens."""

    key_id: str
    base_url: str
    ttl_seconds: int = 900
    is_test_only: bool = False

    def validate_for_production(self) -> None:
        if not self.key_id.strip():
            raise CanonicalContractUnavailableError("Deep-link HMAC/KMS key_id is required")
        if not self.base_url.startswith("https://"):
            raise CanonicalContractUnavailableError("Production deep-link base_url must use https://")
