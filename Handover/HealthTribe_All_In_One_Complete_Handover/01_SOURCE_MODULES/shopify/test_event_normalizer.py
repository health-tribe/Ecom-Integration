import pytest

from connector.event_normalizer import (
    ShopifyEventNormalizer,
    EventNormalizationError
)


SHOP = "test.myshopify.com"
NOW = "2026-12-15T13:37:36Z"


def parent_order():
    return {
        "id": "gid://shopify/Order/100",
        "sourceIdentifier": "HT-TEST-001",
        "test": True
    }


def money():
    return {
        "amount": "708.00",
        "currencyCode": "INR"
    }


def hydrated(resource_type, resource):
    return {
        "provider": "SHOPIFY",
        "external_store_id": SHOP,
        "source_topic": "synthetic/test",
        "resource_type": resource_type,
        "external_resource_id": resource["id"],
        "resource": resource
    }


def order_resource():
    return {
        **parent_order(),
        "updatedAt": NOW,
        "cancelledAt": None,
        "displayFinancialStatus": "PAID",
        "displayFulfillmentStatus": "FULFILLED",
        "totalRefundedSet": {
            "shopMoney": money()
        }
    }


def shipment_resource():
    return {
        "id": "gid://shopify/Fulfillment/200",
        "order": parent_order(),
        "updatedAt": NOW,
        "status": "SUCCESS",
        "displayStatus": "IN_TRANSIT",
        "totalQuantity": 1,
        "trackingInfo": [{
            "company": "Test Courier",
            "number": "AWB001"
        }]
    }


def event_resource():
    return {
        "id": "gid://shopify/FulfillmentEvent/300",
        "status": "DELIVERED",
        "happenedAt": NOW
    }


def parent_evidence():
    return {
        "verified": True,
        "external_store_id": SHOP,
        "event_id": "gid://shopify/FulfillmentEvent/300",
        "shipment_id": "gid://shopify/Fulfillment/200",
        "order": parent_order()
    }


def normalize(resource_type, resource, parent=None):

    return ShopifyEventNormalizer().normalize(
        hydrated(resource_type, resource),
        event_id="EVENT1",
        partner_id="PARTNER1",
        received_at=NOW,
        parent=parent
    )


def test_order_snapshot():

    result = normalize("Order", order_resource())

    assert result["event_type"] == "ORDER_SNAPSHOT"
    assert result["data"]["financial_status"] == "PAID"


def test_cancelled_order():

    order = order_resource()
    order["cancelledAt"] = NOW
    order["displayFinancialStatus"] = "REFUNDED"

    result = normalize("Order", order)

    assert result["data"]["cancelled_at"] == NOW
    assert result["data"]["financial_status"] == "REFUNDED"


def test_shipment_snapshot():

    result = normalize(
        "Fulfillment", shipment_resource()
    )

    assert result["event_type"] == "SHIPMENT_SNAPSHOT"
    assert result["data"]["shipment_status"] == "IN_TRANSIT"
    assert result["data"]["tracking"][0]["awb"] == "AWB001"


def test_delivery_milestone():

    result = normalize(
        "FulfillmentEvent",
        event_resource(),
        parent_evidence()
    )

    assert result["event_type"] == "DELIVERY_MILESTONE"
    assert result["data"]["delivery_status"] == "DELIVERED"
    assert result["external_shipment_id"].endswith("/200")


def test_unresolved_parent_blocked():

    with pytest.raises(EventNormalizationError):

        normalize(
            "FulfillmentEvent",
            event_resource()
        )


def test_wrong_parent_blocked():

    parent = parent_evidence()
    parent["event_id"] = "gid://shopify/FulfillmentEvent/999"

    with pytest.raises(EventNormalizationError):

        normalize(
            "FulfillmentEvent",
            event_resource(),
            parent
        )


def test_refund_snapshot():

    refund = {
        "id": "gid://shopify/Refund/400",
        "order": parent_order(),
        "createdAt": NOW,
        "totalRefundedSet": {
            "shopMoney": money()
        },
        "transactions": {
            "nodes": [],
            "pageInfo": {
                "hasNextPage": False
            }
        }
    }

    result = normalize("Refund", refund)

    assert result["event_type"] == "REFUND_SNAPSHOT"
    assert result["data"]["refund_amount"]["amount"] == (
        "708.00"
    )


def test_return_snapshot():

    item = {
        "id": "gid://shopify/Return/500",
        "order": parent_order(),
        "status": "CLOSED",
        "totalQuantity": 1
    }

    result = normalize("Return", item)

    assert result["event_type"] == "RETURN_SNAPSHOT"
    assert result["data"]["return_status"] == "CLOSED"


def test_unknown_status_preserved():

    shipment = shipment_resource()
    shipment["displayStatus"] = "FUTURE_STATUS"

    result = normalize("Fulfillment", shipment)

    assert result["data"]["shipment_status"] == "UNKNOWN"
    assert result["data"]["raw_shipment_status"] == (
        "FUTURE_STATUS"
    )


def test_real_order_blocked():

    order = order_resource()
    order["test"] = False

    with pytest.raises(EventNormalizationError):

        normalize("Order", order)


def test_wrong_order_reference_blocked():

    order = order_resource()
    order["sourceIdentifier"] = "OTHER-001"

    with pytest.raises(EventNormalizationError):

        normalize("Order", order)


def test_common_event_contract():

    result = normalize("Order", order_resource())

    assert result["schema_version"] == 1
    assert result["provider"] == "SHOPIFY"
    assert result["partner_id"] == "PARTNER1"
    assert result["external_store_id"] == SHOP
    assert result["source_event_id"] == "EVENT1"
    assert result["received_at"] == NOW
