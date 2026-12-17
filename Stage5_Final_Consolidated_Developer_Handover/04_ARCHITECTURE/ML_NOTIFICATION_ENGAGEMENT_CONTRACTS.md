# ML, NOTIFICATION & ENGAGEMENT CONTRACTS

- **Gemini & Shared ML:** Single server-proxied model locked to `gemini-flash-latest`; zero hardcoded Gemini keys in Flutter; on-device ML Kit OCR/Barcode/ImageLabeling/Speech flows share `SharedMlService` & `healthtribe_care_intelligence` (`62/62` pass).
- **Customer Support Channels:** Top-5 ML Intent CTAs, Other + category list fallback, free-text fallback, IST Callback windows (`09:00–12:00`, `12:00–15:00`, `15:00–18:00` `Asia/Kolkata`), urgent P0 safety escalation, zero ticket creation on `PRODUCT_DISCOVERY` / `Find a product`.
- **Engagement Suppression:** `EngagementCoordinator` suppresses promotional nudges during active/open support complaints (`GET /api/v1/support/customer/suppression-summary`), quiet hours, daily frequency caps, and revoked consent; trusted transactional triggers (`AUTH_OTP`, `SECURITY_ALERT`, `PAYMENT_STATUS`, `ORDER_UPDATE`, `SUPPORT_CALLBACK`, `ACCOUNT_DELETION`, `SAFETY_ALERT`) remain server-validated.
