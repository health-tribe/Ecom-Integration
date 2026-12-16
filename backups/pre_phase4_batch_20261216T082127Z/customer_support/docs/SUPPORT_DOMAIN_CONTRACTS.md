# Customer Support & Resolution Module — Domain Contracts

**Python Compatibility:** Python `3.9.6` (`typing.Protocol`, `typing.Optional`, `typing.List`, `typing.Dict`, `typing.Tuple`, `typing.FrozenSet`, `dataclasses.dataclass(frozen=True)`)  
**Rule:** All canonical interfaces unavailable in this standalone workspace **must fail closed** (raise `CanonicalContractUnavailable` / return `503` without mutating state or inventing fallback approvals) and provide isolated fake/in-memory/SQLite reference adapters solely for automated tests.

---

## 1. Contract Overview & Fail-Closed Boundaries

| Contract Protocol | Domain Owner | Existing Reuse in `shopify/` | Fail-Closed Behavior When Unwired |
|---|---|---|---|
| `CustomerIdentityProvider` | Health Tribe Auth/Users | None (`AdminPrincipal` only) | Reject customer endpoints (`401`/`503`), never disclose order/ticket existence. |
| `OrderContextProvider` | Health Tribe Commerce Core | Partial (`OrderService.route`) | Block order-linked creation/actions (`503`), allow non-order tickets (`GENERAL`, `ACCOUNT`, etc.). |
| `FulfilmentUnitResolver` | Health Tribe Commerce Core | Partial (`p2_order_route` per partner) | Refuse multi-partner split if line-to-partner attribution missing. |
| `HistoricalRoutingBridge` | `shopify/connector` | **Yes:** `OrderService.route`, `Phase2AService.snapshot` | Reject provider read/action if route is `IN_PROGRESS`/`UNCERTAIN` or connection missing. |
| `ShipmentTrackingBridge` | `shopify/connector` + Logistics | **Yes:** `OrderService.read(..., "shipments")`, `LifecycleProjection.get` | Return cached projection with `stale=true` or `503` if live provider unavailable; never fabricate delivery status. |
| `PaymentFinancialBridge` | Health Tribe Payments + `shopify/` | Partial (`OrderService.action`, `FinancialRecovery`) | **`IMPLEMENTED (3A)`**: `CommandGateway` routes `CUSTOMER_REFUND` / `SETTLEMENT_ADJUSTMENT` safely with `InMemoryPhase3APaymentFinancialBridge` in tests & fail-closed default when unwired. |
| `SupportApprovalBridge` | Health Tribe Commerce / Finance | None | **`IMPLEMENTED (3A)`**: Records & verifies canonical approval integrity binding (`payload_hash`); fail-closed default when unwired. |
| `CommerceActionBridge` | Health Tribe Commerce / Providers | Partial (`OrderService.action`) | **`IMPLEMENTED (3A)`**: Channel-agnostic `CANCEL`/`RETURN`/`REPLACEMENT`/`PROVIDER_REFUND_MIRROR` with `InMemoryPhase3ACommerceActionBridge` in tests & fail-closed default. |
| `RewardsWalletBridge` | Health Tribe Rewards/Challenges | None | **`IMPLEMENTED (3A)`**: Read-only lookups + idempotent `apply_credit_adjustment` with `InMemoryPhase3ARewardsWalletBridge` in tests & fail-closed default. |
| `DiagnosticsContextBridge` | Health Tribe Diagnostics | None | Block diagnostic ticket context (`503`), enforce `CLINICAL_RESTRICTED`. |
| `DeviceContextBridge` | Health Tribe Smart Devices | None | Block device telemetry context (`503`). |
| `EvidenceStorageProvider` | Object Storage (S3 in prod) | None | **`IMPLEMENTED (3B)`**: `LocalSandboxEvidenceStorageProvider` in tests (`magic-byte` + `sha256` + `EICAR`); rejects upload/download (`503`) & forbids test sandbox in staging/prod. |
| `NotificationDeliveryProvider` | Messaging (Email/SMS/Push/WA) | None | **`IMPLEMENTED (3C)`**: `NotificationDispatcher` keeps `notification_deliveries` retryable/`DEAD_LETTER` on failure without rolling back ticket/refund state (`InMemoryNotificationDeliveryProvider` in tests; fail-closed default). |
| `TechnicalIncidentBridge` | `shopify/connector` | **Yes:** `IncidentManager`, `FinancialRecovery`, `MonitoringService` | Allow ticket creation without incident link if unwired; never auto-close unresolved incidents. |
| `ActorAuthorizationProvider` | Health Tribe Admin/Partner Auth | Partial (`AdminPrincipal`, `assignee_validator`) | Default `deny_access` (`401`); reject `ASSIGN` if `assignee_validator` absent (`403`). |

