import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/meal_reminder_settings.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/meal_timing_service.dart';
import 'notification_action_coordinator.dart';

/// Service for managing local meal reminders for Health Tribe.
///
/// Features:
/// - 7-day rolling window of inexact meal reminders (Breakfast, Lunch, Dinner).
/// - Persistent image support in ApplicationSupport directory for Big Picture and iOS attachments.
/// - Explicit action buttons:
///   - `snap_meal`: opens camera
///   - `voice_log`: opens voice logging
///   - `open_meal_logger`: opens meal logging chooser
///   - `skip_reminder`: dismisses reminder without recording
/// - Dynamic schedule reconciliation against already logged meals.
/// - Auto-cancellation of matching meal reminder upon meal log.
class MealReminderService {
  MealReminderService._();
  static final MealReminderService instance = MealReminderService._();

  static const String _prefSettingsKey = 'ht_meal_reminder_settings_v2';
  static const String _channelId = 'health_tribe_meal_reminders';
  static const String _channelName = 'Meal Reminders';
  static const String _channelDesc =
      'Timely reminders to photograph or speak your breakfast, lunch, and dinner.';

  // Canonical Action IDs
  static const String actionSnapMeal = NotificationActionCoordinator.actionSnapMeal;
  static const String actionVoiceLog = NotificationActionCoordinator.actionVoiceLog;
  static const String actionOpenMealLogger = NotificationActionCoordinator.actionOpenMealLogger;
  static const String actionSkipReminder = NotificationActionCoordinator.actionSkipReminder;

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  bool _isInitialized = false;
  MealReminderSettings? _cachedSettings;
  Completer<void>? _rebuildLock;
  DateTime? _lastReplenishedAt;
  final Map<NutritionMealType, String?> _artworkPaths = {};
  final Map<int, String> _scheduledSignatures = {};

  Future<String> _getScopedSettingsKey() async {
    final uid = await ApiService.userId;
    if (uid != null && uid.isNotEmpty) {
      return '${_prefSettingsKey}_$uid';
    }
    return _prefSettingsKey;
  }

  Future<String> _getSkipStorageKey(DateTime date, NutritionMealType mealType) async {
    final uid = await ApiService.userId;
    final account = (uid != null && uid.isNotEmpty) ? uid : 'default';
    final dStr = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return 'ht_skipped_reminder:$account:$dStr:${mealType.apiValue}';
  }

