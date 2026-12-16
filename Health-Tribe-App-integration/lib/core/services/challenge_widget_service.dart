import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

enum StepWidgetState {
  beforeJoining('before_joining'),
  inProgress('in_progress'),
  photoDue('photo_due'),
  dayComplete('day_complete');

  final String value;
  const StepWidgetState(this.value);
}

class DayChallengeRecord {
  final int dayNumber; // 1..7
  final bool stepsCompleted;
  final bool photoPublished;
  final String? publishedThumbnailUrl;

  const DayChallengeRecord({
    required this.dayNumber,
    required this.stepsCompleted,
    required this.photoPublished,
    this.publishedThumbnailUrl,
  });

  bool get isDayComplete => stepsCompleted && photoPublished;
}

class StepWidgetRemoteConfig {
  final String backgroundColor;
  final String headlineTextColor;
  final String subtextColor;
  final String progressFillColor;
  final String progressTrackColor;
  final String ctaBgColor;
  final String ctaTextColor;
  final String dotActiveColor;
  final String dotInactiveColor;

  final String headlineTemplate;
  final String subtextTemplate;
  final String ctaLabel;

  final String? mascotImageUrl;
  final String? actionIconUrl;

  const StepWidgetRemoteConfig({
    this.backgroundColor = '#05A64B',
    this.headlineTextColor = '#FFFFFF',
    this.subtextColor = '#E8F5E9',
    this.progressFillColor = '#FACC15',
    this.progressTrackColor = '#6EE7B7',
    this.ctaBgColor = '#FFFFFF',
    this.ctaTextColor = '#111827',
    this.dotActiveColor = '#FACC15',
    this.dotInactiveColor = '#6EE7B7',
    this.headlineTemplate = '{steps_today}/{daily_step_target} steps',
    this.subtextTemplate = '{completed_days} of {duration_days} days',
    this.ctaLabel = 'Join now',
    this.mascotImageUrl,
    this.actionIconUrl,
  });

  factory StepWidgetRemoteConfig.fromJson(Map<String, dynamic> json) {
    return StepWidgetRemoteConfig(
      backgroundColor: (json['background_color'] as String?) ?? '#3B82F6',
      headlineTextColor: (json['headline_text_color'] as String?) ?? '#FFFFFF',
      subtextColor: (json['subtext_color'] as String?) ?? '#E0F2FE',
      progressFillColor: (json['progress_fill_color'] as String?) ?? '#FACC15',
      progressTrackColor:
          (json['progress_track_color'] as String?) ?? '#93C5FD',
      ctaBgColor: (json['cta_bg_color'] as String?) ?? '#FFFFFF',
      ctaTextColor: (json['cta_text_color'] as String?) ?? '#111827',
      dotActiveColor: (json['dot_active_color'] as String?) ?? '#FACC15',
      dotInactiveColor: (json['dot_inactive_color'] as String?) ?? '#93C5FD',
      headlineTemplate:
          (json['headline_template'] as String?) ??
          '{steps_today}/{daily_step_target} steps',
      subtextTemplate:
          (json['subtext_template'] as String?) ??
          '{completed_days} of {duration_days} days',
      ctaLabel: (json['cta_label'] as String?) ?? 'Join now',
      mascotImageUrl: json['mascot_image_url'] as String?,
      actionIconUrl: json['action_icon_url'] as String?,
    );
  }

  /// Parses either a flat config map or a `{ "states": { ... } }` payload.
  static Map<String, StepWidgetRemoteConfig> parseStateConfigs(
    Map<String, dynamic>? rawStyle,
  ) {
    if (rawStyle == null || rawStyle.isEmpty) return const {};
    final result = <String, StepWidgetRemoteConfig>{};
    final states = rawStyle['states'];
    if (states is Map) {
      for (final state in StepWidgetState.values) {
        final override = states[state.value];
        if (override is Map) {
          final merged = <String, dynamic>{
            ...rawStyle,
            ...Map<String, dynamic>.from(override),
          };
          result[state.value] = StepWidgetRemoteConfig.fromJson(merged);
        }
      }
    }
    if (result.isEmpty) {
      final flat = StepWidgetRemoteConfig.fromJson(rawStyle);
      for (final state in StepWidgetState.values) {
        result[state.value] = flat;
      }
    }
    return result;
  }
}