---

## 2. Detailed Provider-Neutral Contract Specifications

### 2.1 Customer Identity & Ownership (`INT-01`, `INT-02`)
```python
@dataclass(frozen=True)
class CustomerPrincipal:
    customer_id: str
    session_epoch: str          # Invalidates stale drafts/operations on logout/account switch
    verified_channels: FrozenSet[str]  # e.g. {"PHONE", "EMAIL"}

class CustomerIdentityProvider(Protocol):
    async def authenticate(self, token: str) -> Optional[CustomerPrincipal]: ...
    async def verify_entity_ownership(self, customer_id: str, entity_type: str, entity_id: str) -> bool: ...
```
- **Invariant:** `verify_entity_ownership` returns `False` on mismatch or missing entity; API returns generic `404`/`403` without revealing existence (`INT-01`).

### 2.2 Order & Order-Line Context (Optional `order_id`)
```python
@dataclass(frozen=True)
class OrderLineContext:
    line_id: str
    sku_id: str
    partner_id: str
    title: str
    quantity: int
    unit_price: str             # Decimal string
    tax_amount: str
    currency: str               # "INR"
    refundable_quantity: int
    returnable_quantity: int
    fulfilment_status: str

@dataclass(frozen=True)
class CanonicalOrderContext:
    order_id: str               # Health Tribe canonical order ID
    order_reference: str        # e.g. HT-ORD-...
    customer_id: str
    currency: str
    total_paid: str
    total_refunded: str
    remaining_refundable: str   # Authoritative remaining cap (ACT-01)
    placed_at: str              # ISO-8601 UTC
    lines: Tuple[OrderLineContext, ...]

class OrderContextProvider(Protocol):
    async def get_customer_order(self, customer_id: str, order_id: str) -> Optional[CanonicalOrderContext]: ...
    async def list_recent_orders(self, customer_id: str, limit: int = 10) -> List[CanonicalOrderContext]: ...
```
- **Invariant:** Support tickets **do not require `order_id`**. When `order_id` is omitted, `OrderContextProvider` is not called and `ticket_entity_links` holds the non-order entity (`PAYMENT`, `REWARD_TX`, `CHALLENGE`, `DIAGNOSTIC_BOOKING`, `DEVICE`, `ACCOUNT`, or none).

### 2.3 Parent Checkout & Partner Fulfilment Units (`ROU-03`)
```python
@dataclass(frozen=True)
class FulfilmentUnit:
    partner_id: str
    partner_order_id: str       # Order ID pinned in p2_order_route (may equal parent order_id or sub-order ID)
    line_ids: Tuple[str, ...]
    connection_id: Optional[str]
    provider: Optional[str]     # "SHOPIFY" | "UNIWARE" | "DIRECT"
    store_id: Optional[str]
    historical_route_status: Optional[str]

class FulfilmentUnitResolver(Protocol):
    async def resolve_units(self, order_id: str, line_ids: Optional[Tuple[str, ...]] = None) -> List[FulfilmentUnit]: ...
```
- **Invariant (`ROU-03`):** Partner attribution comes from historical order-line ownership at purchase/dispatch time (`p2_order_route` + canonical order line), **never** current catalogue listing ownership.

### 2.4 Historical Integration Routing
Wraps `shopify/connector/phase2b_orders.py:OrderService.route`, `OrderService.historical`, `OrderService.actions`, and `shopify/connector/phase2a.py:Phase2AService.snapshot`:
```python
class HistoricalRoutingBridge(Protocol):
    async def get_route(self, partner_id: str, partner_order_id: str) -> Optional[Dict[str, Any]]: ...
    async def get_connection_state(self, partner_id: str, connection_id: str) -> Optional[Dict[str, Any]]: ...
    async def list_provider_actions(self, partner_id: str, partner_order_id: str) -> List[Dict[str, Any]]: ...
```
- Works seamlessly when original connection is `ACTIVE` or `DRAINING` (`OrderService.historical` requirement).

