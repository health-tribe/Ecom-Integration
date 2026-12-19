"""Health Tribe is the marketplace; Uniware calls these partner-scoped APIs.

The injected backend is authoritative. This router does not publish products,
collect funds, refund, or mutate sellable inventory directly.
"""
import base64
import json
import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Protocol, Literal

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, StrictInt, StrictStr, constr, conlist, conint, confloat
from starlette.concurrency import run_in_threadpool

ID = constr(strict=True, min_length=1, max_length=100, pattern=r"^[A-Za-z0-9_.:-]+$")
ShortID = constr(strict=True, min_length=1, max_length=45, pattern=r"^[A-Za-z0-9_.:-]+$")
BoundedStr = constr(strict=True, min_length=1, max_length=200)
MAX_BODY = 1024 * 1024
IST = timezone(timedelta(hours=5, minutes=30))


def _validate_iso_date_or_datetime(value: str) -> str:
    if not isinstance(value, str) or len(value) > 64 or any(ord(c) < 32 for c in value):
        raise ValueError("Invalid date string")
    raw = value.strip()
    if not raw:
        raise ValueError("Empty date string")
    try:
        if len(raw) == 10:
            datetime.strptime(raw, "%Y-%m-%d")
        else:
            datetime.fromisoformat(raw.replace("Z", "+00:00"))
    except ValueError:
        raise ValueError("Invalid ISO date/datetime") from None
    return raw


def _validate_http_url(value: Optional[str]) -> Optional[str]:
    if value is None:
        return None
    if not isinstance(value, str) or len(value) > 512 or any(ord(c) <= 32 for c in value):
        raise ValueError("Invalid tracking URL")
    lower = value.lower()
    if not (lower.startswith("https://") or lower.startswith("http://")):
        raise ValueError("Tracking URL must use http(s)")
    return value

class WireModel(BaseModel):
    model_config = ConfigDict(allow_inf_nan=False)

class AuthBody(WireModel):
    username: constr(strict=True, min_length=1, max_length=200)
    password: constr(strict=True, min_length=1, max_length=512)

class InventoryEntry(WireModel):
    productId: ShortID
    variantId: ShortID
    inventory: constr(strict=True, pattern=r"^[0-9]{1,9}$")
    facilityCode: Optional[ID] = None
    hsnCode: Optional[constr(strict=True, pattern=r"^[0-9]{4,8}$")] = None

class InventoryBody(WireModel):
    inventoryList: conlist(InventoryEntry, min_length=1, max_length=500)

class Item(WireModel):
    orderItemId: ID
    quantity: conint(strict=True, ge=1, le=100000)

class CancelItem(Item):
    productId: ShortID
    variantId: ShortID

class CancelBody(WireModel):
    orderId: ID
    orderItems: conlist(CancelItem, min_length=1, max_length=500)

class DispatchItem(Item):
    taxRate: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    taxPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    centralGstPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    stateGstPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    integratedGstPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    unionTerritoryGstPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    compensationCessPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None

class SelfShipping(WireModel):
    deliveryPartner: ID
    deliveryCourier: BoundedStr
    dispatchDate: constr(strict=True, min_length=10, max_length=64)
    invoiceDate: constr(strict=True, min_length=10, max_length=64)
    invoiceNumber: constr(strict=True, min_length=1, max_length=150)
    trackingId: ID
    tentativeDeliveryDate: Optional[constr(strict=True, min_length=10, max_length=64)] = None
    trackingURL: Optional[constr(strict=True, min_length=8, max_length=512)] = None

    def model_post_init(self, __context: Any) -> None:
        _validate_iso_date_or_datetime(self.dispatchDate)
        _validate_iso_date_or_datetime(self.invoiceDate)
        if self.tentativeDeliveryDate is not None:
            _validate_iso_date_or_datetime(self.tentativeDeliveryDate)
        _validate_http_url(self.trackingURL)

class DispatchBody(WireModel):
    orderItems: conlist(DispatchItem, min_length=1, max_length=500)
    selfShipping: Optional[SelfShipping] = None

class PackItem(WireModel):
    orderItemId: ID
    invoiceNumber: constr(strict=True, min_length=1, max_length=150)
    invoiceDate: constr(strict=True, min_length=10, max_length=64)

    def model_post_init(self, __context: Any) -> None:
        _validate_iso_date_or_datetime(self.invoiceDate)
    taxRate: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    centralGstPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    stateGstPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    integratedGstPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    unionTerritoryGstPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None
    compensationCessPercentage: Optional[confloat(ge=0,le=100,allow_inf_nan=False)] = None

