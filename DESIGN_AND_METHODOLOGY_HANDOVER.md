# HEALTH TRIBE — FIGMA, FIGJAM & DEVELOPMENT WORKING METHODOLOGY HANDOVER

**Effective Date:** 2026-12-20 *(Supplements the Canonical Development Baseline in [`memory.md`](./memory.md))*

---

## 1. Verified Figma & FigJam Workspace Directory

- **Figma Team / Plan:** `nirmalapanchole's team` (`team::1299785362263202279`, Pro tier)
- **Master FigJam Architecture & Engineering Index:** https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=40-4098 (`MASTER • Start here`, containing `MASTER NAVIGATION • Engineering directory` `41:114` -> sheets `00`–`14`, plus `H2 granular interaction directory` `87:114`, `64-114` Gap Register, `71-244` Review Findings, `71-398` Test Cases, and `72-114` Work Packages)
- **Primary Figma Product Design File:** https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI
  - Key top-level pages inspected: `Dev Handoff` (`9015:1547`), `NEXT PHASE • Unified Commerce & Logistics` (`12930:6029`), `NEXT PHASE • Feature Discovery & Guide Nudges` (`12776:5657`), `NEXT PHASE • Club Membership & Coin Redemption` (`12785:16481`), `NEXT PHASE • Product Recommendations & Admin` (`12729:5657`), `KliK • Activity & Buddy Journeys — Draft` (`12514:5180`), `Customer Support — Admin Dev Handoff` (`12465:5180`), `Order Screens` (`12243:15171`), `Apple Watch UI | Widgets` (`9896:18387`), `Characters Design` (`5375:2798`), `Design System` (`3826:21044`).

### Resolved Design Node References (Verified Live Inside `G4mbhkDGnL0x50vlNR5MmI`)

| Reference | Resolved Figma URL | Verified Node Type & Name |
|---|---|---|
| Membership Cards / Club Scroll Section *(formerly noted near Feature Discovery & Nudges)* | https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12803-10812 | `Section 1` (`12803:10812`, `8036×5193`) containing `M2 · Membership / Monochrome long scroll` (`12803:7430`) |
| Hiking Character | https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12891-22778 | Frame `hike character 1` (`12891:22778`, `2048×2048`) |
| Health Icon | https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12969-6515 | Frame `Frame` / `Group 7155` (`12969:6515`, `64×76.5`) |
| Hydration Character | https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI?node-id=12964-6514 | Frame `Frame 7155` / `Group 7154` (`12964:6514`, `136×158.5`) |
| Discovery / PDP / Admin Fulfilment Samples | https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI | `CM01/Discovery` (`12257-5433`), `PDP` (`12211-4604`), `CI09` (`12931-6652`) per [`uniware_shiprocket/docs/H2_INTERACTION_CONTRACT_MATRIX.csv`](./uniware_shiprocket/docs/H2_INTERACTION_CONTRACT_MATRIX.csv) |

> **Governance Rule:** Never create duplicate master boards or independent documentation trees. Update existing FigJam sections/nodes and link bidirectionally (`Figma Screen <-> User Journey <-> API Contract <-> Backend Module <-> Admin Control <-> Test Case <-> Identified Gap`). Notice `41:118` (`Current review` card on `coxhDtMBHHY7pvY0rfvIg9`) still displays an earlier Phase 6C/H1 summary — reconcile/update that review banner when the next sprint opens in FigJam.

---

## 2. Four Authoritative Sources of Truth (Reconcile Discrepancies Explicitly)

| Source | Owns | Authority Rule |
|---|---|---|
| **A. Figma Design** | Approved visual UI, mobile/Admin screens, typography, spacing, variants, Lottie/characters, micro-interactions, responsive states | Visual intent — **never assume designed = implemented** |
| **B. FigJam (`coxhDtMBHHY7pvY0rfvIg9`)** | Functional flows, business rules, API sequence diagrams, swimlanes (`Customer App`, `Backend`, `Admin/Ops`, `Shopify/Uniware`, `Shiprocket`, `Payment`, `DB/Workers`), edge cases, error matrices, test specs | Functional & technical intent — **never assume specified = deployed** |
| **C. GitHub Repositories** | Implemented code, mounted FastAPI routes, PostgreSQL migrations/constraints, Admin/Flutter bindings, automated tests | Authoritative implementation (`htt-flutter@5cad837`, `learn-hub@5091211`, `Health-Tribe-App@ee33271`, `Ecom-Integration`) |
| **D. Canonical Handover** | [`memory.md`](./memory.md), [`API_AND_ROUTER_INVENTORY.csv`](./API_AND_ROUTER_INVENTORY.csv) (`1,521` ops / `1,264` paths / `1,258` OpenAPI; UAT `1,513`), verified test counts, `GAP-01..03`, deployment gates | Evidence baseline — report & reconcile any mismatch across A/B/C/D |

---

## 3. Figma Design & Product Guidelines

