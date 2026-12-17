# KNOWN GAPS AND OWNERSHIP

| Item / Gap | Classification | Owner | Details & Resolution Path |
|---|---|---|---|
| `customer_support/` 52 PG tables & 189 ops unmounted in `htt-flutter` | `PENDING_CANONICAL_BACKEND` | Windows Backend | Apply `canonical_integration_kit` DDL & router mount; Mac uses local QA server only. |
| `connector/` Shopify package absent in `e0ccb61` (`routers/commerce_shopify.py` import) | `PENDING_CANONICAL_BACKEND` | Windows Backend | Windows team finalizing Shopify 2026-10 connector locally. |
| `services/wallet_service.py:19` `DEFAULT_SILVER_PER_GOLD = 100` | `PENDING_CANONICAL_BACKEND` | Windows Backend | Update new operations to `1000` (`1 Gold = 1,000 Silver = INR 1`) while preserving historical ledger records. |
| Push token unregister & `ap_push_tokens` reassignment (`DELETE /api/push/unregister`) | `PENDING_CANONICAL_BACKEND` | Windows Backend | Prevent cross-account remote push leaks on shared physical devices. |
| `ap_notifications` + `public.notifications` table split & Admin broadcast OneSignal dispatch | `PENDING_CANONICAL_BACKEND` | Windows Backend | Merge inbox reads & upgrade broadcast in `routers/admin.py`. |
| Long-run chunked GPS upload (>20k points `/api/v1/runs/chunks`) & KliK server sync APIs | `PENDING_CANONICAL_BACKEND` | Windows Backend | Flutter retains lossless raw points & local SQFlite caches safely until endpoints deploy. |
| Admin dynamic config UIs (Engagement, KliK Prompts, Meal Windows, `widget_style`) | `PENDING_ADMIN_CONFIGURATION` | Admin + Backend | Stage 2 / Stage 3 roadmap items (`ADMIN_CONFIGURATION_REMEDIATION_MATRIX.csv`). |
| Physical iPhone UAT of unified `a8ec92d` build (camera, mic, OCR, barcode, widgets) | `PENDING_PHYSICAL_DEVICE_UAT` | Founder (`Admin's iPhone`) | Signed build ready; withheld from phone install pending founder approval. |
| Live Activities (`ActivityKit`), Hourly Widget timeline approval, Engagement rollout, Running rewards | `PENDING_FOUNDER_APPROVAL` | Founder Decision | Kill switches and official running rewards remain strictly disabled. |
| Pre-existing macOS pixel diffs in `running_meal_widget_w2_test.dart` (`DESIGN_PREVIEW_ONLY`) & `running_step3b3_3b5_test.dart`, `bottomnavigation_test.dart` | `VERIFIED_ALREADY_EXISTING` | Mac Baseline QA | Isolated pre-existing golden/timer diffs; assertions preserved untouched. |
