# Customer Support Contract Mapping

This document aligns `healthtribe_care_intelligence` strictly with `customer_support/` (`OPENAPI_SUPPORT_IMPLEMENTED.json`, `domain/enums.py`, `domain/phase4c_models.py`, `domain/categories/service.py`) and `Health-Tribe-App-integration/lib/features/customer_support/`.

## 1. Backend Authoritative Vocabulary (Reused Without Competing Taxonomy)

### 1.1 Domain Categories (`customer_support.domain.enums.DomainCategory`)
`COMMERCE`, `DELIVERY`, `PRODUCT`, `FOOD_SAFETY`, `CANCELLATION`, `REFUNDS`, `PAYMENTS`, `REWARDS`, `WALLET`, `CHALLENGES`, `DIAGNOSTICS`, `DEVICES`, `ACCOUNT`, `TECHNICAL`, `GENERAL`.

### 1.2 Reference Category Codes (`customer_support/domain/categories/service.py` & `demo_care_repository.dart`)
- `ORDER_ISSUE` (`COMMERCE`, `P2`)
- `DELIVERY_STATUS` (`DELIVERY`, `P2`, `tracking_issue`: `DELAYED | STUCK_IN_TRANSIT | NOT_RECEIVED`)
- `PRODUCT_DAMAGED` (`COMMERCE`, `P1`, `evidence_required=true`, `damage_type`: `CRUSHED | BROKEN_SEAL | WRONG_ITEM`)
- `PAYMENT_FAILURE` (`PAYMENTS`, `P1`)
- `REFUND_ENQUIRY` (`PAYMENTS`, `P2`)
- `CANCELLATION_REQUEST` (`COMMERCE`, `P1`)
- `REWARDS_POINTS` (`REWARDS`, `P3`)
- `CHALLENGE_PROGRESS` (`CHALLENGES`, `P3`)
- `DIAGNOSTIC_BOOKING` (`DIAGNOSTICS`, `P1`)
- `DEVICE_SYNC` (`DEVICES`, `P2`)
- `ACCOUNT_ACCESS` (`ACCOUNT`, `P2`)
- `FOOD_SAFETY_ALERT` (`FOOD_SAFETY`, `P0`, `is_safety_critical=true`)
- `GENERAL_ENQUIRY` (`GENERAL`, `P3`)

### 1.3 Allowlisted Chat Handlers (`customer_support/domain/phase4c_models.py`)
Read-only (`requires_confirmation: false`):
- `order.status`, `shipment.status`, `order.cancel_eligibility`, `refund.status`, `payment.status`, `wallet.status`, `challenge.progress`, `activity.sync_status`, `diagnostics.status`, `device.status`, `ticket.status`

Consequential (`requires_confirmation: true`, except `safety.immediate_escalate`):
- `order.cancel_request`, `order.partial_cancel_review`, `order.return_or_replacement_review`, `wallet.credit_review`, `complaint.create_confirmed`, `safety.immediate_escalate`

### 1.4 Supported Locales (`ALLOWED_CHAT_LOCALES`)
`en`, `en-IN`, `hi`, `hi-IN`, `hi-Latn`, `hinglish`

## 2. Observed Identifier Formats & Extraction Rules

