from decimal import Decimal, InvalidOperation


class EventNormalizationError(Exception):
    pass


ORDER_FINANCIAL_STATUS = {
    "PENDING": "PAYMENT_PENDING",
    "AUTHORIZED": "AUTHORIZED",
    "PAID": "PAID",
    "PARTIALLY_PAID": "PARTIALLY_PAID",
    "PARTIALLY_REFUNDED": "PARTIALLY_REFUNDED",
    "REFUNDED": "REFUNDED",
    "VOIDED": "VOIDED",
    "EXPIRED": "EXPIRED"
}


SHIPMENT_STATUS = {
    "CONFIRMED": "CONFIRMED",
    "LABEL_PRINTED": "LABEL_PRINTED",
    "LABEL_PURCHASED": "LABEL_PURCHASED",
    "READY_FOR_PICKUP": "READY_FOR_PICKUP",
    "PICKED_UP": "PICKED_UP",
    "IN_TRANSIT": "IN_TRANSIT",
    "OUT_FOR_DELIVERY": "OUT_FOR_DELIVERY",
    "DELIVERED": "DELIVERED",
    "ATTEMPTED_DELIVERY": "DELIVERY_ATTEMPTED",
    "FAILURE": "DELIVERY_FAILED",
    "CANCELED": "CANCELLED",
    "FULFILLED": "FULFILLED"
}


