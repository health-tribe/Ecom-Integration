# Security and Privacy Review

## 1. Data Minimization & On-Device Guarantees
- **On-device processing only:** Zero cloud LLM calls, zero Firebase ML inference, zero external analytics upload of customer messages, raw OCR text, or payment screenshots.
- **Telemetry redaction:** `CareTelemetryEvent` (`lib/src/telemetry/telemetry_sink.dart`) records only operation name, `AnalysisStatus`, latency, `sessionEpoch`, degraded capability flags, and integer counts. `SensitiveDataGuard.redactForLogging()` strips card PANs, bank account numbers, UPI VPAs, OTPs, CVVs, and PINs.
- **Forbidden secret exclusion:** `SensitiveDataGuard` (`lib/src/privacy/sensitive_data_guard.dart`) blocks extraction and retention of CVV, OTP, UPI PIN, passwords, Luhn-valid card PANs, and bank account numbers. Verified in `test/security/privacy_and_security_test.dart`.
- **Masked payment refs:** `UPI_TRANSACTION_ID`, `UTR_REFERENCE`, and `RRN_REFERENCE` expose `redactedDisplay` (e.g., `********3746`) in logs and default JSON serialization.

## 2. Session Epoch & Account Isolation
- Every request requires `CareSessionScope(accountId, sessionEpoch)`.
- `CareIntelligenceCoordinator.bindSession()` and `clearSession()` immediately cancel in-flight jobs, clear the SHA-256 duplicate cache for the outgoing account, and purge temporary resized images via `TempArtifactManager.purgeForSession()` (zero-filling small temp files before unlinking).
- Original user-selected evidence files are never mutated or deleted.

## 3. Authorization & Anti-Hijack Controls
- `AuthorizedRecordContextValidator` enforces strict `accountId` ownership matching (`foreignAccountRejected` emits zero foreign record fields).
- Priority 1 verified screen context is never silently overwritten by OCR (`conflictingContext` requires explicit user selection).
- Barcode/QR scanner classifies `upi://` URIs as `UPI_PAYMENT_URI_BLOCKED` and external `http(s)://` links as `EXTERNAL_URL_UNTRUSTED` — never auto-opened or executed.
- Zero consequential actions (refund, cancel, return, wallet credit, ticket closure, or message submission) exist inside `healthtribe_care_intelligence`.
- **Safety fail-safe:** `SafetyEscalationDetector` always routes P0 safety signals (`FOOD_SAFETY_ALERT` / `safety.immediate_escalate`) regardless of OCR blur, missing evidence, or disabled ML flags.