### 2.5 Shipment & Tracking Information
```python
@dataclass(frozen=True)
class ShipmentSummary:
    shipment_id: str
    partner_id: str
    status: str                 # Normalized SHIPMENT_STATUS
    courier: Optional[str]
    awb: Optional[str]
    tracking_url: Optional[str]
    delivered_at: Optional[str]
    proof_of_delivery_ref: Optional[str]
    source: str                 # "PROJECTION" | "LIVE_PROVIDER" | "LOGISTICS"
    observed_at: str

class ShipmentTrackingBridge(Protocol):
    async def get_shipments(self, partner_id: str, partner_order_id: str, refresh: bool = False) -> List[ShipmentSummary]: ...
```
- **Implementation Note:** Reads `LifecycleProjection` first; optionally invokes `OrderService.read(partner_id, partner_order_id, "shipments")` when `refresh=True`. Remember `api_trail.py` redacts `trackingInfo`—tracking fields for customer/agent UI come from `ShipmentTrackingBridge`, never from `api_transaction_trail`.

### 2.6 Payment, Refund, Cancellation & Settlement Consistency (`ACT-01`..`ACT-04`)

#### Authoritative Separation Model
1. **Health Tribe Payments** owns real customer money movement (`CUSTOMER_REFUND`, `WALLET_CREDIT`) and partner ledger adjustments (`SETTLEMENT_ADJUSTMENT`).
2. **`shopify/` Connector (`OrderService.action`)** owns provider operations and controlled mirroring (`CANCEL`, `RETURN`, `REFUND` mirror), **not** an independent second customer refund (`BACKEND_HANDOVER.md`).
3. **Distinct Independent State Dimensions on `support.resolution_actions`:**
   - `approval_state`: `NOT_REQUIRED` | `PENDING` | `APPROVED` | `REJECTED` | `INVALIDATED`
   - `execution_state`: `PROPOSED` | `DISPATCHING` | `SUBMITTED` | `SUCCEEDED` | `UNCERTAIN` | `FAILED` | `CANCELLED`
   - `financial_state`: `NONE` | `PENDING` | `CUSTOMER_REFUNDED` | `FAILED` | `RECONCILE_REQUIRED`
   - `partner_recovery_state`: `NOT_APPLICABLE` | `PENDING_SETTLEMENT` | `RECOVERED` | `WAIVED` | `DISPUTED`
4. **Partner Recovery Decoupling:** Customer refund completion (`financial_state = 'CUSTOMER_REFUNDED'`) **does not wait** for partner settlement recovery (`partner_recovery_state = 'PENDING_SETTLEMENT'`).
5. **Approval Payload Binding:** Before executing any action, compute `payload_hash = sha256(canonical_json({action_type, ticket_id, entity_id, partner_id, amount, currency, line_items, policy_version_id}))`. Approval (`action_approvals`) binds to `payload_hash`. Any change to order state, remaining refundable amount (`ACT-01`), or payload invalidates the approval (`INVALIDATED`) before dispatch.
6. **Handling `UNCERTAIN` & `CANCELLATION_SUBMITTED`:**
   - Never auto-retry mutations when `execution_state == 'UNCERTAIN'` or `SUBMITTED` (`CANCELLATION_SUBMITTED`).
   - Dispatch `reconciliation_worker` using `FinancialRecovery.inspect_order_creation` / `verify_cancellation` / `OrderService.actions` / `PaymentFinancialBridge.get_refund_status` with the **same `command_key` / `operation_id`**.

