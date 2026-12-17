# QA & Partner Demo Backend — Start / Stop Guide

The Partner Demo backend runs strictly on local LAN (`0.0.0.0:8765`, **never** public ingress) and stores all demo state inside its own isolated folder:
`/Users/nirmalapanchole/health-tribe-partner-demo/Health-Tribe-App-device-qa/qa_server/partner_demo_state/`

Pre-existing founder interactive QA files in `~/health-tribe-integrations/Health-Tribe-App-device-qa/qa_server/` (`qa_commerce_state.json`, `qa_health_state.json`, `qa_device_uat.db`, `qa_forme_demo.json`) are **never** modified.

---

## 1. Check What Is Currently Listening on Port `8765`

```bash
lsof -iTCP:8765 -sTCP:LISTEN
```

---

## 2. Stop Any Previous Interactive QA Server (Only If Switching Modes on `8765`)

```bash
# Graceful stop of existing process on 8765 (e.g., if founder QA server is running)
lsof -tiTCP:8765 -sTCP:LISTEN | xargs -r kill
```

---

## 3. Start the Isolated Partner Demo Backend

```bash
cd /Users/nirmalapanchole/health-tribe-partner-demo
./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_partner_demo_backend.py
```

Wait until you see:
```text
PARTNER_DEMO_QA_BACKEND: http://0.0.0.0:8765 STATE_DIR=/Users/nirmalapanchole/health-tribe-partner-demo/Health-Tribe-App-device-qa/qa_server/partner_demo_state
```

---

## 4. Verify Health & LAN Reachability

From Mac terminal:
```bash
curl -s http://127.0.0.1:8765/health
curl -s http://192.168.1.16:8765/health
```
Expected response: `{"status":"ok","mode":"local_reference",...}`

---

## 5. Stop & Reset Partner Demo State (Optional Clean Slate Before Meeting)

```bash
# 1. Stop Demo Server
lsof -tiTCP:8765 -sTCP:LISTEN | xargs -r kill

# 2. Optional: Wipe ONLY Partner Demo state so it re-seeds cleanly on next start
rm -rf /Users/nirmalapanchole/health-tribe-partner-demo/Health-Tribe-App-device-qa/qa_server/partner_demo_state/*
```

## 6. Switch Back to Original Founder QA Backend Anytime

```bash
lsof -tiTCP:8765 -sTCP:LISTEN | xargs -r kill
cd /Users/nirmalapanchole/health-tribe-integrations
./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_qa_backend.py
```