class StepWidgetPayload {
  final StepWidgetState state;
  final String headline;
  final String subtext;
  final String ctaLabel;
  final int progressPercent;
  final List<bool> dayCompletionFlags;
  final StepWidgetRemoteConfig config;

  const StepWidgetPayload({
    required this.state,
    required this.headline,
    required this.subtext,
    required this.ctaLabel,
    required this.progressPercent,
    required this.dayCompletionFlags,
    required this.config,
  });
}

class ChallengeWidgetService {
  static const String _androidProviderName =
      'com.healthtribe.app.ChallengeWidgetProvider';
  static const String _iosWidgetKind = 'HealthTribeChallengeStreakWidget';
  static const String _iosAppGroupId = 'group.com.healthtribe.app';
  static const String _unifiedSnapshotKey = 'challenge_streak_widget_v1';

  static const _widgetKeys = <String>[
    'step_widget_state',
    'step_challenge_id',
    'step_current_day',
    'step_progress_percent',
    'step_day_flags_json',
    'step_headline',
    'step_subtext',
    'step_cta_label',
    'step_bg_color',
    'step_headline_color',
    'step_subtext_color',
    'step_progress_fill_color',
    'step_progress_track_color',
    'step_cta_bg_color',
    'step_cta_text_color',
    'step_dot_active_color',
    'step_dot_inactive_color',
    'step_mascot_path',
    'step_action_icon_path',
  ];

  static String? _account;
  static bool _accountInitialized = false;
  static int _revision = 0;
  static String? _lastSyncedSignature;
  static final Map<String, String> _pngPathCache = {};
  static Future<void> _writes = Future<void>.value();

  static Future<void> _queue(Future<void> Function() write) {
    _writes = _writes.then((_) => write()).catchError((Object error) {
      debugPrint('Step widget write failed: $error');
    });
    return _writes;
  }

  static Future<void> setAccount(String? account) {
    if (_accountInitialized && _account == account) return _writes;
    final hadAccount = _account != null;
    _accountInitialized = true;
    _account = account;
    _lastSyncedSignature = null;
    // Only clear & broadcast if we are logging out or switching from a prior account.
    if (account == null || hadAccount) {
      return resetWidget();
    }
    return _writes;
  }

