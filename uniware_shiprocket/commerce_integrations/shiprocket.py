"""Shiprocket logistics adapter for backend-only use, aligned with public REST API.

Credentials injected from a secret manager; no mutation replay, no payment or
refund execution. Existing Shopify OperationLedger can be injected unchanged.
"""
import asyncio
import hashlib
import json
import re
import time
import uuid
from dataclasses import dataclass
from contextlib import asynccontextmanager
from datetime import date
from decimal import Decimal, InvalidOperation
from typing import Callable, Optional, Protocol, Tuple

import httpx

BASE_URL = "https://apiv2.shiprocket.in/v1/external"
SAFE_ID = re.compile(r"^[A-Za-z0-9_.:-]{1,100}$")
PIN = re.compile(r"^[1-9][0-9]{5}$")

class ShiprocketError(Exception):
    pass

class RateLimitError(ShiprocketError):
    def __init__(self, message: str, retry_after: Optional[int] = None):
        super().__init__(message)
        self.retry_after = retry_after

class AuthError(ShiprocketError):
    pass

class MutationDisabled(ShiprocketError):
    pass

class ReconciliationRequired(ShiprocketError):
    pass

class ScopeDenied(ShiprocketError):
    pass

class Ledger(Protocol):
    def claim(self, partner_id, provider, operation_id, operation_type, payload): ...
    def transition(self, partner_id, provider, operation_id, status, external_id=None): ...

@dataclass(frozen=True)
class Scope:
    """Immutable canonical shipment route (central account can serve many brands)."""
    partner_id: str
    account_id: str
    facility_id: str
    package_id: str
    pickup_location: str
    pickup_pincode: str
    generation: int
    direction: str = "FORWARD"

    def __post_init__(self):
        for v in (self.partner_id,self.account_id,self.facility_id,self.package_id):
            if not isinstance(v,str) or not SAFE_ID.fullmatch(v):
                raise ValueError("Invalid scope identity")
        if (self.direction not in {"FORWARD","REVERSE"} or not self.pickup_location or len(self.pickup_location)>100 or
                not PIN.fullmatch(self.pickup_pincode) or type(self.generation) is not int or self.generation<1):
            raise ValueError("Invalid facility or generation")

    def key(self, action):
        # Account and generation excluded: switching providers/accounts cannot create a second package.
        return hashlib.sha256(json.dumps([self.partner_id,self.package_id,action],
                                        separators=(",",":")).encode()).hexdigest()

    @property
    def source_id(self):
        return str(int(self.key("ORDER_SOURCE")[:30],16))

