# Phase 6B — Ranking & Eligibility Specification

## 1. Authoritative Eligibility & Safety Rules (Layer 3 — Pre-Ranking)
Executed deterministically BEFORE any ranking or commercial sponsorship weight is evaluated:
1. **Catalog Eligibility (`_ACTIVE_CATEGORY_TREE_CTE` & `_ELIGIBLE_LISTING_WHERE`)**:
   - Product `status = 'ACTIVE'`, `approval_status = 'APPROVED'`, `deleted_at IS NULL`
   - Category & all ancestor categories `is_active = true`, `deleted_at IS NULL`
   - Brand `is_active = true`, `deleted_at IS NULL` (if present) and approved for `owner_seller_id`
   - Seller `status = 'ACTIVE'`, `deleted_at IS NULL`
   - SKU `status = 'ACTIVE'`, `deleted_at IS NULL`
   - Listing `listing_status = 'ACTIVE'`, `mrp_paise > 0`, `0 < selling_price_paise <= mrp_paise`
   - Inventory `on_hand - reserved > 0`
2. **Admin Policy Allowlists & Exclusions**:
   - `excluded_product_ids`, `excluded_seller_ids`, `excluded_category_slugs`, `allowed_seller_ids`, `allowed_category_slugs`
3. **User Dismissals & Cooldowns**:
   - `nutrition_personalization_preferences.dismissed_categories`
   - `recommendation_user_suppression_state` (`PRODUCT` / `CATEGORY` active suppressions)
4. **Dietary & Allergy Safety (Fail-Closed)**:
   - `vegetarian`: rejects meat, poultry, fish, seafood, egg, gelatin, marine collagen
   - `eggetarian`: rejects meat, poultry, fish, seafood, gelatin, marine collagen
   - `vegan`: rejects vegetarian exclusions plus dairy/whey/casein/ghee/butter/cheese/honey/lactose
   - **Allergy / Intolerance Fail-Closed Rule**: When a user declares allergies/intolerances (`food_alg`, `food_intol`, `dietary_preferences.allergies`, `excluded_foods`), any consumable product missing safety metadata (`allergens`, `allergen_info`, `ingredients`, `free_from`, `dietary_tags`) is suppressed (`MISSING_SAFETY_METADATA`), and any matching allergen or ingredient is suppressed (`SAFETY_CONFLICT`).
   - Explicit disclaimer: `safety_note = "Review full product label and allergen information before use."` Never guarantees allergy safety.

## 2. Explainable Scoring Model (Layer 4)
Only products passing Layer 3 AND minimum relevance (`min_relevance_score >= 0.40`) AND minimum confidence (`min_confidence >= 0.55`) enter ranking:

$$\text{score} = w_{\text{rel}} \cdot \text{relevance} + w_{\text{suit}} \cdot \text{suitability} + w_{\text{avail}} \cdot \text{availability} + w_{\text{qual}} \cdot \text{quality} + w_{\text{spon}} \cdot \frac{\text{boost}}{\text{max\_boost}}$$

Default weights (configurable via Stage 3 published policy):
- `relevance`: `0.45`
- `user_suitability`: `0.25`
- `availability`: `0.15`
- `quality`: `0.10` (30-day non-PII aggregate product engagement score; `0.55` cold-start prior)
- `commercial_sponsorship`: `0.05` (`boost` capped at `max_sponsorship_boost <= 0.25`)

Sponsorship never overrides safety, eligibility, or minimum relevance gates. Diversity enforces at most `2` items per category and `2` items per brand per response.
