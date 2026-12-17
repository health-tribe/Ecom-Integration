# Customer Support Module — Deterministic Conversational Support Design (Phase 4C)

## 1. Non-AI Initial Release Architecture
- **Deterministic Only (No LLM / No Vector DB / No Phase 4B):** Runs purely on curated, versioned, allowlisted intent rules (`chat_intent_rules`), immutable flow snapshots (`chat_flow_definitions` + `chat_flow_versions`), normalized EN/HI/Hinglish matching (`match_deterministic_intent`), and `CanonicalCapabilityRegistry`.
- **Optional On-Device ML Kit Boundary:** If Flutter sends `ml_kit_candidates` (`detected_language`, `candidate_tokens`), backend preserves `raw_text` as authoritative, tags hints as `ON_DEVICE_ML_KIT_UNTRUSTED`, and operates identically when `ml_kit_candidates=None`.

## 2. 4-Tier Context Resolution & Quick Actions
1. **Tier 1 (Explicit Verified Entry Context):** Screen-passed `(entry_entity_type, entry_entity_id)` verified fail-closed via `CustomerIdentityProvider` (`404` on foreign entities).
2. **Tier 2 (Active Session Context Conflict Protection):** Mentioning another verified entity mid-session prompts explicit switch confirmation instead of silently switching context.
3. **Tier 3 (Explicit Reference Extraction):** Safe pattern extraction (`ord-*`, `pay-*`, etc.) verified via ownership check.
4. **Tier 4 (Heuristic Fallback):** Recent orders surfaced strictly as `suggestion_only=True` without auto-selecting consequential actions.
- **Dynamic Quick Actions:** Driven by `CanonicalCapabilityRegistry` (`DEFAULT_CAPABILITY_REGISTRY`) and verified entity state:
  - `PAID`/`PACKED` orders expose full cancel request; `SHIPPED`/`DELIVERED` orders hide cancel and surface shipment tracking / return review.
  - General product/brand/category discovery (`PRODUCT_DISCOVERY` / `R_PRODUCT_DISCOVERY`) routes strictly to read-only `marketplace.search` (`commerce.catalog_search` -> `GET /api/commerce/products`), never creates a support ticket, blocks medical diagnosis/recommendations, and always yields to `P0` safety or complaint handling (`DAMAGED_PRODUCT`, `PRODUCT_AUTHENTICITY`, `EXPIRY_BATCH_COMPLAINT`).
  - Missing canonical capabilities (`GAP-02`, `GAP-03`, `GAP-04` Diagnostics, `GAP-05` Devices, `GAP-06` Partial Cancel/Replacement) degrade honestly to `MANUAL_REVIEW_ONLY` support ticket flows.

## 3. Safety, Confirmation & Security Guarantees
- **Negation & Ambiguity Guards:** Negated cancel phrases (`"do not cancel"`, `"cancel mat karo"`) and ambiguous references (`"the other order"`) route strictly to `CLARIFICATION`, never staging consequential actions.
- **One-Time Confirmation Nonce:** Consequential handlers (`order.cancel_request`, `wallet.credit_review`, `complaint.create_confirmed`, etc.) stage `pending_action` + `confirmation_state` (`confirmation_nonce`, `payload_hash`, `session_epoch`, `expires_at`). Execution requires explicit `POST /confirm`, consumes nonce before side effects (`409` on replay), rejects expired nonces (`422`), and invalidates on `session_epoch` switch (`401`).
- **P0 Food Safety Path:** Safety terms or `safety_flag` immediately enter `SAFETY_ESCALATION` and create a `P0 CRITICAL` `FOOD_SAFETY` ticket with 24x7 SLA bypassing evidence/delay gates.
- **Side-Effect-Free Admin Simulation:** `POST /admin/chat/simulate` tests draft/published rules and flow previews with zero persisted `chat_sessions`, `chat_messages`, or `tickets`.

## 4. Physical Reference Persistence (5 Tables) & APIs (18 Operations)
- **Tables:** `chat_sessions`, `chat_intent_rules` (immutability trigger), `chat_flow_definitions`, `chat_flow_versions` (append-only triggers), `chat_messages` (`UNIQUE (chat_session_id, client_message_id)`).
- **Customer Endpoints (8):** `POST /customer/chat/sessions`, `GET /customer/chat/sessions/{session_id}`, `POST /customer/chat/sessions/{session_id}/messages`, `POST /customer/chat/sessions/{session_id}/context`, `POST /customer/chat/sessions/{session_id}/confirm`, `GET /customer/chat/sessions/{session_id}/history`, `POST /customer/chat/sessions/{session_id}/escalate`, `POST /customer/chat/sessions/{session_id}/ticket`.
- **Admin Endpoints (10):** `GET /admin/chat/intent-rules`, `POST /admin/chat/intent-rules`, `POST /admin/chat/intent-rules/{rule_id}/publish`, `POST /admin/chat/intent-rules/{rule_id}/retire`, `GET /admin/chat/flows`, `POST /admin/chat/flows`, `PATCH /admin/chat/flows/{flow_id}/draft`, `POST /admin/chat/flows/{flow_id}/publish`, `POST /admin/chat/simulate`, `GET /admin/chat/handoffs`.
