# Security & Redaction Report

- **Exported Files Scanned:** 281
- **Redactions Applied:** 0
- **Excluded Artifacts:** `.git`, `.dart_tool`, `build`, keystores, `.env`, `local.properties`, AWS credentials, customer records, media assets.
- **Public / Non-Secret Identifiers Retained:**
  - `ApiConstants.oneSignalAppId` (`lib/core/constants/api_endpoints.dart:19`): public client OneSignal App ID.
  - `Env.approvedProdHosts` / `Env.pinnedSpkiSha256` (`lib/core/config/env.dart:9, 133`): public host & placeholder SPKI pins.
  - `ContactSupportPage` (`support@healthtribe.co.in`, `+919326645053`): public corporate support contact info.
