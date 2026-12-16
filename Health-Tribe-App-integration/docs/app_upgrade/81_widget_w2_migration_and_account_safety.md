# Phase W2 — Migration, Multi-Instance & Account Safety

**Date:** 2026-12-15

## 1. Backward-Compatible Migration
- `DynamicWidgetSnapshot.fromLegacyJson` seamlessly reads legacy `v1` payloads (`run_your_way_widget_v1`, `klik_meal_widget_v1`) and migrates them to `schemaVersion = 2`.
- `RunYourWayWidget` and `KlikMealWidget` emit both `v2` fields and compatible `v1` keys so existing pinned widgets continue rendering without reinstallation.

## 2. Multi-Instance Support (`appWidgetId`)
- `WidgetInstanceRegistry` stores per-instance `WidgetInstancePreference` (`widget_instance_<appWidgetId>_v2`) with independent `challengeId`, `activityCode`, `widgetFamily`, `periodPreference`, and `ctaAction`.
- `ChallengeProgressWidgetProvider.render` resolves `widget_instance_<widgetId>_v2` first, falling back to legacy `v1` keys. `onDeleted()` cleans up removed `appWidgetId` snapshots.

## 3. Account Isolation & Logout Clearing
- `RunYourWayWidget.setAccount(null)` and `KlikMealWidget.setAccount(null)` increment `_revision`, clear legacy `v1` snapshots, and invoke `WidgetInstanceRegistry.clearAllSnapshots()` so previous-account data never leaks across account switches or logouts.
