"""Canonical Backend Mount & Adapter Assembly for Health Tribe Customer Support.

This module is intended to be wired inside the Health Tribe canonical FastAPI backend repository
after DBA review of `migrations/0001_create_support_schema_up.sql` and repository adapter implementation.
It does NOT import the canonical codebase at module import time and makes zero network/AWS calls.

Canonical Backend Alignment References:
- Auth & Identity: `backend/core/auth_deps.py` (`get_current_user`), `backend/core/canonical_identity.py`
- Account Deletion Lifecycle: `repositories/account_lifecycle.py` + GET `/api/v1/support/admin/customers/{id}/erasure-hold`
- Wallet Currency Invariant: `services/wallet_service.py` (`SILVER_PER_GOLD = 1000`, `1 Gold = INR 1`)
- Commerce Orders/Returns: `services/commerce_orders.py` (`get_user_order`, `retry_order_refund_admin`, `create_order_return_customer`)
- Partner Registry: `services/commerce_company.py` (`get_company_context`), `services/commerce_seller_review.py`
- Storage (S3 + KMS): `integrations/storage.py` (`presigned_get_url`, private `support-evidence` bucket)
- Notifications: `integrations/notification_delivery.py` (`create_app_notification`, OneSignal/MSG91 hooks)
- Shopify Connector Bridge: `shopify/connector/admin_api.py` (partner/order attribution & webhook events)
"""
from dataclasses import dataclass
import hashlib
import hmac
from typing import Any, Awaitable, Callable, Dict, Optional

from fastapi import APIRouter, Depends, FastAPI, Header, HTTPException

from customer_support.api.router import create_support_router
from customer_support.domain.models import SupportPrincipal
from customer_support.integrations.canonical_adapters import (
    CanonicalActorAuthorizationAdapter,
    CanonicalCommerceActionAdapter,
    CanonicalCustomerIdentityAdapter,
    CanonicalDeviceContextAdapter,
    CanonicalDiagnosticsContextAdapter,
    CanonicalEvidenceStorageAdapter,
    CanonicalFulfilmentUnitAdapter,
    CanonicalNotificationDeliveryAdapter,
    CanonicalOrderContextAdapter,
    CanonicalPartnerRegistryAdapter,
    CanonicalPaymentFinancialAdapter,
    CanonicalRewardsWalletAdapter,
    CanonicalShipmentTrackingAdapter,
)
from customer_support.integrations.contracts import (
    DeepLinkSigningConfig,
    NotificationDeliveryConfig,
    S3EvidenceStorageConfig,
)


@dataclass(frozen=True)
class CanonicalBackendBindings:
    """Explicit dependency-injection container supplied by Health Tribe's backend runtime."""

    # Identity & RBAC (backend/core/auth_deps.py, canonical_identity.py, user_roles)
    resolve_canonical_user_strict: Callable[[str], Any]
    get_user_profile_and_roles: Callable[[str], Any]
    verify_customer_contact_ref: Callable[[str, str], Any]
    list_customer_contact_refs: Callable[[str], Any]
    check_entity_ownership: Callable[[str, str, str], Any]

    # Commerce, Payments & Partners
    get_order_fn: Callable[..., Any]
    list_user_orders_fn: Callable[..., Any]
    get_order_shipments_fn: Callable[..., Any]
    get_shipment_tracking_fn: Callable[..., Any]
    execute_refund_fn: Callable[..., Any]
    get_refund_status_fn: Callable[..., Any]
    cancel_order_fn: Callable[..., Any]
    create_return_fn: Callable[..., Any]
    get_company_context_fn: Callable[..., Any]
    list_partner_orgs_fn: Callable[..., Any]

    # Wallet & Currency (services/wallet_service.py — enforced 1,000 Silver = 1 Gold = INR 1)
    get_wallet_balance_fn: Callable[..., Any]
    credit_wallet_compensating_fn: Callable[..., Any]

    # Infrastructure Configs (fail closed unless validated for production)
    s3_config: S3EvidenceStorageConfig
    notification_config: NotificationDeliveryConfig
    deep_link_config: DeepLinkSigningConfig
    create_s3_presigned_put_fn: Callable[..., Any]
    create_s3_presigned_get_fn: Callable[..., Any]
    send_notification_fn: Callable[..., Any]
    verify_cognito_bearer_fn: Callable[[str], Awaitable[SupportPrincipal]]


def verify_hmac_signed_notification_callback(
    *,
    raw_body: bytes,
    signature_header: str,
    timestamp_header: str,
    signing_secret: str,
    max_skew_seconds: int = 300,
    now_epoch_seconds: int,
) -> bool:
    """Verify provider notification webhook callback authenticity (defense against SEC-01 spoofed callbacks)."""
    try:
        ts = int(timestamp_header.strip())
    except ValueError:
        return False
    if abs(now_epoch_seconds - ts) > max_skew_seconds:
        return False
    expected = hmac.new(
        signing_secret.encode("utf-8"),
        f"{ts}.".encode("utf-8") + raw_body,
        hashlib.sha256,
    ).hexdigest()
    provided = signature_header.removeprefix("sha256=").strip()
    return hmac.compare_digest(expected, provided)