- **Preserve Design System:** Use approved Health Tribe characters (`Hike`, `Hydration`, `YAP`/`YAM`, `KliK`, `Trek`), Lottie animations, and typography in `Design System` (`3826:21044`) / `Characters Design` (`5375:2798`). Never redesign unrelated screens or substitute placeholders when approved assets exist.
- **10-Step Design Update Workflow:** (1) Locate existing + downstream screens -> (2) Read FigJam journey -> (3) Inspect Flutter/Admin implementation -> (4) Reconcile diff -> (5) Update existing screen/component -> (6) Specify entry/exit/timing/gesture/interruption transitions -> (7) Check dependencies -> (8) Validate empty, loading, error, permission-denied, offline, small-screen, overflow, touch targets, a11y, and success states -> (9) Link to FigJam spec -> (10) Record exact Figma file + node IDs.
- **Tracked Product Directions (Reconcile Against Current Code Before Treating as Pending):**
  - **Main Nav:** `1. Klik`, `2. Discover`, `3. Media`, `4. Notifications`, `5. User Profile`
  - **Notifications & Ping:** Centralized notifications (`unread`, Buddy Accept/Decline, Tribe invites, Pings, Challenges, Orders); customer-facing `Ping` terminology (`2s` envelope Lottie open -> stacked unseen cards -> `Yes` / `Can't make it` -> return Ping / swipe dismiss / history / loop guard).
  - **My Tribe:** Floating character expands on entry and collapses to character circle after `10s` inactivity without overlapping Ping/nav.
  - **AI Consent Copy (Approved Customer Text):**
    > **Enable AI insights**  
    > Allow Health Tribe to securely process your selected meal photos and nutrition queries. You can manage or withdraw this permission anytime. *(+ `Learn more` privacy link; keep AI terminology neutral in customer copy while retaining provider details in technical docs.)*

---

## 4. FigJam Documentation & Visual Presentation Standard

Every major module entry linked from `coxhDtMBHHY7pvY0rfvIg9` maintains:
- **A–J Required Blocks:** Overview -> User/Admin Journeys -> System Flow (synchronous vs async/webhooks/DB/jobs/manual ops, both success + failure paths) -> API Contracts (`API_AND_ROUTER_INVENTORY.csv`) -> Business Rules & State Transitions -> Admin Controls (RBAC, maker-checker, draft/publish, audit logs, manual exceptions) -> Edge Cases & Error Matrices -> Mapped Test Cases (`Positive`, `Negative`, `Boundary`, `Security`, `Concurrency/Idempotency`, `Rollback/Recovery`, `Backward Compatibility`) -> Development Tracker -> Review Findings.
- **Core E-Commerce & App Domains Covered:** Product & Catalogue, Multi-Source Inventory & ATP (`Internal`, `Brand`, `Shopify`, `Uniware` with explicit SoT ownership), End-to-End Order/Fulfilment/Shiprocket/Cancel/Return/Refund flows, Customer Support (`189` endpoints), Auth/Consent/Account Lifecycle, KliK/Nutrition, Health/Running/Trek/Widgets, UCGE Challenges/XP/Gold/Silver/Club, Social/Moderation, Discover/Media, and Admin Config/Governance.

---

## 5. Team Roles, Phases A–G & Strict Validation Rules

- **Roles:** Founder (product intent, UX/business approvals, irreversible releases) -> ChatGPT / Review Agent (specs, architecture, independent verification, corrective prompts) -> Coding Agents (Antigravity / OpenCode / Cline inside canonical repos on coordinated files) -> Human Dev Team (feature ownership on existing branches `local-testing`, `local_testing`, `aws-production-migration`, `main`).
- **7-Phase Execution Cycle:** `Phase A Requirement & Design` -> `Phase B Code Audit` -> `Phase C Plan` -> `Phase D Implementation` -> `Phase E Validation` -> `Phase F Independent Review` -> `Phase G Release & Handover`.
- **Non-Negotiable Validation Principles:**
  - `Designed != Implemented != Mounted != Working != E2E Tested != UAT Verified != Production Verified != Feature Flag Enabled`.
  - Use exact status labels only: `DESIGN APPROVED`, `PLANNED`, `IN DEVELOPMENT`, `IMPLEMENTED`, `LOCAL VERIFIED`, `UAT VERIFIED`, `PRODUCTION VERIFIED`, `FEATURE GATED`, `READY WITH LIMITATIONS`, `BLOCKED`.
  - Never report skipped tests as passed, mask env failures, or weaken assertions to force green builds.
  - Before starting any next task: read [`memory.md`](./memory.md) + component `memory.md`, inspect current GitHub code (`local-testing`, `local_testing`, `aws-production-migration`, `main`), resolve existing Figma/FigJam nodes, check [`DEVELOPMENT_BACKLOG.md`](./DEVELOPMENT_BACKLOG.md), and prepare a focused plan for approval.
