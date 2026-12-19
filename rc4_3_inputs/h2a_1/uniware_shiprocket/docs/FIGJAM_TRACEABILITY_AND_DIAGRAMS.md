# FigJam Living Blueprint, Node Links & Traceability Manifest

> **FigJam Sync Verified (2026-12-19 H1 Closure):** Updated in place across board `coxhDtMBHHY7pvY0rfvIg9`: Master (`41:119..121`), `RV-27` (`71:250` — `QA27-B` & `QA27-C` CLOSED OFFLINE), `QA-27` (`71:404`), Executed Test Index (`54:249..250`, added `90:378` `test_h1_qa27_and_pg17_contracts • 2 PASS + Full PG17`), Work Packages (`72:115`, `72:120` `D01` H1 PG17 PASS, `72:140` `D06` QA27-B/C PASS), and Gap Register (`64:116`), preserving all existing IDs, reciprocal links, and `CI01..15`/`CM01..09` frames (`G4mbhkDGnL0x50vlNR5MmI`). Screen-to-CTA-to-API-to-Field-to-DB-to-Test reconciliation export provided in [H2_INTERACTION_CONTRACT_MATRIX.json](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/H2_INTERACTION_CONTRACT_MATRIX.json) & [H2_INTERACTION_CONTRACT_MATRIX.csv](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/H2_INTERACTION_CONTRACT_MATRIX.csv).
>
> **Historical Phase 6C Sync (2026-12-19 — Retained):** Master navigation (`40:4098` / `41:114`), Review Findings `RV-27..30` (`71:244`), Acceptance QA `QA-27..30` (`71:398`), Executed Test Index (`54:248`, adding `77:378` `test_phase6c_closure • 6 PASS`), Work Packages (`72:114`), and Gap Closure (`56:117` — `G01, G10, G11, G31`) in board `coxhDtMBHHY7pvY0rfvIg9` were updated in place via authenticated Figma MCP (preserving historical evidence and existing `CI01..CI15`/`CM01..CM09` frame IDs in `G4mbhkDGnL0x50vlNR5MmI`), and visually verified via `get_screenshot`.

## 1. Authoritative Figma & FigJam Links
- **Existing Figma Design (15 Admin `CI01..CI15` + 9 Mobile `CM01..CM09` — Frame IDs Preserved):** https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12930-6029
  - `CI01 · Commerce integration control centre`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-6029
  - `CI05 · SKU / warehouse mapping`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-6338
  - `CI06 · Fulfilment & logistics routing`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-6414
  - `CI07 · Order allocation & package workspace`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-6495
  - `CI08 · Shipment preparation`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-6571
  - `CI09 · AWB, label & pickup approval`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-6652
  - `CI10 · Tracking & delivery control`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-6733
  - `CI11 · Exception & reconciliation queue`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-6814
  - `CI12 · NDR, RTO, returns & customer support`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-6895
  - `CI14 · Shipping cost & settlement evidence`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12931-7057
  - `CM01 · Review your cart`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12932-6224
  - `CM03 · Order payment`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12932-6266
  - `CM04 · Track order`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12932-6287
  - `CM09 · Payment verified`: https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12933-6245
