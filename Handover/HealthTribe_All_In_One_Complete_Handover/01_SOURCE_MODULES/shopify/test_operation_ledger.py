import pytest

from concurrent.futures import ThreadPoolExecutor

from connector.operations import (
    OperationLedger,
    OperationConflict
)

PAYLOAD = {
    "order_reference": "HT-TEST-ORDER",
    "amount": "649.00"
}


@pytest.fixture
def ledger(tmp_path):
    return OperationLedger(
        tmp_path / "operations.db"
    )


def claim(ledger, partner="P1", payload=None):
    return ledger.claim(
        partner,
        "SHOPIFY",
        "OP-001",
        "CREATE_ORDER",
        PAYLOAD if payload is None else payload
    )


def test_first_operation(ledger):
    result = claim(ledger)
    assert result["claimed"] is True


def test_duplicate_operation(ledger):
    claim(ledger)
    result = claim(ledger)
    assert result["claimed"] is False
    assert result["status"] == "IN_PROGRESS"


def test_payload_conflict(ledger):
    claim(ledger)

    with pytest.raises(OperationConflict):
        claim(ledger, payload={"amount": "999.00"})


def test_successful_operation(ledger):
    claim(ledger)

    ledger.transition(
        "P1", "SHOPIFY", "OP-001",
        "SUCCEEDED", "external-order-001"
    )

    result = claim(ledger)

    assert result["claimed"] is False
    assert result["status"] == "SUCCEEDED"
    assert result["external_id"] == "external-order-001"


def test_uncertain_operation(ledger):
    claim(ledger)

    ledger.transition(
        "P1", "SHOPIFY", "OP-001",
        "UNCERTAIN"
    )

    result = claim(ledger)

    assert result["claimed"] is False
    assert result["status"] == "UNCERTAIN"


def test_rejected_operation(ledger):
    claim(ledger)

    ledger.transition(
        "P1", "SHOPIFY", "OP-001",
        "REJECTED"
    )

    result = claim(ledger)

    assert result["claimed"] is False
    assert result["status"] == "REJECTED"


def test_restart_persistence(ledger):
    claim(ledger)

    restarted = OperationLedger(ledger.db_path)

    assert claim(restarted)["claimed"] is False


def test_partner_isolation(ledger):
    assert claim(ledger, "P1")["claimed"] is True
    assert claim(ledger, "P2")["claimed"] is True


def test_concurrent_operations(ledger):

    with ThreadPoolExecutor(max_workers=8) as pool:
        results = list(
            pool.map(
                lambda _: claim(ledger),
                range(10)
            )
        )

    assert sum(
        result["claimed"] for result in results
    ) == 1


def test_completed_operation_immutable(ledger):
    claim(ledger)

    ledger.transition(
        "P1", "SHOPIFY", "OP-001",
        "SUCCEEDED", "external-order-001"
    )

    with pytest.raises(OperationConflict):
        ledger.transition(
            "P1", "SHOPIFY", "OP-001",
            "REJECTED"
        )
