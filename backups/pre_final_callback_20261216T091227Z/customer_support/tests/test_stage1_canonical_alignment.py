"""Stage 1 Canonical Backend Contract Alignment Tests (Python 3.9)."""
import asyncio
import uuid

import pytest

from customer_support.domain.canonical_registry import (
    CANONICAL_ORDER_STATUS_MAP,
    CANONICAL_SHIPMENT_STATUS_MAP,
    CanonicalAvailabilityState,
    DEFAULT_CAPABILITY_REGISTRY,
    normalize_canonical_status,
    paise_to_rupees_str,
    rupees_str_to_paise,
)
from customer_support.domain.enums import SupportRole
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    ValidationError,
)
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


def test_stage1_canonical_identity_uuid_aliases_lifecycle_and_fail_closed() -> None:
    canon_uid = str(uuid.uuid4())
    cognito_sub = str(uuid.uuid4())

    adapter = CanonicalCustomerIdentityAdapter(
        authenticate_bearer_fn=lambda tok: cognito_sub if tok == "tok-valid" else "",
        resolve_canonical_strict_fn=lambda ids: {cognito_sub: canon_uid} if cognito_sub in ids else {},
        get_account_lifecycle_fn=lambda uid: {"status": "active"} if uid == canon_uid else {"status": "deletion_pending"},
    )
    principal = asyncio.run(adapter.authenticate("tok-valid"))
    assert principal is not None
    assert principal.actor_id == canon_uid  # Canonical UUID, NEVER raw cognito_sub!
    assert principal.actor_id != cognito_sub

    # Deletion pending / inactive account rejected
    blocked = CanonicalCustomerIdentityAdapter(
        authenticate_bearer_fn=lambda _t: cognito_sub,
        resolve_canonical_strict_fn=lambda _ids: {cognito_sub: canon_uid},
        get_account_lifecycle_fn=lambda _uid: {"status": "deletion_pending"},
    )
    with pytest.raises(AuthorizationDeniedError):
        asyncio.run(blocked.authenticate("tok-valid"))

    # Missing user_identity_links mapping fails closed (never falls back to cognito_sub!)
    unlinked = CanonicalCustomerIdentityAdapter(
        authenticate_bearer_fn=lambda _t: cognito_sub,
        resolve_canonical_strict_fn=lambda _ids: {},
        get_account_lifecycle_fn=lambda _uid: {"status": "active"},
    )
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(unlinked.authenticate("tok-valid"))

    # Missing native session_epoch support fails closed when explicitly required
    ep_strict = CanonicalCustomerIdentityAdapter(
        authenticate_bearer_fn=lambda _t: cognito_sub,
        resolve_canonical_strict_fn=lambda _ids: {cognito_sub: canon_uid},
        get_account_lifecycle_fn=lambda _uid: {"status": "active"},
        require_session_epoch_support=True,
    )
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(ep_strict.authenticate("tok-valid"))

    # Missing canonical callables fail closed cleanly
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(CanonicalCustomerIdentityAdapter().authenticate("tok-valid"))