class PackageBody(WireModel):
    boxHeight: float = Field(..., gt=0, le=10000)
    boxLength: float = Field(..., gt=0, le=10000)
    boxWidth: float = Field(..., gt=0, le=10000)
    weight: float = Field(..., gt=0, le=1000000)
    orderItems: conlist(PackItem, min_length=1, max_length=500)

@dataclass(frozen=True)
class Seller:
    partner_id: str
    connection_id: str
    third_party_shipping: bool
    generation: int = 1

class MarketplaceBackend(Protocol):
    # Must use the existing canonical partner/connection registry. Every query
    # and mutation is scoped by *both* identities and current route generation.
    def authenticate(self, username: str, password: str) -> Optional[str]: ...
    def resolve_token(self, token: str) -> Optional[Seller]: ...
    def products_count(self, seller: Seller) -> int: ...
    def products(self, seller: Seller, page: int, skus: List[str]) -> List[dict]: ...
    def orders(self, seller: Seller, page: int, size: int, start: Optional[datetime],
               end: Optional[datetime], order_id: Optional[str]) -> List[dict]: ...
    def inventory(self, seller: Seller, rows: List[dict]) -> List[dict]: ...
    def order_event(self, seller: Seller, kind: str, payload: dict) -> List[dict]: ...
    def courier(self, seller: Seller, item_ids: List[str]) -> Optional[dict]: ...
    def label(self, seller: Seller, item_ids: List[str]) -> Optional[bytes]: ...


class VariantPrice(WireModel):
    currency: Optional[Literal["INR"]] = None
    listingPrice: Optional[float] = None
    mrp: Optional[float] = None
    msp: Optional[float] = None
    netSellerPayable: Optional[float] = None

class ProductVariant(WireModel):
    variantId: ShortID
    title: StrictStr
    sku: ShortID
    size: StrictStr
    live: Literal[True]
    imageUrl: Optional[StrictStr] = None
    productUrl: Optional[StrictStr] = None
    color: Optional[StrictStr] = None
    itemPrice: Optional[VariantPrice] = None
    inventory: Optional[conint(ge=0)] = None

class ProductProjection(WireModel):
    id: ShortID
    parentTitle: StrictStr
    brand: StrictStr
    variants: conlist(ProductVariant,min_length=1)
    commissionPercentage: Optional[float] = None
    paymentGatewayCharge: Optional[float] = None
    logisticsCost: Optional[float] = None
    created: Optional[StrictStr] = None

class OrderPrice(WireModel):
    currency: Literal["INR"]
    totalCashOnDeliveryCharges: Optional[float] = None
    totalDiscount: Optional[float] = None
    totalGiftCharges: Optional[float] = None
    totalStoreCredit: Optional[float] = None
    totalPrepaidAmount: Optional[float] = None
    totalShippingCharges: Optional[float] = None

class OrderItemPrice(WireModel):
    currency: Literal["INR"]
    cashOnDeliveryCharges: float
    sellingPrice: float
    shippingCharges: float
    discount: float
    totalPrice: float
    transferPrice: Optional[float] = None

class OrderAddress(WireModel):
    addressLine1: constr(strict=True, min_length=1, max_length=300)
    addressLine2: Optional[constr(strict=True, max_length=300)] = None
    city: constr(strict=True, min_length=1, max_length=150)
    country: constr(strict=True, min_length=1, max_length=100)
    email: Optional[constr(strict=True, max_length=254)] = None
    name: constr(strict=True, min_length=1, max_length=200)
    phone: constr(strict=True, min_length=1, max_length=30)
    pincode: constr(strict=True,pattern=r"^[0-9]{6}$")
    state: constr(strict=True, min_length=1, max_length=150)

class OrderItemProjection(WireModel):
    orderItemId: ID
    status: Literal["CREATED","CANCELLED","DISPATCHED","DELIVERED","RETURN_REQUESTED","COURIER_RETURN"]
    productId: ShortID
    variantId: ShortID
    sku: ShortID
    quantity: conint(strict=True,ge=1)
    orderItemPrice: OrderItemPrice
    facilityCode: Optional[ID] = None
    title: Optional[StrictStr] = None
    returnReason: Optional[StrictStr] = None
    returnDate: Optional[StrictStr] = None
    returnAWB: Optional[StrictStr] = None
    returnShippingProvider: Optional[StrictStr] = None
    returnId: Optional[StrictStr] = None
    courierStatus: Optional[StrictStr] = None
    returnDeliveryDate: Optional[StrictStr] = None
    shippingMethodCode: Optional[StrictStr] = None
    onHold: Optional[bool] = None
    packetNumber: Optional[int] = None