def build_canonical_adapters(bindings: CanonicalBackendBindings) -> Dict[str, Any]:
    """Instantiate production canonical adapters; validate cloud storage/notification configs fail-closed."""
    bindings.s3_config.validate_for_production()
    bindings.notification_config.validate_for_production()
    bindings.deep_link_config.validate_for_production()

    return {
        "identity": CanonicalCustomerIdentityAdapter(
            resolve_canonical_user_fn=bindings.resolve_canonical_user_strict,
            verify_ownership_fn=bindings.check_entity_ownership,
            verify_contact_ref_fn=bindings.verify_customer_contact_ref,
            list_verified_contacts_fn=bindings.list_customer_contact_refs,
        ),
        "actor_auth": CanonicalActorAuthorizationAdapter(
            get_actor_fn=bindings.get_user_profile_and_roles,
        ),
        "orders": CanonicalOrderContextAdapter(
            get_order_fn=bindings.get_order_fn,
            list_orders_fn=bindings.list_user_orders_fn,
        ),
        "fulfilment": CanonicalFulfilmentUnitAdapter(
            resolve_units_fn=bindings.get_order_shipments_fn,
        ),
        "shipments": CanonicalShipmentTrackingAdapter(
            get_shipments_fn=bindings.get_shipment_tracking_fn,
        ),
        "payments": CanonicalPaymentFinancialAdapter(
            execute_refund_fn=bindings.execute_refund_fn,
            get_refund_status_fn=bindings.get_refund_status_fn,
        ),
        "commerce": CanonicalCommerceActionAdapter(
            cancel_order_fn=bindings.cancel_order_fn,
            create_return_fn=bindings.create_return_fn,
        ),
        "rewards": CanonicalRewardsWalletAdapter(
            get_wallet_fn=bindings.get_wallet_balance_fn,
            credit_compensating_fn=bindings.credit_wallet_compensating_fn,
        ),
        "partners": CanonicalPartnerRegistryAdapter(
            get_partner_fn=bindings.get_company_context_fn,
            list_partners_fn=bindings.list_partner_orgs_fn,
        ),
        "evidence_storage": CanonicalEvidenceStorageAdapter(
            presign_upload_fn=bindings.create_s3_presigned_put_fn,
            presign_download_fn=bindings.create_s3_presigned_get_fn,
        ),
        "notifications": CanonicalNotificationDeliveryAdapter(
            send_fn=bindings.send_notification_fn,
        ),
        # Intentionally fail closed until canonical Diagnostics / Smart Devices modules launch:
        "diagnostics": CanonicalDiagnosticsContextAdapter(),
        "devices": CanonicalDeviceContextAdapter(),
    }


def make_canonical_principal_dependency(
    verify_cognito_bearer_fn: Callable[[str], Awaitable[SupportPrincipal]],
) -> Callable[..., Awaitable[SupportPrincipal]]:
    """Fail-closed FastAPI Bearer dependency rejecting forged X-User-ID headers."""

    async def _principal_dep(
        authorization: Optional[str] = Header(default=None),
        x_user_id: Optional[str] = Header(default=None),
    ) -> SupportPrincipal:
        if x_user_id:
            # Matches canonical auth_deps.py rule: X-User-ID is untrusted caller input.
            raise HTTPException(status_code=403, detail="Untrusted identity header rejected")
        if not authorization or not authorization.startswith("Bearer "):
            raise HTTPException(status_code=401, detail="Bearer token required")
        token = authorization[7:].strip()
        if not token:
            raise HTTPException(status_code=401, detail="Empty bearer token")
        return await verify_cognito_bearer_fn(token)

    return _principal_dep


def build_support_fastapi_router(
    *,
    services: Dict[str, Any],
    verify_cognito_bearer_fn: Callable[[str], Awaitable[SupportPrincipal]],
) -> APIRouter:
    """Assemble the complete 189-operation Customer Support router with strict production SLA guard."""
    return create_support_router(
        services["ticket_service"],
        principal_dependency=make_canonical_principal_dependency(verify_cognito_bearer_fn),
        category_service=services["category_service"],
        queue_service=services["queue_service"],
        routing_engine=services["routing_engine"],
        assignment_service=services["assignment_service"],
        partner_service=services["partner_service"],
        relationship_service=services["relationship_service"],
        participant_service=services["participant_service"],
        context_resolver=services["context_resolver"],
        sla_policy_service=services["sla_policy_service"],
        sla_engine=services["sla_engine"],
        event_ingestion_service=services["event_ingestion_service"],
        automation_rule_service=services["automation_rule_service"],
        automation_worker=services["automation_worker"],
        resolution_service=services["resolution_service"],
        evidence_service=services["evidence_service"],
        notification_template_service=services["notification_template_service"],
        notification_dispatcher=services["notification_dispatcher"],
        knowledge_service=services["knowledge_service"],
        feedback_service=services["feedback_service"],
        reporting_service=services["reporting_service"],
        chat_service=services["chat_service"],
        human_support_service=services["human_support_service"],
        admin_ops_service=services.get("admin_ops_service"),
        require_sla=True,
        allow_isolated_reference_mode=False,
    )


def mount_support_into_canonical_app(
    app: FastAPI,
    *,
    services: Dict[str, Any],
    verify_cognito_bearer_fn: Callable[[str], Awaitable[SupportPrincipal]],
) -> APIRouter:
    """Mount `/api/v1/support/*` cleanly onto the main FastAPI app."""
    support_router = build_support_fastapi_router(
        services=services,
        verify_cognito_bearer_fn=verify_cognito_bearer_fn,
    )
    app.include_router(support_router)
    return support_router
