# Running Challenge — Design System & Component Audit

**Date:** 2026-12-15  
**Sources:** `lib/core/theme/app_theme.dart`, `lib/features/challenges/presentation/widgets/run_challenge_ui.dart`, `run_route_preview.dart`, `C:\Project\HealthTribe\Figma_Asset_Export\design_tokens.json`

---

## 1. Colour Token Comparison

| Role | Global `AppColors` (`app_theme.dart`) | Running Module (`run_challenge_ui.dart` / `run_route_preview.dart`) | Figma `design_tokens.json` | Alignment Finding |
|---|---|---|---|---|
| **Primary Brand / CTA** | `primary`: `#2D6A4F` (`primaryLight`: `#52B788`) | `runGreen`: `#12D86D` | `Primary Color/300`: `#1CE57A`, `400`: `#14AE5C`, `500`: `#0B6234` | Running uses vibrant `#12D86D` matching Figma Running screens (`11808:2533`–`2557`), distinct from global earthy `#2D6A4F`. |
| **Scaffold / Surface** | `surface`: `#F8F9FA`, `surfaceElevated`: `#FFFFFF` | `runSurface`: `#EDFCEF` | `Neutral/100`: `#FFFFFF`, `Grey20/100`: `#F5F5F5` | Running uses mint-tinted `#EDFCEF` background matching Figma `11808:2533`–`2557`. |
| **Map & Accent Surface** | `cardGreen`: `#D8F3DC` | `runMapColor`: `#D9F5E3`, `_runHeroColor`: `#FFFBDE` | `Quaternary/100`: `#FFF4AE` | `#D9F5E3` and `#FFFBDE` match Figma Running references. |
| **Text Primary / Ink** | `textPrimary`: `#1A1A2E` | `runInk`: `#202321`, `runForest`: `#075632` | `P Black/500`: `#202020`, `Neutral/1000`: `#333333` | High outdoor contrast on `#FFFFFF` and `#EDFCEF`. |
| **Text Secondary / Muted** | `textSecondary`: `#6C757D` | `runMuted`: `#626E67` | `Neutral/700`: `#777777` | Good contrast on `#EDFCEF` and `#FFFFFF`. |
| **Semantic Warning / Error** | `warning`: `#F4A261`, `error`: `#E63946` | Not defined in `run_challenge_ui.dart` | `Yellow/100`: `#FFDB43`, `Red/100`: `#FB3748`, `Red/200`: `#D00416` | Running lacks semantic warning/error card tokens for GPS weak/lost and sync failed states. |
| **Dark Mode** | `darkSurface`: `#121212`, `darkCard`: `#252540` | **Not supported** (hardcoded light colours) | `Color Scheme 1/Background`: `#05050B` | Running screens hardcode `#EDFCEF`, `Colors.white`, `#202321`; dark mode is not implemented. |
| **Membership Tiers** | N/A | N/A | Silver (`#FFFFFF`/`#DDEAE1`), Premium (`#1F1329`/`#E9C76A`), Black (`#291F03`/`#CBC3AF`) | Out of scope for GPS UI; do not mix membership tier gradients into running. |

---

## 2. Typography & Font Families

- **Global `AppTheme`:** `GoogleFonts.plusJakartaSans` (headings) + `GoogleFonts.inter` (body).
- **Figma `design_tokens.json`:** `DM Sans` (`H-1` `68px` .. `H-7` `22px`, `B-1` `18px` .. `B-5` `10px`), `Quicksand` (`Body2 Bold` `12px`), `SF Pro Text` (`17px` iOS system).
- **Running Module (`run_challenge_ui.dart`):** Inherits `AppTheme` (`Inter`) without explicit `DM Sans` override, with sizes `28` (hero summary), `22` (`RunMetric` value), `20` (`RunPage` title / `RunHeading`), `16` (panel heading), `14` (`RunButton`), `13` (body), `12` (`RunMetric` label), `11` (`RunPage` uppercase subtitle).
- **Recommendation:** Do **not** introduce a separate font package or separate design system for Running; keep `AppTheme` typography and refine numeric hierarchy (`tabularFigures` `fontFeatures: [FontFeature.tabularFigures()]`) on live timer/distance/pace values so digits do not jitter on 1s updates.

---

## 3. Spacing, Radius, Shadows & Chrome

- **Radius:** Running consistently uses `BorderRadius.circular(13)` on `RunPanel`, `RunButton`, and `RunRoutePreview` (Figma tokens: `radius/3 = 12`, `radius/4 = 16`).
- **Padding & Spacing:** `RunPage` uses `20 px` horizontal margins (`16 px` inside `RunPanel`, `8 px` between side-by-side metric cards).
- **Shadows:** Flat elevation (`scrolledUnderElevation: 0`, `Material` without drop shadow) — matches Figma Running reference PNGs (`11808:2533`–`2557`) cleanly.
- **Buttons:** `RunButton` uses `minimumSize: Size(0, 52)` (exceeds 48dp accessibility minimum), `runGreen` (`#12D86D`) primary and `Colors.white` secondary.
- **Bottom Navigation:** `RunChallengePage` and `RunTrackingPage` push as full-screen routes above the main bottom navigation bar (`Klik`, `Discover`, `Stories`, `Profile`). On the Discover tab itself (`device_current.png`), the floating bottom navigation bar overlaps the lowest challenge card (`10K Retain Policy`) when scrolled near the bottom.

---

## 4. Reusable Component Inventory

Reuse all existing components below instead of creating parallel UI primitives:
- `RunPage` (`run_challenge_ui.dart`) — Scaffold, AppBar, uppercase subtitle, SafeArea body & bottom CTA slot.
- `RunPanel` (`run_challenge_ui.dart`) — 13px rounded `Material` container (`Colors.white` or `runMapColor` / `runGreen`).
- `RunButton` (`run_challenge_ui.dart`) — 52px full-width primary/secondary `FilledButton`.
- `RunHeading` & `RunMetric` (`run_challenge_ui.dart`) — Metric value + label stack.
- `RunRoutePreview`, `LiveRunMap`, `RunRoutePainter`, `RunRouteCache` (`run_route_preview.dart`) — Cached multi-leg route rendering + `showMapGeography` toggle + iOS `_NativeMap`.
- `LocalChallengeHero` (`challenge_shared_widgets.dart`) — Supports both `.svg` (`SvgPicture.asset`) and raster `.png` hero artwork.
- `UniversalRewardClaimDialog` (`lib/features/rewards/widgets/`) — Reuse only if/when backend reward claim is wired.
