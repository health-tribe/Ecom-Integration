import asyncio
import pytest

from dataclasses import replace

from connector.integration_contracts import (
    PartnerIdentity,
    IntegrationConnection,
    RegistrationRequest,
    RegistrationService,
    IntegrationRouter,
    IntegrationContractError
)


class FakePartners:

    def __init__(self):

        self.records = {
            "P1": PartnerIdentity("P1", True),
            "P2": PartnerIdentity("P2", False)
        }

    async def get_partner(self, partner_id):

        return self.records.get(partner_id)


class FakeConnections:

    def __init__(self):

        self.rows = []
        self.registration_calls = 0

    async def get_active_connections(
        self, partner_id
    ):

        return self.rows

    async def register_pending(
        self, request, actor_id
    ):

        self.registration_calls += 1

        return IntegrationConnection(
            connection_id="CONNECTION1",
            partner_id=request.partner_id,
            provider=request.provider,
            store_id=request.store_id,
            status="PENDING",
            credential_reference=""
        )


def connection(**changes):

    base = IntegrationConnection(
        connection_id="CONNECTION1",
        partner_id="P1",
        provider="SHOPIFY",
        store_id="test.myshopify.com",
        status="ACTIVE",
        credential_reference="secret-reference-1"
    )

    return replace(base, **changes)


async def factory(value):

    return value


def route(rows, factories=None):

    repository = FakeConnections()
    repository.rows = rows

    router = IntegrationRouter(
        FakePartners(),
        repository,
        (
            {"SHOPIFY": factory}
            if factories is None
            else factories
        )
    )

    return asyncio.run(
        router.resolve("P1")
    )


def register(
    partner="P1",
    provider="SHOPIFY",
    store="test.myshopify.com",
    actor="ADMIN1"
):

    connections = FakeConnections()

    service = RegistrationService(
        FakePartners(), connections
    )

    return asyncio.run(
        service.register(
            RegistrationRequest(
                partner, provider, store
            ),
            actor
        )
    )


def test_existing_partner_registration():

    result = register()

    assert result.partner_id == "P1"
    assert result.status == "PENDING"


def test_unknown_partner_blocked():

    with pytest.raises(IntegrationContractError):

        register(partner="UNKNOWN")


def test_ineligible_partner_blocked():

    with pytest.raises(IntegrationContractError):

        register(partner="P2")


def test_shop_domain_normalized():

    result = register(
        store="TEST.MYSHOPIFY.COM"
    )

    assert result.store_id == (
        "test.myshopify.com"
    )


def test_invalid_shop_domain_blocked():

    with pytest.raises(IntegrationContractError):

        register(store="https://example.com")


def test_unsupported_provider_blocked():

    with pytest.raises(IntegrationContractError):

        register(provider="OTHER")


def test_missing_actor_blocked():

    with pytest.raises(IntegrationContractError):

        register(actor="")


def test_uniware_registration_contract():

    result = register(
        provider="UNIWARE",
        store="test-tenant"
    )

    assert result.provider == "UNIWARE"


def test_shopify_routing():

    result = route([connection()])

    assert result.provider == "SHOPIFY"


def test_no_active_connection():

    with pytest.raises(IntegrationContractError):

        route([])


def test_multiple_active_connections_blocked():

    with pytest.raises(IntegrationContractError):

        route([
            connection(),
            connection(
                connection_id="CONNECTION2",
                provider="UNIWARE"
            )
        ])


def test_other_partner_blocked():

    with pytest.raises(IntegrationContractError):

        route([
            connection(partner_id="P2")
        ])


def test_draining_connection_blocked():

    with pytest.raises(IntegrationContractError):

        route([
            connection(status="DRAINING")
        ])


def test_pending_connection_blocked():

    with pytest.raises(IntegrationContractError):

        route([
            connection(status="PENDING")
        ])


def test_missing_credentials_blocked():

    with pytest.raises(IntegrationContractError):

        route([
            connection(
                credential_reference=""
            )
        ])


def test_unimplemented_provider_blocked():

    with pytest.raises(IntegrationContractError):

        route([
            connection(provider="UNIWARE")
        ])


def test_future_provider_adapter():

    result = route(
        [connection(provider="UNIWARE")],
        factories={"UNIWARE": factory}
    )

    assert result.provider == "UNIWARE"
