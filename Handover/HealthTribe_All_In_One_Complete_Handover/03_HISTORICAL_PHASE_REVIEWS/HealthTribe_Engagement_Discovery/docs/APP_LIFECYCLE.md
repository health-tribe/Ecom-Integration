# Application Lifecycle & Startup

- **Bootstrap (`lib/main.dart:35-125`):**
  1. `PerfProbe.init()`, `WidgetsFlutterBinding.ensureInitialized()`.
  2. Concurrent `Future.wait`: `SharedPreferences.getInstance()`, `SystemChrome.setPreferredOrientations`, `_initFirebaseSafely()`, `HiveService.init()`.
  3. Fresh-install iOS Keychain wipe (`ht_has_run_before`).
  4. `DioClient.instance.init()`.
  5. Unawaited pre-warm of `TokenVault`, `auth_login_expires_at`, `auth_state_cache`.
  6. Unawaited background inits: `PushNotificationService.initialize()`, `DeepLinkService.instance.init()`, `WidgetNavigationCoordinator.initialize()`, `NotificationActionCoordinator.initialize()`, `MealReminderService.instance.initialize().then((_) => replenishRollingWindow())`.
  7. `runApp(const ProviderScope(child: MyApp()))`.
- **Lifecycle Observer:** Both `_MyAppState` (`lib/main.dart:157-181`) and `AuthController` (`lib/features/auth/domain/auth_controller.dart:381-414`) implement `WidgetsBindingObserver`.
  - **Duplicate Resume Work:** Both `_MyAppState.didChangeAppLifecycleState` and `AuthController.handleAppResumed` call `MealReminderService.instance.replenishRollingWindow` on `AppLifecycleState.resumed`.
- **Connectivity:** `PlatformConnectivityMonitor` (`lib/core/network/connectivity_monitor.dart`) via `EventChannel('com.healthtribe.app/connectivity')` and `MethodChannel('com.healthtribe.app/connectivity_check')`.
- **Proposed Engagement Hook Location (Read-Only):**
  - Initialize engagement coordinator inside `ProviderScope` / `AuthSwitchGate` or listen to `authControllerProvider` + `_MyAppState.didChangeAppLifecycleState` (`resumed` / `paused` / `detached`).