@dataclass(frozen=True)
class Address:
    name: str
    address: str
    city: str
    state: str
    pincode: str
    phone: str
    email: str
    last_name: str = ""
    address_2: str = ""
    country: str = "India"

    def __post_init__(self):
        if not all(isinstance(v,str) and v.strip() for v in
                   (self.name,self.address,self.city,self.state,self.email)):
            raise ValueError("Missing address details")
        if not PIN.fullmatch(self.pincode) or not re.fullmatch(r"[0-9]{10}",self.phone):
            raise ValueError("Invalid India phone or pincode")
        if self.country != "India" or not re.fullmatch(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", self.email):
            raise ValueError("Unsupported destination or email")
        if any(len(v)>300 or any(ord(ch) < 32 for ch in v) for v in self.__dict__.values()):
            raise ValueError("Address field invalid or too long")

    def payload(self,prefix):
        return {prefix+"_customer_name":self.name,prefix+"_last_name":self.last_name,
                prefix+"_address":self.address,prefix+"_address_2":self.address_2,
                prefix+"_city":self.city,prefix+"_state":self.state,prefix+"_country":self.country,
                prefix+"_pincode":self.pincode,prefix+"_phone":self.phone,prefix+"_email":self.email}

def integer(v):
    if type(v) is not int or v<=0:
        raise ValueError("Positive integer required")
    return v

def confirmed_id(v):
    if type(v) is int and v>0:
        return v
    if isinstance(v,str) and re.fullmatch(r"[1-9][0-9]{0,17}",v):
        return int(v)
    raise ReconciliationRequired("Missing external identifier")

def positive_number(v, minimum=Decimal("0"), maximum=Decimal("1000000")):
    try:
        d=Decimal(str(v))
        if not d.is_finite() or not minimum < d <= maximum:
            raise ValueError("Invalid dimension")
        return float(d)
    except (InvalidOperation, ValueError):
        raise ValueError("Invalid dimension") from None

def money(v):
    if type(v) is not int or v<0 or v>1000000000:
        raise ValueError("Use nonnegative integer paise")
    return float(Decimal(v)/100)

@dataclass(frozen=True)
class Line:
    sku: str
    name: str
    units: int
    unit_price_paise: int  # approved GST-inclusive price before order-level discount
    hsn: Optional[str] = None

    def payload(self):
        integer(self.units)
        if not self.sku or len(self.sku)>100 or not self.name or len(self.name)>200:
            raise ValueError("Invalid item")
        data={"sku":self.sku,"name":self.name,"units":self.units,
              "selling_price":money(self.unit_price_paise),"discount":0}
        if self.hsn:
            if not re.fullmatch(r"[0-9]{4,8}",self.hsn):
                raise ValueError("Invalid HSN")
            data["hsn"]=self.hsn
        return data

@dataclass(frozen=True)
class Parcel:
    length_mm: int
    breadth_mm: int
    height_mm: int
    weight_g: int

    def payload(self):
        return {**{k:positive_number(Decimal(integer(v))/10,Decimal("0.5"),Decimal("1000"))
                   for k,v in (("length",self.length_mm),("breadth",self.breadth_mm),("height",self.height_mm))},
                "weight":positive_number(Decimal(integer(self.weight_g))/1000,maximum=Decimal("1000"))}

@dataclass(frozen=True)
class ForwardOrder:
    order_date: date
    billing: Address
    shipping: Address
    lines: Tuple[Line,...]
    parcel: Parcel
    discount_paise: int
    shipping_charge_paise: int
    payment_method: str
    payment_verified: bool
    channel_id: int

    def payload(self,scope):
        if self.payment_method not in {"Prepaid","COD"} or self.payment_verified is not True:
            raise ValueError("Checkout/payment approval required")
        if not self.lines or len(self.lines)>200:
            raise ValueError("Shipment items required")
        items=[v.payload() for v in self.lines]
        subtotal=sum(v.units*v.unit_price_paise for v in self.lines)
        if self.discount_paise>subtotal:
            raise ValueError("Discount exceeds subtotal")
        if type(self.order_date) is not date:
            raise ValueError("Order date required")
        return {"order_id":scope.source_id,"order_date":self.order_date.isoformat(),
                "pickup_location":scope.pickup_location,"channel_id":integer(self.channel_id),
                **self.billing.payload("billing"),**self.shipping.payload("shipping"),
                "shipping_is_billing":self.billing==self.shipping,"order_items":items,
                "payment_method":self.payment_method,"sub_total":money(subtotal),
                "total_discount":money(self.discount_paise),"shipping_charges":money(self.shipping_charge_paise),
                **self.parcel.payload()}

@dataclass(frozen=True)
class ReverseOrder:
    """Separate approved return package (package_id distinct from the forward package)."""
    order_date: date
    customer: Address
    warehouse: Address
    lines: Tuple[Line,...]
    parcel: Parcel
    approved_return: bool
    channel_id: int

    def payload(self,scope):
        if self.approved_return is not True or self.warehouse.pincode!=scope.pickup_pincode:
            raise ValueError("Approved return and mapped warehouse required")
        if not self.lines or len(self.lines)>200 or type(self.order_date) is not date:
            raise ValueError("Invalid return items/date")
        items=[v.payload() for v in self.lines]
        return {"order_id":scope.source_id,"order_date":self.order_date.isoformat(),
                "channel_id":integer(self.channel_id),**self.customer.payload("pickup"),
                **self.warehouse.payload("shipping"),"order_items":items,"payment_method":"Prepaid",
                "sub_total":money(sum(l.units*l.unit_price_paise for l in self.lines)),
                "total_discount":0,**self.parcel.payload()}

@dataclass(frozen=True)
class MutationResult:
    status: str
    external_id: Optional[str]
    replayed: bool
    detail: Optional[dict] = None

class ShiprocketClient:
    """Singleton per verified account. Guard must verify scope against host DB;
    for writes it must hold an authoritative route lease through invocation.
    """
    def __init__(self, account_id, credentials: Callable[[], Tuple[str,str]], ledger: Ledger,
                 authorize: Callable[[Scope,str,dict],bool], *, allow_mutations=False,
                 allow_cod=False, transport=None, trail=None, mutation_lease=None):
        if not SAFE_ID.fullmatch(account_id):
            raise ValueError("Invalid account")
        self.account_id=account_id
        self._credentials=credentials
        self.ledger=ledger
        self.authorize=authorize
        self.allow_mutations=allow_mutations is True
        self.allow_cod=allow_cod is True
        self.http=httpx.AsyncClient(transport=transport,timeout=15.0,follow_redirects=False,trust_env=False)
        self._token=None
        self._expires=0
        self._auth_lock=asyncio.Lock()
        self.trail=trail
        self.mutation_lease=mutation_lease
        self._mock_transport=isinstance(transport,httpx.MockTransport)

    async def close(self):
        await self.http.aclose()

    def _check(self,scope,action,params):
        if scope.account_id!=self.account_id or self.authorize(scope,action,params) is not True:
            raise ScopeDenied("Account, partner, facility, package or resource not approved")

    async def _call(self,method,path,*,data=None,params=None,token=None,scope=None,operation=None):
        start=time.monotonic()
        status=None
        outcome="TRANSPORT_ERROR"
        try:
            headers={"Accept":"application/json"}
            if token:
                headers["Authorization"]="Bearer "+token
            response=await self.http.request(method,BASE_URL+path,json=data,params=params,headers=headers)
            status=response.status_code
            if 300 <= status < 400:
                outcome="REDIRECT"
                raise ShiprocketError("Provider redirect rejected")
            if status == 401:
                outcome="HTTP_ERROR"
                raise AuthError("Provider HTTP 401")
            if status == 429:
                outcome="HTTP_ERROR"
                retry_hdr = response.headers.get("Retry-After", "").strip()
                retry_after = int(retry_hdr) if retry_hdr.isdigit() else None
                raise RateLimitError("Provider HTTP 429", retry_after=retry_after)
            if status not in (200,201,202):
                outcome="HTTP_ERROR"
                raise ShiprocketError("Provider HTTP "+str(status))
            if len(response.content)>4*1024*1024:
                outcome="INVALID_RESPONSE"
                raise ShiprocketError("Provider response too large")
            body=response.json()
            if (not isinstance(body,dict) or body.get("success") is False
                    or body.get("error") or body.get("errors")):
                outcome="BUSINESS_ERROR"
                raise ShiprocketError("Provider rejected request or returned invalid data")
            outcome="SUCCESS"
            return body
        except ShiprocketError:
            raise
        except (httpx.HTTPError,ValueError,TypeError) as exc:
            raise ShiprocketError("Provider transport or response error") from None
        finally:
            if self.trail:
                # Compatible with Shopify's LocalTrail.record; never persist body,
                # headers, addresses, tracking number, token or dynamic path IDs.
                template="/orders/show/{id}" if path.startswith("/orders/show/") else ("/shipments/{id}" if re.fullmatch(r"/shipments/[0-9]+",path) else ("/courier/track/awb/{id}" if path.startswith("/courier/track/awb/") else ("/courier/track/shipment/{id}" if path.startswith("/courier/track/shipment/") else ("/ndr/{id}" if path.startswith("/ndr/") else path))))
                record={"id":uuid.uuid4().hex,"created_at":time.time(),"direction":"OUTBOUND",
                        "provider":"SHIPROCKET","endpoint":template,"method":method,"http_status":status,
                        "duration_ms":int((time.monotonic()-start)*1000),"outcome":outcome,
                        "context":{"correlation_id":uuid.uuid4().hex,
                                   **({"partner_id":scope.partner_id,"connection_id":scope.account_id} if scope else {}),
                                   **({"operation_id":operation} if operation else {})},
                        "request":{"capture":"METADATA_ONLY"},"response":{"capture":"METADATA_ONLY"}}
                try:
                    await asyncio.to_thread(self.trail.record,record)
                except Exception:
                    pass  # trail loss must be monitored by host; never retry a mutation on log failure

    async def _auth(self):
        async with self._auth_lock:
            if self._token and time.monotonic()<self._expires:
                return self._token
            email,password=self._credentials()
            if not email or not password:
                raise ShiprocketError("API credentials unavailable")
            result=await self._call("POST","/auth/login",data={"email":email,"password":password})
            token=result.get("token")
            if not isinstance(token,str) or not token or len(token)>8192:
                raise ShiprocketError("Invalid authentication response")
            self._token=token
            self._expires=time.monotonic()+3600  # conservative cache, not a provider TTL assertion
            return token

    async def _read(self,scope,action,path,params=None,*,auth_params=None):
        self._check(scope,action,auth_params or params or {})
        token=await self._auth()
        try:
            return await self._call("GET",path,params=params,token=token,scope=scope)
        except ShiprocketError as e:
            if str(e)!="Provider HTTP 401":
                raise
            async with self._auth_lock:
                if self._token==token:
                    self._token=None
            self._check(scope,action,auth_params or params or {})
            return await self._call("GET",path,params=params,token=await self._auth(),scope=scope)

    async def serviceability(self,scope,delivery_pincode,parcel:Parcel,cod=False):
        if not PIN.fullmatch(delivery_pincode) or type(cod) is not bool or (cod and not self.allow_cod):
            raise ValueError("Invalid destination or COD not enabled")
        params={"pickup_postcode":scope.pickup_pincode,"delivery_postcode":delivery_pincode,
                "cod":int(cod),**parcel.payload()}
        return await self._read(scope,"SERVICEABILITY","/courier/serviceability/",params)

    async def get_order(self,scope,order_id):
        id=integer(order_id)
        self._check(scope,"READ_ORDER",{"order_id":id})
        response=await self._read(scope,"READ_ORDER","/orders/show/"+str(id),auth_params={"order_id":id})
        data=response.get("data")
        if not isinstance(data,dict) or confirmed_id(data.get("id"))!=id or str(data.get("channel_order_id"))!=scope.source_id:
            raise ScopeDenied("Order ownership could not be confirmed")
        return response

    async def get_shipment(self,scope,shipment_id):
        id=integer(shipment_id)
        # Authorizer must verify this external shipment id is mapped to this package.
        data=await self._read(scope,"READ_SHIPMENT","/shipments/"+str(id),auth_params={"shipment_id":id})
        d=data.get("data")
        if not isinstance(d,dict) or confirmed_id(d.get("id"))!=id:
            raise ScopeDenied("Shipment identity mismatch")
        if "channel_order_id" in d and d["channel_order_id"] is not None and str(d["channel_order_id"])!=scope.source_id:
            raise ScopeDenied("Shipment channel order ownership mismatch")
        return data

    async def find_order_evidence(self,scope,channel_id,*,max_pages=5):
        """Exact source-ID lookup after uncertain order creation. Evidence only.
        Never convert no match into permission to retry a mutation.
        """
        channel_id=integer(channel_id)
        if type(max_pages) is not int or not 1<=max_pages<=20:
            raise ValueError("Invalid pagination bound")
        matches={}
        exhausted=False
        for page in range(1,max_pages+1):
            params={"filter_by":"channel_order_id","filter":scope.source_id,
                    "channel_id":channel_id,"page":page,"per_page":50}
            data=await self._read(scope,"RECONCILE_ORDER","/orders",params)
            rows=data.get("data")
            if not isinstance(rows,list):
                raise ReconciliationRequired("Unknown search response")
            for row in rows:
                if not isinstance(row,dict) or str(row.get("channel_order_id"))!=scope.source_id:
                    continue
                if confirmed_id(row.get("channel_id"))!=channel_id:
                    raise ReconciliationRequired("Source ID matched wrong channel")
                key=confirmed_id(row.get("id"))
                matches[key]={"order_id":key,"channel_id":channel_id,"source_id":scope.source_id}
            if len(rows)<50:
                exhausted=True
                break
        return {"status":"MATCH_FOUND" if len(matches)==1 and exhausted else
                ("NO_MATCH_OBSERVED" if not matches and exhausted else "MANUAL_REVIEW"),
                "matches":list(matches.values()),"page_limit_reached":not exhausted,
                "retry_authorized":False}

    async def ndr_details(self,scope,awb):
        if not isinstance(awb,str) or not SAFE_ID.fullmatch(awb):
            raise ValueError("Invalid AWB")
        return await self._read(scope,"NDR_READ","/ndr/"+awb,auth_params={"awb":awb})

    async def track(self,scope,awb):
        if not isinstance(awb,str) or not SAFE_ID.fullmatch(awb):
            raise ValueError("Invalid AWB")
        return await self._read(scope,"TRACK","/courier/track/awb/"+awb,auth_params={"awb":awb})

    async def track_by_shipment(self,scope,shipment_id):
        id=integer(shipment_id)
        return await self._read(scope,"TRACK","/courier/track/shipment/"+str(id),auth_params={"shipment_id":id})

    @staticmethod
    def _safe_str(val, *, max_len: int = 200) -> Optional[str]:
        if val is None or isinstance(val, bool):
            return None
        if isinstance(val, int):
            s = str(val)
        elif isinstance(val, str):
            s = val
        else:
            return None
        if len(s) > max_len or any(ord(c) < 32 for c in s):
            return None
        return s

    @staticmethod
    def _assert_row_ownership(scope, row: dict, *, context: str) -> None:
        """Independently verify every explicitly supplied ownership alias on a provider row."""
        def _clean_alias(val, label: str) -> Optional[str]:
            if val is None:
                return None
            if isinstance(val, bool) or not isinstance(val, (str, int)):
                raise ReconciliationRequired(f"Malformed {label} ownership metadata in {context}")
            text = str(val)
            if not text or len(text) > 100 or any(ord(c) < 32 for c in text):
                raise ReconciliationRequired(f"Malformed {label} ownership metadata in {context}")
            return text

        for key in ("partner_id", "seller_id"):
            cleaned = _clean_alias(row.get(key), "partner")
            if cleaned is not None and cleaned != scope.partner_id:
                raise ScopeDenied(f"Contradictory partner ownership in {context}")

        cleaned_acc = _clean_alias(row.get("account_id"), "account")
        if cleaned_acc is not None and cleaned_acc != scope.account_id:
            raise ScopeDenied(f"Contradictory account ownership in {context}")

        for key in ("facility_id", "warehouse_id"):
            cleaned = _clean_alias(row.get(key), "facility")
            if cleaned is not None and cleaned != scope.facility_id:
                raise ScopeDenied(f"Contradictory facility ownership in {context}")

        if context == "NDR record":
            cleaned_loc = _clean_alias(row.get("pickup_location"), "pickup")
            if cleaned_loc is not None and cleaned_loc != scope.pickup_location:
                raise ScopeDenied("Contradictory pickup location in NDR record")

    async def get_pickup_locations(self, scope, *, expected_pickup_id: Optional[int] = None):
        if expected_pickup_id is not None:
            expected_pickup_id = integer(expected_pickup_id)
        resp = await self._read(scope, "READ_PICKUP_LOCATIONS", "/settings/company/pickup", auth_params={})
        if not isinstance(resp, dict):
            raise ReconciliationRequired("Unexpected pickup locations response structure")
        data = resp.get("data")
        if not isinstance(data, dict) or not isinstance(data.get("shipping_address"), list):
            raise ReconciliationRequired("Unexpected pickup locations response structure")
        filtered = []
        for row in data["shipping_address"]:
            if not isinstance(row, dict):
                raise ReconciliationRequired("Malformed pickup location entry")
            raw_id = row.get("id")
            clean_id = None
            if raw_id is not None:
                if isinstance(raw_id, bool) or not isinstance(raw_id, int) or raw_id <= 0:
                    raise ReconciliationRequired("Malformed pickup location identifier")
                clean_id = raw_id
            loc = row.get("pickup_location")
            if not isinstance(loc, str) or len(loc) > 100 or any(ord(c) < 32 for c in loc):
                continue
            if loc != scope.pickup_location:
                continue
            pin_raw = row.get("pin_code")
            if isinstance(pin_raw, bool) or not isinstance(pin_raw, (str, int)):
                continue
            pin = str(pin_raw).strip()
            if not PIN.fullmatch(pin) or pin != scope.pickup_pincode:
                continue
            self._assert_row_ownership(scope, row, context="pickup location")
            sanitized = {"pickup_location": loc, "pin_code": pin}
            if clean_id is not None:
                sanitized["id"] = clean_id
            for field, max_len in (("city", 100), ("state", 100), ("country", 60), ("address", 300), ("status", 32)):
                cleaned = self._safe_str(row.get(field), max_len=max_len)
                if cleaned is not None and cleaned != "":
                    sanitized[field] = cleaned
            filtered.append(sanitized)
        if len(filtered) > 1:
            raise ReconciliationRequired("Ambiguous pickup locations matching scoped name and PIN")
        if expected_pickup_id is not None and filtered:
            if filtered[0].get("id") != expected_pickup_id:
                raise ScopeDenied("Pickup location ID mismatch against approved route")
        return {"data": {"shipping_address": filtered}}

    async def ndr_all(self, scope, page=1, per_page=50, *, allowed_awbs=None, expected_shipment_ids=None):
        page = integer(page)
        per_page = integer(per_page)
        if per_page > 100:
            raise ValueError("Invalid per_page bound")
        allowed_set = None
        if allowed_awbs is not None:
            if isinstance(allowed_awbs, (str, bytes)):
                raise ValueError("Invalid allowed_awbs filter")
            try:
                allowed_list = list(allowed_awbs)
            except TypeError:
                raise ValueError("Invalid allowed_awbs filter") from None
            if len(allowed_list) > 500 or any(not isinstance(a, str) or not SAFE_ID.fullmatch(a) for a in allowed_list):
                raise ValueError("Invalid allowed_awbs filter")
            allowed_set = frozenset(allowed_list)
        expected_ship_map = None
        if expected_shipment_ids is not None:
            if not isinstance(expected_shipment_ids, dict) or len(expected_shipment_ids) > 500:
                raise ValueError("Invalid expected_shipment_ids filter")
            expected_ship_map = {}
            for k, v in expected_shipment_ids.items():
                if not isinstance(k, str) or not SAFE_ID.fullmatch(k):
                    raise ValueError("Invalid AWB in expected_shipment_ids")
                expected_ship_map[k] = integer(v)

        resp = await self._read(scope, "NDR_READ", "/ndr/all", {"page": page, "per_page": per_page})
        if not isinstance(resp, dict) or not isinstance(resp.get("data"), list):
            raise ReconciliationRequired("Unexpected NDR response structure")

        scoped = []
        seen_awbs = set()
        for row in resp["data"]:
            if not isinstance(row, dict):
                raise ReconciliationRequired("Malformed NDR item")
            awb = row.get("awb")
            if not isinstance(awb, str) or not SAFE_ID.fullmatch(awb):
                raise ReconciliationRequired("Invalid NDR AWB identifier")
            if awb in seen_awbs:
                raise ReconciliationRequired("Duplicate NDR AWB entry")
            seen_awbs.add(awb)

            ch_raw = row.get("channel_order_id")
            ch_id: Optional[str] = None
            if ch_raw is not None:
                if isinstance(ch_raw, bool) or not isinstance(ch_raw, (str, int)):
                    raise ReconciliationRequired("Invalid NDR channel_order_id")
                ch_str = str(ch_raw)
                if not SAFE_ID.fullmatch(ch_str):
                    raise ReconciliationRequired("Invalid NDR channel_order_id")
                ch_id = ch_str

            raw_ship_id = row.get("shipment_id")
            clean_ship_id = None
            if raw_ship_id is not None:
                if isinstance(raw_ship_id, bool) or not isinstance(raw_ship_id, int) or raw_ship_id <= 0:
                    raise ReconciliationRequired("Malformed NDR shipment_id")
                clean_ship_id = raw_ship_id

            def _assert_matching_owner():
                self._assert_row_ownership(scope, row, context="NDR record")
                if expected_ship_map is not None and awb in expected_ship_map:
                    if clean_ship_id is not None and clean_ship_id != expected_ship_map[awb]:
                        raise ScopeDenied("Contradictory shipment binding in NDR record")

            if ch_id == scope.source_id:
                _assert_matching_owner()

            if allowed_set is not None and awb not in allowed_set:
                continue
            row_facility = row.get("facility_id") if row.get("facility_id") is not None else row.get("warehouse_id")
            row_pickup = row.get("pickup_location")
            if (
                self.authorize(
                    scope,
                    "NDR_ITEM",
                    {
                        "awb": awb,
                        "channel_order_id": ch_id,
                        "shipment_id": clean_ship_id,
                        "partner_id": scope.partner_id,
                        "account_id": scope.account_id,
                        "facility_id": row_facility,
                        "pickup_location": row_pickup,
                    },
                )
                is not True
            ):
                continue

            _assert_matching_owner()

            sanitized: dict = {"awb": awb}
            if ch_id is not None:
                sanitized["channel_order_id"] = ch_id
            if clean_ship_id is not None:
                sanitized["shipment_id"] = clean_ship_id
            order_val = row.get("order_id")
            if order_val is not None:
                if isinstance(order_val, bool) or not isinstance(order_val, int) or order_val <= 0:
                    raise ReconciliationRequired("Malformed NDR order_id")
                sanitized["order_id"] = order_val
            att = row.get("attempts")
            if att is not None:
                if isinstance(att, bool) or not isinstance(att, int) or att < 0 or att > 100:
                    raise ReconciliationRequired("Malformed NDR attempts count")
                sanitized["attempts"] = att
            for str_field, max_len in (("status", 64), ("ndr_status", 64), ("reason", 300), ("updated_at", 64)):
                cleaned = self._safe_str(row.get(str_field), max_len=max_len)
                if cleaned is not None and cleaned != "":
                    sanitized[str_field] = cleaned
            scoped.append(sanitized)
        return {"data": scoped}

    @asynccontextmanager
    async def _lease(self,scope,action):
        if self.mutation_lease is not None:
            async with self.mutation_lease(scope,action):
                yield
        elif self._mock_transport:
            yield
        else:
            raise MutationDisabled("A backend-owned active route lease is mandatory")

    async def _write(self,scope,action,path,data,evidence):
        if not self.allow_mutations:
            raise MutationDisabled("External shipping mutations disabled")
        async with self._lease(scope,action):
            return await self._write_claimed(scope,action,path,data,evidence)

    async def _write_claimed(self,scope,action,path,data,evidence):
        self._check(scope,action,data)
        # Authenticate BEFORE claiming; failed login cannot strand a new operation.
        token=await self._auth()
        self._check(scope,action,data)
        operation=scope.key(action)
        claim=await asyncio.to_thread(self.ledger.claim,scope.partner_id,"SHIPROCKET",operation,action,
                                      {"account_id":scope.account_id,"facility_id":scope.facility_id,
                                       "package_id":scope.package_id,"generation":scope.generation,"direction":scope.direction,"payload":data})
        if not claim["claimed"]:
            return MutationResult(claim["status"],claim["external_id"],True)
        try:
            response=await self._call("POST",path,data=data,token=token,scope=scope,operation=operation)
            ref=evidence(response)
            if not ref:
                raise ReconciliationRequired("Missing positive provider evidence")
        except BaseException:
            # Includes task cancellation/timeout; no automatic write retry.
            await asyncio.shield(asyncio.to_thread(self.ledger.transition,scope.partner_id,"SHIPROCKET",
                                                   operation,"UNCERTAIN"))
            raise
        await asyncio.to_thread(self.ledger.transition,scope.partner_id,"SHIPROCKET",operation,"SUCCEEDED",ref)
        return MutationResult("SUCCEEDED",ref,False,response)

    async def create_forward(self,scope,order:ForwardOrder):
        if scope.direction!="FORWARD":
            raise ValueError("Expected a forward package")
        if order.payment_method=="COD" and not self.allow_cod:
            raise MutationDisabled("COD disabled")
        return await self._write(scope,"CREATE_FORWARD","/orders/create/adhoc",order.payload(scope),
                                 lambda r:str(confirmed_id(r.get("order_id")))+":"+str(confirmed_id(r.get("shipment_id"))))

    async def create_reverse(self,scope,order:ReverseOrder):
        if scope.direction!="REVERSE":
            raise ValueError("Expected a distinct reverse package")
        return await self._write(scope,"CREATE_REVERSE","/orders/create/return",order.payload(scope),
                                 lambda r:str(confirmed_id(r.get("order_id")))+":"+str(confirmed_id(r.get("shipment_id"))))

    async def assign_awb(self,scope,shipment_id,courier_id):
        shipment_id,courier_id=integer(shipment_id),integer(courier_id)
        def evidence(r):
            details=r.get("response",{}).get("data",{})
            awb=details.get("awb_code")
            if r.get("awb_assign_status") not in (1,"1") or not isinstance(awb,(str,int)) or not SAFE_ID.fullmatch(str(awb)):
                raise ReconciliationRequired("AWB allocation not verified")
            if "shipment_id" in details and confirmed_id(details["shipment_id"])!=shipment_id:
                raise ReconciliationRequired("AWB belongs to a different shipment")
            return str(awb)
        return await self._write(scope,"ALLOCATE_AWB","/courier/assign/awb",
                                 {"shipment_id":shipment_id,"courier_id":courier_id},evidence)

    async def pickup(self,scope,shipment_id,pickup_date=None):
        shipment_id=integer(shipment_id)
        data={"shipment_id":[shipment_id]}
        if pickup_date:
            if type(pickup_date) is not date:
                raise ValueError("Invalid pickup date")
            data["pickup_date"]=[pickup_date.isoformat()]
        return await self._write(scope,"PICKUP","/courier/generate/pickup",data,
                                 lambda r:str(shipment_id) if r.get("pickup_status") in (1,"1") else None)

    async def generate_label(self,scope,shipment_id):
        shipment_id=integer(shipment_id)
        return await self._write(scope,"LABEL","/courier/generate/label",{"shipment_id":[shipment_id]},
                                 lambda r:str(shipment_id) if r.get("label_created") in (1,"1",True)
                                 and isinstance(r.get("label_url"),str) and r["label_url"].startswith("https://") else None)

    async def generate_manifest(self,scope,shipment_id):
        shipment_id=integer(shipment_id)
        return await self._write(scope,"MANIFEST","/manifests/generate",{"shipment_id":[shipment_id]},
                                 lambda r:str(shipment_id) if r.get("status") in (1,"1",True,200,"200")
                                 and isinstance(r.get("manifest_url"),str) and r["manifest_url"].startswith("https://") else None)

    async def cancel_order(self,scope,order_id):
        order_id=integer(order_id)
        # Submission confirmation is not final cancellation; host must reconcile order.
        return await self._write(scope,"CANCEL_ORDER_SUBMISSION","/orders/cancel",{"ids":[order_id]},
                                 lambda r:str(order_id) if r.get("status_code") in (200,202) or r.get("success") is True else None)

    async def cancel_shipment(self,scope,awb):
        if not isinstance(awb,str) or not SAFE_ID.fullmatch(awb):
            raise ValueError("Invalid AWB")
        return await self._write(scope,"CANCEL_SHIPMENT_SUBMISSION","/orders/cancel/shipment/awbs",{"awbs":[awb]},
                                 lambda r:awb if r.get("status_code") in (200,202) or r.get("success") is True else None)

    async def print_invoice(self,scope,order_ids):
        if not isinstance(order_ids,(list,tuple)) or not order_ids or len(order_ids)>50:
            raise ValueError("Valid order_ids required")
        ids=[integer(i) for i in order_ids]
        return await self._write(scope,"PRINT_INVOICE","/orders/print/invoice",{"ids":ids},
                                 lambda r:r.get("invoice_url") if r.get("is_invoice_created") in (1,"1",True)
                                 and isinstance(r.get("invoice_url"),str) and r["invoice_url"].startswith("https://") else None)

    async def ndr_action(self,scope,awb,action,comments=None,deferred_date=None):
        if not isinstance(awb,str) or not SAFE_ID.fullmatch(awb):
            raise ValueError("Invalid AWB")
        if action not in {"re-attempt","return"}:
            raise ValueError("Unsupported NDR action")
        payload={"action":action}
        if comments is not None:
            if not isinstance(comments,str) or not comments.strip() or len(comments)>250:
                raise ValueError("Invalid NDR comments")
            payload["comments"]=comments.strip()
        if deferred_date is not None:
            if type(deferred_date) is not date:
                raise ValueError("Invalid deferred date")
            payload["deferred_date"]=deferred_date.isoformat()
        return await self._write(scope,"NDR_ACTION","/ndr/"+awb+"/action",payload,
                                 lambda r:awb+":"+action if r.get("status") in (1,"1",True,200,"200") or r.get("success") is True else None)
