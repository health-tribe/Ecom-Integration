# Health Tribe Care Intelligence V1.1 — Architecture & Cache Safety Specification

## 1. Shared Health Tribe Intelligence Architecture

`SharedMlService` (`lib/src/shared/shared_ml_service.dart`) serves as the single reusable on-device ML runtime anchored at app root (`sharedMlServiceProvider` in `app_providers.dart`). Feature packages such as Customer Care (`CareIntelligenceCoordinator`) layer domain rules, taxonomies, safety escalation, and UI confirmation on top without owning a competing ML runtime.

```mermaid
flowchart TB
  subgraph HostApp["Host Flutter Application (Health-Tribe-App-integration)"]
    Auth["AuthController / customerCareScopeProvider\n(Authoritative Session Owner)"]
    RootML["sharedMlServiceProvider\n(App-Root Shared ML Runtime)"]
    CareUI["CustomerCarePage / CareController\n(Non-Blocking Screen & Attachment Fence)"]
    FutureFeatures["Future Feature Consumers\n(Nutrition · Klik · Workouts · Health Docs · Voice)"]
  end

  subgraph SharedInfra["Shared On-Device ML Infrastructure (pkg: lib/src/shared)"]
    SessionMgr["AuthoritativeSessionManager\n(AccountId + SessionEpoch + Atomic Mutex)"]
    ImgPrep["SharedImagePreprocessor\n(Header Check · 24 MP Bomb Guard · Single Isolate Decode)"]
    Slots["True In-Flight Native Slot Pool & Bounded Queue\n(Deferred Temp Cleanup Until Native Future Settles)"]
    RecogCache["Recognition-Only TTL Cache\n(OCR / Barcode / Language / ImageQuality Only)"]
    GenericExt["StandardGenericEntityExtractor + SpeechToTextAdapter Contract"]
  end

  subgraph CareDomain["Customer Care Intelligence Domain (lib/src/...)"]
    Coord["CareIntelligenceCoordinator"]
    Intent["Multilingual Intent & P0 Safety Engine\n(EN · HI Devanagari · Hinglish · Negation)"]
    Entities["Care Entity & Indian Date/Currency Parsers"]
    CtxVal["CareContextValidationAdapter\n(Always Re-Evaluated Live — Never Cached)"]
    CtrlUI["CareIntelligenceController & CareIntelligenceAssistantCard\n(Disabled by Default: masterEnabled=false)"]
  end

  Auth -->|setAuthenticatedSession / clearAuthenticatedSession| SessionMgr
  RootML --> SharedInfra
  RootML --> Coord
  RootML -.->|Reusable Shared APIs| FutureFeatures
  CareUI --> CtrlUI --> Coord
  Coord --> SessionMgr
  Coord --> ImgPrep
  Coord --> Slots
  Coord --> RecogCache
  Coord --> Intent
  Coord --> Entities
  Coord --> CtxVal
  Coord --> GenericExt
```

## 2. Authoritative Session, Timeout & Cancellation Sequence

```mermaid
sequenceDiagram
  autonumber
  participant HostAuth as Host Auth Lifecycle
  participant Sess as AuthoritativeSessionManager
  participant Coord as CareIntelligenceCoordinator
  participant Shared as SharedMlService
  participant Native as Native MLKit Adapter
  participant UI as CareIntelligenceController

  HostAuth->>Sess: setAuthenticatedSession(accountA, epoch1)
  UI->>Coord: analyzeImage(request(scope=A:1, token, attachmentId))
  Coord->>Sess: assertAuthorizedScope(A:1)
  Coord->>Shared: recognizeText(bytes, scope=A:1, token)
  Shared->>Shared: Reserve native slot & write bounded temp PNG
  Shared->>Native: processImageFile(tempPath)
  Note over HostAuth,Native: Scenario A: Timeout fires BEFORE native Future finishes<br/>OR Scenario B: User logs out / switches to Account B (epoch 2)
  alt Account Switch / Logout
    HostAuth->>Sess: setAuthenticatedSession(accountB, epoch2) / clearSession()
    Sess-->>Shared: Cancel active tokens + purge recognition cache
  else Processing Deadline Timeout
    Shared-->>Coord: Return status=TIMEOUT (slot NOT released yet)
  end
  Native-->>Shared: Native Future finally settles later
  Shared->>Shared: Release native slot & securely clean tempPath in .then(_, onError: _)
  Shared->>Sess: Re-verify scope A:1 == current scope (FAILS if B:2)
  Shared-->>Coord: Discard late output (never populate cache)
  Coord-->>UI: Reject if seq/attachmentId/screenTag/scope mismatched -> Zero stale UI
```

