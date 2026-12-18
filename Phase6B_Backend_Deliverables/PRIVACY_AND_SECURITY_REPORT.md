# Phase 6B — Privacy & Security Report

## 1. Authentication, Ownership & Isolation
- Customer endpoints (`POST /api/recommendations/context`, `POST /api/recommendations/events`) require verified Bearer JWT via `get_current_user` (canonical identity + active account lifecycle check).
- Client-supplied `account_id` is treated as untrusted: any mismatch against canonical/linked user IDs returns `HTTP 403 ACCOUNT_OWNERSHIP_MISMATCH`.
- `GET /api/recommendations/config` derives cohorts strictly server-side (`derive_authoritative_user_cohorts`); caller cohort overrides are never accepted.
- Row-Level Security (`ENABLE ROW LEVEL SECURITY`) + `REVOKE ALL FROM PUBLIC, anon, authenticated` applied to all new tables (`recommendation_decisions`, `recommendation_items`, `recommendation_events`, `recommendation_user_suppression_state`).

## 2. Health Data & AI Privacy Guardrails
- `POST /api/recommendations/events` enforces `_FORBIDDEN_HEALTH_OR_PII_KEYS` validation, rejecting (`HTTP 422 PRIVACY_SENSITIVE_FIELD_FORBIDDEN`) any metadata keys matching nutrition diary entries, GPS coordinates (`lat`, `lng`, `gps_points`), medical notes/diagnoses/labs, raw YAP transcripts, phone numbers, or emails.
- `GET /api/admin/stage3/recommendations/analytics` executes strictly aggregated `COUNT(*) FILTER (...)` SQL queries grouped by `placement`, `category_id`, `campaign_id`, `product_id`, and `brand_id` — zero user IDs, raw diaries, GPS tracks, or YAP transcripts are stored or returned.
- `personal_tribe_key` is excluded from recommendation ranking and advertising segmentation.
- No cross-account user-specific learning (`recommendation_user_suppression_state` and `nutrition_personalization_preferences` are strictly keyed by `user_id`).
- User consent withdrawal & signal reset supported via `PUT /api/nutrition/personalization/preferences` (`personalization_enabled`, `commercial_recommendations_enabled`, `personalization_consent_granted`, `reset_signals`) and `DELETE /api/nutrition/personalization/preferences`.

## 3. Customer Care & Clinical Safety Enforcement
- Unresolved Customer Care tickets in `support.tickets` (`NEW`, `OPEN`, `IN_PROGRESS`, `WAITING_CUSTOMER`, `WAITING_INTERNAL`, `ESCALATED`, `REOPENED`) immediately suppress commercial recommendations (`OPEN_SUPPORT_COMPLAINT`); lookup failures fail closed.
- AI category classification uses `gemini-flash-latest` strictly through `services/nutrition_ai.py` server-side proxy (`sanitize_nutrition_user_text` injection redaction, `AWS_SECRETS_MANAGER_SERVER_ONLY` key boundary, no client-exposed keys or prompts).
- Safe CTA destinations restricted to allowlisted `healthtribe://` deep-link routes.