  static Future<void> resetWidget() {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return Future<void>.value();
    }
    _lastSyncedSignature = null;
    ++_revision;
    return _queue(() async {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await HomeWidget.setAppGroupId(_iosAppGroupId);
      }
      await Future.wait([
        for (final key in _widgetKeys) HomeWidget.saveWidgetData<Object>(key, null),
        HomeWidget.saveWidgetData<Object>(_unifiedSnapshotKey, null),
      ]);
      await HomeWidget.updateWidget(
        qualifiedAndroidName: _androidProviderName,
        iOSName: _iosWidgetKind,
      );
    });
  }

  /// Pure state resolver for the 4-state Step Club widget state machine.
  static StepWidgetState resolveState({
    required bool isJoined,
    required int currentDay,
    required int stepsToday,
    required int dailyStepTarget,
    required List<DayChallengeRecord> dayRecords,
  }) {
    if (!isJoined) {
      return StepWidgetState.beforeJoining;
    }

    final todayRecord = dayRecords.firstWhere(
      (d) => d.dayNumber == currentDay,
      orElse: () => DayChallengeRecord(
        dayNumber: currentDay,
        stepsCompleted: dailyStepTarget > 0 && stepsToday >= dailyStepTarget,
        photoPublished: false,
      ),
    );

    final bool stepsMet =
        (dailyStepTarget > 0 && stepsToday >= dailyStepTarget) ||
        todayRecord.stepsCompleted;
    final bool photoMet = todayRecord.photoPublished;

    if (stepsMet && photoMet) {
      return StepWidgetState.dayComplete;
    } else if (stepsMet && !photoMet) {
      return StepWidgetState.photoDue;
    } else {
      return StepWidgetState.inProgress;
    }
  }

  /// Builds the resolved payload (pure, testable without platform channels).
  static StepWidgetPayload buildPayload({
    required bool isJoined,
    required int durationDays,
    required int currentDay,
    required int stepsToday,
    required int dailyStepTarget,
    required bool isStepSyncPending,
    required List<DayChallengeRecord> dayRecords,
    String? challengeTitle,
    String activityUnit = "steps",
    Map<String, StepWidgetRemoteConfig> stateConfigs = const {},
  }) {
    final resolvedState = resolveState(
      isJoined: isJoined,
      currentDay: currentDay,
      stepsToday: stepsToday,
      dailyStepTarget: dailyStepTarget,
      dayRecords: dayRecords,
    );

    final effectiveConfigs = stateConfigs;
    final config =
        effectiveConfigs[resolvedState.value] ??
        defaultConfigForState(resolvedState);

    final int completedDaysCount = dayRecords
        .where((d) => d.isDayComplete)
        .length;

    final values = <String, String>{
      '{challenge_title}': challengeTitle ?? 'STEP CLUB',
      '{activity_current}': formatNumber(stepsToday),
      '{activity_target}': formatNumber(dailyStepTarget),
      '{activity_unit}': activityUnit,
      '{steps_today}': formatNumber(stepsToday),
      '{daily_step_target}': formatNumber(dailyStepTarget),
      '{current_day}': '$currentDay',
      '{completed_days}': '$completedDaysCount',
      '{duration_days}': '$durationDays',
    };

    var headlineTemplate = config.headlineTemplate;
    var subtextTemplate = config.subtextTemplate;
    if (challengeTitle != null &&
        !stateConfigs.containsKey(resolvedState.value)) {
      switch (resolvedState) {
        case StepWidgetState.beforeJoining:
          headlineTemplate = '{challenge_title}';
          subtextTemplate = '{duration_days}-day challenge';
          break;
        case StepWidgetState.inProgress:
          headlineTemplate = dailyStepTarget > 0 && activityUnit.isNotEmpty
              ? '{activity_current}/{activity_target} {activity_unit}'
              : '{challenge_title}';
          if (dailyStepTarget <= 0 || activityUnit.isEmpty) {
            subtextTemplate = 'View challenge in the app';
          }
          break;
        case StepWidgetState.photoDue:
          subtextTemplate = 'Share today’s challenge photo';
          break;
        case StepWidgetState.dayComplete:
          break;
      }
    }

    final headline = interpolate(headlineTemplate, values);
    final subtext =
        isStepSyncPending && resolvedState == StepWidgetState.inProgress
        ? 'Waiting for step sync'
        : interpolate(subtextTemplate, values);
    final String ctaLabel = interpolate(config.ctaLabel, values);

    final int progressPercent = dailyStepTarget > 0
        ? ((stepsToday / dailyStepTarget) * 100).clamp(0, 100).round()
        : 0;

    final List<bool> dayCompletionFlags = List.generate(durationDays, (idx) {
      final dayNum = idx + 1;
      final match = dayRecords.where((d) => d.dayNumber == dayNum);
      return match.isNotEmpty && match.first.isDayComplete;
    });

    return StepWidgetPayload(
      state: resolvedState,
      headline: headline,
      subtext: subtext,
      ctaLabel: ctaLabel,
      progressPercent: progressPercent,
      dayCompletionFlags: dayCompletionFlags,
      config: config,
    );
  }

  /// Evaluates state and pushes all API + user progress keys to Android RemoteViews.
  static Future<void> syncStepWidget({
    required String accountId,
    required String challengeId,
    required bool isJoined,
    required int durationDays,
    required int currentDay, // 1..7
    required int stepsToday,
    required int dailyStepTarget,
    required bool isStepSyncPending,
    required List<DayChallengeRecord> dayRecords, // Length 7
    String? challengeTitle,
    String activityUnit = "steps",
    Map<String, StepWidgetRemoteConfig> stateConfigs = const {},
  }) async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    if (_account != accountId) return;
    final revision = ++_revision;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await HomeWidget.setAppGroupId(_iosAppGroupId);
      }
      final payload = buildPayload(
        isJoined: isJoined,
        durationDays: durationDays,
        currentDay: currentDay,
        stepsToday: stepsToday,
        dailyStepTarget: dailyStepTarget,
        isStepSyncPending: isStepSyncPending,
        dayRecords: dayRecords,
        challengeTitle: challengeTitle,
        activityUnit: activityUnit,
        stateConfigs: stateConfigs,
      );

      final config = payload.config;
      final signature = jsonEncode({
        'accountId': accountId,
        'challengeId': challengeId,
        'challengeTitle': challengeTitle ?? 'Challenge Streak',
        'activityUnit': activityUnit,
        'state': payload.state.value,
        'headline': payload.headline,
        'subtext': payload.subtext,
        'ctaLabel': payload.ctaLabel,
        'currentDay': currentDay,
        'durationDays': durationDays,
        'progressPercent': payload.progressPercent,
        'dayFlags': payload.dayCompletionFlags,
        'bgColor': config.backgroundColor,
        'headlineColor': config.headlineTextColor,
        'subtextColor': config.subtextColor,
        'fillColor': config.progressFillColor,
        'trackColor': config.progressTrackColor,
        'ctaBgColor': config.ctaBgColor,
        'ctaTextColor': config.ctaTextColor,
        'dotActiveColor': config.dotActiveColor,
        'dotInactiveColor': config.dotInactiveColor,
        'mascotUrl': config.mascotImageUrl,
        'iconUrl': config.actionIconUrl,
      });
      if (_lastSyncedSignature == signature) return;

      // Download & cache PNG assets by stable URL hash so RemoteViews can read them offline
      // without re-downloading or creating unbounded files on every rebuild.
      final cachedPaths = await Future.wait([
        _cacheRemotePng(config.mascotImageUrl, 'mascot'),
        _cacheRemotePng(config.actionIconUrl, 'icon'),
      ]);
      final String? mascotLocalPath = cachedPaths[0];
      final String? actionIconLocalPath = cachedPaths[1];

      await _queue(() async {
        if (_account != accountId || _revision != revision) return;
        await Future.wait([
          HomeWidget.saveWidgetData<String>(
            'step_widget_state',
            payload.state.value,
          ),
          HomeWidget.saveWidgetData<String>('step_challenge_id', challengeId),
          HomeWidget.saveWidgetData<int>('step_current_day', currentDay),
          HomeWidget.saveWidgetData<int>(
            'step_progress_percent',
            payload.progressPercent,
          ),
          HomeWidget.saveWidgetData<String>(
            'step_day_flags_json',
            jsonEncode(payload.dayCompletionFlags),
          ),

          // Text
          HomeWidget.saveWidgetData<String>('step_headline', payload.headline),
          HomeWidget.saveWidgetData<String>('step_subtext', payload.subtext),
          HomeWidget.saveWidgetData<String>('step_cta_label', payload.ctaLabel),

          // Colors
          HomeWidget.saveWidgetData<String>(
            'step_bg_color',
            config.backgroundColor,
          ),
          HomeWidget.saveWidgetData<String>(
            'step_headline_color',
            config.headlineTextColor,
          ),
          HomeWidget.saveWidgetData<String>(
            'step_subtext_color',
            config.subtextColor,
          ),
          HomeWidget.saveWidgetData<String>(
            'step_progress_fill_color',
            config.progressFillColor,
          ),
          HomeWidget.saveWidgetData<String>(
            'step_progress_track_color',
            config.progressTrackColor,
          ),
          HomeWidget.saveWidgetData<String>(
            'step_cta_bg_color',
            config.ctaBgColor,
          ),
          HomeWidget.saveWidgetData<String>(
            'step_cta_text_color',
            config.ctaTextColor,
          ),
          HomeWidget.saveWidgetData<String>(
            'step_dot_active_color',
            config.dotActiveColor,
          ),
          HomeWidget.saveWidgetData<String>(
            'step_dot_inactive_color',
            config.dotInactiveColor,
          ),

          // Local PNG paths
          HomeWidget.saveWidgetData<String>(
            'step_mascot_path',
            mascotLocalPath ?? '',
          ),
          HomeWidget.saveWidgetData<String>(
            'step_action_icon_path',
            actionIconLocalPath ?? '',
          ),
          HomeWidget.saveWidgetData<String>(
            _unifiedSnapshotKey,
            jsonEncode({
              'challengeId': challengeId,
              'challengeTitle': challengeTitle ?? 'Challenge Streak',
              'activityUnit': activityUnit,
              'state': payload.state.value,
              'headline': payload.headline,
              'subtext': payload.subtext,
              'ctaLabel': payload.ctaLabel,
              'currentDay': currentDay,
              'durationDays': durationDays,
              'progressPercent': payload.progressPercent,
              'dayFlags': payload.dayCompletionFlags,
              'bgColor': config.backgroundColor,
              'accentColor': config.progressFillColor,
            }),
          ),
        ]);

        await HomeWidget.updateWidget(
          qualifiedAndroidName: _androidProviderName,
          iOSName: _iosWidgetKind,
        );
        _lastSyncedSignature = signature;
      });
    } catch (e) {
      debugPrint('ChallengeWidgetService.syncStepWidget error: $e');
    }
  }

  static StepWidgetRemoteConfig defaultConfigForState(StepWidgetState state) {
    switch (state) {
      case StepWidgetState.beforeJoining:
        return const StepWidgetRemoteConfig(
          headlineTemplate: 'STEP CLUB',
          subtextTemplate: 'Walk 7 days & win rewards',
          ctaLabel: 'Join challenge',
        );
      case StepWidgetState.inProgress:
        return const StepWidgetRemoteConfig(
          headlineTemplate: '{steps_today}/{daily_step_target} steps',
          subtextTemplate: '{completed_days} of {duration_days} days',
          ctaLabel: 'steps today',
        );
      case StepWidgetState.photoDue:
        return const StepWidgetRemoteConfig(
          headlineTemplate: 'Goal reached!',
          subtextTemplate: 'Verify today’s walk',
          ctaLabel: 'Post photo',
        );
      case StepWidgetState.dayComplete:
        return const StepWidgetRemoteConfig(
          headlineTemplate: 'Day {current_day} complete',
          subtextTemplate: '{completed_days} of {duration_days} days done',
          ctaLabel: 'Done',
        );
    }
  }

  static String interpolate(String template, Map<String, String> values) {
    var result = template;
    values.forEach((key, val) {
      result = result.replaceAll(key, val);
    });
    return result;
  }

  static String formatNumber(int number) {
    return number.toString().replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]},',
    );
  }

  static Future<String?> _cacheRemotePng(String? url, String prefix) async {
    if (url == null || url.isEmpty) return null;
    final memCached = _pngPathCache[url];
    if (memCached != null && File(memCached).existsSync()) {
      return memCached;
    }

    File? file;
    try {
      final dir = await getApplicationSupportDirectory();
      final stableKey = '${url.hashCode.toRadixString(16)}_${url.length}';
      file = File('${dir.path}/widget_assets/step_widget_${prefix}_$stableKey.png');
      if (await file.exists() && await file.length() > 0) {
        _pngPathCache[url] = file.path;
        return file.path;
      }

      await file.parent.create(recursive: true);

      final response = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        await file.writeAsBytes(response.bodyBytes);
        _pngPathCache[url] = file.path;
        return file.path;
      }
      return await file.exists() ? file.path : null;
    } catch (_) {
      if (file != null && await file.exists()) {
        _pngPathCache[url] = file.path;
        return file.path;
      }
      return null;
    }
  }
}
