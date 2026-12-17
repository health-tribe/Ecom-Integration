# Health Tribe — Phase 9A `DiscoverPage` Raster Bottleneck Report

## 1. Root Cause Isolation

In Phase 9, UI-thread frame times on `DiscoverPage` were already well within the 60 Hz (`16.67 ms`) budget (`0.58–1.54 ms` p50), while the Impeller Vulkan raster thread averaged `17.28–22.70 ms` p50 (`23.53–25.42 ms` p90, `40–60` missed frames per 60-frame batch) during sustained scrolling on `24116RNC1I`.

Inspection of [discover_challenge_card.dart](../../../../lib/features/challenges/presentation/widgets/discover_challenge_card.dart) identified two raster-only contributors:
1. **Redundant `ClipRRect` Offscreen Layer:** Both `_buildHorizontalCard` and `_buildVerticalCard` wrapped `Material(color: Colors.transparent)` inside `ClipRRect(borderRadius: ...)` inside a `Container(decoration: BoxDecoration(borderRadius: ...))`, forcing Impeller to clip the entire card subtree on every scroll frame.
2. **Unbounded Image Decoding:** `Image.asset` and `Image.network` in `_buildRightMedia()` and `_buildBottomMedia()` lacked `cacheWidth` bounds, decoding full-resolution bitmaps into GPU textures on a 2.0x DPR device.

## 2. Implemented Corrections (Visual Design Preserved)

- Replaced `Container(BoxDecoration) + ClipRRect + Material(transparent)` with `Material(color: cardBg, borderRadius: ..., clipBehavior: Clip.antiAlias)` in both horizontal and vertical cards — preserving identical rounded corners, background colors, badge overhang clipping, and `InkWell` ripple.
- Added `cacheWidth: 320` on `Image.asset` and `Image.network` in `_buildRightMedia()` and `_buildBottomMedia()`.

## 3. Measured Before-and-After Raster Results (60 Hz / `16.67 ms` Budget)

| Scroll / Interaction Phase | Phase 9 Raster p50 / p90 (ms) | Phase 9A Raster p50 / p90 (ms) | Phase 9A `raster_missed16` (per 60 frames) |
| :--- | :---: | :---: | :---: |
| Sustained Scroll (Batches 3–7) | `19.38–22.70` / `23.53–24.17` | **`9.75–10.90` / `12.72–15.45`** | **`0–1`** (was `51–60`) |
| Filter & Tab Switching (Batches 9–12) | `8.12–9.78` / `10.95–17.39` | **`4.99–8.15` / `6.09–10.95`** | **`0–5`** |
| Initial Scroll / Transition (Batches 1–2, 8) | `17.28` / `25.42` | `11.24–16.59` / `20.46–22.51` | `18–27` (image decode/upload) |
