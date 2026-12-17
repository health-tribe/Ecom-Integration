import asyncio
from contextvars import ContextVar


class WriteOutcomeUncertain(Exception):
    pass


class ProtectedWriteExecutor:

    def __init__(self, client, ledger, partner_id):

        if not partner_id:
            raise ValueError("Partner ID required")

        self.client = client
        self.ledger = ledger
        self.partner_id = partner_id
        self.provider = "SHOPIFY"
        self.recovery_context = ContextVar("recovery_context", default=None)

    async def execute(
        self,
        operation_id,
        operation_type,
        mutation,
        variables,
        result_field,
        resource_field
    ):

        if not mutation.lstrip().startswith("mutation"):
            raise ValueError("Mutation required")

        fingerprint = {
            "mutation": mutation,
            "variables": variables,
            "result_field": result_field,
            "resource_field": resource_field,
            "shop": self.client.auth.shop
        }

        metadata = self.recovery_context.get()
        extra = {} if metadata is None else {"recovery": metadata}
        claim = await asyncio.to_thread(
            self.ledger.claim,
            self.partner_id,
            self.provider,
            operation_id,
            operation_type,
            fingerprint,
            **extra
        )

        if not claim["claimed"]:

            return {
                "status": claim["status"],
                "external_id": claim["external_id"],
                "executed": False
            }

        async def transition(status, external_id=None):

            await asyncio.to_thread(
                self.ledger.transition,
                self.partner_id,
                self.provider,
                operation_id,
                status,
                external_id
            )

        try:

            from connector.api_trail import trace_context
            with trace_context(partner_id=self.partner_id, operation_id=operation_id):
                data = await self.client.graphql(mutation, variables)

            payload = data.get(result_field)

            if not isinstance(payload, dict):
                raise WriteOutcomeUncertain(
                    "Mutation result missing"
                )

            errors = payload.get("userErrors")

            if errors is None:
                errors = payload.get(
                    "orderCancelUserErrors"
                )

            if not isinstance(errors, list):
                raise WriteOutcomeUncertain(
                    "Mutation error field missing"
                )

            resource = payload.get(resource_field)

            if errors:
                raise WriteOutcomeUncertain(
                    "Mutation returned business errors"
                )

            if not isinstance(resource, dict):
                raise WriteOutcomeUncertain(
                    "External resource missing"
                )

            external_id = resource.get("id")

            if not isinstance(external_id, str):
                raise WriteOutcomeUncertain(
                    "External ID missing"
                )

            if not external_id:
                raise WriteOutcomeUncertain(
                    "External ID empty"
                )

        except asyncio.CancelledError:

            await transition("UNCERTAIN")
            raise

        except Exception:

            await transition("UNCERTAIN")

            return {
                "status": "UNCERTAIN",
                "external_id": None,
                "executed": True
            }

        await transition(
            "SUCCEEDED", external_id
        )

        return {
            "status": "SUCCEEDED",
            "external_id": external_id,
            "executed": True,
            "resource": resource
        }