def test_stage1_canonical_rbac_no_broad_admin_escalation_and_seller_scope() -> None:
    admin_uid = str(uuid.uuid4())
    seller_uid = str(uuid.uuid4())
    seller_a = str(uuid.uuid4())
    seller_b = str(uuid.uuid4())

    auth = CanonicalActorAuthorizationAdapter(
        get_canonical_roles_fn=lambda uid: ["admin"] if uid == admin_uid else ["user"],
        get_support_grants_fn=lambda uid: (
            {"role": "CUSTOMER_CARE", "active": True}
            if uid == admin_uid
            else {"role": "PARTNER_AGENT", "active": True, "partner_ids": [seller_a]}
        ),
        get_seller_membership_fn=lambda uid: (
            [{"seller_id": seller_a, "status": "ACTIVE"}] if uid == seller_uid else []
        ),
    )

    # Canonical 'admin' with CUSTOMER_CARE grant MUST NOT auto-elevate to FINANCE_ADMIN or SUPER_ADMIN
    assert asyncio.run(auth.validate_actor_role(admin_uid, SupportRole.CUSTOMER_CARE.value)) is True
    assert asyncio.run(auth.validate_actor_role(admin_uid, SupportRole.FINANCE_ADMIN.value)) is False
    assert asyncio.run(auth.validate_actor_role(admin_uid, SupportRole.SUPER_ADMIN.value)) is False

    # Coarse 'admin' with NO support grant fails closed
    no_grant = CanonicalActorAuthorizationAdapter(
        get_canonical_roles_fn=lambda _u: ["admin"],
        get_support_grants_fn=lambda _u: None,
    )
    assert asyncio.run(no_grant.resolve_principal(admin_uid)) is None

    # Active seller membership allows only owned seller_a, blocks seller_b and FINANCE_ADMIN
    assert asyncio.run(auth.validate_actor_role(seller_uid, SupportRole.PARTNER_AGENT.value, partner_id=seller_a)) is True
    assert asyncio.run(auth.validate_actor_role(seller_uid, SupportRole.PARTNER_AGENT.value, partner_id=seller_b)) is False
    assert asyncio.run(auth.validate_actor_role(seller_uid, SupportRole.FINANCE_ADMIN.value)) is False

    # Revoked commerce_seller_members loses partner access immediately
    revoked = CanonicalActorAuthorizationAdapter(
        get_canonical_roles_fn=lambda _u: ["user"],
        get_support_grants_fn=lambda _u: {"role": "PARTNER_AGENT", "active": True, "partner_ids": [seller_a]},
        get_seller_membership_fn=lambda _u: [{"seller_id": seller_a, "status": "SUSPENDED"}],
    )
    assert asyncio.run(revoked.resolve_principal(seller_uid)) is None


def test_stage1_commerce_paise_shipments_payment_and_capability_boundaries() -> None:
    uid = str(uuid.uuid4())
    oid = str(uuid.uuid4())
    line1 = str(uuid.uuid4())
    line2 = str(uuid.uuid4())
    seller1 = str(uuid.uuid4())
    seller2 = str(uuid.uuid4())
    ship1 = str(uuid.uuid4())
    ship2 = str(uuid.uuid4())

    # Exact integer paise -> INR conversion, sub-paise rejected
    assert paise_to_rupees_str(125050) == "1250.50"
    assert rupees_str_to_paise("1250.50") == 125050
    with pytest.raises(ValidationError):
        rupees_str_to_paise("10.125")

    assert normalize_canonical_status("PAID", CANONICAL_ORDER_STATUS_MAP) == "PAID"
    assert normalize_canonical_status("WEIRD_NEW_STATE", CANONICAL_SHIPMENT_STATUS_MAP) == "UNKNOWN"

    raw_order = {
        "id": oid,
        "order_number": "HT-20261216-ABC123",
        "user_id": uid,
        "status": "PACKED",
        "payable_paise": 250000,
        "payment_ref": "pay_Rzp12345",
        "items": [
            {"id": line1, "sku_id": str(uuid.uuid4()), "seller_id": seller1, "quantity": 1, "unit_price_paise": 150000, "line_subtotal_paise": 150000, "item_snapshot_json": {"product_title": "Whey"}},
            {"id": line2, "sku_id": str(uuid.uuid4()), "seller_id": seller2, "quantity": 2, "unit_price_paise": 50000, "line_subtotal_paise": 100000, "item_snapshot_json": {"product_title": "Electrolytes"}},
        ],
        "shipments": [
            {"id": ship1, "order_id": oid, "seller_id": seller1, "status": "SHIPPED", "courier_name": "Delhivery", "awb_number": "AWB123", "tracking_url": "https://track.example/1"},
            {"id": ship2, "order_id": oid, "seller_id": seller2, "status": "PACKED", "courier_name": None, "awb_number": None, "tracking_url": None},
        ],
    }
    o_adp = CanonicalOrderContextAdapter(get_user_order_fn=lambda c, o: raw_order if (c, o) == (uid, oid) else None)
    norm = asyncio.run(o_adp.get_customer_order(uid, oid))
    assert norm is not None
    assert norm["total_paid"] == "2500.00" and norm["total_paid_minor"] == 250000
    assert norm["promised_delivery_at"] is None  # Never fabricated
    assert sorted(norm["partner_ids"]) == sorted([seller1, seller2])

    f_adp = CanonicalFulfilmentUnitAdapter(get_order_detail_fn=lambda o: raw_order if o == oid else None)
    units = asyncio.run(f_adp.resolve_units(oid))
    assert len(units) == 2 and {u["partner_id"] for u in units} == {seller1, seller2}

    s_adp = CanonicalShipmentTrackingAdapter(
        list_shipments_fn=lambda p, o: [s for s in raw_order["shipments"] if s["seller_id"] == p]
    )
    ship_s2 = asyncio.run(s_adp.get_shipments(seller2, oid))[0]
    assert ship_s2["tracking_number"] is None
    assert ship_s2["detailed_tracking_available"] is False
    assert ship_s2["edd_available"] is False and ship_s2["pod_available"] is False

    # Payment & commerce unsupported mutations fail closed
    pay_adp = CanonicalPaymentFinancialAdapter()
    assert pay_adp.supports_external_refund_idempotency is False
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(pay_adp.execute_customer_refund("ck1", oid, "pay_1", "100.00", "INR", "h1"))

    com_adp = CanonicalCommerceActionAdapter(
        cancel_order_customer_fn=lambda o, c, reason="": {"id": o, "status": "CANCELLED"}
    )
    assert asyncio.run(com_adp.execute_provider_action(seller1, oid, "a1", "CANCEL_ORDER", uid))["status"] == "CANCELLED"
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(com_adp.request_canonical_approval("k", seller1, oid, "PARTIAL_CANCEL", line1, 1, None, True))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(com_adp.request_canonical_approval("k", seller1, oid, "REPLACEMENT", line1, 1, None, True))

    # Provider config alone CANNOT unlock canonical UNSUPPORTED / MANUAL_REVIEW_ONLY / NOT_CONFIGURED
    avail_partial, _ = DEFAULT_CAPABILITY_REGISTRY.evaluate_for_context(
        "order.cancel_partial", provider_claims_supported=True
    )
    avail_diag, _ = DEFAULT_CAPABILITY_REGISTRY.evaluate_for_context(
        "diagnostics.read_booking", provider_claims_supported=True
    )
    assert avail_partial == CanonicalAvailabilityState.MANUAL_REVIEW_ONLY
    assert avail_diag == CanonicalAvailabilityState.NOT_CONFIGURED


