"""Authenticated Shiprocket tracking inbox. No direct business-state updates."""
import hmac
import json
import re
from dataclasses import dataclass
from typing import Optional, Protocol

from fastapi import APIRouter, Header, HTTPException, Request
from starlette.concurrency import run_in_threadpool

# Shipment status codes, not Shiprocket order status codes. Unknowns stay UNKNOWN.
STATUS = {1:"AWB_ASSIGNED",2:"LABEL_GENERATED",3:"PICKUP_SCHEDULED",4:"PICKUP_QUEUED",
          5:"MANIFEST_GENERATED",6:"SHIPPED",7:"DELIVERED",8:"CANCELLED",9:"RTO_INITIATED",
          10:"RTO_DELIVERED",11:"PENDING",12:"LOST",13:"PICKUP_ERROR",14:"RTO_ACKNOWLEDGED",
          15:"PICKUP_RESCHEDULED",16:"CANCELLATION_REQUESTED",17:"OUT_FOR_DELIVERY",
          18:"IN_TRANSIT",19:"OUT_FOR_PICKUP",20:"PICKUP_EXCEPTION",21:"UNDELIVERED",
          22:"DELAYED",23:"PARTIAL_DELIVERY",24:"DESTROYED",25:"DAMAGED",26:"FULFILLED",
          40:"RTO_NDR",41:"RTO_OUT_FOR_DELIVERY",42:"PICKED_UP",45:"CANCELLED_BEFORE_DISPATCH",
          46:"RTO_IN_TRANSIT",47:"QC_FAILED",48:"REACHED_WAREHOUSE"}

@dataclass(frozen=True)
class TrackingBinding:
    account_id: str
    partner_id: str
    package_id: str
    awb: str

class InboxBackend(Protocol):
    def credential(self, endpoint_id:str) -> Optional[tuple]: ...
    # Returns (canonical account ID, secret). Separate opaque endpoint per account.
    def lookup_awb(self, account_id:str, awb:str) -> Optional[TrackingBinding]: ...
    def enqueue_tracking(self, binding:TrackingBinding, observation:dict) -> None: ...

def create_tracking_router(backend:InboxBackend):
    router=APIRouter(tags=["Logistics tracking"])

    @router.post("/logistics/events/{endpoint_id}")
    async def receive(endpoint_id:str,request:Request,x_api_key:Optional[str]=Header(None,alias="x-api-key")):
        # Shiprocket's URL guidance forbids provider-name keywords in webhook URL.
        if not re.fullmatch(r"[A-Za-z0-9_-]{12,100}",endpoint_id) or not x_api_key or len(x_api_key)>512:
            raise HTTPException(401,"Invalid webhook credential")
        credential=await run_in_threadpool(backend.credential,endpoint_id)
        if (not credential or len(credential) < 2 or not credential[0] or not credential[1]
                or not hmac.compare_digest(x_api_key.encode(),credential[1].encode())):
            raise HTTPException(401,"Invalid webhook credential")
        if not request.headers.get("content-type","").lower().startswith("application/json"):
            raise HTTPException(415,"JSON required")
        raw=bytearray()
        async for chunk in request.stream():
            if len(raw)+len(chunk)>1024*1024:
                raise HTTPException(413,"Payload too large")
            raw.extend(chunk)
        try:
            body=json.loads(raw, parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
            if not isinstance(body,dict):
                raise ValueError()
            awb=body["awb"]
            code=body["shipment_status_id"]
            if type(awb) not in (str,int) or not re.fullmatch(r"[A-Za-z0-9_.:-]{1,100}",str(awb)):
                raise ValueError()
            if type(code) is int and 0<=code<=9999:
                code=int(code)
            elif type(code) is str and re.fullmatch(r"[0-9]{1,4}",code):
                code=int(code)
            else:
                raise ValueError()
        except (ValueError,TypeError,KeyError,RecursionError):
            raise HTTPException(400,"Invalid tracking payload") from None
        observation={"shipment_status_id":code,"status":STATUS.get(code,"UNKNOWN"),
                     "requires_reconciliation":True}
        # Minimize personal data; keep trusted event timestamp if a bounded date string,
        # otherwise use authoritative read. Do not infer sequencing from receipt time.
        value=body.get("current_timestamp")
        if isinstance(value,str) and re.fullmatch(r"[0-9T: .+Z-]{1,40}",value):
            observation["source_timestamp"]=value
        binding=await run_in_threadpool(backend.lookup_awb,credential[0],str(awb))
        if not binding or binding.account_id!=credential[0] or binding.awb!=str(awb):
            # Shared logistics accounts may include shipments not created by HT.
            # Never auto-attach to a customer/seller; optionally quarantine unmapped AWB.
            quarantine_fn = getattr(backend, "quarantine_unmapped_awb", None)
            if callable(quarantine_fn):
                try:
                    await run_in_threadpool(quarantine_fn, credential[0], str(awb), observation)
                except Exception:
                    raise HTTPException(503, "Durable quarantine unavailable") from None
            return {"received":True}
        try:
            await run_in_threadpool(backend.enqueue_tracking,binding,observation)
        except Exception:
            raise HTTPException(503,"Durable receipt unavailable") from None
        return {"received":True}
    return router
