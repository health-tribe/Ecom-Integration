# Top-5 Ranked Intent CTAs & Resolution Journey Flow

## 1. Deterministic Ranking & Filtering Rules
Implemented across [intent_models.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/models/intent_models.dart), [intent_taxonomy.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/intent/intent_taxonomy.dart), [deterministic_intent_engine.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/intent/deterministic_intent_engine.dart), and [care_suggestion_widgets.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/presentation/care_suggestion_widgets.dart):

1. **Same Single Deterministic Engine:** Uses existing phrase, keyword-group, and keyword evidence without adding a second classifier or ML model.
2. **Cap at 5 Without Padding:** `IntentSuggestionResult.topRankedCtas(maxCount: 5)` returns at most 5 distinct matches and never pads/manufactures CTAs when fewer match.
3. **Deduplication:** Equivalent resolution journeys collapse via `CandidateIntent.journeyDedupeKey` (e.g., multiple `SAFETY_*` rules collapse into P0 escalation; duplicate return/replacement/damaged rules sharing `order.return_or_replacement_review::PRODUCT_DAMAGED` collapse to one CTA).
4. **Negation Exclusion & Ambiguity:** Explicitly negated intents are excluded from ranked CTAs while preserving ambiguity clarification prompts when present.
5. **P0 Safety Precedence:** Whenever `SafetyEscalationDetector` triggers, `CareSafetyEscalationBanner` takes top visual precedence and non-safety CTAs are suppressed.
6. **Clean Customer UI:** Only customer-friendly labels from `IntentTaxonomy.customerCtaLabels` are rendered. Internal rule codes (`R_*`) and numeric scores are never shown. Disabled handlers (from active session quick actions) and unavailable channels (e.g. `REQUEST_CALLBACK` when `capabilities.callbackEnabled == false`) are filtered out.

---

## 2. Interactive Customer Care Journey & Fallback Tree

```text
Customer Draft Query (typed in Support Chat)
  │
  ├─► [Safety signal detected anywhere in 4,000 chars]
  │       └─► P0 Safety Escalation Banner (precedes CTAs) ──► CareScreen.safety (priority=P0, evidence optional)
  │
  ├─► [0..5 Distinct Non-Negated Intent CTAs] (tap validates revision == active message & active session)
  │       ├─► Handler in live `chat.actions` (enabled) ──► `sendChat(preservedDraft, actionId: allowedHandler)`
  │       │                                                       └─ Reads/checks status OR stages backend confirmation card
  │       ├─► Entity required & `chat.context == null`      ──► `openChooseContext()` (chat session + query preserved)
  │       ├─► `REQUEST_CALLBACK` / `HUMAN_ESCALATION`       ──► `openHuman(preservedDraft: draft)`
  │       ├─► Backend published category match              ──► `chooseCategory()` ──► `CareScreen.details` (query pre-filled)
  │       └─► Free-text fallback                            ──► `sendChat(preservedDraft)` (no fabricated actionId)
  │
  ├─► [Continue typing manually] (zero forced CTA selection)
  │
  └─► ["Something else" (always visible, even on 0 matches)]
          └─► CareScreen.categories (Backend taxonomy: top-level parents + nested `parentId` subcategories; preserved query shown)
                  └─► ["None of these / Still need help?"]
                          ├─► "Continue in free-text chat" ──► Restores active `CareScreen.chat` + `_chatInput.text`
                          └─► "Request a callback" (if `capabilities.callbackEnabled`) ──► `openHuman(preservedDraft: draft)`
```