def test_stage1_wallet_diagnostics_devices_storage_and_notifications_boundaries() -> None:
    uid = str(uuid.uuid4())
    wal = CanonicalRewardsWalletAdapter(
        get_wallet_balance_fn=lambda _u: {"silver_balance": 450, "gold_balance": 2},
        get_currency_config_fn=lambda: {"silver_per_gold": 100, "version": 3},
        get_activity_summary_fn=lambda _u, dom: {"domain": dom, "synced": True},
    )
    ws = asyncio.run(wal.get_wallet_summary(uid))
    assert ws["balance_silver"] == 450 and ws["silver_per_gold"] == 100
    assert asyncio.run(wal.get_activity_sync_summary(uid, "STEP_COUNT"))["synced"] is True
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(wal.apply_credit_adjustment("ck", uid, "10.00", "GOODWILL", "app-1"))

    # Diagnostics, Device, public Evidence buckets, OTP SMS/Email all fail closed!
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(CanonicalDiagnosticsContextAdapter().get_booking(uid, "bk-1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(CanonicalDeviceContextAdapter().get_device(uid, "dev-1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(
            CanonicalEvidenceStorageAdapter(configured_private_bucket="media").create_presigned_download("obj-1")
        )
    assert asyncio.run(CanonicalPartnerRegistryAdapter(get_seller_fn=lambda _p: None).get_partner("p1")) is None

    ntf = CanonicalNotificationDeliveryAdapter(
        create_app_notification_fn=lambda **_kw: {"id": "notif-row-1"}
    )
    res_push = asyncio.run(ntf.send("d1", "IN_APP_PUSH", uid, "Update", "Body", {}))
    assert res_push["status"] == "ACCEPTED" and res_push["provider_message_id"] == "notif-row-1"
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(ntf.send("d2", "EMAIL", uid, "Update", "Body", {}))