class OrderProjection(WireModel):
    id: ID
    code: Optional[StrictStr] = None
    orderDate: StrictStr
    orderStatus: Literal["PENDING_VERIFICATION","CREATED","COMPLETE","CANCELLED"]
    sla: StrictStr
    priority: Optional[int] = None
    paymentType: Literal["PREPAID","COD"]
    orderPrice: OrderPrice
    orderItems: conlist(OrderItemProjection,min_length=1)
    thirdPartyShipping: bool
    shippingAddress: OrderAddress
    billingAddress: OrderAddress
    gstin: Optional[StrictStr] = None
    cFormProvided: Optional[bool] = None
    taxExempted: Optional[bool] = None

def project_rows(rows,model,seller=None):
    """Allowlist only the vendor schema; never serialize internal health data or secrets."""
    try:
        result=[model.model_validate(row).model_dump(exclude_none=True) for row in rows]
        if model is OrderProjection:
            for order in result:
                if order["thirdPartyShipping"] is not seller.third_party_shipping:
                    raise ValueError("Shipping authority mismatch")
                for key in ("orderDate","sla"):
                    stamp=datetime.fromisoformat(order[key].replace("Z","+00:00"))
                    if stamp.tzinfo is None:
                        # Source contract: native IST timestamp if no offset provided.
                        stamp=stamp.replace(tzinfo=IST)
                    order[key]=stamp.astimezone(IST).strftime("%Y-%m-%dT%H:%M:%S")
        return result
    except (ValueError,KeyError,TypeError,OverflowError):
        raise HTTPException(503,"Canonical projection unavailable") from None

def csv_ids(value, max_count=500):
    if not value:
        return []
    result = value.split(",")
    if (len(result) > max_count or len(set(result)) != len(result) or
            any(not re.fullmatch(r"[A-Za-z0-9_.:-]{1,100}", x) for x in result)):
        raise HTTPException(400, "Invalid identifier list")
    return result

def result_status(failures, count):
    return "SUCCESS" if not failures else ("FAILED" if len(failures) == count else "PARTIAL_SUCCESS")

def aware(value):
    try:
        v = datetime.fromisoformat(value.replace("Z", "+00:00"))
        if v.tzinfo is None:
            raise ValueError()
        return v.astimezone(timezone.utc)
    except (ValueError, AttributeError, OverflowError):
        raise HTTPException(400, "Timestamp with timezone required")

async def bounded_json(request: Request, model):
    """Bounded streaming read; do not include raw input/PII in validation responses."""
    if not request.headers.get("content-type", "").lower().startswith("application/json"):
        raise HTTPException(415, "JSON required")
    body = bytearray()
    async for chunk in request.stream():
        if len(body) + len(chunk) > MAX_BODY:
            raise HTTPException(413, "Payload too large")
        body.extend(chunk)
    try:
        return model.model_validate(json.loads(body, parse_constant=lambda _: (_ for _ in ()).throw(ValueError())))
    except (ValueError, TypeError, RecursionError):
        raise HTTPException(400, "Invalid request payload")

