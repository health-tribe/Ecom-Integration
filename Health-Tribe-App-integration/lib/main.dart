import 'dart:async';
import 'dart:ui';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/push_notification_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/splash_screen.dart';

import 'package:health_tribe_app/core/services/deep_link_service.dart';
import 'package:health_tribe_app/core/services/meal_reminder_service.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_coordinator.dart';
import 'package:health_tribe_app/core/services/nutrition_widget_service.dart';
import 'package:health_tribe_app/core/services/widget_navigation_coordinator.dart';
import 'package:health_tribe_app/core/services/notification_action_coordinator.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/gps_manual_test_screen.dart';
import 'package:health_tribe_app/features/challenges/providers/running_sync_coordinator.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/storage/secure_store.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';

import 'package:health_tribe_app/core/utils/perf_probe.dart';
import 'package:health_tribe_app/core/widgets/custom_update_dialog.dart';
import 'package:upgrader/upgrader.dart';

FirebaseAnalytics? _analytics;

Future<void> main() async {
  PerfProbe.init();
  WidgetsFlutterBinding.ensureInitialized();
  PerfProbe.installFrameTimings();
  PerfProbe.markOnce('binding_ready');

  // Run independent startup initializations concurrently before runApp.
  PerfProbe.markOnce('pre_runapp_init_start');
  SharedPreferences? prefs;
  await Future.wait([
    () async {
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (e) {
        debugPrint('SharedPreferences init failed: $e');
      }
    }(),
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]),
    _initFirebaseSafely(),
    HiveService.init(),
  ]);

  // On iOS, Keychain data persists across app uninstalls.
  // Check if this is a fresh install and clear any stale Keychain items.
  bool isReturningInstall = false;
  try {
    if (prefs != null && prefs!.getBool('ht_has_run_before') != true) {
      await SecureStore.instance.wipe();
      await prefs!.setBool('ht_has_run_before', true);
    } else if (prefs != null) {
      isReturningInstall = true;
    }
  } catch (e) {
    debugPrint('First run clean-up check ignored or failed: $e');
  }

  if (kGpsTestMode) {
    runApp(
      ProviderScope(
        overrides: [
          runningRepositoryProvider.overrideWithValue(
            createSimulatedOfflineRunningRepository(),
          ),
        ],
        child: const MyApp(),
      ),
    );
    return;
  }

  DioClient.instance.init();

  // Pre-warm SecureStore reads for returning users without blocking runApp().
  if (isReturningInstall) {
    PerfProbe.markOnce('secure_prewarm_start');
    unawaited(TokenVault.instance.read().whenComplete(() {
      PerfProbe.markOnce('secure_prewarm_done');
    }));
    unawaited(SecureStore.instance.read('auth_login_expires_at'));
    unawaited(SecureStore.instance.read('auth_state_cache'));
  }

  // Initialize push notifications and deep linking in the background.
  unawaited(PushNotificationService.initialize());
  unawaited(DeepLinkService.instance.init());

  // Initialize Home Screen Widget listener & state
  WidgetNavigationCoordinator.initialize();
  NotificationActionCoordinator.initialize();
  unawaited(ApiService.userId.then((uid) {
    NutritionWidgetService.initializeWithAuthState(authenticatedAccountId: uid);
    if (uid != null && uid.isNotEmpty) {
      WidgetNavigationCoordinator.setAuthState(isAuthenticated: true);
      NotificationActionCoordinator.setAuthState(isAuthenticated: true, accountId: uid);
    }
  }));

  // Initialize local meal reminders & replenish rolling window
  unawaited(MealReminderService.instance.initialize().then((_) {
    MealReminderService.instance.replenishRollingWindow();
  }));
  // Non-blocking startup init for gated engagement module (disabled by default)
  unawaited(EngagementCoordinator.instance.initializeAsync());

  PerfProbe.markOnce('run_app');
  WidgetsBinding.instance.addPostFrameCallback((_) {
    PerfProbe.markOnce('first_flutter_frame');
  });
  runApp(const ProviderScope(child: MyApp()));
}

Future<void> _initFirebaseSafely() async {
  try {
    await Firebase.initializeApp();
    _analytics = FirebaseAnalytics.instance;
    FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
    PlatformDispatcher.instance.onError = (error, stack) {
      FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
      return true;
    };
  } catch (e) {
    FlutterError.onError = FlutterError.presentError;
    PlatformDispatcher.instance.onError = (error, stack) {
      debugPrint('[PlatformDispatcher Error] $error');
      return true;
    };
    debugPrint('Firebase init deferred (no native config found). Operating in local mode.');
  }
}

final RouteObserver<ModalRoute> routeObserver = RouteObserver<ModalRoute>();
final GlobalKey<NavigatorState> navigatorKey = WidgetNavigationCoordinator.navigatorKey;

class MyApp extends StatefulWidget {
  const MyApp({super.key});


  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(EngagementCoordinator.instance.onAppLifecycleChanged(state));
    if (state == AppLifecycleState.resumed) {
      unawaited(MealReminderService.instance.replenishRollingWindow(force: false));
      if (mounted) {
        ProviderScope.containerOf(
          context,
          listen: false,
        ).read(runningSyncCoordinatorProvider).onAppResumed();
      }
    }
  }





  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetNavigationCoordinator.setNavigationReady();
      NotificationActionCoordinator.setNavigationReady();
    });

    return MaterialApp(
      navigatorKey: WidgetNavigationCoordinator.navigatorKey,
      debugShowCheckedModeBanner: false,
      title: "Health Tribe",
      theme: ThemeData(primaryColor: Colors.white),
      scrollBehavior: const AppScrollBehavior(),
      builder: (context, child) {
        // Respect Dynamic Type but cap the extremes so layouts survive.
        final mq = MediaQuery.of(context);
        final scale = mq.textScaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.6);
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark.copyWith(
            statusBarColor: Colors.transparent,
          ),
          child: MediaQuery(
            data: mq.copyWith(textScaler: scale),
            child: child!,
          ),
        );
      },
      home: kGpsTestMode
          ? const GpsManualTestScreen()
          : HealthTribeUpgradeGate(
              upgrader: Upgrader(
                durationUntilAlertAgain: const Duration(days: 1),
              ),
              child: const AuthSwitchGate(),
            ),
      navigatorObservers: [
        routeObserver,
        if (_analytics != null) FirebaseAnalyticsObserver(analytics: _analytics!),
      ],
    );
  }
}

class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}