```python
class PaymentFinancialBridge(Protocol):
    async def get_payment_summary(self, customer_id: str, order_id: Optional[str], payment_id: Optional[str]) -> Dict[str, Any]: ...
    async def check_refundable_balance(self, order_id: str, requested_amount: str, currency: str) -> Dict[str, Any]: ...
    async def execute_customer_refund(self, command_key: str, order_id: Optional[str], payment_id: str, amount: str, currency: str, payload_hash: str) -> Dict[str, Any]: ...
    async def reconcile_refund(self, command_key: str) -> Dict[str, Any]: ...
    async def record_partner_recovery_intent(self, command_key: str, partner_id: str, order_id: str, amount: str, currency: str) -> Dict[str, Any]: ...

class CommerceActionBridge(Protocol):
    async def request_canonical_approval(self, command_key: str, partner_id: str, order_id: str, kind: str, line_id: Optional[str], quantity: Optional[int], amount: Optional[str], restock: bool) -> Dict[str, Any]: ...
    async def execute_provider_action(self, partner_id: str, order_id: str, action_id: str, kind: str, actor_id: str) -> Dict[str, Any]: ...
```

### 2.7 Rewards, Wallet & Challenge Context
```python
class RewardsWalletBridge(Protocol):
    async def get_wallet_summary(self, customer_id: str) -> Dict[str, Any]: ...
    async def get_reward_transaction(self, customer_id: str, tx_id: str) -> Optional[Dict[str, Any]]: ...
    async def get_challenge_progress(self, customer_id: str, challenge_id: str) -> Optional[Dict[str, Any]]: ...
    async def apply_credit_adjustment(self, command_key: str, customer_id: str, amount: str, reason_code: str, approval_ref: str) -> Dict[str, Any]: ...
```

### 2.8 Diagnostics & Smart Device Context (`SEC-04`)
```python
class DiagnosticsContextBridge(Protocol):
    async def get_booking(self, customer_id: str, booking_id: str, include_sensitive: bool = False) -> Optional[Dict[str, Any]]: ...

class DeviceContextBridge(Protocol):
    async def get_device(self, customer_id: str, device_id: str) -> Optional[Dict[str, Any]]: ...
```
- **Invariant (`SEC-04`):** `include_sensitive=True` requires authorized role (`COMPLIANCE_OFFICER`, `DIAGNOSTIC_SUPPORT`, or `SUPER_ADMIN`) and writes a mandatory read entry to `support.audit_log`. Partners receive minimum booking identifiers only, never clinical reports.

### 2.9 Evidence Storage
```python
class EvidenceStorageProvider(Protocol):
    async def create_presigned_upload(self, object_key: str, mime_type: str, max_bytes: int, sha256: str) -> Dict[str, Any]: ...
    async def get_scan_status(self, object_key: str) -> str: ...  # QUARANTINED | CLEAN | INFECTED
    async def create_presigned_download(self, object_key: str, ttl_seconds: int = 120) -> str: ...
    async def delete_object(self, object_key: str) -> bool: ...
```

### 2.10 Notification Delivery
```python
class NotificationDeliveryProvider(Protocol):
    async def send(self, dedupe_key: str, channel: str, recipient_ref: str, subject: Optional[str], body: str, metadata: Dict[str, Any]) -> Dict[str, Any]: ...
```
- **Invariant:** Notifications contain minimal sensitive data (no OTPs, card numbers, clinical data, or internal notes) and deep-link to `/support/tickets/{id}` where ownership is re-verified (`F27`).

### 2.11 Technical Incident Linkage
```python
class TechnicalIncidentBridge(Protocol):
    async def get_incident(self, partner_id: str, incident_id: str) -> Optional[Dict[str, Any]]: ...
    async def get_operation_recovery(self, partner_id: str, operation_id: str) -> Optional[Dict[str, Any]]: ...
    async def find_correlated_transactions(self, partner_id: str, correlation_id: str) -> List[Dict[str, Any]]: ...
```
- Wraps `IncidentManager.get`, `FinancialRecovery.get`, and `MonitoringService.invoke(..., "list_transactions", ...)` (restricted to `TECHNICAL_ADMIN`/`SUPER_ADMIN`).

### 2.12 Agent & Partner Authorization
```python
@dataclass(frozen=True)
class SupportPrincipal:
    actor_id: str
    actor_type: str             # CUSTOMER | ADMIN | PARTNER | INTERNAL_SERVICE
    role: str
    partner_ids: FrozenSet[str]
    team_scopes: FrozenSet[str]
    session_epoch: str

class ActorAuthorizationProvider(Protocol):
    async def resolve_principal(self, credentials: Any) -> Optional[SupportPrincipal]: ...
    async def validate_assignee(self, actor_id: str, queue_id: str, partner_id: Optional[str]) -> bool: ...
```