def create_uniware_router(backend: MarketplaceBackend) -> APIRouter:
    router = APIRouter(tags=["Uniware marketplace"])

    def seller(api_key: Optional[str] = Header(None, alias="apiKey")):
        if not api_key or len(api_key) > 512:
            raise HTTPException(401, "Invalid token")
        resolved = backend.resolve_token(api_key)
        if not resolved:
            raise HTTPException(401, "Invalid token")
        return resolved

    @router.post("/authToken")
    async def authenticate(request: Request):
        body = await bounded_json(request, AuthBody)
        token = await run_in_threadpool(backend.authenticate, body.username, body.password)
        if not token:
            return JSONResponse({"status": "INVALID_CREDENTIALS"}, status_code=401,
                                headers={"Cache-Control": "no-store"})
        return JSONResponse({"status": "SUCCESS", "accessToken": token},
                            headers={"Cache-Control": "no-store"})

    @router.get("/productsCount")
    def count(publishedStatus: str = Query(...), s: Seller = Depends(seller)):
        if publishedStatus != "PUBLISHED":
            raise HTTPException(400, "Unsupported publishedStatus")
        try:
            return {"count": backend.products_count(s)}
        except PermissionError:
            raise HTTPException(401, "Connection inactive or unauthorized") from None

    @router.get("/products")
    def products(pageNumber: int = Query(..., ge=1, le=10000), pageSize: int = Query(...),
                 publishedStatus: str = Query(...), skus: Optional[str] = None,
                 s: Seller = Depends(seller)):
        if publishedStatus != "PUBLISHED" or pageSize != 50:
            raise HTTPException(400, "Invalid product query")
        try:
            rows = backend.products(s, pageNumber, csv_ids(skus))
        except PermissionError:
            raise HTTPException(401, "Connection inactive or unauthorized") from None
        return {"products": project_rows(rows, ProductProjection)}

    @router.get("/orders")
    def orders(pageNumber: int = Query(..., ge=1, le=10000), pageSize: int = Query(...),
               orderDateFrom: Optional[str] = None, orderDateTo: Optional[str] = None,
               orderStatus: Optional[str] = None, orderIds: Optional[str] = None,
               s: Seller = Depends(seller)):
        if orderIds is not None:
            ids = csv_ids(orderIds, 1)
            if not ids or pageSize != 5 or any((orderDateFrom, orderDateTo, orderStatus)):
                raise HTTPException(400, "Invalid order status query")
            try:
                rows = backend.orders(s, pageNumber, 5, None, None, ids[0])
            except PermissionError:
                raise HTTPException(401, "Connection inactive or unauthorized") from None
            return {"orders": project_rows(rows, OrderProjection, s)}
        if pageSize != 50 or orderStatus != "CREATED" or not orderDateFrom or not orderDateTo:
            raise HTTPException(400, "Invalid order pull query")
        start, end = aware(orderDateFrom), aware(orderDateTo)
        if end < start or end - start > timedelta(days=15, seconds=1):
            raise HTTPException(400, "Order window exceeds 15 days")
        try:
            rows = backend.orders(s, pageNumber, 50, start, end, None)
        except PermissionError:
            raise HTTPException(401, "Connection inactive or unauthorized") from None
        return {"orders": project_rows(rows, OrderProjection, s)}

    @router.post("/updateInventory")
    async def inventory(request: Request, s: Seller = Depends(seller)):
        body = await bounded_json(request, InventoryBody)
        rows = [v.model_dump(exclude_none=True) for v in body.inventoryList]
        try:
            failures = await run_in_threadpool(backend.inventory, s, rows)
        except PermissionError:
            raise HTTPException(401, "Connection inactive or unauthorized") from None
        return {"status": result_status(failures, len(rows)), "failedProductList": failures}

    @router.post("/orders/cancel")
    async def cancel(request: Request, s: Seller = Depends(seller)):
        body = await bounded_json(request, CancelBody)
        return await submit(s, "CANCEL", body.model_dump(exclude_none=True))

    @router.post("/orders/dispatch")
    async def dispatch(request: Request, s: Seller = Depends(seller)):
        body = await bounded_json(request, DispatchBody)
        if bool(body.selfShipping) == s.third_party_shipping:
            raise HTTPException(409, "Shipping authority mismatch")
        return await submit(s, "DISPATCH", body.model_dump(exclude_none=True))

    async def submit(s, kind, payload):
        try:
            failures = await run_in_threadpool(backend.order_event, s, kind, payload)
        except PermissionError:
            raise HTTPException(401, "Connection inactive or unauthorized") from None
        return {"status": result_status(failures, len(payload["orderItems"])), "orderItems": failures}

    @router.post("/orders/labels")
    async def package(request: Request, s: Seller = Depends(seller)):
        if not s.third_party_shipping:
            raise HTTPException(409, "Seller-managed shipping")
        body = await bounded_json(request, PackageBody)
        return await submit(s, "PACKAGE", body.model_dump(exclude_none=True))

    @router.get("/courierDetails")
    def courier(orderItemIds: str, s: Seller = Depends(seller)):
        ids = csv_ids(orderItemIds)
        if not ids:
            raise HTTPException(400, "Item IDs required")
        if not s.third_party_shipping:
            return {"status": "SELLER_SHIPPING", "awbNo": "", "courierCode": "", "courierName": ""}
        try:
            info = backend.courier(s, ids)
        except PermissionError:
            raise HTTPException(401, "Connection inactive or unauthorized") from None
        return info or {"status": "COURIER_NOT_ASSIGNED", "awbNo": "", "courierCode": "", "courierName": ""}

    @router.get("/orders/labels")
    def labels(orderItemIds: str, s: Seller = Depends(seller)):
        ids = csv_ids(orderItemIds)
        if not ids or not s.third_party_shipping:
            raise HTTPException(409, "Label unavailable")
        try:
            pdf = backend.label(s, ids)
        except PermissionError:
            raise HTTPException(401, "Connection inactive or unauthorized") from None
        if not pdf or not pdf.startswith(b"%PDF-") or len(pdf) > 5 * 1024 * 1024:
            raise HTTPException(409, "Label not ready")
        return JSONResponse(base64.b64encode(pdf).decode("ascii"), headers={"Cache-Control": "no-store"})

    return router
