# Figma-to-Flutter Traceability Matrix & Figma MCP Blocker Register

**Audit Date:** 2026-12-18  
**Figma File Key:** `G4mbhkDGnL0x50vlNR5MmI`

## 1. Inspected & Implemented Figma Nodes (Completed Before MCP Restart)

| Figma Area / Node ID | Scope | Implementation Files & Assets | Verification |
|---|---|---|---|
| `12779:6726` | Interactive KliK Circular Wheel Guide | `lib/features/navigation/widgets/klik_circular_guide_overlay.dart`, `klik_insight_page.dart` — order updated to `Run -> Poke -> Gulp -> Ping -> Trek`, dashboard scrim, beside-wheel coachmark, `Back`/`Next`/`Skip`/`Replay`/`Done`, active orb launch | `test/trek_media_and_klik_guide_test.dart` (`PASS`) |
| `12905:6029` | Trek / Hike Character SVG | Exported exact vector to `assets/images/trek_hike_character.svg` (commit `492ac25`) | Loaded in SVG tests & UI |
| `12778:6469`, `12781:7383`, `12778:6771`, `12776:6740`, `12532:7489` | Trek guide placement, wheel spotlight, tip sheet, Trek entry & journey | `KlikActivityDiscoverySheet`, `TrekDiscoveryTipSheet`, `trek_discovery_screen.dart` (golden updated `c3721ef`), `trek_completion_screen.dart` | `test/trek_media_and_klik_guide_test.dart` (`PASS`) |
| `12787:5696` (Inspected screens: `M01`, `M02`, `M05`, `M06`, `M07`, `M08`, `M12`, `W00`) | Club membership graphite/metallic gradients, silver/champagne CTAs & 3D reward assets | `health_tribe_club_page.dart`, `silver_club_profile_screen.dart`, `assets/images/figma/club/` (`silver_watch_3d.png`, `silver_trophy_3d.png`, `trophy_gold.svg`, `badge_check_white.svg`) + `club_ecosystem_service.dart` remote binding | `test/club_ecosystem_config_test.dart`, `test/features/profile/profile_top_bar_silver_badge_test.dart` (`PASS`) |

## 2. BLOCKED Pending Figma MCP Server Reconnection (Un-Inspected Nodes)

Following the runtime server restart, the `figma_figma` MCP server tools are no longer available in this environment. Per strict accuracy rules, **no layout, copy, tokens, or artwork were fabricated** for the remaining un-inspected Figma nodes:

| Continuation Figma Node ID | Requested Screen / Flow | Current Status |
|---|---|---|
| `12776:5657` | Feature Discovery & Guide Nudges root page | **BLOCKED PENDING FIGMA MCP** — must inspect remaining guide nudge frames beyond `12779:6726` / `12778:*` |
| `12781:7631` | New Fitness Activity screen | **BLOCKED PENDING FIGMA MCP** — do not alter existing Fitness screen layout without inspecting Figma node |
| `12891:22778` | Updated Trek/Hike character node (verify parity vs `12905:6029`) | **BLOCKED PENDING FIGMA MCP** |
| `12785:16481` (`M03`, `M04`, `M09`, `M10`, `M11`, `M13`, `M14`) | Remaining Club Membership screens beyond inspected M01/M02/M05/M06/M07/M08/M12 | **BLOCKED PENDING FIGMA MCP** |
| `12803:10812` | Premium Club design reference | **BLOCKED PENDING FIGMA MCP** |
| `12787:6318`, `12787:6360` (`R00–R12`) | Coin Redemption screens (`R00–R12`) | **BLOCKED PENDING FIGMA MCP** |
| `12729:5657` | Product Recommendations & Admin reconciliation | **BLOCKED PENDING FIGMA MCP** (earlier Meal Planning/YAP Start screens under `12729:5657` / `12719:*` were consolidated in Phase 6) |

## 3. Recommended Resume Action Once Figma MCP Is Restored
1. Reconnect the `figma_figma` MCP server and run `get_design_context` / `get_metadata` on the 7 blocked node IDs above.
2. Export any delta SVGs/PNGs (especially `12891:22778`, `R00–R12`, and `12781:7631` icons) into `canonical_repositories/app/assets/images/figma/`.
3. Wire `M03–M04`, `M09–M14`, `R00–R12`, and the `12781:7631` Fitness Activity screen onto the already-live `/api/club/config` + `/api/club/me` + `/api/wallet/*` + HealthSync services.
