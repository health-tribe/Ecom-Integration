import asyncio
import time

from dataclasses import dataclass
from typing import Optional, FrozenSet

from fastapi import (
    APIRouter,
    Depends,
    HTTPException,
    Request
)

from fastapi.responses import (
    JSONResponse,
    RedirectResponse
)

from pydantic import BaseModel, Field

from connector.integration_contracts import (
    RegistrationRequest,
    RegistrationService,
    IntegrationContractError
)

from connector.incidents import IncidentError

from connector.merchant_auth import (
    MerchantAuthError,
    MerchantOfflineAuth,
    scope_set
)

from connector.client import ShopifyClient


@dataclass(frozen=True)
class AdminPrincipal:

    actor_id: str
    role: str
    partner_ids: FrozenSet[str]


class RegistrationBody(BaseModel):

    provider: str
    store_id: str = Field(
        min_length=1, max_length=255
    )


class ActionBody(BaseModel):

    action: str

    remarks: Optional[str] = Field(
        default=None, max_length=2000
    )

    assigned_to: Optional[str] = Field(
        default=None, max_length=128
    )


class RetryBody(BaseModel):

    remarks: str = Field(
        min_length=1, max_length=2000
    )


async def deny_access():

    raise HTTPException(
        status_code=401,
        detail="Authentication required"
    )


