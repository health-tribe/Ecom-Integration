# Existing Analytics & Event Tracking

- **Firebase Analytics (`lib/main.dart:33, 130, 224`):** `FirebaseAnalyticsObserver` is attached to `MaterialApp.navigatorObservers` for automatic screen-view tracking. **No custom `FirebaseAnalytics.logEvent` calls exist in `lib/`.**
- **Firebase Crashlytics (`lib/main.dart:131-135`):** Captures `FlutterError.onError` and `PlatformDispatcher.instance.onError`.
- **Local Performance Tracing:** `PerfLogger` (`lib/core/services/perf_logger.dart`, writes JSON lines to `perf_logs.json`) and `PerfProbe` (`lib/core/utils/perf_probe.dart`, startup milestone markers).
- **Implication:** No existing custom analytics event dispatcher needs deduplication; the standalone engagement package can own its local event bus cleanly.