  /// Mark a specific meal occurrence as skipped so schedule rebuilds will not recreate it
  Future<void> markMealSkipped(DateTime date, NutritionMealType mealType) async {
    try {
      final key = await _getSkipStorageKey(date, mealType);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, true);
      await cancelReminderForMeal(date, mealType);
      debugPrint('[MealReminderService] Marked $mealType on $date as skipped.');
    } catch (e) {
      debugPrint('[MealReminderService] Error marking meal as skipped: $e');
    }
  }

  /// Check if a specific meal occurrence was marked skipped
  Future<bool> isMealSkipped(DateTime date, NutritionMealType mealType) async {
    try {
      final key = await _getSkipStorageKey(date, mealType);
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(key) == true;
    } catch (_) {
      return false;
    }
  }

  /// Called after diary entries are saved, edited, or deleted to reconcile timing
  Future<void> onDiaryUpdated(DateTime date, Map<NutritionMealType, List<NutritionDiaryEntry>> meals) async {
    try {
      unawaited(replenishRollingWindow());
    } catch (e) {
      debugPrint('[MealReminderService] onDiaryUpdated error: $e');
    }
  }

  /// Initialize notification plugin, channels, categories, and timezones
  Future<void> initialize() async {
    if (_isInitialized) return;

    try {
      tz.initializeTimeZones();
      // Configure local timezone location
      try {
        final now = DateTime.now();
        final localOffset = now.timeZoneOffset;
        for (final loc in tz.timeZoneDatabase.locations.values) {
          if (loc.currentTimeZone.offset == localOffset) {
            tz.setLocalLocation(loc);
            break;
          }
        }
      } catch (_) {
        tz.setLocalLocation(tz.getLocation('UTC'));
      }

      // Android setup
      const androidInit = AndroidInitializationSettings('ic_stat_healthtribe');

      // iOS setup with explicit foreground/background actions
      final iosActions = <DarwinNotificationAction>[
        DarwinNotificationAction.plain(
          actionSnapMeal,
          'Snap meal',
          options: <DarwinNotificationActionOption>{
            DarwinNotificationActionOption.foreground,
          },
        ),
        DarwinNotificationAction.plain(
          actionVoiceLog,
          'Voice log',
          options: <DarwinNotificationActionOption>{
            DarwinNotificationActionOption.foreground,
          },
        ),
        DarwinNotificationAction.plain(
          actionSkipReminder,
          'Skip',
          options: const <DarwinNotificationActionOption>{},
        ),
      ];

      final darwinInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
        notificationCategories: [
          DarwinNotificationCategory(
            'meal_reminder_category',
            actions: iosActions,
            options: <DarwinNotificationCategoryOption>{
              DarwinNotificationCategoryOption.customDismissAction,
            },
          ),
        ],
      );

      final initSettings = InitializationSettings(
        android: androidInit,
        iOS: darwinInit,
      );

      await _notificationsPlugin.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: _onNotificationResponse,
      );

      // Create Android Notification Channel & Request runtime permissions proactively
      if (!kIsWeb && Platform.isAndroid) {
        const androidChannel = AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: _channelDesc,
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        );

        final androidImplementation = _notificationsPlugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        await androidImplementation?.createNotificationChannel(androidChannel);
        await androidImplementation?.requestNotificationsPermission();
      } else if (!kIsWeb && Platform.isIOS) {
        final iosImplementation = _notificationsPlugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>();
        await iosImplementation?.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
      }

      // Pre-extract persistent reminder images to ApplicationSupport once
      await _ensurePersistentArtworkReady();

      _isInitialized = true;
    } catch (e) {
      debugPrint('[MealReminderService] Initialization error: $e');
    }
  }

  /// Ensure 2:1 reminder artwork exists in persistent Application Support directory
  Future<void> _ensurePersistentArtworkReady() async {
    await Future.wait([
      for (final meal in [
        NutritionMealType.breakfast,
        NutritionMealType.lunch,
        NutritionMealType.dinner,
      ])
        _resolveOrCopyReminderImage(meal),
    ]);
  }

  /// Copies bundled asset into durable ApplicationSupport storage
  Future<String?> _resolveOrCopyReminderImage(NutritionMealType mealType) async {
    final cached = _artworkPaths[mealType];
    if (cached != null && File(cached).existsSync()) {
      return cached;
    }
    try {
      final dir = await getApplicationSupportDirectory();
      final reminderDir = Directory(p.join(dir.path, 'reminder-images', 'v1'));
      if (!reminderDir.existsSync()) {
        reminderDir.createSync(recursive: true);
      }

      final filename = switch (mealType) {
        NutritionMealType.breakfast => 'breakfast-reminder.jpg',
        NutritionMealType.lunch => 'lunch-reminder.jpg',
        NutritionMealType.dinner => 'dinner-reminder.jpg',
        NutritionMealType.snacks => 'lunch-reminder.jpg',
      };

      final targetFile = File(p.join(reminderDir.path, filename));
      if (!targetFile.existsSync() || targetFile.lengthSync() == 0) {
        final assetData =
            await rootBundle.load('assets/images/reminders/$filename');
        await targetFile.writeAsBytes(
          assetData.buffer.asUint8List(
            assetData.offsetInBytes,
            assetData.lengthInBytes,
          ),
          flush: true,
        );
      }

      _artworkPaths[mealType] = targetFile.path;
      return targetFile.path;
    } catch (e) {
      debugPrint('[MealReminderService] Failed to copy persistent image: $e');
      return null;
    }
  }

  /// Forward notification responses to the unified coordinator
  void _onNotificationResponse(NotificationResponse response) {
    NotificationActionCoordinator.handleLocalNotificationResponse(response);
  }

  /// Load persisted reminder settings (account-scoped)
  Future<MealReminderSettings> getSettings() async {
    if (_cachedSettings != null) return _cachedSettings!;
    try {
      final key = await _getScopedSettingsKey();
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(key);
      if (str != null && str.isNotEmpty) {
        _cachedSettings =
            MealReminderSettings.fromJson(jsonDecode(str) as Map<String, dynamic>);
        return _cachedSettings!;
      }
    } catch (e) {
      debugPrint('[MealReminderService] Error reading settings: $e');
    }

    _cachedSettings = MealReminderSettings.defaults();
    return _cachedSettings!;
  }

  /// Update settings and replenish the rolling 7-day window
  Future<void> updateSettings(MealReminderSettings settings) async {
    _cachedSettings = settings;
    try {
      final key = await _getScopedSettingsKey();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(settings.toJson()));
    } catch (e) {
      debugPrint('[MealReminderService] Error saving settings: $e');
    }

    await replenishRollingWindow();
  }

  /// Replenish rolling 7-day window of scheduled inexact reminders.
  /// Reconciles against already logged meals, persisted skips, and adaptive history.
  /// Serialized so overlapping calls cannot conflict.
  Future<void> replenishRollingWindow({bool force = true}) async {
    if (!force &&
        _lastReplenishedAt != null &&
        DateTime.now().difference(_lastReplenishedAt!) < const Duration(seconds: 60)) {
      return;
    }
    // Wait for in-flight rebuild if another is running
    while (_rebuildLock != null) {
      try {
        await _rebuildLock!.future;
      } catch (_) {}
    }

    final lock = Completer<void>();
    _rebuildLock = lock;

    try {
      await _doReplenishRollingWindow();
      _lastReplenishedAt = DateTime.now();
    } finally {
      if (_rebuildLock == lock) {
        _rebuildLock = null;
      }
      if (!lock.isCompleted) {
        lock.complete();
      }
    }
  }

  Future<void> _doReplenishRollingWindow() async {
    await initialize();
    var settings = await getSettings();

    // If master switch disabled, cancel all reminders
    if (!settings.masterEnabled) {
      await cancelAllLocalReminders();
      return;
    }

    // Calculate adaptive timings using a single batched 14-day history read
    final isFixed = settings.mode == MealReminderMode.fixed;
    final now = DateTime.now();
    final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final prefetchedHistory = isFixed
        ? null
        : await MealTimingService.instance.loadHistoryWindow();

    final breakfastTiming = await MealTimingService.instance.calculateMealTiming(
      mealType: NutritionMealType.breakfast,
      fallbackTime: settings.breakfastFallbackTime,
      currentEffectiveTime: settings.effectiveBreakfastTime,
      lastAdjustmentDate: settings.lastAdjustmentDate,
      isFixedMode: isFixed,
      prefetchedHistory: prefetchedHistory,
    );

    final lunchTiming = await MealTimingService.instance.calculateMealTiming(
      mealType: NutritionMealType.lunch,
      fallbackTime: settings.lunchFallbackTime,
      currentEffectiveTime: settings.effectiveLunchTime,
      lastAdjustmentDate: settings.lastAdjustmentDate,
      isFixedMode: isFixed,
      prefetchedHistory: prefetchedHistory,
    );

    final dinnerTiming = await MealTimingService.instance.calculateMealTiming(
      mealType: NutritionMealType.dinner,
      fallbackTime: settings.dinnerFallbackTime,
      currentEffectiveTime: settings.effectiveDinnerTime,
      lastAdjustmentDate: settings.lastAdjustmentDate,
      isFixedMode: isFixed,
      prefetchedHistory: prefetchedHistory,
    );

    // Persist learned & effective times
    settings = settings.copyWith(
      learnedBreakfastHour: breakfastTiming.learnedTime?.hour,
      learnedBreakfastMinute: breakfastTiming.learnedTime?.minute,
      effectiveBreakfastHour: breakfastTiming.effectiveTime.hour,
      effectiveBreakfastMinute: breakfastTiming.effectiveTime.minute,
      learnedLunchHour: lunchTiming.learnedTime?.hour,
      learnedLunchMinute: lunchTiming.learnedTime?.minute,
      effectiveLunchHour: lunchTiming.effectiveTime.hour,
      effectiveLunchMinute: lunchTiming.effectiveTime.minute,
      learnedDinnerHour: dinnerTiming.learnedTime?.hour,
      learnedDinnerMinute: dinnerTiming.learnedTime?.minute,
      effectiveDinnerHour: dinnerTiming.effectiveTime.hour,
      effectiveDinnerMinute: dinnerTiming.effectiveTime.minute,
      lastAdjustmentDate: todayStr,
    );
    _cachedSettings = settings;
    try {
      final key = await _getScopedSettingsKey();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(settings.toJson()));
    } catch (_) {}

    // Pre-fetch 7-day rolling window diaries & pending notification IDs once
    final rollingDates = List<DateTime>.generate(7, (dayOffset) {
      final targetDate = now.add(Duration(days: dayOffset));
      return DateTime(targetDate.year, targetDate.month, targetDate.day);
    });
    final rollingDiariesFuture = Future.wait(
      rollingDates.map((d) => NutritionLocalStore.getDiary(d)),
    );
    final pendingFuture = _notificationsPlugin
        .pendingNotificationRequests()
        .then((reqs) => reqs.map((r) => r.id).toSet())
        .catchError((_) => <int>{});
    final prefsFuture = SharedPreferences.getInstance();
    final uidFuture = ApiService.userId;

    final rollingDiaries = await rollingDiariesFuture;
    final pendingIds = await pendingFuture;
    final prefs = await prefsFuture;
    final uid = await uidFuture;
    final account = (uid != null && uid.isNotEmpty) ? uid : 'default';

    // Schedule rolling 7 days (day 0 = today, through day 6)
    for (int dayOffset = 0; dayOffset < 7; dayOffset++) {
      final dateOnly = rollingDates[dayOffset];
      final diary = rollingDiaries[dayOffset];

      // 1. Breakfast
      if (settings.breakfastEnabled) {
        await _scheduleMealReminderIfPending(
          date: dateOnly,
          hour: settings.effectiveBreakfastTime.hour,
          minute: settings.effectiveBreakfastTime.minute,
          mealType: NutritionMealType.breakfast,
          title: 'Snap your breakfast',
          body:
              'Time for breakfast! Snap or speak your meal to maintain your nutrition streak.',
          prefetchedDiary: diary,
          pendingIds: pendingIds,
          prefs: prefs,
          account: account,
        );
      }

      // 2. Lunch
      if (settings.lunchEnabled) {
        await _scheduleMealReminderIfPending(
          date: dateOnly,
          hour: settings.effectiveLunchTime.hour,
          minute: settings.effectiveLunchTime.minute,
          mealType: NutritionMealType.lunch,
          title: 'Snap your lunch',
          body:
              'Ready for lunch? Take a moment to log your meal with Health Tribe.',
          prefetchedDiary: diary,
          pendingIds: pendingIds,
          prefs: prefs,
          account: account,
        );
      }

      // 3. Dinner
      if (settings.dinnerEnabled) {
        await _scheduleMealReminderIfPending(
          date: dateOnly,
          hour: settings.effectiveDinnerTime.hour,
          minute: settings.effectiveDinnerTime.minute,
          mealType: NutritionMealType.dinner,
          title: 'Snap your dinner',
          body:
              'Time for dinner! Keep your goals on track by recording what you eat.',
          prefetchedDiary: diary,
          pendingIds: pendingIds,
          prefs: prefs,
          account: account,
        );
      }
    }
  }

  Future<void> _scheduleMealReminderIfPending({
    required DateTime date,
    required int hour,
    required int minute,
    required NutritionMealType mealType,
    required String title,
    required String body,
    Map<NutritionMealType, List<NutritionDiaryEntry>>? prefetchedDiary,
    Set<int>? pendingIds,
    SharedPreferences? prefs,
    String? account,
  }) async {
    final scheduleTime = DateTime(date.year, date.month, date.day, hour, minute);
    if (!scheduleTime.isAfter(DateTime.now())) {
      return; // Already past (e.g. 4 PM user joining ignores 8:30 AM breakfast and 2:00 PM lunch today)
    }

    // 1. Persisted skip check: check if this occurrence was skipped by the user
    if (prefs != null && account != null) {
      final dStr = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      if (prefs.getBool('ht_skipped_reminder:$account:$dStr:${mealType.apiValue}') == true) {
        return;
      }
    } else if (await isMealSkipped(date, mealType)) {
      return; // Skipped occurrence
    }

    // 2. Reconciliation check: check if meal is already logged for this date
    final diary = prefetchedDiary ?? await NutritionLocalStore.getDiary(date);
    if ((diary[mealType] ?? []).isNotEmpty) {
      return; // Meal already logged
    }

    final id = computeReminderId(date, mealType);
    final signature = '$hour:$minute:$title';
    if (pendingIds != null &&
        pendingIds.contains(id) &&
        _scheduledSignatures[id] == signature) {
      return; // Already scheduled at the exact same time
    }
    final tzScheduleTime = tz.TZDateTime.from(scheduleTime, tz.local);

    final payload = jsonEncode({
      'action': actionOpenMealLogger,
      'mealType': mealType.name,
      'date':
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
    });

    // Resolve persistent 2:1 image
    final imagePath = await _resolveOrCopyReminderImage(mealType);

    final hasValidImage = imagePath != null && File(imagePath).existsSync();

    // Configure Android Style (BigPicture if image exists, BigText as fallback)
    StyleInformation styleInformation;
    if (hasValidImage) {
      styleInformation = BigPictureStyleInformation(
        FilePathAndroidBitmap(imagePath),
        contentTitle: title,
        summaryText: 'Health Tribe',
        hideExpandedLargeIcon: true,
      );
    } else {
      styleInformation = BigTextStyleInformation(
        body,
        contentTitle: title,
        summaryText: 'Health Tribe',
      );
    }

    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: Importance.high,
      priority: Priority.high,
      icon: 'ic_stat_healthtribe',
      color: const Color(0xFF14AE5C),
      largeIcon: hasValidImage ? FilePathAndroidBitmap(imagePath) : null,
      styleInformation: styleInformation,
      actions: <AndroidNotificationAction>[
        const AndroidNotificationAction(
          actionSnapMeal,
          'Snap meal',
          icon: DrawableResourceAndroidBitmap('shutter'),
          showsUserInterface: true,
        ),
        const AndroidNotificationAction(
          actionVoiceLog,
          'Voice log',
          icon: DrawableResourceAndroidBitmap('ic_widget_mic'),
          showsUserInterface: true,
        ),
        const AndroidNotificationAction(
          actionSkipReminder,
          'Skip',
          showsUserInterface: false,
          cancelNotification: true,
        ),
      ],
    );

    final darwinDetails = DarwinNotificationDetails(
      categoryIdentifier: 'meal_reminder_category',
      subtitle: 'Health Tribe',
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      attachments: (imagePath != null && File(imagePath).existsSync())
          ? [DarwinNotificationAttachment(imagePath)]
          : null,
    );

    final details = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
    );

    // Inexact scheduling by default per Android guidelines
    await _notificationsPlugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: tzScheduleTime,
      notificationDetails: details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload,
    );
    _scheduledSignatures[id] = signature;
  }

  /// Deterministic ID generator per day and meal type
  static int computeReminderId(DateTime date, NutritionMealType mealType) {
    final mealIndex = switch (mealType) {
      NutritionMealType.breakfast => 1,
      NutritionMealType.lunch => 2,
      NutritionMealType.dinner => 3,
      NutritionMealType.snacks => 4,
    };
    return (date.month * 100 + date.day) * 10 + mealIndex;
  }

  /// Cancel matching reminder after a meal is successfully saved
  Future<void> cancelReminderForMeal(
    DateTime date,
    NutritionMealType mealType,
  ) async {
    try {
      final id = computeReminderId(date, mealType);
      _scheduledSignatures.remove(id);
      await _notificationsPlugin.cancel(id: id);
      debugPrint('[MealReminderService] Cancelled reminder id=$id for $mealType on $date');
    } catch (e) {
      debugPrint('[MealReminderService] Error cancelling reminder: $e');
    }
  }

  /// Cancel all meal reminders for account (e.g. on user logout)
  Future<void> cancelAllLocalReminders() async {
    try {
      final now = DateTime.now();
      _scheduledSignatures.clear();
      for (int dayOffset = -1; dayOffset < 8; dayOffset++) {
        final d = now.add(Duration(days: dayOffset));
        for (final meal in NutritionMealType.values) {
          await _notificationsPlugin.cancel(id: computeReminderId(d, meal));
        }
      }
      debugPrint('[MealReminderService] Cancelled all rolling meal reminders for account.');
    } catch (e) {
      debugPrint('[MealReminderService] Error cancelling reminders: $e');
    }
  }

  /// Check current notification permission status
  Future<PermissionStatus> checkPermissionStatus() async {
    return await Permission.notification.status;
  }

  /// Request notification permission
  Future<PermissionStatus> requestPermission() async {
    return await Permission.notification.request();
  }

  /// Triggers an immediate or scheduled test reminder so developers & QA can verify delivery,
  /// 2:1 BigPicture artwork, and action buttons without waiting for schedule times.
  Future<bool> triggerTestReminder({
    NutritionMealType mealType = NutritionMealType.lunch,
    bool immediate = true,
  }) async {
    try {
      await initialize();

      final now = DateTime.now();
      final title = switch (mealType) {
        NutritionMealType.breakfast => 'Snap your breakfast',
        NutritionMealType.lunch => 'Snap your lunch',
        NutritionMealType.dinner => 'Snap your dinner',
        NutritionMealType.snacks => 'Snap your snack',
      };
      const body = 'Test reminder delivered! Tap Snap meal or Voice log to test direct routing.';

      final payload = jsonEncode({
        'action': actionOpenMealLogger,
        'mealType': mealType.name,
        'date':
            '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
      });

      // Resolve 2:1 image
      final imagePath = await _resolveOrCopyReminderImage(mealType);

      final hasValidImage = imagePath != null && File(imagePath).existsSync();

      StyleInformation styleInformation;
      if (hasValidImage) {
        styleInformation = BigPictureStyleInformation(
          FilePathAndroidBitmap(imagePath),
          contentTitle: title,
          summaryText: 'Health Tribe',
          hideExpandedLargeIcon: true,
        );
      } else {
        styleInformation = BigTextStyleInformation(
          body,
          contentTitle: title,
          summaryText: 'Health Tribe Test',
        );
      }

      final androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.max,
        priority: Priority.high,
        icon: 'ic_stat_healthtribe',
        color: const Color(0xFF14AE5C),
        largeIcon: hasValidImage ? FilePathAndroidBitmap(imagePath) : null,
        styleInformation: styleInformation,
        actions: <AndroidNotificationAction>[
          const AndroidNotificationAction(
            actionSnapMeal,
            'Snap meal',
            icon: DrawableResourceAndroidBitmap('shutter'),
            showsUserInterface: true,
          ),
          const AndroidNotificationAction(
            actionVoiceLog,
            'Voice log',
            icon: DrawableResourceAndroidBitmap('ic_widget_mic'),
            showsUserInterface: true,
          ),
          const AndroidNotificationAction(
            actionSkipReminder,
            'Skip',
            showsUserInterface: false,
            cancelNotification: true,
          ),
        ],
      );

      final darwinDetails = DarwinNotificationDetails(
        categoryIdentifier: 'meal_reminder_category',
        subtitle: 'Health Tribe Test',
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        attachments: (imagePath != null && File(imagePath).existsSync())
            ? [DarwinNotificationAttachment(imagePath)]
            : null,
      );

      final details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      );

      const testId = 999999;
      if (immediate) {
        await _notificationsPlugin.show(
          id: testId,
          title: title,
          body: body,
          notificationDetails: details,
          payload: payload,
        );
      } else {
        final tzScheduleTime =
            tz.TZDateTime.now(tz.local).add(const Duration(seconds: 5));
        await _notificationsPlugin.zonedSchedule(
          id: testId,
          title: title,
          body: body,
          scheduledDate: tzScheduleTime,
          notificationDetails: details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: payload,
        );
      }

      debugPrint('[MealReminderService] Test notification dispatched successfully (immediate=$immediate)');
      return true;
    } catch (e) {
      debugPrint('[MealReminderService] triggerTestReminder error: $e');
      return false;
    }
  }
}
