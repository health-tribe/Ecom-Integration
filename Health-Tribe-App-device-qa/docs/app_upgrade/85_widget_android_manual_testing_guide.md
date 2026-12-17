# Phase W2 — Android Manual Testing Guide

**Date:** 2026-12-15  
**APK:** `build/app/outputs/flutter-apk/app-debug.apk` (do not clear app data).

1. **Add Running Widget (`2×2` & `4×2`):** Long-press home screen → Widgets → Health Tribe → **Run Your Way**. Verify Health Tribe green `#05A64B`, yellow kettlebell mascot, white text, yellow progress bar, and resize between `2×2` (`R-S`) and `4×2` (`R-M`).
2. **Add Meal Widget (`2×2` & `4×2`):** Add **KliK Your Meal**. Verify turquoise-to-mint gradient (`#34E8C4` → `#B8F7E8`), blue meal mascot with yellow cap, dark navy text, orange progress bar, zero `km`/running text, and `Log Meal` tap on `4×2` (`M-M`).
3. **Update & Deep-Link Checks:** Log a run or meal offline → confirm widget updates with local progress; tap widget when closed/backgrounded → confirm it opens the matching challenge/camera; log out → confirm personal widget data clears.
