# Phase 6B — Database ERD & Schema Additions

Migration: `migrations/sql/20261218_06_phase6_recommendation_intelligence.sql`  
Rollback: `migrations/sql/20261218_06_phase6_recommendation_intelligence_down.sql`

```mermaid
erDiagram
    profiles ||--o{ nutrition_saved_meals : owns
    profiles ||--o{ nutrition_meal_plans : owns
    profiles ||--o{ nutrition_grocery_lists : owns
    profiles ||--o| nutrition_personalization_preferences : configures
    profiles ||--o{ recommendation_decisions : requests
    profiles ||--o{ recommendation_events : emits
    profiles ||--o{ recommendation_user_suppression_state : suppresses

    recommendation_decisions ||--o{ recommendation_items : produces
    recommendation_decisions ||--o{ recommendation_events : attributed_to
    recommendation_items ||--o{ recommendation_events : tracked_by

    stage3_config_policies ||--o{ stage3_config_audit_log : audited_by

    recommendation_decisions {
        uuid id PK
        uuid user_id FK
        text placement
        text session_id
        text idempotency_key
        text configuration_version
        timestamptz policy_expiry
        boolean suppressed
        jsonb suppression_reasons
        boolean degraded
        text degraded_reason
        boolean ai_used
        text ai_model
        jsonb observation_states
        jsonb category_candidates
        jsonb response_payload
        integer latency_ms
        timestamptz created_at
    }

    recommendation_items {
        uuid id PK
        uuid decision_id FK
        uuid user_id FK
        text placement
        uuid category_id
        uuid product_id
        uuid sku_id
        uuid listing_id
        uuid seller_id
        uuid brand_id
        text reason_code
        text approved_reason
        boolean is_sponsored
        text sponsor_campaign_id
        numeric confidence
        numeric score
        integer rank_position
        timestamptz policy_expiry
        timestamptz created_at
    }

    recommendation_events {
        uuid id PK
        uuid user_id FK
        uuid client_event_id
        uuid decision_id
        uuid recommendation_id
        text event_type
        text placement
        uuid category_id
        uuid product_id
        uuid sku_id
        uuid listing_id
        uuid brand_id
        text campaign_id
        text session_id
        uuid cart_item_id
        uuid order_id
        boolean attribution_verified
        jsonb metadata
        timestamptz occurred_at
        timestamptz created_at
    }

    recommendation_user_suppression_state {
        uuid user_id PK
        text scope_type PK
        text scope_id PK
        text suppression_kind
        timestamptz suppressed_until
        integer dismiss_count
        timestamptz updated_at
    }
```

## Additive Alterations to Existing Tables
- `public.nutrition_saved_meals`: `version` (`>=1`), `last_mutation_id`, `last_mutation_fingerprint`.
- `public.nutrition_grocery_lists`: `version` (`>=1`), `submission_id` (unique per `user_id`), `request_fingerprint`, `recalculated_from_plan_version`, `is_cancelled`.
- `public.nutrition_personalization_preferences`: `commercial_recommendations_enabled`, `personalization_consent_granted`, `dismissed_categories`, `consent_updated_at`, `signals_reset_at`.
- `public.stage3_config_policies`: extended `stage3_config_policies_namespace_check` to include `'recommendation'`.
- All new tables enforce `ENABLE ROW LEVEL SECURITY` and `REVOKE ALL ON ... FROM PUBLIC, anon, authenticated`.
