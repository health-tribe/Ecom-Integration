# Customer Support & Resolution Module (`customer_support/`)

Independent, provider-agnostic Customer Support domain and middleware module for Health Tribe (Python 3.9.6+ compatible).

- **Current Phase:** Canonical Backend Alignment + `DEF-3C-04` Callback Hardening + Phase 4A (KB/Feedback/Reports) + Phase 4C (Deterministic Conversational Support) + Stage 5 54-Scenario E2E Matrix (`147` HTTP ops / `123` paths, `47` SQLite reference tables, `87/87` support tests passing on Python `3.9.6`). Phases `5A`, `5B`, `5C` require separate authorization; Phase `4B` (Advanced AI) deferred post-release.
- **Documentation:** See [SUPPORT_MEMORY.md](SUPPORT_MEMORY.md) and `docs/`.
- **Test Runner:** `./shopify/.venv/bin/python customer_support/run_support_regression.py`
