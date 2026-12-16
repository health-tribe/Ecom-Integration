# Security and Privacy Review — Health Tribe Care Intelligence V1.1

## 1. Privacy & Data Minimization Controls
- **100% On-Device Inference:** Zero cloud LLM dependencies, zero Firebase ML downloads, and zero transmission of raw images, payment screenshots, or complete OCR transcripts to external analytics.
- **Strict Secret Exclusion (`SensitiveDataGuard`):** Blocks extraction and retention of CVVs, OTPs, UPI PINs, passwords, Luhn-valid payment card PANs, and bank account identifiers.
- **Masking & Log Redaction (`SensitiveDataGuard.redactForLogging`):** Masks `UPI_TRANSACTION_ID`, `UTR_REFERENCE`, and `RRN_REFERENCE` (`redactedDisplay`), plus strips device temp/document file paths (`[PATH_REDACTED]`) and payment references (`[PAYMENT_REF_REDACTED]`) from exception strings (`errorMessage`), native adapter errors, and telemetry payloads before exposure or logging.
- **Default No OCR Cache Retention:** `CareIntelligenceConfig.retainOcrTextInCache` defaults to `false`; long-lived recognition cache holds zero raw full OCR text, zero customer names/addresses, and zero `CareTelemetryEvent` sensitive strings.

## 2. Authorization-Safe Caching & Context Isolation
- **Recognition-Only Cache:** `SharedMlService` caches only recognition/extraction outputs (OCR boxes/status without full-text retention, barcode check-digit/payload status, image quality metrics, language result) keyed by `op :: accountId :: sessionEpoch :: inputSha256 :: configDigest`, with explicit TTL (`5m`) and bounded capacity (`16`).
- **Live Re-Validation Always Enforced:** `ContextValidationResult`, `SafetyAssessment`, and `UiSuggestionPrompt` lists are NEVER cached. Even on identical image/text bytes, switching selected orders, verified screen contexts, or backend ownership re-evaluates `CareContextValidationAdapter` live.
- **Authorized Record Ownership (`AuthorizedRecordContextValidator`):** Host integration fetches `/customer/contexts` only when the live `customerCareScopeProvider` matches the request's `(accountId, sessionEpoch)` and strictly checks `record.accountId == scope.accountId`.

## 3. Authoritative Session Lifecycle & Concurrency Fencing
- **No Request-Driven Session Hijack:** `analyzeText`, `analyzeImage`, `analyzeDocument`, and `validateCandidateContext` cannot establish or overwrite active account sessions. Only the host auth lifecycle (`AuthController`, `customerCareScopeProvider`) calls `SharedMlService.setAuthenticatedSession` or `clearAuthenticatedSession`.
- **Atomic Rotation & Late-Result Rejection:** Session changes atomically increment epoch fencing, cancel all registered `CareCancellationToken`s, and synchronously purge caches inside `_sessionMutex`. Late-returning native recognizer or network futures re-verify `(accountId, sessionEpoch)` before emitting results or writing cache entries.
- **Flutter UI Fences:** `CareIntelligenceController` gates acceptance via `(seq, scope, activeAttachmentId, activeScreenTag)`, discarding results if the user switches tabs, replaces an image, navigates away, or logs out.

## 4. Temporary Artifact Handling & Flash Storage Limitations
- **Deferred Safe Cleanup:** Resized temporary PNG/JPEG files remain tracked in `_activeTempFiles` until the active native recognizer `Future` actually settles (`.then(_, onError: _)`), preventing use-after-delete races on timeout.
- **Best-Effort Overwrite Before Unlink:** `TempArtifactManager` overwrites temporary files (`<= 4 MiB`) with zeroes and flushes before unlinking, and never modifies or deletes the user's original selected evidence file.
- **Honest Storage Limitation:** On modern iOS (APFS) and Android (f2fs / ext4) flash storage with wear-leveling and journaling, application-level file zeroing + `unlink()` provides defense-in-depth over plain deletion but **does not constitute a cryptographic flash-block wipe guarantee**. Device-level full-disk encryption (Android File-Based Encryption / iOS Data Protection) provides the underlying hardware confidentiality guarantee.

## 5. Consequential Actions & P0 Safety Fail-Safe
- Package contains zero mutation methods for refunds, order cancellations, returns, wallet credits, ticket ownership changes, or automatic message sends.
- Barcode/QR parser neutralizes `upi://` QR instructions and arbitrary `http(s)://` URLs.
- P0 safety keywords (`FOOD_SAFETY_ALERT` / `safety.immediate_escalate`) always surface immediately even when OCR is blurred, ML models are unavailable, or attachment quality fails.