class ShopifyEventNormalizer:

    @staticmethod
    def money(value):

        try:
            amount = Decimal(str(value["amount"]))
            currency = value["currencyCode"]
        except (
            KeyError, TypeError,
            InvalidOperation, ValueError
        ):
            raise EventNormalizationError(
                "Invalid money structure"
            )

        if not amount.is_finite() or amount < 0:
            raise EventNormalizationError(
                "Invalid monetary value"
            )

        if not isinstance(currency, str) or len(currency) != 3:
            raise EventNormalizationError(
                "Invalid currency"
            )

        return {
            "amount": format(amount, "f"),
            "currency": currency
        }

    @staticmethod
    def verify_id(value, resource_type):

        prefix = f"gid://shopify/{resource_type}/"

        if (
            not isinstance(value, str)
            or not value.startswith(prefix)
            or not value[len(prefix):].isdigit()
        ):
            raise EventNormalizationError(
                "Invalid external resource identity"
            )

        return value

    def normalize(
        self,
        hydrated,
        event_id,
        partner_id,
        received_at,
        parent=None
    ):

        if not event_id or not partner_id or not received_at:
            raise EventNormalizationError(
                "Missing event identity"
            )

        if hydrated["provider"] != "SHOPIFY":
            raise EventNormalizationError(
                "Provider mismatch"
            )

        resource = hydrated["resource"]
        resource_type = hydrated["resource_type"]

        resource_id = self.verify_id(
            hydrated["external_resource_id"],
            resource_type
        )

        if resource["id"] != resource_id:
            raise EventNormalizationError(
                "Resource identity mismatch"
            )

        result = {
            "schema_version": 1,
            "provider": "SHOPIFY",
            "partner_id": partner_id,
            "external_store_id":
                hydrated["external_store_id"],
            "source_event_id": event_id,
            "source_topic": hydrated["source_topic"],
            "received_at": received_at,
            "external_resource_id": resource_id,
            "external_order_id": None,
            "external_shipment_id": None,
            "order_reference": None,
            "source_updated_at": None,
            "data": {}
        }

        if resource_type == "Order":

            if resource["test"] is not True:
                raise EventNormalizationError(
                    "Only test orders permitted"
                )

            result.update({
                "event_type": "ORDER_SNAPSHOT",
                "external_order_id": resource_id,
                "order_reference":
                    resource["sourceIdentifier"],
                "source_updated_at":
                    resource["updatedAt"],
                "data": {
                    "financial_status":
                        ORDER_FINANCIAL_STATUS.get(
                            resource["displayFinancialStatus"],
                            "UNKNOWN"
                        ),
                    "raw_financial_status":
                        resource["displayFinancialStatus"],
                    "fulfillment_status":
                        resource["displayFulfillmentStatus"],
                    "cancelled_at":
                        resource["cancelledAt"],
                    "total_refunded": self.money(
                        resource["totalRefundedSet"][
                            "shopMoney"
                        ]
                    )
                }
            })

        elif resource_type == "Fulfillment":

            self.attach_order(
                result, resource["order"]
            )

            result.update({
                "event_type": "SHIPMENT_SNAPSHOT",
                "external_shipment_id": resource_id,
                "source_updated_at":
                    resource["updatedAt"],
                "data": {
                    "shipment_status":
                        SHIPMENT_STATUS.get(
                            resource["displayStatus"],
                            "UNKNOWN"
                        ),
                    "raw_shipment_status":
                        resource["displayStatus"],
                    "provider_status": resource["status"],
                    "quantity": resource["totalQuantity"],
                    "tracking": [
                        {
                            "courier": item.get("company"),
                            "awb": item.get("number")
                        }
                        for item in resource["trackingInfo"]
                    ]
                }
            })

        elif resource_type == "FulfillmentEvent":

            if not parent:
                raise EventNormalizationError(
                    "Verified parent relationship required"
                )

            if (
                parent.get("verified") is not True
                or parent.get("event_id") != resource_id
                or parent.get("external_store_id")
                   != result["external_store_id"]
            ):
                raise EventNormalizationError(
                    "Invalid parent evidence"
                )

            self.attach_order(
                result, parent["order"]
            )

            result.update({
                "event_type": "DELIVERY_MILESTONE",
                "external_shipment_id":
                    self.verify_id(
                        parent["shipment_id"],
                        "Fulfillment"
                    ),
                "source_updated_at":
                    resource["happenedAt"],
                "data": {
                    "delivery_status":
                        SHIPMENT_STATUS.get(
                            resource["status"],
                            "UNKNOWN"
                        ),
                    "raw_delivery_status":
                        resource["status"],
                    "happened_at":
                        resource["happenedAt"]
                }
            })

        elif resource_type == "Refund":

            self.attach_order(
                result, resource["order"]
            )

            transactions = resource["transactions"]

            if transactions["pageInfo"]["hasNextPage"]:
                raise EventNormalizationError(
                    "Incomplete refund transactions"
                )

            result.update({
                "event_type": "REFUND_SNAPSHOT",
                "data": {
                    "refund_amount": self.money(
                        resource["totalRefundedSet"][
                            "shopMoney"
                        ]
                    ),
                    "created_at": resource["createdAt"],
                    "transactions": [
                        {
                            "external_transaction_id":
                                tx["id"],
                            "kind": tx["kind"],
                            "status": tx["status"],
                            "test": tx["test"],
                            "amount": self.money(
                                tx["amountSet"]["shopMoney"]
                            )
                        }
                        for tx in transactions["nodes"]
                    ]
                }
            })

        elif resource_type == "Return":

            self.attach_order(
                result, resource["order"]
            )

            result.update({
                "event_type": "RETURN_SNAPSHOT",
                "data": {
                    "return_status": resource["status"],
                    "quantity": resource["totalQuantity"]
                }
            })

        else:
            raise EventNormalizationError(
                "Unsupported resource type"
            )

        if not result["order_reference"]:
            raise EventNormalizationError(
                "Missing Health Tribe order reference"
            )

        if not result["order_reference"].startswith("HT-TEST-"):
            raise EventNormalizationError(
                "Unrecognised test order reference"
            )

        return result

    def attach_order(self, result, order):

        if order["test"] is not True:
            raise EventNormalizationError(
                "Only test orders permitted"
            )

        result["external_order_id"] = self.verify_id(
            order["id"], "Order"
        )

        result["order_reference"] = (
            order["sourceIdentifier"]
        )
