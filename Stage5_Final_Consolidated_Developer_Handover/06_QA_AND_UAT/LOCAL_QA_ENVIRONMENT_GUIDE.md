# LOCAL QA ENVIRONMENT QUICK START

- **Current Mac LAN IP:** `192.168.1.16` (verify dynamically with `ipconfig getifaddr en0`)
- **Unified QA Backend (`:8765`):** `./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_qa_backend.py` (`/health` returns `status: ok`, `mode: local_reference`)
- **Web Admin Portal (`:4175`):** `cd canonical_repositories/admin && VITE_API_BASE_URL=http://127.0.0.1:8765 VITE_SUPPORT_API_BASE_URL=http://127.0.0.1:8765 npm run dev -- --port 4175`
- **Synthetic Test Identities:** Dev-only accounts in `run_qa_backend.py` (Customer 1/2, Ops Admin, Finance Admin, Partner FORME) — never use staging/prod Cognito credentials against localhost.
