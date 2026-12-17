# Local QA Quick Start

## 1. Prerequisites

- Python 3.9+ virtualenv: `shopify/.venv/bin/python`
- Node 20+ for Web Admin (`web_admin_customer_support/`)
- Flutter SDK (`flutter`) & Xcode (`16+` / iOS deployment target `16.0`)
- PostgreSQL 17 (optional for `0001_create_support_schema_up.sql` schema verification)

## 2. Start Unified Local QA Backend

Binds on `0.0.0.0:8765` (accessible via `http://192.168.1.16:8765` from iPhone and `http://127.0.0.1:8765` from desktop):

```bash
cd /Users/nirmalapanchole/health-tribe-integrations
shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_qa_backend.py
```

## 3. Seed or Reset Synthetic FORME Demo Data & QA State

Seed/verify FORME Nutrition synthetic catalogue (`DEMO_FORME_BCAA`, `DEMO_FORME_PROTEIN_BAR`) & marketing banners:

```bash
shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/seed_forme_demo.py
```

Reset QA commerce/support runtime state (backing up first):

```bash
echo '{"users":{},"stock_overrides":{},"processed_webhook_ids":[],"rewarded_order_ids":[],"reserved_order_ids":[],"refunded_order_ids":[]}' > Health-Tribe-App-device-qa/qa_server/qa_commerce_state.json
```

## 4. Start Web Admin Customer Support UI

```bash
cd /Users/nirmalapanchole/health-tribe-integrations/web_admin_customer_support
npm run build
npx vite preview --host 127.0.0.1 --port 4173 --strictPort
```

Open `http://127.0.0.1:4173/?api=http://127.0.0.1:8765` in Chrome/Safari.

## 5. Run Consolidated E2E-01..28 Acceptance Suite

```bash
cd /Users/nirmalapanchole/health-tribe-integrations
PYTHONPATH=. shopify/.venv/bin/python qa_tools/run_unified_e2e_acceptance.py
```
