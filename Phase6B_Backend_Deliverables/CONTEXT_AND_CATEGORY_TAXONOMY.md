# Phase 6B — Context & Category Taxonomy

## 1. Customer Placements (`Placement` Enum)
| Placement | Primary Context Sources | Default Enabled | Default Session / Daily Cap | Default Max Items |
|---|---|---:|---:|---:|
| `NUTRITION_INSIGHTS` | `nutrition_diary`, `nutrition_trends`, `nutrition_goals`, `nutrition_personalization_preferences` | `false` | 1 / 2 | 3 |
| `MEAL_IDEAS` | `nutrition_personalization_preferences`, `nutrition_saved_meals`, `nutrition_meal_plans` | `false` | 1 / 2 | 3 |
| `MEAL_PLAN` | `nutrition_meal_plans`, `nutrition_personalization_preferences` | `false` | 1 / 2 | 3 |
| `GROCERY_LIST` | `nutrition_grocery_lists`, request `grocery_ingredients` | `false` | 2 / 3 | 4 |
| `YAP_CHAT` | Request `explicit_query`, `nutrition_personalization_preferences` | `false` | 2 / 3 | 3 |
| `POST_RUN` | `running_sessions`, `trek_sessions`, `gulp_hydration_profiles` | `false` | 1 / 1 | 3 |
| `FITNESS_INSIGHTS` | Request `fitness_focus`, `profiles.fitness_goal`, `user_onboarding.pri_goal` | `false` | 1 / 2 | 3 |
| `DISCOVER` | Cold-start & explicit discovery across active commerce categories | `false` | 3 / 6 | 6 |

## 2. Observation Quality States (`ObservationQuality`)
- `RECORDED`: Verified recent user observation (e.g., diary logged within 7 days; >=3 days for trends; confirmed meal plan <=30d; accepted run/trek <=48h).
- `ESTIMATED`: Partial observation (e.g., 1–2 logged diary days in 14d window; unconfirmed draft meal plan). Never used to infer medical deficiencies.
- `MISSING`: No recorded data in the lookback window.
- `STALE`: Observation exists outside freshness window (diary >7d, trends >14d, meal plan/grocery >30d, activity >48h).

## 3. Commerce Category Mapping (Authoritative `public.commerce_categories`)
- `food-and-nutrition`: `protein-bars-and-snacks`, `healthy-foods-and-grains`, `superfoods-and-seeds`, `functional-beverages`
- `nutritional-supplements`: `protein-powders`, `vitamins-and-minerals`, `ayurveda-and-herbs`, `omega-and-probiotics`
- `smart-devices`: `smart-scales`, `fitness-trackers`, `smart-rings-and-wearables`
- `fitness-equipment`: `yoga-mats-and-props`, `resistance-bands-and-tubes`, `strength-and-weights`, `recovery-and-mobility`
- `wellness-accessories`: `shaker-and-insulated-bottles`, `sleep-and-relaxation`, `gym-bags-and-gear`

## 4. Approved Reason Codes (`ReasonCode`)
- `GOAL_PROTEIN_SUPPORT`
- `HIGH_FIBER_MEAL_GAP`
- `GROCERY_PANTRY_MATCH`
- `POST_RUN_RECOVERY_HYDRATION`
- `POST_RUN_ELECTROLYTE_SUPPORT`
- `FITNESS_EQUIPMENT_SUPPORT`
- `YAP_EXPLICIT_DISCOVERY`
- `TREND_CONSISTENCY_SUPPORT`
- `COLD_START_DISCOVERY`
