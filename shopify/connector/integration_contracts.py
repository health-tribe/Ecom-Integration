import re

from dataclasses import dataclass
from typing import Protocol, Optional


class IntegrationContractError(Exception):
    pass


SUPPORTED_PROVIDERS = {
    "SHOPIFY",
    "UNIWARE"
}


@dataclass(frozen=True)
class PartnerIdentity:

    partner_id: str
    eligible: bool


@dataclass(frozen=True)
class IntegrationConnection:

    connection_id: str
    partner_id: str
    provider: str
    store_id: str
    status: str
    credential_reference: str


@dataclass(frozen=True)
class RegistrationRequest:

    partner_id: str
    provider: str
    store_id: str


class PartnerRepository(Protocol):

    async def get_partner(
        self, partner_id: str
    ) -> Optional[PartnerIdentity]:
        ...


class ConnectionRepository(Protocol):

    async def get_active_connections(
        self, partner_id: str
    ) -> list:
        ...

    async def register_pending(
        self, request: RegistrationRequest,
        actor_id: str
    ) -> IntegrationConnection:
        ...


class CommerceProvider(Protocol):

    async def get_shop(self):
        ...

    async def get_catalogue_page(
        self, first=50, cursor=None
    ):
        ...

    async def get_inventory(self, variant_id):
        ...

    async def get_order(self, order_id):
        ...

    async def get_shipments(self, order_id):
        ...

    async def get_returns(self, order_id):
        ...

    async def create_order(self, **kwargs):
        ...

    async def cancel_order(self, **kwargs):
        ...

    async def create_refund(self, **kwargs):
        ...

    async def create_return(self, **kwargs):
        ...


class RegistrationService:

    def __init__(
        self,
        partner_repository,
        connection_repository
    ):

        self.partners = partner_repository
        self.connections = connection_repository

    async def register(
        self,
        request,
        actor_id
    ):

        if not isinstance(
            request, RegistrationRequest
        ):
            raise IntegrationContractError(
                "Invalid registration request"
            )

        if not actor_id:
            raise IntegrationContractError(
                "Authenticated actor required"
            )

        if request.provider not in SUPPORTED_PROVIDERS:
            raise IntegrationContractError(
                "Unsupported provider"
            )

        if not request.partner_id:
            raise IntegrationContractError(
                "Partner identity required"
            )

        store = request.store_id.strip()

        if not store or len(store) > 255:
            raise IntegrationContractError(
                "Invalid store identity"
            )

        if request.provider == "SHOPIFY":

            store = store.lower()

            if not re.fullmatch(
                r"[a-z0-9][a-z0-9-]*"
                r"\.myshopify\.com",
                store
            ):
                raise IntegrationContractError(
                    "Invalid Shopify store domain"
                )

        partner = await self.partners.get_partner(
            request.partner_id
        )

        if (
            partner is None
            or partner.partner_id != request.partner_id
            or partner.eligible is not True
        ):
            raise IntegrationContractError(
                "Partner not eligible for integration"
            )

        # The backend repository must enforce
        # uniqueness and transactional registration.
        result = await self.connections.register_pending(
            RegistrationRequest(
                partner_id=request.partner_id,
                provider=request.provider,
                store_id=store
            ),
            actor_id
        )

        if (
            result.partner_id != request.partner_id
            or result.provider != request.provider
            or result.store_id != store
            or result.status != "PENDING"
        ):
            raise IntegrationContractError(
                "Invalid registration result"
            )

        return result


class IntegrationRouter:

    def __init__(
        self,
        partner_repository,
        connection_repository,
        factories
    ):

        self.partners = partner_repository
        self.connections = connection_repository
        self.factories = dict(factories)

    async def resolve(self, partner_id):

        partner = await self.partners.get_partner(
            partner_id
        )

        if (
            partner is None
            or partner.partner_id != partner_id
            or partner.eligible is not True
        ):
            raise IntegrationContractError(
                "Partner not eligible"
            )

        connections = (
            await self.connections.get_active_connections(
                partner_id
            )
        )

        if len(connections) != 1:
            raise IntegrationContractError(
                "Exactly one active connection required"
            )

        connection = connections[0]

        if (
            connection.partner_id != partner_id
            or connection.status != "ACTIVE"
        ):
            raise IntegrationContractError(
                "Connection ownership or state mismatch"
            )

        if connection.provider not in SUPPORTED_PROVIDERS:
            raise IntegrationContractError(
                "Unsupported provider"
            )

        if not connection.credential_reference:
            raise IntegrationContractError(
                "Credential reference missing"
            )

        factory = self.factories.get(
            connection.provider
        )

        if factory is None:
            raise IntegrationContractError(
                "Provider adapter unavailable"
            )

        snapshot_method = getattr(self.connections, "snapshot", None)
        if snapshot_method is None:
            return await factory(connection)
        snapshot = await snapshot_method(partner_id, connection.connection_id)
        if snapshot is None or snapshot.connection != connection:
            raise IntegrationContractError("Connection changed during routing")
        provider = await factory(connection)
        return GuardedProvider(provider, self.connections, snapshot, self.partners)


class GuardedProvider:
    """New dispatch fenced by authoritative connection generation and lease."""
    def __init__(self, provider, repository, snapshot, partners):
        self._provider, self._repository, self._snapshot, self._partners = provider, repository, snapshot, partners

    async def create_order(self, **kwargs):
        partner_id = self._snapshot.connection.partner_id
        partner = await self._partners.get_partner(partner_id)
        if partner is None or partner.partner_id != partner_id or partner.eligible is not True:
            raise IntegrationContractError("Partner not eligible")
        claim = await self._repository.claim_route(self._snapshot)
        try:
            return await self._provider.create_order(**kwargs)
        finally:
            await self._repository.release_route(claim)

    def __getattr__(self, name):
        if name not in {"get_shop", "get_catalogue_page", "get_inventory", "get_order", "get_shipments", "get_returns", "cancel_order", "create_refund", "create_return", "close"}:
            raise AttributeError(name)
        return getattr(self._provider, name)
