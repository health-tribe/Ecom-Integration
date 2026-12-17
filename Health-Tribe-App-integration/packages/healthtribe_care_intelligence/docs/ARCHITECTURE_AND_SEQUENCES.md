# Architecture & Sequence Diagrams — Health Tribe Care Intelligence V1.0

## 1. Modular Package Architecture

```mermaid
flowchart TD
  HostApp["Host App (Health-Tribe-App-integration)<br/>CareController / CustomerCarePage"] -->|CareSessionScope + Request| Coord["CareIntelligenceCoordinator"]
  Coord --> Flags["CareIntelligenceFeatureFlags<br/>(masterEnabled=false default)"]
  Coord --> Cache["Epoch-Scoped SHA-256 Duplicate Cache"]
  Coord --> Temp["TempArtifactManager<br/>(Secure Cleanup on Switch/Logout)"]
  Coord --> MLA["Phase ML-A: CareLanguageDetector"]
  Coord --> MLB["Phase ML-B: DeterministicIntentEngine"]
  Coord --> MLC["Phase ML-C: OcrCoordinator & PdfTextInspector"]
  Coord --> MLD["Phase ML-D: DomainEntityExtractor"]
  Coord --> MLE["Phase ML-E: BarcodeSafetyValidator"]
  Coord --> MLF["Phase ML-F: ImageQualityAnalyzer"]
  Coord --> MLG["Phase ML-G: CareContextValidationAdapter"]
  Coord --> Safety["Deterministic SafetyEscalationDetector (P0)"]
  Coord --> Privacy["SensitiveDataGuard (CVV/OTP/PIN/PAN Filter)"]

  MLA --> MLKitLang["MlKitLanguageIdAdapter<br/>(google_mlkit_language_id ^0.11.1)"]
  MLC --> MLKitOcr["MlKitTextRecognitionAdapter<br/>(google_mlkit_text_recognition ^0.13.1)"]
  MLE --> MLKitBar["MlKitBarcodeScannerAdapter<br/>(google_mlkit_barcode_scanning ^0.12.1)"]
  MLG --> HostCare["HostCareTransport / CareRepository<br/>(Authorized Customer Contexts Only)"]
```

## 2. Image / Document Evidence Analysis Sequence

```mermaid
sequenceDiagram
  actor Customer
  participant UI as CustomerCarePage / CareIntelligenceController
  participant Coord as CareIntelligenceCoordinator
  participant Qual as ImageQualityAnalyzer
  participant OCR as MlKitTextRecognitionAdapter
  participant Bar as MlKitBarcodeScannerAdapter
  participant Ent as DomainEntityExtractor
  participant Ctx as CareContextValidationAdapter
  participant Safe as SafetyEscalationDetector

  Customer->>UI: Select screenshot / invoice / label
  UI->>Coord: analyzeImage(scope, bytes/path)
  Coord->>Qual: Check blur, lighting, glare, resolution, corruption
  Qual-->>Coord: Advisory assessment (never blocks submission)
  Coord->>OCR: Lazy Latin + Devanagari recognition
  OCR-->>Coord: Lines + bounding boxes (native confidence kept nullable)
  Coord->>Bar: Lazy barcode scan (GS1 check + block UPI/URL QR)
  Bar-->>Coord: Untrusted barcode candidates
  Coord->>Ent: Parse order/payment/UTR/amount(paise)/dates/batch/expiry
  Ent-->>Coord: Redacted & deduplicated CandidateEntity list
  Coord->>Ctx: Validate against owned customer records (5-tier priority)
  Ctx-->>Coord: Match / Multiple / Conflict / ForeignRejected
  Coord->>Safe: Deterministic P0 safety check (never downgraded by blur)
  Coord-->>UI: Typed CareIntelligenceResult + non-blocking CareUiSuggestions
  UI-->>Customer: Show confirmation chips (zero auto-submit)
```

## 3. Session Switch / Logout Stale-Result Rejection Sequence

```mermaid
sequenceDiagram
  participant Auth as AuthController / TokenVault
  participant Coord as CareIntelligenceCoordinator
  participant Job as In-Flight Analysis Job
  participant Tmp as TempArtifactManager

  Auth->>Coord: bindSession(acc-B, epoch=2) or clearSession(acc-A)
  Coord->>Job: Cancel active token & invalidate epoch
  Coord->>Tmp: Overwrite & delete temp bounded copies
  Coord->>Coord: Clear duplicate SHA-256 cache for acc-A
  Job-->>Coord: Aborts before emitting result -> AnalysisStatus.cancelled
```
