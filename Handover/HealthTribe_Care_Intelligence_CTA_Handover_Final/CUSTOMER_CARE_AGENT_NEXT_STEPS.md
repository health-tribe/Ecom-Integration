# Customer Care & Admin Agent — Next Steps & Handover Guide

**Worktree Status:** `Health-Tribe-App-integration/` is **FROZEN** and ready for ownership transfer to the Customer Care & Admin agent. All on-device ML intelligence enhancements (Top-5 ranked intent CTAs, journey routing, `"Something else"` category/subcategory & free-text/callback fallback, and granular clause-aware safety) are complete and verified with production switches **disabled (`masterEnabled = false`)**.

---

## 1. Exact Target Files in Canonical / Frozen Backend (`customer_support/`)
Do **not** blindly replace files; inspect & apply [BACKEND_ML_CORRECTIONS.patch](./BACKEND_ML_CORRECTIONS.patch) (`git apply --check`) in the canonical / Customer Support backend worktree:

1. `customer_support/domain/phase4c_models.py`
   - **ML-07:** Raises `normalize_chat_utterance` input slice from `[:2000]` to `[:4000]` matching API `max_len=4000`.
   - **Clause-Aware Per-Signal Safety (`has_deterministic_safety_signal`):** Splits on punctuation and discourse conjunctions (`but`, `and`, `however`, `now`, `lekin`, `par`, `magar`) and checks negation locally per signal rather than category-wide (prevents `"No mold and a chemical smell"` or initial-negation-then-reaction false negatives), while scanning all 4,000 accepted characters.
2. `customer_support/domain/phase4c/service.py`
   - **ML-05 (`_sanitize_ml_kit_candidates`):** Defensively validates `candidate_tokens` against strings, ints, bools, dicts, nested arrays, and `None`, plus non-string `detected_language`, guaranteeing HTTP 500 can never occur from optional malformed ML hints while preserving `"source": "ON_DEVICE_ML_KIT_UNTRUSTED"`.
   - **ML-06 (`ChatService.submit_message`):** Evaluates `has_deterministic_safety_signal(raw_text)` unconditionally **before** `selected_quick_action` shortcuts, explicit entity context-conflict clarification, KB article lookup, and ordinary intent rules, immediately escalating to `ESCALATED` + `P0` + `SAFETY_ESCALATION`.

### Recommended Patch Application & Validation Order (Backend)
```bash
# Step 1: Apply ML & safety backend corrections
git apply --check BACKEND_ML_CORRECTIONS.patch
git apply BACKEND_ML_CORRECTIONS.patch

# Step 2: Execute baseline + ML correction suites
python customer_support/run_support_regression.py              # Must remain 177/177+ passed
pytest -v test_backend_ml_corrections.py test_backend_safety_regression.py  # Must pass 18/18
```

---

## 2. Authoritative Callback Operating Hours & Slot Reconciliation
1. **Backend & Admin Operations Defaults (`customer_support/domain/phase4c_callbacks.py`, `callback_service.py`, `web_admin_customer_support`):**
   - Set default daily customer callback operating hours to **`09:00–18:00` (`Asia/Kolkata`)** rather than legacy `09:00–20:00`, removing any hardcoded weekend assumptions cleanly via configurable `operating_hours` and `holidays`.
   - Expose authoritative `eligible_slots` (`09:00–12:00`, `12:00–15:00`, `15:00–18:00` IST) and working-day/holiday capacity checks in `GET /api/v1/support/customer/human-channels` per [CALLBACK_SLOT_INTEGRATION_CONTRACT.md](./CALLBACK_SLOT_INTEGRATION_CONTRACT.md).
   - Allow out-of-hours callback submissions queued for the next eligible working window (`is_within_operating_hours == false`), keeping preferred windows strictly advisory and P0 safety intake always unblocked.
2. **Coordinated Frontend Activation (`Health-Tribe-App-integration`):**
   - After backend `human-channels` supports the new slot policy, review and apply [04_callback_slots_contract_proposal.patch](./packages/04_callback_slots_contract_proposal.patch) (or bind dynamically to `eligible_slots` in `CareCapabilities`) and update callback tests (`test/customer_support_care_test.dart`, `test/customer_support_local_backend_e2e_test.dart`).

---

## 3. Canonical Backend API & Category Alignment Checklist
- Confirm canonical seed categories publish matching category codes or keep host alias fallback (`DELIVERY_STATUS`/`DELIVERY`, `PAYMENT_FAILURE`/`PAYMENT`, `REFUND_ENQUIRY`/`PAYMENT`, `PRODUCT_DAMAGED`/`DAMAGED`, `FOOD_SAFETY_ALERT`/`FOOD_SAFETY`).
- Keep `ml_kit_candidates` server-side sanitization limited strictly to `detected_language` + `candidate_tokens` (`source = ON_DEVICE_ML_KIT_UNTRUSTED`).
- Keep `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled: false`) and `EngagementCoordinator.isMasterEnabled == false` until physical Android & iOS ML Kit release gates in [RELEASE_READINESS_AND_NATIVE_GATES.md](./RELEASE_READINESS_AND_NATIVE_GATES.md) are signed off on real devices.