def create_admin_router(
    partners,
    connections,
    oauth,
    incidents,
    recovery,
    admin_dependency=deny_access,
    assignee_validator=None,
    phase2a=None,
    inventory_service=None,
    order_service=None,
    monitoring_service=None
):

    router = APIRouter(
        prefix="/api/v1/integration",
        tags=["Commerce Integration"]
    )

    registration = RegistrationService(
        partners, connections
    )

    readers = {
        "CUSTOMER_CARE",
        "OPERATIONS_ADMIN",
        "FINANCE_ADMIN",
        "TECHNICAL_ADMIN",
        "SUPER_ADMIN"
    }

    operators = {
        "OPERATIONS_ADMIN",
        "TECHNICAL_ADMIN",
        "SUPER_ADMIN"
    }

    def authorize(
        principal, partner_id, roles
    ):

        if (
            not isinstance(
                principal, AdminPrincipal
            )
            or not principal.actor_id
            or principal.actor_id == "SYSTEM"
            or principal.role not in roles
            or partner_id not in principal.partner_ids
        ):
            raise HTTPException(
                403, "Access denied"
            )

    async def load_connection(
        partner_id, connection_id
    ):

        result = await connections.get_connection(
            partner_id, connection_id
        )

        if (
            result is None
            or result.partner_id != partner_id
            or result.connection_id != connection_id
        ):
            return None

        return result

    async def require_connection(
        partner_id, connection_id
    ):

        result = await load_connection(
            partner_id, connection_id
        )

        if result is None:

            raise HTTPException(
                404, "Connection not found"
            )

        return result

    def public_connection(connection):

        return {
            "connection_id":
                connection.connection_id,
            "partner_id":
                connection.partner_id,
            "provider": connection.provider,
            "store_id": connection.store_id,
            "status": connection.status
        }

    async def require_incident(
        partner_id, incident_id
    ):

        try:

            row = await asyncio.to_thread(
                incidents.get, incident_id
            )

        except IncidentError:

            raise HTTPException(
                404, "Incident not found"
            ) from None

        if row["partner_id"] != partner_id:

            raise HTTPException(
                404, "Incident not found"
            )

        return row

    @router.post(
        "/partners/{partner_id}/integrations",
        status_code=201
    )
    async def register_integration(
        partner_id: str,
        body: RegistrationBody,
        request: Request,
        principal=Depends(admin_dependency)
    ):

        authorize(
            principal, partner_id, operators
        )
        request.state.integration_trail_context = {"partner_id": partner_id}

        try:

            result = await registration.register(
                RegistrationRequest(
                    partner_id,
                    body.provider,
                    body.store_id
                ),
                principal.actor_id
            )

        except IntegrationContractError:

            raise HTTPException(
                409, "Registration rejected"
            ) from None

        return public_connection(result)

    @router.post(
        "/partners/{partner_id}/integrations/"
        "{connection_id}/authorize"
    )
    async def authorize_merchant(
        partner_id: str,
        connection_id: str,
        request: Request,
        principal=Depends(admin_dependency)
    ):

        authorize(
            principal, partner_id, operators
        )
        request.state.integration_trail_context = {"partner_id": partner_id, "connection_id": connection_id}

        connection = await require_connection(
            partner_id, connection_id
        )

        try:

            url = oauth.invite(connection)

        except MerchantAuthError:

            raise HTTPException(
                409, "Authorisation unavailable"
            ) from None

        return JSONResponse(
            {"authorization_url": url},
            headers={"Cache-Control": "no-store"}
        )

    @router.get("/oauth/shopify/start")
    async def merchant_start(ticket: str):

        try:

            url, state = oauth.start(ticket)

        except MerchantAuthError:

            raise HTTPException(
                400, "Invalid installation link"
            ) from None

        response = RedirectResponse(
            url,
            status_code=302,
            headers={
                "Cache-Control": "no-store",
                "Referrer-Policy": "no-referrer"
            }
        )

        response.set_cookie(
            key="ht_shopify_state",
            value=state,
            max_age=900,
            secure=True,
            httponly=True,
            samesite="lax",
            path="/api/v1/integration/oauth/shopify"
        )

        return response

    @router.get("/oauth/shopify/callback")
    async def merchant_callback(request: Request):

        try:

            result = await oauth.callback(
                list(
                    request.query_params.multi_items()
                ),
                request.cookies.get(
                    "ht_shopify_state"
                ),
                load_connection
            )

        except MerchantAuthError:

            raise HTTPException(
                400, "Merchant authorisation failed"
            ) from None

        request.state.integration_trail_context = {k: result[k] for k in ("partner_id", "connection_id")}
        response = JSONResponse(
            result,
            headers={
                "Cache-Control": "no-store",
                "Referrer-Policy": "no-referrer"
            }
        )

        response.delete_cookie(
            "ht_shopify_state",
            path="/api/v1/integration/oauth/shopify"
        )

        return response

    @router.get(
        "/partners/{partner_id}/integrations/"
        "{connection_id}/status"
    )
    async def integration_status(
        partner_id: str,
        connection_id: str,
        request: Request,
        principal=Depends(admin_dependency)
    ):

        authorize(
            principal, partner_id, readers
        )
        request.state.integration_trail_context = {"partner_id": partner_id, "connection_id": connection_id}

        connection = await require_connection(
            partner_id, connection_id
        )

        result = public_connection(connection)
        result["merchant_authorised"] = False
        result["credential_state"] = "NOT_AUTHORISED"

        if connection.provider == "SHOPIFY":

            try:

                record = oauth.store.load(
                    connection_id,
                    partner_id,
                    connection.store_id
                )

                result["merchant_authorised"] = True
                now = time.time()
                if record["refresh_expires_at"] <= now:
                    result["credential_state"] = "REAUTHORISATION_REQUIRED"
                elif record["expires_at"] <= now + 60:
                    result["credential_state"] = "REFRESH_REQUIRED"
                else:
                    result["credential_state"] = "TOKEN_AVAILABLE"

                result["access_token_expires_at"] = (
                    record["expires_at"]
                )

                result["refresh_token_expires_at"] = (
                    record["refresh_expires_at"]
                )

            except MerchantAuthError:

                pass

        return result

    @router.post(
        "/partners/{partner_id}/integrations/"
        "{connection_id}/verify"
    )
    async def verify_connection(
        partner_id: str,
        connection_id: str,
        request: Request,
        principal=Depends(admin_dependency)
    ):

        authorize(
            principal, partner_id, operators
        )

        if phase2a is not None:
            from connector.phase2a import Missing
            from connector.api_trail import trace_context
            request.state.integration_trail_context = {"partner_id": partner_id, "connection_id": connection_id}
            try:
                with trace_context(partner_id=partner_id, connection_id=connection_id):
                    result, evidence = await phase2a.lifecycle(partner_id, connection_id, "VERIFY", principal.actor_id, return_evidence=True)
            except Missing:
                raise HTTPException(404, "Connection not found") from None
            except IntegrationContractError:
                raise HTTPException(409, "Merchant verification unsuccessful") from None
            return {**evidence, "connection_id": connection_id, "verification": "PASSED", "activation_required": result.status != "ACTIVE"}

        request.state.integration_trail_context = {"partner_id": partner_id, "connection_id": connection_id}
        connection = await require_connection(
            partner_id, connection_id
        )

        if (
            connection.provider != "SHOPIFY"
            or connection.status not in (
                "PENDING", "VERIFIED", "ACTIVE"
            )
        ):

            raise HTTPException(
                409, "Connection not eligible"
            )

        auth = MerchantOfflineAuth(
            oauth, connection
        )

        try:

            async with ShopifyClient(auth) as client:

                data = await client.graphql("""
                query VerifyMerchant {
                  shop {
                    id
                    myshopifyDomain
                  }
                  currentAppInstallation {
                    accessScopes {
                      handle
                    }
                  }
                }
                """)

            if (
                data["shop"]["myshopifyDomain"]
                != connection.store_id
            ):

                raise MerchantAuthError(
                    "Shop identity mismatch"
                )

            granted = scope_set(",".join(
                item["handle"]
                for item in data[
                    "currentAppInstallation"
                ]["accessScopes"]
            ))

            if not oauth.required_scopes.issubset(
                granted
            ):

                raise MerchantAuthError(
                    "Required scopes missing"
                )

        except Exception:

            raise HTTPException(
                409,
                "Merchant verification unsuccessful"
            ) from None

        return {
            "connection_id": connection_id,
            "verification": "PASSED",
            "shop_id": data["shop"]["id"],
            "granted_scopes": sorted(granted),
            "activation_required": (
                connection.status != "ACTIVE"
            )
        }

    @router.get(
        "/partners/{partner_id}/incidents"
    )
    async def list_incidents(
        partner_id: str,
        request: Request,
        principal=Depends(admin_dependency)
    ):

        authorize(
            principal, partner_id, readers
        )
        request.state.integration_trail_context = {"partner_id": partner_id}

        return await asyncio.to_thread(
            incidents.list_open,
            partner_id=partner_id
        )

    @router.get(
        "/partners/{partner_id}/incidents/"
        "{incident_id}"
    )
    async def incident_details(
        partner_id: str,
        incident_id: str,
        request: Request,
        principal=Depends(admin_dependency)
    ):

        authorize(
            principal, partner_id, readers
        )
        request.state.integration_trail_context = {"partner_id": partner_id}

        return await require_incident(
            partner_id, incident_id
        )

    @router.get(
        "/partners/{partner_id}/incidents/"
        "{incident_id}/history"
    )
    async def incident_history(
        partner_id: str,
        incident_id: str,
        request: Request,
        principal=Depends(admin_dependency)
    ):

        authorize(
            principal, partner_id, readers
        )
        request.state.integration_trail_context = {"partner_id": partner_id}

        await require_incident(
            partner_id, incident_id
        )

        return await asyncio.to_thread(
            incidents.history,
            incident_id
        )

    @router.post(
        "/partners/{partner_id}/incidents/"
        "{incident_id}/actions"
    )
    async def incident_action(
        partner_id: str,
        incident_id: str,
        body: ActionBody,
        request: Request,
        principal=Depends(admin_dependency)
    ):

        authorize(
            principal,
            partner_id,
            operators | {"FINANCE_ADMIN"}
        )
        request.state.integration_trail_context = {"partner_id": partner_id}

        row = await require_incident(
            partner_id, incident_id
        )

        if (
            row["responsible_team"] == "FINANCE"
            and principal.role not in {
                "FINANCE_ADMIN",
                "SUPER_ADMIN"
            }
        ):

            raise HTTPException(
                403, "Finance permission required"
            )

        if (
            principal.role == "FINANCE_ADMIN"
            and row["responsible_team"] != "FINANCE"
        ):
            raise HTTPException(403, "Finance incident permission required")

        if body.action == "ASSIGN":

            if (
                assignee_validator is None
                or not body.assigned_to
                or not await assignee_validator(
                    body.assigned_to,
                    partner_id,
                    row["responsible_team"]
                )
            ):

                raise HTTPException(
                    403, "Assignee not authorised"
                )

        elif (
            principal.role != "SUPER_ADMIN"
            and row["assigned_to"]
                != principal.actor_id
        ):

            raise HTTPException(
                403, "Incident ownership required"
            )

        try:

            return await asyncio.to_thread(
                incidents.perform_action,
                incident_id,
                principal.actor_id,
                body.action,
                remarks=body.remarks,
                assigned_to=body.assigned_to
            )

        except IncidentError:

            raise HTTPException(
                409, "Incident action rejected"
            ) from None

    @router.post(
        "/partners/{partner_id}/incidents/"
        "{incident_id}/retry"
    )
    async def retry_incident(
        partner_id: str,
        incident_id: str,
        body: RetryBody,
        request: Request,
        principal=Depends(admin_dependency)
    ):

        authorize(
            principal, partner_id, operators
        )
        request.state.integration_trail_context = {"partner_id": partner_id}

        row = await require_incident(
            partner_id, incident_id
        )

        if (
            row["responsible_team"] == "FINANCE"
            and principal.role != "SUPER_ADMIN"
        ):

            raise HTTPException(
                403, "Restricted finance incident"
            )

        try:

            return await asyncio.to_thread(
                recovery.retry_webhook,
                incident_id=incident_id,
                actor_id=principal.actor_id,
                role=principal.role,
                partner_id=partner_id,
                remarks=body.remarks
            )

        except IncidentError:

            raise HTTPException(
                409, "Retry rejected"
            ) from None

    if phase2a is not None:
        if phase2a.connections is not connections or phase2a.partners is not partners:
            raise ValueError("Phase 2A must share existing repositories")
        from connector.phase2a_api import create_phase2a_router
        router.include_router(create_phase2a_router(phase2a, admin_dependency, authorize, readers, operators))
    if inventory_service is not None:
        if phase2a is None or inventory_service.phase2a is not phase2a or inventory_service.repository is not phase2a.data:
            raise ValueError("Inventory must share Phase 2A repositories")
        from connector.phase2b_api import create_inventory_router
        router.include_router(create_inventory_router(inventory_service, admin_dependency, authorize, readers, operators))
    if order_service is not None:
        if order_service.phase2a is not phase2a or order_service.inventory is not inventory_service:
            raise ValueError("Orders must share Phase 2A and inventory services")
        from connector.phase2b_api import create_order_router
        router.include_router(create_order_router(order_service, admin_dependency, authorize, readers, operators))
    if monitoring_service is not None:
        from connector.phase2c_api import create_monitoring_router
        router.include_router(create_monitoring_router(monitoring_service, partners, connections, admin_dependency, authorize))
    return router