## 3. Authorization-Sensitive Cache Safety Specification (`V1.1`)

In V1.0, `CareIntelligenceCoordinator` cached full `CareIntelligenceResult` objects (including `contextValidation`, `suggestions`, and complete OCR output) under a cache key that only hashed `(accountId, sessionEpoch, op, inputHash)`. This risked stale authorization or context reuse across different selected orders, screen contexts, locales, or backend record changes.

### V1.1 Hard Invariants (`RecognitionCache` in `SharedMlService`)
1. **Recognition-Only Cache Payload:** The cache ONLY stores deterministic/on-device signal artifacts (`_CachedRecognitionEntry`):
   - OCR recognition result (optionally omitting raw `fullText` unless `retainOcrTextInCache == true`; defaults to **`false`** — lines/blocks are omitted from long-lived cache memory when disabled or redacted)
   - Barcode raw values & metadata
   - Image quality metrics
   - Language identification result
2. **Never Cached:**
   - `ContextValidationResult` (always re-executed live through `CareContextValidationAdapter` against current verified screen context, explicit selection, and backend records)
   - Authorization decisions or customer ownership checks
   - Safety triage & `ActionSuggestion` / `UiSuggestionPrompt` lists
   - Intent/category outputs (always re-evaluated cleanly against current `localeHint` / capability flags / verified context)
3. **Cache Key Scope & Invalidation:**
   - Key hashes: `operation :: accountId :: sessionEpoch :: inputSha256 :: configDigest` where `configDigest` encodes script recognition flags (`ocrLatin`, `ocrDevanagari`), barcode formats, `localeHint`, and pixel limits.
   - Bounded LRU capacity (`config.maxDuplicateCacheEntries`, default `16`) and explicit TTL (`config.recognitionCacheTtl`, default `5 minutes`).
   - Timed-out, cancelled, `MODEL_UNAVAILABLE`, `PERMISSION_DENIED`, or `ERROR` executions **never** populate the cache.
   - Cache is synchronously cleared on `clearAuthenticatedSession`, `setAuthenticatedSession` (account or epoch change), `dispose()`, or config flag transitions.
   - Cancelled requests returning early (`token.isCancelled`) short-circuit before reading/returning any cached entry (`AnalysisStatus.cancelled`).

## 4. Timeout, Concurrency & Temp File Lease Rules
- **True Native Slot Accounting:** `_inFlightNativeOperations` is incremented when a native recognizer call begins and decremented **only inside `.then(..., onError: ...)` of the underlying native `Future`**, NOT inside a `Future.timeout` expiry callback.
- **Deferred Temp File Deletion:** Temporary image files created for `InputImage.fromFilePath` remain leased (`_activeTempFiles`) until the native `Future` actually settles, eliminating native `ENOENT` races and `FileSystemException`s when a call times out.
- **Bounded Queue & Deadline:** Queued jobs beyond `config.maxQueuedJobs` (default `8`) are rejected cleanly with an explicit capacity error without starving earlier work, and queue-wait elapsed time counts toward the overall job deadline (`config.analysisTimeout`).

## 5. Image & PDF Memory Guard (`SharedImagePreprocessor`)
- **Pre-Decode Header Parsing (`inspectHeaderDimensions`):** Inspects JPEG SOF markers, PNG IHDR, WebP VP8/VP8X, BMP, and GIF headers directly in bytes *before* invoking a full pixel decoder.
- **Decompression Bomb Defense:** Rejects inputs whose encoded dimensions exceed `config.maxRawImageDimensionPx` (`8192`) or whose decoded pixel area exceeds `config.maxDecodedPixels` (`24,000,000` pixels ≈ 96 MB RGBA uncompressed) before allocating framebuffers, returning `AnalysisStatus.unsupportedInput`.
- **Single Isolate Decode:** Decodes, bakes EXIF orientation once, downscales to `config.maxImageDimensionPx` (`1600`), computes sharpness/brightness/glare metrics, and writes one temp JPEG/PNG for OCR + Barcode reuse.
- **Original Evidence Preservation:** User-selected files passed to `HostCareEvidencePicker` / uploaders are never overwritten, recompressed in-place, or deleted by analysis cleanup.