| Candidate Field | Observed Formats Across Repos | Extraction & Normalization Guardrails |
|---|---|---|
| **Health Tribe Order ID / Number** | UUID (`commerce_orders.id`), `HT-20261216-ABC123`, `HT10248`, `HT-7`, `ord-1`, `ord_123` | Match `HT-\d{8}-[A-Z0-9]+`, `HT-?\d{3,10}`, `ord[-_][A-Za-z0-9_-]+`, or UUID **only with order label context** (`order`, `ord`, `ऑर्डर`, `#HT`). |
| **Partner / External Order ID** | `gid://shopify/Order/<digits>`, `#1002`, `HT-TEST-001` | Preserve exact GID or `#\d{4,8}` only near `partner order` / `shopify` / `order #` context. |
| **Shipment ID** | UUID, `ship-\d+`, `ship_[A-Za-z0-9_-]+`, `gid://shopify/Fulfillment/<digits>` | Require `ship` / `fulfillment` / `shipment` context for generic UUIDs. |
| **AWB / Tracking Ref** | `HT-PREVIEW-10186`, `AWB123`, courier AWBs (`8–22` alphanumeric near `AWB`, `Tracking`, `Docket`, `Waybill`, `LR No`) | Never treat arbitrary alphanumeric tokens as AWB without tracking/courier context. |
| **Invoice Number** | Observed as `kind=INVOICE` / `filename=invoice.pdf`; typical Indian GST/tax invoices (`INV-...`, `HT/2026-27/...`, `Bill No`) | Require invoice/bill label anchor (`Invoice No`, `Inv #`, `Bill No`, `Tax Invoice`). |
| **Payment ID** | `pay_Rzp12345`, `pay-7`, `#PAY-8812`, `gid://shopify/OrderTransaction/<digits>` | Match Razorpay `pay_[A-Za-z0-9]+`, `order_[A-Za-z0-9]+`, `pay[-_][A-Za-z0-9_-]+`, `#PAY-\d+`. |
| **Refund ID** | `rfnd_[A-Za-z0-9]+`, `gid://shopify/Refund/<digits>`, `gid://shopify/Return/<digits>`, `#1004-R1` | Match `rfnd_[A-Za-z0-9]+`, `refund[-_][A-Za-z0-9_-]+`, Shopify Refund/Return GIDs. |
| **UPI Transaction / UTR / RRN** | Not yet in schema (`upi` payment method exists; UTR/RRN absent in backend schema) | Extract `UPI Ref`, `UTR`, `RRN` (`12` digits or `UPI/[0-9]+` / `[A-Z0-9]{12,22}`) **only when preceded by `UTR`, `RRN`, `UPI Ref`, `Txn ID`, `Ref No`, `IMPS`, `NEFT`**. Never promote any bare 12-digit number. |
| **Transaction Amount & Currency** | INR minor units (paise integer) | Parse `₹`, `Rs.`, `INR` amounts into `amountMinorUnits` (`int`, e.g., `₹1,299.50` -> `129950`, `currency = "INR"`). |
| **Product / SKU / Brand** | `sku_code`, `ProductVariant.sku`, `Purefuel whey`, `Everyday sipper` | Match `SKU` label anchor + known catalog pattern; keep as unverified candidate. |
| **Batch / Lot / Mfg / Expiry** | `batch_number` column on `ticket_entity_links`; `expiry_date` `YYYY-MM-DD` | Distinguish `EXP` / `Expiry` / `Use By` vs `MFG` / `PKD` vs `Best Before X months`. Never infer expiry from `MFG` + unprinted shelf life without marking `ValidationStatus.uncertain`. |
| **Support Ticket / Callback Ref** | `HT-[A-F0-9]{8}`, `CB-\d{8}-[A-F0-9]{6}`, `cb_[a-f0-9]{14}` | Exact regex match; preserve case and validate against customer's own records. |
| **App Error Code** | `ERR_...`, `HT_ERR_...`, `HTTP 4xx/5xx`, `SESSION_EXPIRED`, `NETWORK_TIMEOUT` | Extract canonical error tokens from screenshots/text; never treat stack traces or tokens as auth secrets. |

## 3. Existing Payload Binding & Proposed Contract Extensions

### 3.1 Existing Backend Fields Available Today (`OPENAPI_SUPPORT_IMPLEMENTED.json`)
- `POST /api/v1/support/customer/chat/sessions/{session_id}/messages` (`ChatMessageSubmitBody`) **already accepts**:
  - `raw_text` (always preserved verbatim!)
  - `client_message_id`
  - `locale` (`en`, `en-IN`, `hi`, `hi-IN`, `hi-Latn`, `hinglish`)
  - `selected_quick_action`
  - `ml_kit_candidates: Dict[str, Any]?` — **already present in `ChatMessageSubmitBody`!**
- `POST /api/v1/support/customer/tickets` (`CustomerTicketCreateBody`) accepts `category_code`, `domain`, `entity_links`, `form_data`, `metadata`, `idempotency_key`.

### 3.2 Proposed Contract Extensions (Documented — Not Applied Silently)
1. **Standardized `ml_kit_candidates` schema** inside `ChatMessageSubmitBody` and `CustomerTicketCreateBody.metadata.care_intelligence_hints`:
   - Include `schema_version`, `session_epoch`, `candidate_intents[]`, `candidate_entities[]` (with `source`, `extraction_method`, `native_confidence`, `deterministic_score`, `validation_status`, `customer_confirmed`), `image_quality_advisory`, and `safety_hint`.
2. **Optional ticket metadata fields (`CustomerTicketCreateBody.metadata`)** for fields absent in `EntityType` / canonical PG today:
   - `utr_or_rrn_ref` (masked/validated, never raw card/UPI PIN), `invoice_number`, `extracted_expiry_date`, `extracted_mfg_date`, `best_before_text`, `app_error_code`, `barcode_raw` + `barcode_format`.
3. **Optional `/api/v1/support/customer/contexts` query filter** for `barcode` / `awb` / `utr` lookup — currently `contexts` supports `domain`, `entity_type`, `entity_id`, `limit`. Until backend adds barcode/AWB/UTR search, `CareContextValidationAdapter` resolves candidates against already-fetched authorized customer `contexts` + `tickets` + `bootstrap.recent_orders` without making unauthenticated or arbitrary searches.