- **Living FigJam Engineering Blueprint:** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9
- **Master Directory (`41:114` / Page `40:4098`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=41-114
- **Phase 6C Review Findings `RV-27..30` (`71:244`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=71-244
- **Phase 6C Test Cases `QA-27..30` (`71:398`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=71-398
- **Phase 6C Work Packages & H1 `20261219_05` (`72:114`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=72-114
- **Gap Closure Register (`56:117` — `G01, G10, G11, G15, G31`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=56-117
- **Phase 6B Independent Review Closure `RV-24..26` (`51:244`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=51-244
- **Executed Test Index (`54:248`, `60:4362`, `77:378`, `51:4470`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=54-248
- **Phase 6B Build Gate `H2-PDF` (`51:4330`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=51-4330
- **Phase 6A Master Decision & Gate (`35:4672`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=35-4672
- **Phase 6A Review Findings `RV-13..23` (`34:4228`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=34-4228
- **Phase 6A QA Acceptance `TST-P6-01..16` (`35:4232`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=35-4232
- **Phase 6A Build Gates & Hold (`35:4361`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=35-4361
- **Phase 6A Inventory Corrections (`35:4655`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=35-4655
- **Phase 6A Manual Ops Corrections (`35:4500`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=35-4500
- **Master Navigation Index (`00`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=24-3946
- **Review Findings Section (`00`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=19-3328
- **Phase 5 Living Status Matrix (`00`):** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=30-3946

## 2. Eleven FigJam Pages (`00` .. `10`) — Live Updated Node Map

| Page | Page Node URL | Updated / Added FigJam Section Nodes | Key Traceable IDs | Status Label on Board |
|---|---|---|---|---|
| `00` Baseline Index | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=0-1 | Updated `24:3948`, `19:3328`, `19:3708`; added `30:3946` | `DEP-01..06`, `RV-01..12` | Offline Tested + Host Pending |
| `01` Flowcharts | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4045 | `23:3946` + `30:3991` (Flowchart) + `30:4081` (Traceability Matrix w/ Figma links) | `FL-01..06`, `CI*`, `CM*` | Offline Tested (Backend) |
| `02` API Sequences | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4046 | `23:4073`, `25:3946` + `30:4168` (`API-SEQ-01`) + `30:4246` (`API-REGISTER`) | `API-UC-01..10`, `API-SR-01..20`, `API-OPS-01..10` | Offline Tested (`MockTransport`) |
| `03` State Machines | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4047 | `23:4224` + `30:4309` (`SM-01` Directional Graph) + `30:4419` (`EVT/COND/VAL`) | `EVT-01..05`, `COND-01..06`, `VAL-01..05` | Offline Tested (`RV-01/02/06/07`) |
| `04` Webhooks & Recon | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4048 | `23:4190` + `30:4478` (`WH-FLOW`) + `30:4536` (`WH-01..05`, `RECON-01..02`) | `WH-01..05`, `RV-01/10/11`, `ERR-13` | Offline Tested |
| `05` Tests & QA | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4049 | `23:4092` + `31:4098` (`QA-EXEC` 85+364+200+PG17) + `31:4171` (`TST-REG`) | `TST-01..08` | **Executed Offline** |
| `06` Review Findings | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4050 | `23:4208` + `31:4238` (`RV-CLOSURE` `RV-01..12`) | `RV-01..12` | Closed Offline (`RV-03/04` PG17) |
| `07` Build Plan & Gates | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4051 | `23:3982` + `31:4371` (`DEP-FLOW`) + `31:4409` (`HOST-PLAN` H1..H4 + Figma links) | `DEP-01..06`, `H1..H4` | Awaiting Approval / UAT |
| `08` System Infra & Inv | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4052 | `23:3999`, `23:4016` + `31:4526` (`5B-INFRA`) + `31:4593` (`5C-INV`) | Phase 5B + Phase 5C ATP | Audited & Offline Tested |
| `09` Manual Operations | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4053 | `23:4114`, `23:4133` + `31:4677` (`5D-FLOW`) + `31:4715` (`5D-STATUS`) | `MOP-01..10`, `ERR-12` | Offline Tested (Admin UI Pending) |
| `10` Product & Recs | https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=22-4054 | `23:3964` + `31:4758` (`PR-01..15`) + `31:4921` (`PR-10-PRIVACY`) | `PR-01..15`, `PR-10` | Audited & Offline Tested |

## 3. Stable Traceability Manifest

| Flow (`FL-ID`) | Screens (`SCR-ID`) | APIs (`API-ID`) | Events / Webhooks | Conditions / Validations | Errors (`ERR-ID`) | Review Fixes (`RV-ID`) | Executed Tests (`TST-ID`) | Deps (`DEP-ID`) |
|---|---|---|---|---|---|---|---|---|
| `FL-01` Multi-Brand Checkout & Allocation | `SCR-01` Cart / Checkout (`cart_screen.dart`, `razorpay_checkout_page.dart`) | `API-CHK-01` (`POST /api/commerce/checkout`), `API-SR-03` (`serviceability`) | `EVT-01` Stock Reserve, `EVT-02` Policy Snapshot | `COND-01` Split policy (`RV-08`), `COND-02` ATP >= qty | `ERR-10`, `ERR-11` | `RV-08`, `RV-09` | `TST-08` (`test_rv08_warehouse_split_policy_and_stock_validation`, `test_rv09_commercial_policy_snapshot`, `test_authority_prevents_double_counting_and_supports_reservations`) | `DEP-01` PG Migration, `DEP-02` Backend Mount |
| `FL-02` Uniware Order Pull & Pack | `SCR-02` Admin Sub-Orders (`SellerOrders`) | `API-UC-01`..`API-UC-08` (`uniware.py`) | `WH-03`..`WH-05` (`uniware_inbox`) | `VAL-01` 15d IST window, `VAL-02` `thirdPartyShipping` match | `ERR-01`, `ERR-02`, `ERR-03` | `RV-12` | `TST-01` (`test_uniware.py`, `test_uniware_hardening.py`: 22 cases) | `DEP-04` Unicommerce UAT |
| `FL-03` Shiprocket Forward Label & Pickup | `SCR-03` Admin Fulfilment & Pickup | `API-SR-04`, `API-SR-06`, `API-SR-07`, `API-SR-08`, `API-SR-09`, `API-OPS-06` | `EVT-03` Label Published, `EVT-04` Pickup Requested | `COND-03` `label_ready` requires PDF+SHA256 (`RV-06`), `COND-04` `pickup_approved=true` | `ERR-04`, `ERR-05`, `ERR-08`, `ERR-09` | `RV-05`, `RV-06`, `RV-11` | `TST-03` (`test_shiprocket.py`, `test_shiprocket_hardening.py`, `test_fulfilment.py`, `test_rv06_*`, `test_rv11_*`) | `DEP-03` S3 Private Loader, `DEP-05` Shiprocket API User |
| `FL-04` Tracking Webhook & Multi-Package Reconciliation | `SCR-04` Flutter Order Tracking (`order_screens.dart`) | `API-WH-01` (`/logistics/events/{endpoint_id}`) | `WH-01`, `EVT-05` | `COND-05` Directional transition matrix (`RV-02`), `COND-06` Forward-only aggregation (`RV-07`) | `ERR-13` | `RV-02`, `RV-07`, `RV-10` | `TST-04` (`test_routing_webhook.py`, `test_routing_reconciliation.py`, `test_rv02_*`, `test_rv07_*`, `test_rv10_*`) | `DEP-02` PG Worker |
| `FL-05` Inventory Watermark & Internal ATP | `SCR-05` Admin Inventory Panel | `API-UC-05` (`/updateInventory`), `API-INV-01` (`commerce_inventory`) | `WH-02` | `VAL-03` Watermark advances on `UNCHANGED` (`RV-01`), single authority | `ERR-11` | `RV-01` | `TST-05` (`test_rv01_*`, `test_internal_inventory_and_manual_reports.py`) | `DEP-01`, `DEP-02` |
| `FL-06` Manual & CSV Report Ops | `SCR-06` Admin Manual Reports | `API-MAN-01..04` (`manual_reports.py`) | `EVT-05` Exception Queue | `VAL-04` Checksum dedupe, `VAL-05` Maker != Checker | `ERR-12` | `RV-01`, `RV-02` | `TST-06` (`test_export_ack_preview_maker_checker_and_stale_guards`) | `DEP-02`, `DEP-06` Admin UI |

## 4. Exact Mermaid Diagrams (Ready for FigJam Import / Update)

### Page 01 — Checkout to Multi-Brand Fulfilment Flow (`FL-01`..`FL-04`)
```mermaid
flowchart TD
    A["FL-01: Customer Checkout (SCR-01)"] --> B["COND-01: Allocate by Partner, Warehouse & Split Policy (RV-08)"]
    B -->|Rejection| E1["ERR-10: Pre-Payment Rejection"]
    B -->|Serviceable + ATP OK| C["EVT-01: Reserve Stock + Snapshot Commercial Policy (RV-09)"]
    C --> D["Payment Verified (Razorpay / Wallet)"]
    D --> E["EVT-02: Release Partner Sub-Order (Single OMS Authority)"]
    E -->|UNIWARE| F["FL-02: UC Pulls GET /orders -> POST /orders/labels (API-UC-04,08)"]
    E -->|SHOPIFY| G["Shopify Connector Order Route"]
    E -->|MANUAL| H["FL-06: Export CSV -> Await ORDER_ACK_IMPORT"]
    F --> I["FL-03: Shiprocket create_forward -> assign_awb -> generate_label"]
    I --> J["PrivateDocumentLoader (SSRF + %PDF- + SHA-256) -> EVT-03 label_ready=true (RV-06, RV-11)"]
    J --> K["COND-04: Warehouse pickup_approved=true -> pickup + manifest (EVT-04)"]
    K --> L["FL-04: WH-01 Tracking Webhook -> Directional Matrix + Multi-Package Aggregation (RV-02, RV-07, RV-10)"]
```

### Page 02 — Uniware + Shiprocket Cross-Provider Sequence
```mermaid
sequenceDiagram
    participant C as Canonical Checkout
    participant U as Uniware Channel API
    participant W as Fulfilment Worker
    participant SR as Shiprocket REST API
    participant S3 as Private Label Loader
    C->>U: Release sub-order (GET /orders)
    U-->>W: POST /orders/labels (dimensions, weight, invoice)
    W->>SR: GET /courier/serviceability/
    W->>SR: POST /orders/create/adhoc (OperationLedger claim)
    W->>SR: POST /courier/assign/awb
    W->>SR: GET /shipments/{id} (verify order_id, awb, sr_courier_id)
    W->>SR: POST /courier/generate/label
    W->>S3: PrivateDocumentLoader.fetch_pdf(label_url)
    S3-->>W: Verified %PDF- + SHA-256 -> label_ready=true
    U->>W: GET /courierDetails & GET /orders/labels (base64 PDF)
    SR-->>W: POST /logistics/events/{endpoint_id} (x-api-key) -> durable inbox
```

### Page 03 — Package Directional State Machine (`RV-02`)
```mermaid
stateDiagram-v2
    [*] --> CREATED
    CREATED --> PACKED
    PACKED --> LABEL_READY : EVT-03 PDF+SHA256
    LABEL_READY --> PICKUP_REQUESTED : COND-04 pickup_approved
    PICKUP_REQUESTED --> MANIFESTED
    MANIFESTED --> PICKED_UP
    PICKED_UP --> IN_TRANSIT
    IN_TRANSIT --> OUT_FOR_DELIVERY
    OUT_FOR_DELIVERY --> DELIVERED
    IN_TRANSIT --> NDR
    OUT_FOR_DELIVERY --> NDR
    NDR --> OUT_FOR_DELIVERY
    NDR --> RTO_INITIATED
    OUT_FOR_DELIVERY --> RTO_INITIATED
    RTO_INITIATED --> RTO_IN_TRANSIT
    RTO_IN_TRANSIT --> RTO_DELIVERED
    IN_TRANSIT --> LOST
    IN_TRANSIT --> DAMAGED
    note right of RTO_IN_TRANSIT : Never transitions back to IN_TRANSIT (RV-02)
```

## 5. Completed Live FigJam Sync Summary (2026-12-19)
1. **Master Index (`0:1`, `24:3946`, `24:3948`) & Status Matrix (`30:3946`):** Updated with verified Phase 5 metrics (`85` new + `364` Shopify + `200` Support + PG17 UP/DOWN/RE-UP), separating Implemented/Offline-Tested vs Awaiting Approval vs Pending UAT, plus clickable links to `G4mbhkDGnL0x50vlNR5MmI` (`CI01..CI15`, `CM01..CM09`).
2. **Review Findings (`19:3328`) & Gate Register (`19:3708` + `31:4238` on Page `06`):** Updated `RV-01..RV-12` closure status (`CLOSED (Offline Tested)` / `CLOSED (PG17 SQL)`) while preserving original baseline observations, and recorded executed gate evidence.
3. **Living Workstream Pages (`01` .. `10`):** Populated structured flowcharts (`30:3991`, `30:4478`, `31:4371`, `31:4593`, `31:4677`), sequence diagram (`30:4168`), directional state machine (`30:4309`), and traceability/QA/infra/product tables (`30:4081`, `30:4246`, `30:4419`, `30:4536`, `31:4098`, `31:4171`, `31:4409`, `31:4526`, `31:4715`, `31:4758`, `31:4921`) and verified via `get_screenshot`.
