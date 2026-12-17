import asyncio
import pytest

from types import SimpleNamespace

from connector.operations import OperationLedger

from connector.financial_recovery import (
    FinancialRecovery,
    RecoveryError
)


SHOP = "test.myshopify.com"
ORDER = "gid://shopify/Order/100"


@pytest.fixture
def setup(tmp_path):

    operation_db = tmp_path / "operations.db"
    incident_db = tmp_path / "incidents.db"

    ledger = OperationLedger(operation_db)

    recovery = FinancialRecovery(
        operation_db, incident_db
    )

    return ledger, recovery


def register(
    setup,
    operation_type="CREATE_ORDER",
    status="UNCERTAIN",
    operation_id="OP1",
    partner="P1"
):

    ledger, recovery = setup

    ledger.claim(
        partner,
        "SHOPIFY",
        operation_id,
        operation_type,
        {"amount": "708.00"}
    )

    ledger.transition(
        partner,
        "SHOPIFY",
        operation_id,
        status,
        (
            "gid://shopify/Job/TEST"
            if status == "SUCCEEDED"
            else None
        )
    )

    recovery.register(
        partner_id=partner,
        operation_id=operation_id,
        store_id=SHOP,
        order_reference="HT-TEST-001",
        external_order_id=(
            ORDER
            if operation_type == "CANCEL_ORDER"
            else None
        ),
        expected_amount="708.00"
    )

    return recovery


class FakeReconciliation:

    def __init__(self, status):

        self.status = status

        self.client = SimpleNamespace(
            auth=SimpleNamespace(shop=SHOP)
        )

    async def inspect_order(
        self, reference, amount, currency
    ):

        return {
            "status": self.status,
            "external_id": ORDER,
            "retry_allowed": False
        }


class FakeCommerce:

    def __init__(self):

        self.client = SimpleNamespace(
            auth=SimpleNamespace(shop=SHOP)
        )

        self.cancelled_at = (
            "2026-12-15T13:37:36Z"
        )

        self.refunded = "708.00"
        self.financial_status = "REFUNDED"
        self.test = True
        self.reference = "HT-TEST-001"

    async def get_order(self, order_id):

        return {
            "id": order_id,
            "test": self.test,
            "sourceIdentifier": self.reference,
            "cancelledAt": self.cancelled_at,
            "displayFinancialStatus":
                self.financial_status,
            "totalRefundedSet": {
                "shopMoney": {
                    "amount": self.refunded
                }
            }
        }


def verify(recovery, commerce):

    return asyncio.run(
        recovery.verify_cancellation(
            "P1", "OP1", commerce
        )
    )


def test_recovery_registration(setup):

    recovery = register(setup)

    row = recovery.get("P1", "OP1")

    assert row["execution_status"] == "UNCERTAIN"
    assert row["recovery_status"] == "REGISTERED"


def test_duplicate_registration(setup):

    recovery = register(setup)

    assert recovery.register(
        "P1", "OP1", SHOP,
        "HT-TEST-001",
        expected_amount="708.00"
    ) is False


def test_identity_conflict(setup):

    recovery = register(setup)

    with pytest.raises(RecoveryError):

        recovery.register(
            "P1", "OP1", SHOP,
            "HT-TEST-999",
            expected_amount="708.00"
        )


def test_unknown_operation_blocked(setup):

    _, recovery = setup

    with pytest.raises(RecoveryError):

        recovery.register(
            "P1", "MISSING", SHOP,
            "HT-TEST-001"
        )


def test_uncertain_order_incident(setup):

    recovery = register(setup)

    assert recovery.sync_incidents(
        "P1", SHOP
    )["created"] == 1

    incident = recovery.incidents.list_open()[0]

    assert incident["severity"] == "CRITICAL"
    assert incident["source_type"] == "OPERATION"


def test_duplicate_incident_blocked(setup):

    recovery = register(setup)

    recovery.sync_incidents("P1", SHOP)

    assert recovery.sync_incidents(
        "P1", SHOP
    )["existing"] == 1

    assert len(
        recovery.incidents.list_open()
    ) == 1


def test_refund_finance_incident(setup):

    recovery = register(
        setup, operation_type="CREATE_REFUND"
    )

    recovery.sync_incidents("P1", SHOP)

    incident = recovery.incidents.list_open()[0]

    assert incident["responsible_team"] == (
        "FINANCE"
    )


def test_partner_incident_isolation(setup):

    recovery = register(setup)

    assert recovery.sync_incidents(
        "P2", SHOP
    )["created"] == 0


@pytest.mark.parametrize(
    "status,expected",
    [
        ("MATCH_FOUND", "MATCH_FOUND"),
        ("NOT_FOUND", "NOT_FOUND"),
        ("MULTIPLE_MATCHES", "MANUAL_REVIEW"),
        ("FINANCIAL_MISMATCH", "MANUAL_REVIEW")
    ]
)
def test_reconciliation_evidence(
    setup, status, expected
):

    recovery = register(setup)

    result = asyncio.run(
        recovery.inspect_order_creation(
            "P1",
            "OP1",
            FakeReconciliation(status)
        )
    )

    assert result["status"] == expected
    assert result["retry_allowed"] is False

    row = recovery.get("P1", "OP1")

    assert row["execution_status"] == "UNCERTAIN"
    assert row["recovery_status"] == expected


def test_cancellation_verified(setup):

    recovery = register(
        setup,
        operation_type="CANCEL_ORDER",
        status="SUCCEEDED"
    )

    result = verify(
        recovery, FakeCommerce()
    )

    assert result["status"] == (
        "CANCELLATION_VERIFIED"
    )


def test_cancellation_pending(setup):

    recovery = register(
        setup,
        operation_type="CANCEL_ORDER",
        status="SUCCEEDED"
    )

    commerce = FakeCommerce()
    commerce.cancelled_at = None

    assert verify(
        recovery, commerce
    )["status"] == "CANCELLATION_PENDING"


def test_refund_mismatch_requires_review(setup):

    recovery = register(
        setup,
        operation_type="CANCEL_ORDER",
        status="SUCCEEDED"
    )

    commerce = FakeCommerce()
    commerce.refunded = "500.00"

    assert verify(
        recovery, commerce
    )["status"] == "MANUAL_REVIEW"


def test_cancellation_wrong_reference(setup):

    recovery = register(
        setup,
        operation_type="CANCEL_ORDER",
        status="SUCCEEDED"
    )

    commerce = FakeCommerce()
    commerce.reference = "OTHER-ORDER"

    with pytest.raises(RecoveryError):

        verify(recovery, commerce)


def test_cancellation_real_order_blocked(setup):

    recovery = register(
        setup,
        operation_type="CANCEL_ORDER",
        status="SUCCEEDED"
    )

    commerce = FakeCommerce()
    commerce.test = False

    with pytest.raises(RecoveryError):

        verify(recovery, commerce)


def test_verified_cancellation_preserved(setup):

    recovery = register(
        setup,
        operation_type="CANCEL_ORDER",
        status="SUCCEEDED"
    )

    verify(recovery, FakeCommerce())

    with pytest.raises(RecoveryError):

        recovery.save_evidence(
            "P1", "OP1",
            "CANCELLATION_PENDING",
            {}
        )


def test_recovery_survives_restart(setup):

    recovery = register(setup)

    restarted = FinancialRecovery(
        recovery.operation_db,
        recovery.incident_db
    )

    assert restarted.get(
        "P1", "OP1"
    )["recovery_status"] == "REGISTERED"
