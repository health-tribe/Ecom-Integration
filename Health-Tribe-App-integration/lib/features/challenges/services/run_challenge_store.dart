import 'dart:convert';
import 'dart:math' as math;

import '../../../core/services/hive_service.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RunCoordinate {
  const RunCoordinate(
    this.latitude,
    this.longitude, {
    this.recordedAt,
    this.accuracy,
    this.altitude,
  });
  final DateTime? recordedAt;
  final double? accuracy, altitude;
  final double latitude;
  final double longitude;

  factory RunCoordinate.fromJson(List<dynamic> json) => RunCoordinate(
    (json[0] as num).toDouble(),
    (json[1] as num).toDouble(),
    recordedAt: json.length > 2 ? DateTime.parse(json[2]) : null,
    accuracy: json.length > 3 ? json[3] : null,
    altitude: json.length > 4 ? json[4] : null,
  );
  List<Object?> get sample => [
    latitude,
    longitude,
    recordedAt!.toUtc().toIso8601String(),
    accuracy,
    altitude,
  ];
  List<double> toJson() => [latitude, longitude];

  ({double x, double y}) offsetFrom(RunCoordinate origin) => (
    x:
        ((longitude - origin.longitude + 540) % 360 - 180) *
        111195 *
        math.cos(origin.latitude * math.pi / 180),
    y: (latitude - origin.latitude) * 111195,
  );

  double distanceTo(RunCoordinate other) {
    // WGS-84 mean Earth radius aligned with backend services/distance_calculator.py.
    const earthRadiusMetres = 6371008.8;
    const radians = math.pi / 180;
    final lat = (other.latitude - latitude) * radians;
    final lon = (other.longitude - longitude) * radians;
    final a =
        math.pow(math.sin(lat / 2), 2) +
        math.cos(latitude * radians) *
            math.cos(other.latitude * radians) *
            math.pow(math.sin(lon / 2), 2);
    final clamped = a.clamp(0.0, 1.0);
    final c = 2 * math.atan2(math.sqrt(clamped), math.sqrt(1 - clamped));
    return earthRadiusMetres * c;
  }
}

class RunPlace {
  const RunPlace({required this.name, required this.coordinate});
  final String name;
  final RunCoordinate coordinate;

  factory RunPlace.fromJson(Map<String, dynamic> json) => RunPlace(
    name: json['name'] as String,
    coordinate: RunCoordinate.fromJson(json['coordinate'] as List),
  );
  Map<String, dynamic> toJson() => {
    'name': name,
    'coordinate': coordinate.toJson(),
  };
}

class RunPrivacyZone {
  const RunPrivacyZone({
    required this.place,
    required this.center,
    required this.radius,
  });

  factory RunPrivacyZone.around(RunPlace place, int radius) {
    final rng = math.Random.secure();
    final angle = rng.nextDouble() * 2 * math.pi;
    final shift = radius * (.25 + rng.nextDouble() * .15);
    final original = place.coordinate;
    final longitudeScale =
        (111195 * math.cos(original.latitude * math.pi / 180)).abs().clamp(
          1,
          111195,
        );
    return RunPrivacyZone(
      place: place,
      center: RunCoordinate(
        (original.latitude + shift * math.cos(angle) / 111195)
            .clamp(-90, 90)
            .toDouble(),
        (original.longitude + shift * math.sin(angle) / longitudeScale + 540) %
                360 -
            180,
      ),
      radius: radius,
    );
  }

  final RunPlace place;
  final RunCoordinate center;
  final int radius;

  // The shifted circle obscures the center. The original circle still protects
  // the full distance the runner selected around the sensitive place.
  bool contains(RunCoordinate point) =>
      center.distanceTo(point) <= radius ||
      place.coordinate.distanceTo(point) <= radius;

  bool crosses(RunCoordinate first, RunCoordinate last) {
    bool touches(RunCoordinate origin) {
      final a = first.offsetFrom(origin);
      final b = last.offsetFrom(origin);
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final length = dx * dx + dy * dy;
      final t = length == 0 ? 0 : (-(a.x * dx + a.y * dy) / length).clamp(0, 1);
      final x = a.x + t * dx;
      final y = a.y + t * dy;
      return x * x + y * y <= radius * radius;
    }

    return touches(center) || touches(place.coordinate);
  }

  factory RunPrivacyZone.fromJson(Map<String, dynamic> json) => RunPrivacyZone(
    place: RunPlace.fromJson(json['place'] as Map<String, dynamic>),
    center: RunCoordinate.fromJson(json['center'] as List),
    radius: json['radius'] as int,
  );
  Map<String, dynamic> toJson() => {
    'place': place.toJson(),
    'center': center.toJson(),
    'radius': radius,
  };
}

List<List<RunCoordinate>> publicRunRoute(
  List<List<RunCoordinate>> route,
  List<RunPrivacyZone> zones,
) {
  final visible = <List<RunCoordinate>>[];
  for (final segment in route) {
    var open = <RunCoordinate>[];
    for (final point in segment) {
      final hidden = zones.any((zone) => zone.contains(point));
      if (hidden ||
          (open.isNotEmpty &&
              zones.any((zone) => zone.crosses(open.last, point)))) {
        if (open.length > 1) visible.add(open);
        open = [];
      }
      if (!hidden) open.add(point);
    }
    if (open.length > 1) visible.add(open);
  }
  return visible;
}

List<List<RunCoordinate>> _routeFromJson(List<dynamic>? data) => (data ?? [])
    .map(
      (leg) => (leg as List)
          .map((point) => RunCoordinate.fromJson(point as List))
          .toList(),
    )
    .toList();

List<List<List<double>>> _routeToJson(List<List<RunCoordinate>> route) =>
    route.map((leg) => leg.map((point) => point.toJson()).toList()).toList();

enum RunVisibility { standard, statsOnly, privateOnly }

class RunStorageFootprint {
  const RunStorageFootprint({
    required this.summaryIndexBytes,
    required this.hiveJournalBytes,
    required this.runCount,
    required this.pointCount,
  });

  final int summaryIndexBytes;
  final int hiveJournalBytes;
  final int runCount;
  final int pointCount;

  int get totalBytes => summaryIndexBytes + hiveJournalBytes;
}

class RecordedRun {
  const RecordedRun({
    required this.id,
    required this.started,
    required this.elapsed,
    required this.meters,
    required this.route,
    this.ended,
    this.pausedSeconds = 0,
    this.elevationGainMeters = 0,
    this.pointCount,
    this.rejected = false,
    this.sharePhoto = false,
    this.visibility = RunVisibility.privateOnly,
    this.publicRoute = const [],
    this.photoPath,
    this.storyId,
    this.uploadedMedia = const [],
    this.syncState,
    this.serverSessionId,
    this.validationStatus,
    this.challengeSyncStatus,
    this.confirmedMeters,
    this.attemptCount = 0,
    this.permanentFailure = false,
    this.errorCategory,
    this.errorMessage,
    this.lastAttemptAt,
    this.nextRetryAt,
    this.lastConfirmedAt,
    this.selfiePromptHandled = false,
    this.autoPauseUsed = false,
  });

  final String id;
  final DateTime started;
  final DateTime? ended;
  final Duration elapsed;
  final int pausedSeconds;
  final double meters;
  final double elevationGainMeters;
  final int? pointCount;
  final List<List<RunCoordinate>> route;
  final bool rejected;
  final bool sharePhoto;
  final RunVisibility visibility;
  final List<List<RunCoordinate>> publicRoute;
  final String? photoPath;
  final String? storyId;
  final List<String> uploadedMedia;
  final RunState? syncState;
  final String? serverSessionId;
  final String? validationStatus;
  final String? challengeSyncStatus;
  final double? confirmedMeters;
  final int attemptCount;
  final bool permanentFailure;
  final String? errorCategory;
  final String? errorMessage;
  final DateTime? lastAttemptAt;
  final DateTime? nextRetryAt;
  final DateTime? lastConfirmedAt;
  final bool selfiePromptHandled;
  final bool autoPauseUsed;

  int get resolvedPointCount =>
      pointCount ?? route.fold<int>(0, (sum, leg) => sum + leg.length);

  bool get hasAuthoritativeServerConfirmation =>
      !rejected &&
      ((serverSessionId != null &&
              serverSessionId!.isNotEmpty &&
              validationStatus?.toUpperCase() == 'ACCEPTED') ||
          (syncState == RunState.synced &&
              (lastConfirmedAt != null ||
                  confirmedMeters != null ||
                  (serverSessionId != null && serverSessionId!.isNotEmpty))));

  // Keep local sharing & sync choices when a background sync changes validation.
  RecordedRun withValidation(RecordedRun result) => RecordedRun(
    id: id,
    started: started,
    ended: ended ?? result.ended,
    elapsed: elapsed,
    pausedSeconds: pausedSeconds > 0 ? pausedSeconds : result.pausedSeconds,
    meters: result.meters,
    elevationGainMeters: elevationGainMeters > 0
        ? elevationGainMeters
        : result.elevationGainMeters,
    pointCount: pointCount ?? result.pointCount,
    route: route.isNotEmpty ? route : result.route,
    rejected: result.rejected,
    sharePhoto: sharePhoto,
    visibility: visibility,
    publicRoute: publicRoute.isNotEmpty ? publicRoute : result.publicRoute,
    photoPath: photoPath,
    storyId: storyId,
    uploadedMedia: uploadedMedia,
    syncState: result.syncState ?? syncState,
    serverSessionId: result.serverSessionId ?? serverSessionId,
    validationStatus: result.validationStatus ?? validationStatus,
    challengeSyncStatus: result.challengeSyncStatus ?? challengeSyncStatus,
    confirmedMeters: result.confirmedMeters ?? confirmedMeters,
    attemptCount: result.attemptCount > attemptCount
        ? result.attemptCount
        : attemptCount,
    permanentFailure: result.permanentFailure || permanentFailure,
    errorCategory: result.errorCategory ?? errorCategory,
    errorMessage: result.errorMessage ?? errorMessage,
    lastAttemptAt: result.lastAttemptAt ?? lastAttemptAt,
    nextRetryAt: result.nextRetryAt ?? nextRetryAt,
    lastConfirmedAt: result.lastConfirmedAt ?? lastConfirmedAt,
    selfiePromptHandled: selfiePromptHandled || result.selfiePromptHandled,
    autoPauseUsed: autoPauseUsed || result.autoPauseUsed,
  );

  RecordedRun withRoute(
    List<List<RunCoordinate>> hydratedRoute, {
    List<List<RunCoordinate>>? hydratedPublicRoute,
  }) => RecordedRun(
    id: id,
    started: started,
    ended: ended,
    elapsed: elapsed,
    pausedSeconds: pausedSeconds,
    meters: meters,
    elevationGainMeters: elevationGainMeters,
    pointCount: hydratedRoute.fold<int>(0, (sum, leg) => sum + leg.length),
    route: hydratedRoute,
    rejected: rejected,
    sharePhoto: sharePhoto,
    visibility: visibility,
    publicRoute: hydratedPublicRoute ?? publicRoute,
    photoPath: photoPath,
    storyId: storyId,
    uploadedMedia: uploadedMedia,
    syncState: syncState,
    serverSessionId: serverSessionId,
    validationStatus: validationStatus,
    challengeSyncStatus: challengeSyncStatus,
    confirmedMeters: confirmedMeters,
    attemptCount: attemptCount,
    permanentFailure: permanentFailure,
    errorCategory: errorCategory,
    errorMessage: errorMessage,
    lastAttemptAt: lastAttemptAt,
    nextRetryAt: nextRetryAt,
    lastConfirmedAt: lastConfirmedAt,
    selfiePromptHandled: selfiePromptHandled,
    autoPauseUsed: autoPauseUsed,
  );

  RecordedRun withPhoto(String? path) => RecordedRun(
    id: id,
    started: started,
    ended: ended,
    elapsed: elapsed,
    pausedSeconds: pausedSeconds,
    meters: meters,
    elevationGainMeters: elevationGainMeters,
    pointCount: pointCount,
    route: route,
    rejected: rejected,
    sharePhoto: sharePhoto,
    visibility: visibility,
    publicRoute: publicRoute,
    photoPath: path,
    storyId: storyId,
    uploadedMedia: uploadedMedia,
    syncState: syncState,
    serverSessionId: serverSessionId,
    validationStatus: validationStatus,
    challengeSyncStatus: challengeSyncStatus,
    confirmedMeters: confirmedMeters,
    attemptCount: attemptCount,
    permanentFailure: permanentFailure,
    errorCategory: errorCategory,
    errorMessage: errorMessage,
    lastAttemptAt: lastAttemptAt,
    nextRetryAt: nextRetryAt,
    lastConfirmedAt: lastConfirmedAt,
    selfiePromptHandled: selfiePromptHandled,
    autoPauseUsed: autoPauseUsed,
  );

  RecordedRun withSelfiePromptHandled([bool handled = true]) => RecordedRun(
    id: id,
    started: started,
    ended: ended,
    elapsed: elapsed,
    pausedSeconds: pausedSeconds,
    meters: meters,
    elevationGainMeters: elevationGainMeters,
    pointCount: pointCount,
    route: route,
    rejected: rejected,
    sharePhoto: sharePhoto,
    visibility: visibility,
    publicRoute: publicRoute,
    photoPath: photoPath,
    storyId: storyId,
    uploadedMedia: uploadedMedia,
    syncState: syncState,
    serverSessionId: serverSessionId,
    validationStatus: validationStatus,
    challengeSyncStatus: challengeSyncStatus,
    confirmedMeters: confirmedMeters,
    attemptCount: attemptCount,
    permanentFailure: permanentFailure,
    errorCategory: errorCategory,
    errorMessage: errorMessage,
    lastAttemptAt: lastAttemptAt,
    nextRetryAt: nextRetryAt,
    lastConfirmedAt: lastConfirmedAt,
    selfiePromptHandled: handled,
    autoPauseUsed: autoPauseUsed,
  );

  RecordedRun withPublication(
    RunVisibility chosen,
    List<List<RunCoordinate>> shared, {
    String? storyId,
    bool? includePhoto,
    List<String> uploadedMedia = const [],
  }) => RecordedRun(
    id: id,
    started: started,
    ended: ended,
    elapsed: elapsed,
    pausedSeconds: pausedSeconds,
    meters: meters,
    elevationGainMeters: elevationGainMeters,
    pointCount: pointCount,
    route: route,
    rejected: rejected,
    sharePhoto:
        chosen != RunVisibility.privateOnly && (includePhoto ?? sharePhoto),
    visibility: chosen,
    publicRoute: shared,
    photoPath: photoPath,
    storyId: storyId,
    uploadedMedia: uploadedMedia,
    syncState: syncState,
    serverSessionId: serverSessionId,
    validationStatus: validationStatus,
    challengeSyncStatus: challengeSyncStatus,
    confirmedMeters: confirmedMeters,
    attemptCount: attemptCount,
    permanentFailure: permanentFailure,
    errorCategory: errorCategory,
    errorMessage: errorMessage,
    lastAttemptAt: lastAttemptAt,
    nextRetryAt: nextRetryAt,
    lastConfirmedAt: lastConfirmedAt,
    selfiePromptHandled: selfiePromptHandled,
    autoPauseUsed: autoPauseUsed,
  );

  factory RecordedRun.fromJson(Map<String, dynamic> json) => RecordedRun(
    id: json['id'] as String,
    started: DateTime.parse(json['started'] as String),
    ended: json['ended'] != null
        ? DateTime.tryParse(json['ended'] as String)
        : null,
    elapsed: Duration(milliseconds: json['elapsed'] as int),
    pausedSeconds: (json['pausedSeconds'] as num?)?.toInt() ?? 0,
    meters: (json['meters'] as num).toDouble(),
    elevationGainMeters:
        (json['elevationGain'] as num?)?.toDouble() ?? 0.0,
    pointCount: (json['pointCount'] as num?)?.toInt(),
    route: _routeFromJson(json['route'] as List?),
    rejected: json['rejected'] == true,
    sharePhoto: json['sharePhoto'] == true ||
        (json['sharePhoto'] == null && (json['media'] as List?)?.length == 2),
    visibility: RunVisibility.values.byName(
      json['visibility'] as String? ?? 'privateOnly',
    ),
    publicRoute: _routeFromJson(json['publicRoute'] as List?),
    photoPath: json['photo'] as String?,
    storyId: json['story'] as String?,
    uploadedMedia: (json['media'] as List? ?? []).cast<String>(),
    syncState: _parseRunState(json['syncState'] as String?),
    serverSessionId: json['serverSessionId'] as String?,
    validationStatus: json['validationStatus'] as String?,
    challengeSyncStatus: json['challengeSyncStatus'] as String?,
    confirmedMeters: (json['confirmedMeters'] as num?)?.toDouble(),
    attemptCount: (json['attemptCount'] as num?)?.toInt() ?? 0,
    permanentFailure: json['permanentFailure'] == true,
    errorCategory: json['errorCategory'] as String?,
    errorMessage: json['errorMessage'] as String?,
    lastAttemptAt: json['lastAttemptAt'] != null
        ? DateTime.tryParse(json['lastAttemptAt'] as String)
        : null,
    nextRetryAt: json['nextRetryAt'] != null
        ? DateTime.tryParse(json['nextRetryAt'] as String)
        : null,
    lastConfirmedAt: json['lastConfirmedAt'] != null
        ? DateTime.tryParse(json['lastConfirmedAt'] as String)
        : null,
    selfiePromptHandled: json['selfiePromptHandled'] == true,
    autoPauseUsed: json['autoPauseUsed'] == true,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'started': started.toIso8601String(),
    if (ended != null) 'ended': ended!.toIso8601String(),
    'elapsed': elapsed.inMilliseconds,
    if (pausedSeconds > 0) 'pausedSeconds': pausedSeconds,
    if (elevationGainMeters > 0) 'elevationGain': elevationGainMeters,
    if (pointCount != null) 'pointCount': pointCount,
    'meters': meters,
    'route': _routeToJson(route),
    if (rejected) 'rejected': true,
    'sharePhoto': sharePhoto,
    'visibility': visibility.name,
    'publicRoute': _routeToJson(publicRoute),
    'photo': photoPath,
    'story': storyId,
    'media': uploadedMedia,
    if (syncState != null) 'syncState': syncState!.name,
    if (serverSessionId != null) 'serverSessionId': serverSessionId,
    if (validationStatus != null) 'validationStatus': validationStatus,
    if (challengeSyncStatus != null) 'challengeSyncStatus': challengeSyncStatus,
    if (confirmedMeters != null) 'confirmedMeters': confirmedMeters,
    if (attemptCount > 0) 'attemptCount': attemptCount,
    if (permanentFailure) 'permanentFailure': true,
    if (errorCategory != null) 'errorCategory': errorCategory,
    if (errorMessage != null) 'errorMessage': errorMessage,
    if (lastAttemptAt != null)
      'lastAttemptAt': lastAttemptAt!.toUtc().toIso8601String(),
    if (nextRetryAt != null) 'nextRetryAt': nextRetryAt!.toUtc().toIso8601String(),
    if (lastConfirmedAt != null)
      'lastConfirmedAt': lastConfirmedAt!.toUtc().toIso8601String(),
    if (selfiePromptHandled) 'selfiePromptHandled': true,
    if (autoPauseUsed) 'autoPauseUsed': true,
  };

  /// Compact summary payload for SharedPreferences index (omits raw GPS and publicRoute coordinates).
  Map<String, dynamic> toSummaryJson() => {
    'id': id,
    'started': started.toIso8601String(),
    if (ended != null) 'ended': ended!.toIso8601String(),
    'elapsed': elapsed.inMilliseconds,
    if (pausedSeconds > 0) 'pausedSeconds': pausedSeconds,
    if (elevationGainMeters > 0) 'elevationGain': elevationGainMeters,
    'pointCount': resolvedPointCount,
    'meters': meters,
    'route': const <dynamic>[],
    if (rejected) 'rejected': true,
    'sharePhoto': sharePhoto,
    'visibility': visibility.name,
    // Public route is persisted inside Hive `running_v1` and restored by hydrateRun().
    'publicRoute': const <dynamic>[],
    'photo': photoPath,
    'story': storyId,
    'media': uploadedMedia,
    if (syncState != null) 'syncState': syncState!.name,
    if (serverSessionId != null) 'serverSessionId': serverSessionId,
    if (validationStatus != null) 'validationStatus': validationStatus,
    if (challengeSyncStatus != null) 'challengeSyncStatus': challengeSyncStatus,
    if (confirmedMeters != null) 'confirmedMeters': confirmedMeters,
    if (attemptCount > 0) 'attemptCount': attemptCount,
    if (permanentFailure) 'permanentFailure': true,
    if (errorCategory != null) 'errorCategory': errorCategory,
    if (errorMessage != null) 'errorMessage': errorMessage,
    if (lastAttemptAt != null)
      'lastAttemptAt': lastAttemptAt!.toUtc().toIso8601String(),
    if (nextRetryAt != null) 'nextRetryAt': nextRetryAt!.toUtc().toIso8601String(),
    if (lastConfirmedAt != null)
      'lastConfirmedAt': lastConfirmedAt!.toUtc().toIso8601String(),
    if (selfiePromptHandled) 'selfiePromptHandled': true,
    if (autoPauseUsed) 'autoPauseUsed': true,
  };
}

RunState? _parseRunState(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  for (final value in RunState.values) {
    if (value.name == raw) return value;
  }
  return null;
}

int runDayIndex(DateTime start, DateTime date) {
  DateTime day(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);
  return day(date).difference(day(start)).inDays + 1;
}

/// Duration of the legacy Run Your Way timeline when a structured challenge window is active.
const runChallengeDays = 10;

/// Minimum GPS step movement (metres) aligned with server `MIN_MOVEMENT_METRES = 3.0`.
const double runGpsMinMovementMeters = 3.0;

/// Maximum realistic running speed (m/s) aligned with server `MAX_SPEED_METRES_PER_SECOND = 10.0`.
const double runMaxSpeedMetersPerSecond = 10.0;

/// Minimum valid distance (metres) required to persist a finished run (matches `runPace` 20 m floor).
const double runMinimumSaveMeters = 20.0;

class RunDailyProgress {
  RunDailyProgress(
    DateTime? joined,
    Iterable<RecordedRun> runs, {
    this.goalMeters,
    this.challengeDays = runChallengeDays,
  }) {
    final start = joined?.toLocal();
    for (final run in runs) {
      if (run.rejected || !run.meters.isFinite || run.meters <= 0) continue;
      totalMeters += run.meters;
      totalRuns++;
      if (start == null) continue;
      final day = runDayIndex(start, run.started.toLocal());
      if (day < 1 || day > challengeDays) continue;
      _meters[day] = metersOn(day) + run.meters;
    }
  }

  final double? goalMeters;
  final int challengeDays;
  double totalMeters = 0;
  int totalRuns = 0;
  final _meters = <int, double>{};

  bool get hasChallengeGoal =>
      goalMeters != null && goalMeters!.isFinite && goalMeters! > 0;
  double metersOn(int day) => _meters[day] ?? 0;
  late final Set<int> completedDays = !hasChallengeGoal
      ? const <int>{}
      : _meters.keys.where((day) => metersOn(day) >= goalMeters!).toSet();
  // Excess distance cannot satisfy a later day's goal.
  double get creditedMeters => !hasChallengeGoal
      ? 0.0
      : _meters.values.fold<double>(
          0,
          (sum, meters) => sum + math.min(meters, goalMeters!),
        );
  bool get complete =>
      hasChallengeGoal && completedDays.length == challengeDays;
}

String runDistance(double meters) => meters < 1000
    ? '${meters.floor()} m'
    : '${(meters / 1000).toStringAsFixed(2)} km';

String runTime(Duration value, {bool hours = false}) {
  final seconds = (value.inSeconds % 60).toString().padLeft(2, '0');
  if (!hours && value.inHours == 0) return '${value.inMinutes}:$seconds';
  final minutes = (value.inMinutes % 60).toString().padLeft(2, '0');
  return '${value.inHours.toString().padLeft(2, '0')}:$minutes:$seconds';
}

String runPace(double meters, Duration time) =>
    meters < 20 || time <= Duration.zero
    ? '— /km'
    : '${runTime(Duration(seconds: (time.inSeconds * 1000 / meters).round()))} /km';

enum RunState {
  idle,
  gpsReady,
  running,
  paused,
  completed,
  pendingSync,
  synced,
  aborted,
  rejected,
  syncFailed,
  unverifiedLegacy,
}

class RunChallengeStore {
  final String accountId;
  RunChallengeStore(
    this.accountId, {
    Future<Box> Function()? boxOpener,
    Future<SharedPreferences> Function()? prefsOpener,
  }) : _key = 'run_challenge_v1_${Uri.encodeComponent(accountId)}',
       _boxOpener = boxOpener,
       _prefsOpener = prefsOpener;
  final String _key;
  final Future<Box> Function()? _boxOpener;
  final Future<SharedPreferences> Function()? _prefsOpener;

  Future<SharedPreferences> get _prefs =>
      _prefsOpener?.call() ?? SharedPreferences.getInstance();

  Future<Map<String, dynamic>> load() async {
    if (accountId.trim().isEmpty) return {};
    final prefs = await _prefs;
    final value = prefs.getString(_key);
    return value == null ? {} : jsonDecode(value) as Map<String, dynamic>;
  }

  /// Persists summary index in SharedPreferences while keeping Hive `running_v1`
  /// as the single authoritative store for raw GPS coordinates and public routes.
  Future<void> save(Map<String, dynamic> data) async {
    if (accountId.trim().isEmpty) {
      throw StateError('Account required to save runs.');
    }
    final sanitized = Map<String, dynamic>.from(data);
    final rawRuns = sanitized['runs'];
    if (rawRuns is List) {
      final summaries = <Map<String, dynamic>>[];
      for (final item in rawRuns) {
        if (item is Map) {
          final run = RecordedRun.fromJson(Map<String, dynamic>.from(item));
          var migratedOk = true;
          if (run.route.any((leg) => leg.isNotEmpty) ||
              run.publicRoute.any((leg) => leg.isNotEmpty)) {
            migratedOk = await _ensureMigratedToHive(run);
          }
          // Only compact away raw/public coordinates once Hive persistence is verified complete.
          summaries.add(migratedOk ? run.toSummaryJson() : run.toJson());
        }
      }
      sanitized['runs'] = summaries;
    }
    final prefs = await _prefs;
    if (!await prefs.setString(_key, jsonEncode(sanitized))) {
      throw StateError('Could not save your run.');
    }
  }

  String _publicRouteKey(String id) =>
      '${Uri.encodeComponent(accountId)}:public_route:$id';

  bool _isValidCoordinateRow(dynamic row) {
    if (row is! List || row.length < 3) return false;
    final seg = row[0];
    final lat = row[1];
    final lng = row[2];
    return seg is int &&
        seg >= 0 &&
        lat is num &&
        lat.isFinite &&
        lng is num &&
        lng.isFinite;
  }

  /// Verifies that Hive contains a complete header + continuous segment-ordered GPS points.
  Future<bool> verifyHiveRouteComplete(
    String id, {
    int? expectedCount,
  }) async {
    if (accountId.trim().isEmpty) return false;
    final box = await _journal;
    final header = box.get('$_prefix$id');
    return _isHiveRunComplete(
      box,
      id,
      header,
      expectedCount: expectedCount,
    );
  }

  bool _isHiveRunComplete(
    Box box,
    String id,
    dynamic header, {
    int? expectedCount,
  }) {
    if (header is! Map) return false;
    if (header['id'] != id || header['ended_at'] == null) return false;
    final count = (header['count'] as num?)?.toInt() ?? 0;
    if (count <= 0) return false;
    if (expectedCount != null && count != expectedCount) return false;
    var lastSeg = 0;
    for (var i = 0; i < count; i++) {
      final row = box.get(_point(id, i));
      if (!_isValidCoordinateRow(row)) return false;
      final seg = (row as List)[0] as int;
      if (seg < lastSeg) return false;
      lastSeg = seg;
    }
    return true;
  }

  Future<bool> _ensureMigratedToHive(RecordedRun run) async {
    if (accountId.trim().isEmpty) return false;
    final box = await _journal;
    final key = '$_prefix${run.id}';
    final existingRaw = box.get(key);
    final existing = existingRaw is Map
        ? Map<String, dynamic>.from(existingRaw)
        : null;

    if (run.publicRoute.any((leg) => leg.isNotEmpty)) {
      await box.put(_publicRouteKey(run.id), _routeToJson(run.publicRoute));
    }

    final additions = <int, List<Object?>>{};
    var idx = 0;
    for (var seg = 0; seg < run.route.length; seg++) {
      for (final pt in run.route[seg]) {
        final encoded = pt.recordedAt != null ? pt.sample : pt.toJson();
        additions[idx++] = [seg, ...encoded];
      }
    }
    if (idx == 0) {
      if (run.publicRoute.any((leg) => leg.isNotEmpty)) {
        await box.flush();
      }
      return true;
    }

    // Check if an already-complete Hive journal exists (skip rewriting points, but verify integrity).
    if (existing != null &&
        _isHiveRunComplete(box, run.id, existing, expectedCount: idx)) {
      return true;
    }

    // Preserve authoritative server metadata from either an existing partial header or the run record.
    final existingState = _parseRunState(existing?['state'] as String?);
    final resolvedServerId =
        existing?['session_id'] as String? ?? run.serverSessionId;
    final resolvedValidation =
        existing?['validation_status'] as String? ?? run.validationStatus;
    final resolvedChallengeStatus =
        existing?['challenge_sync_status'] as String? ?? run.challengeSyncStatus;
    final resolvedConfirmedMeters =
        (existing?['confirmed_metres'] as num?)?.toDouble() ??
        run.confirmedMeters;
    final resolvedLastConfirmed =
        existing?['last_confirmed_at'] as String? ??
        run.lastConfirmedAt?.toUtc().toIso8601String();
    final resolvedAttempts = math.max(
      (existing?['attempt_count'] as num?)?.toInt() ?? 0,
      run.attemptCount,
    );
    final hasAuthoritativeReceipt =
        !run.rejected &&
        ((resolvedServerId != null &&
                resolvedServerId.isNotEmpty &&
                (resolvedValidation?.toUpperCase() == 'ACCEPTED' ||
                    resolvedConfirmedMeters != null ||
                    resolvedLastConfirmed != null)) ||
            (existingState == RunState.synced &&
                (resolvedLastConfirmed != null ||
                    resolvedConfirmedMeters != null ||
                    (resolvedServerId != null && resolvedServerId.isNotEmpty))));

    final RunState targetState;
    if (run.rejected || existingState == RunState.rejected) {
      targetState = RunState.rejected;
    } else if (hasAuthoritativeReceipt) {
      targetState = RunState.synced;
    } else if (existingState == RunState.pendingSync ||
        existingState == RunState.syncFailed) {
      targetState = existingState!;
    } else if (run.syncState == RunState.pendingSync ||
        run.syncState == RunState.syncFailed) {
      targetState = run.syncState!;
    } else {
      // Never infer server synchronization from local presence alone.
      targetState = RunState.unverifiedLegacy;
    }

    final endedAt =
        run.ended ??
        run.started.add(
          run.elapsed > Duration.zero
              ? run.elapsed
              : const Duration(seconds: 1),
        );

    final nextHeader = <dynamic, dynamic>{
      if (existing != null) ...existing,
      'id': run.id,
      'started': run.started.toUtc().toIso8601String(),
      'elapsed': run.elapsed.inMilliseconds,
      'paused_ms': run.pausedSeconds * 1000,
      'elevation_gain': run.elevationGainMeters,
      'meters': run.meters,
      'count': idx,
      'state': targetState.name,
      'ended_at': endedAt.toUtc().toIso8601String(),
      if (resolvedServerId != null) 'session_id': resolvedServerId,
      if (resolvedValidation != null) 'validation_status': resolvedValidation,
      if (resolvedChallengeStatus != null)
        'challenge_sync_status': resolvedChallengeStatus,
      if (resolvedConfirmedMeters != null)
        'confirmed_metres': resolvedConfirmedMeters,
      if (resolvedLastConfirmed != null)
        'last_confirmed_at': resolvedLastConfirmed,
      if (resolvedAttempts > 0) 'attempt_count': resolvedAttempts,
      if (existing?['permanent_failure'] == true || run.permanentFailure)
        'permanent_failure': true,
      if (existing?['last_error_category'] != null || run.errorCategory != null)
        'last_error_category':
            existing?['last_error_category'] ?? run.errorCategory,
      if (existing?['last_error_message'] != null || run.errorMessage != null)
        'last_error_message':
            existing?['last_error_message'] ?? run.errorMessage,
      if (existing?['last_attempt_at'] != null || run.lastAttemptAt != null)
        'last_attempt_at':
            existing?['last_attempt_at'] ??
            run.lastAttemptAt!.toUtc().toIso8601String(),
      if (existing?['next_retry_at'] != null || run.nextRetryAt != null)
        'next_retry_at':
            existing?['next_retry_at'] ??
            run.nextRetryAt!.toUtc().toIso8601String(),
    };

    await box.putAll({
      for (final e in additions.entries) _point(run.id, e.key): e.value,
      key: nextHeader,
    });
    await box.flush();
    return _isHiveRunComplete(box, run.id, box.get(key), expectedCount: idx);
  }

  // Only this account's Hive journal contains authoritative raw GPS samples and sync metadata.
  Future<Box> get _journal =>
      _boxOpener?.call() ?? HiveService.instance.getBox('running_v1');
  String get _prefix => '${Uri.encodeComponent(accountId)}:session:';
  String _point(String id, int index) =>
      '${Uri.encodeComponent(accountId)}:fix:$id:$index';
  DateTime? _lastFlushAt;

  Future<void> record(
    RecordedRun run,
    RunState state,
    int count,
    Map<int, (int, RunCoordinate)> additions, {
    DateTime? end,
    Duration pausedDuration = Duration.zero,
    double elevationGainMeters = 0.0,
    bool autoPauseUsed = false,
  }) async {
    if (accountId.trim().isEmpty) {
      throw StateError('Account required to record GPS data.');
    }
    final box = await _journal;
    final key = '$_prefix${run.id}';
    final previous = box.get(key);
    if (previous != null && previous['ended_at'] != null) return;
    if (state == RunState.aborted) {
      await box.deleteAll([
        for (var i = 0; i < count; i++) _point(run.id, i),
        key,
      ]);
      await box.flush();
      _lastFlushAt = DateTime.now();
      return;
    }
    final prevState = previous is Map ? previous['state'] : null;
    final prevCount = previous is Map ? previous['count'] : null;
    final nowWall = DateTime.now();
    // Skip redundant header-only flushes within 10s when no new fixes arrived.
    if (additions.isEmpty &&
        end == null &&
        prevState == state.name &&
        prevCount == count &&
        _lastFlushAt != null &&
        nowWall.difference(_lastFlushAt!).inSeconds < 10) {
      return;
    }
    await box.putAll({
      for (final e in additions.entries)
        _point(run.id, e.key): [e.value.$1, ...e.value.$2.sample],
      key: {
        'id': run.id,
        'started': run.started.toUtc().toIso8601String(),
        'elapsed': run.elapsed.inMilliseconds,
        'paused_ms': pausedDuration.inMilliseconds,
        'elevation_gain': elevationGainMeters,
        'meters': run.meters,
        'count': count,
        'state': state.name,
        if (autoPauseUsed) 'auto_pause_enabled': true,
        if (end != null) 'ended_at': end.toUtc().toIso8601String(),
      },
    });
    if (additions.isNotEmpty ||
        end != null ||
        prevState != state.name ||
        _lastFlushAt == null ||
        nowWall.difference(_lastFlushAt!).inSeconds >= 10) {
      await box.flush();
      _lastFlushAt = nowWall;
    }
  }

  Future<List<Map>> sessions(Set<RunState> states) async {
    if (accountId.trim().isEmpty) return const [];
    final box = await _journal;
    return [
      for (final k in box.keys.whereType<String>().where(
        (k) => k.startsWith(_prefix),
      ))
        if (states.any((state) => state.name == box.get(k)['state']))
          Map.of(box.get(k) as Map),
    ];
  }

  Future<Map<String, dynamic>?> sessionHeader(String id) async {
    if (accountId.trim().isEmpty) return null;
    final box = await _journal;
    final raw = box.get('$_prefix$id');
    if (raw is! Map) return null;
    return Map<String, dynamic>.from(raw);
  }

  Future<bool> hasPendingUploads() async {
    final headers = await sessions({
      RunState.completed,
      RunState.pendingSync,
      RunState.syncFailed,
    });
    return headers.any((h) => h['permanent_failure'] != true);
  }

  Future<RecordedRun> restore(Map header) async {
    final box = await _journal;
    final legs = <List<RunCoordinate>>[];
    final count = (header['count'] as num?)?.toInt() ?? 0;
    final id = header['id'] as String;
    for (var i = 0; i < count; i++) {
      final row = box.get(_point(id, i));
      if (!_isValidCoordinateRow(row)) {
        throw StateError('Incomplete Hive GPS journal for run $id at point $i.');
      }
      final list = row as List;
      final segIndex = list[0] as int;
      while (legs.length <= segIndex) {
        legs.add([]);
      }
      legs[segIndex].add(RunCoordinate.fromJson(list.sublist(1)));
    }
    final endedRaw = header['ended_at'] as String?;
    return RecordedRun(
      id: id,
      started: DateTime.parse(header['started'] as String).toLocal(),
      ended: endedRaw != null ? DateTime.tryParse(endedRaw)?.toLocal() : null,
      elapsed: Duration(milliseconds: (header['elapsed'] as num).toInt()),
      pausedSeconds: ((header['paused_ms'] as num?)?.toInt() ?? 0) ~/ 1000,
      elevationGainMeters:
          (header['elevation_gain'] as num?)?.toDouble() ?? 0.0,
      pointCount: count,
      meters: (header['meters'] as num).toDouble(),
      route: legs,
      autoPauseUsed: header['auto_pause_enabled'] == true,
    );
  }

  /// Hydrates raw GPS route (and stored publicRoute) from Hive `running_v1` on demand.
  Future<RecordedRun> hydrateRun(RecordedRun summary) async {
    if (accountId.trim().isEmpty) {
      throw StateError('Account required to hydrate run coordinates.');
    }
    final hasRaw = summary.route.any((leg) => leg.isNotEmpty);
    final hasPublic = summary.publicRoute.any((leg) => leg.isNotEmpty);
    if (hasRaw && (hasPublic || summary.visibility != RunVisibility.standard)) {
      return summary;
    }
    final box = await _journal;
    final rawPublic = box.get(_publicRouteKey(summary.id));
    final restoredPublic = rawPublic is List
        ? _routeFromJson(rawPublic)
        : summary.publicRoute;
    if (hasRaw) {
      return summary.withRoute(
        summary.route,
        hydratedPublicRoute: restoredPublic,
      );
    }
    final header = await sessionHeader(summary.id);
    if (header == null) {
      return restoredPublic.isEmpty
          ? summary
          : summary.withRoute(
              summary.route,
              hydratedPublicRoute: restoredPublic,
            );
    }
    final restored = await restore(header);
    return summary.withRoute(
      restored.route,
      hydratedPublicRoute: restoredPublic,
    );
  }

  /// Measures SharedPreferences summary index size separately from Hive raw GPS storage.
  Future<RunStorageFootprint> measureStorageFootprint() async {
    if (accountId.trim().isEmpty) {
      return const RunStorageFootprint(
        summaryIndexBytes: 0,
        hiveJournalBytes: 0,
        runCount: 0,
        pointCount: 0,
      );
    }
    final prefs = await _prefs;
    final rawPrefs = prefs.getString(_key) ?? '';
    final summaryBytes = utf8.encode(rawPrefs).length;
    final box = await _journal;
    final acctPrefix = '${Uri.encodeComponent(accountId)}:';
    var hiveBytes = 0;
    var points = 0;
    var runs = 0;
    for (final k in box.keys.whereType<String>()) {
      if (!k.startsWith(acctPrefix)) continue;
      if (k.startsWith(_prefix)) runs++;
      if (k.contains(':fix:')) points++;
      final val = box.get(k);
      if (val != null) {
        hiveBytes += utf8.encode(jsonEncode(val)).length;
      }
    }
    return RunStorageFootprint(
      summaryIndexBytes: summaryBytes,
      hiveJournalBytes: hiveBytes,
      runCount: runs,
      pointCount: points,
    );
  }

  Future<bool> loadAutoPauseEnabled() async {
    if (accountId.trim().isEmpty) return false;
    final data = await load();
    return data['autoPauseEnabled'] == true;
  }

  Future<void> setAutoPauseEnabled(bool enabled) async {
    if (accountId.trim().isEmpty) {
      throw StateError('Account required to save run preferences.');
    }
    final data = await load();
    data['autoPauseEnabled'] = enabled;
    await save(data);
  }

  /// Returns general recorded activity history for this account independent of any challenge.
  Future<List<RecordedRun>> loadActivityHistory() async {
    final data = await recoverHistory();
    return (data['runs'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => RecordedRun.fromJson(Map<String, dynamic>.from(row)))
        .toList();
  }

  Future<void> mark(
    String id,
    RunState state, {
    double? confirmedMeters,
    String? serverId,
    int? attemptCount,
    DateTime? lastAttemptAt,
    DateTime? nextRetryAt,
    bool clearNextRetryAt = false,
    String? errorCategory,
    String? errorMessage,
    bool clearError = false,
    bool? permanentFailure,
    String? validationStatus,
    String? challengeSyncStatus,
    DateTime? lastConfirmedAt,
  }) async {
    final box = await _journal;
    final key = '$_prefix$id';
    final header = box.get(key) as Map;
    if (header['ended_at'] == null) throw StateError('Unfinished run');
    final next = <dynamic, dynamic>{
      ...header,
      'state': state.name,
      if (confirmedMeters != null) 'confirmed_metres': confirmedMeters,
      if (serverId != null) 'session_id': serverId,
      if (attemptCount != null) 'attempt_count': attemptCount,
      if (lastAttemptAt != null)
        'last_attempt_at': lastAttemptAt.toUtc().toIso8601String(),
      if (nextRetryAt != null)
        'next_retry_at': nextRetryAt.toUtc().toIso8601String(),
      if (errorCategory != null) 'last_error_category': errorCategory,
      if (errorMessage != null) 'last_error_message': errorMessage,
      if (permanentFailure != null) 'permanent_failure': permanentFailure,
      if (validationStatus != null) 'validation_status': validationStatus,
      if (challengeSyncStatus != null)
        'challenge_sync_status': challengeSyncStatus,
      if (lastConfirmedAt != null)
        'last_confirmed_at': lastConfirmedAt.toUtc().toIso8601String(),
    };
    if (clearNextRetryAt) {
      next.remove('next_retry_at');
    }
    if (clearError) {
      next.remove('last_error_category');
      next.remove('last_error_message');
      next.remove('permanent_failure');
    }
    await box.put(key, next);
    await box.flush();
  }

  // Reconcile Hive journal state into compact summary index in SharedPreferences.
  Future<Map<String, dynamic>> recoverHistory() async {
    if (accountId.trim().isEmpty) return {};
    final data = await load();
    final history = List<dynamic>.of(data['runs'] as List? ?? []);
    final byId = <String, Map<String, dynamic>>{};
    var changed = false;
    for (var i = 0; i < history.length; i++) {
      final raw = history[i];
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final rawRoute = map['route'];
      final rawPublicRoute = map['publicRoute'];
      final hasInlineRoute = rawRoute is List && rawRoute.isNotEmpty;
      final hasInlinePublic =
          rawPublicRoute is List && rawPublicRoute.isNotEmpty;
      if (hasInlineRoute || hasInlinePublic) {
        final full = RecordedRun.fromJson(map);
        final verified = await _ensureMigratedToHive(full);
        if (verified) {
          final compacted = full.toSummaryJson();
          history[i] = compacted;
          byId[full.id] = compacted;
          changed = true;
        } else {
          history[i] = map;
          byId[full.id] = map;
        }
      } else {
        history[i] = map;
        byId[map['id'] as String] = map;
      }
    }
    final committed = await sessions({
      RunState.completed,
      RunState.pendingSync,
      RunState.syncFailed,
      RunState.synced,
      RunState.rejected,
      RunState.unverifiedLegacy,
    });
    for (final header in committed) {
      final id = header['id'] as String;
      if (header['state'] == RunState.completed.name) {
        await mark(id, RunState.pendingSync);
        header['state'] = RunState.pendingSync.name;
      }
      final headerState = _parseRunState(header['state'] as String?);
      if (!byId.containsKey(id)) {
        final endedRaw = header['ended_at'] as String?;
        final summaryRun = RecordedRun(
          id: id,
          started: DateTime.parse(header['started'] as String).toLocal(),
          ended: endedRaw != null ? DateTime.tryParse(endedRaw)?.toLocal() : null,
          elapsed: Duration(milliseconds: (header['elapsed'] as num).toInt()),
          pausedSeconds: ((header['paused_ms'] as num?)?.toInt() ?? 0) ~/ 1000,
          elevationGainMeters:
              (header['elevation_gain'] as num?)?.toDouble() ?? 0.0,
          pointCount: (header['count'] as num?)?.toInt(),
          meters: (header['meters'] as num).toDouble(),
          rejected: headerState == RunState.rejected,
          route: const [],
          syncState: headerState,
          serverSessionId: header['session_id'] as String?,
          validationStatus: header['validation_status'] as String?,
          challengeSyncStatus: header['challenge_sync_status'] as String?,
          confirmedMeters: (header['confirmed_metres'] as num?)?.toDouble(),
          attemptCount: (header['attempt_count'] as num?)?.toInt() ?? 0,
          permanentFailure: header['permanent_failure'] == true,
          errorCategory: header['last_error_category'] as String?,
          errorMessage: header['last_error_message'] as String?,
          lastAttemptAt: header['last_attempt_at'] != null
              ? DateTime.tryParse(header['last_attempt_at'] as String)
              : null,
          nextRetryAt: header['next_retry_at'] != null
              ? DateTime.tryParse(header['next_retry_at'] as String)
              : null,
          lastConfirmedAt: header['last_confirmed_at'] != null
              ? DateTime.tryParse(header['last_confirmed_at'] as String)
              : null,
        );
        final summaryJson = summaryRun.toSummaryJson();
        history.add(summaryJson);
        byId[id] = summaryJson;
        data['joined'] ??= summaryRun.started.toIso8601String();
        changed = true;
      }

      final target = byId[id]!;
      void syncField(String jsonKey, dynamic value) {
        if (value == null) return;
        if (target[jsonKey] != value) {
          target[jsonKey] = value;
          changed = true;
        }
      }

      syncField('syncState', headerState?.name);
      syncField('serverSessionId', header['session_id']);
      syncField('validationStatus', header['validation_status']);
      syncField('challengeSyncStatus', header['challenge_sync_status']);
      syncField('confirmedMeters', header['confirmed_metres']);
      if ((header['attempt_count'] as num?)?.toInt() case final attempts?
          when attempts > 0) {
        syncField('attemptCount', attempts);
      }
      if (header['permanent_failure'] == true) {
        syncField('permanentFailure', true);
      }
      syncField('errorCategory', header['last_error_category']);
      syncField('errorMessage', header['last_error_message']);
      syncField('lastAttemptAt', header['last_attempt_at']);
      syncField('nextRetryAt', header['next_retry_at']);
      syncField('lastConfirmedAt', header['last_confirmed_at']);

      if (headerState == RunState.rejected && target['rejected'] != true) {
        target['rejected'] = true;
        changed = true;
      }
      final confirmed = header['confirmed_metres'];
      if (headerState == RunState.synced &&
          confirmed != null &&
          target['meters'] != confirmed) {
        target['meters'] = confirmed;
        changed = true;
      }
    }
    if (changed) {
      data['runs'] = history;
      await save(data);
    }
    return data;
  }

  Future<RecordedRun?> loadDraft() async {
    if (accountId.trim().isEmpty) return null;
    final drafts = await sessions({RunState.running, RunState.paused});
    if (drafts.isNotEmpty) return restore(drafts.last);
    final prefs = await _prefs;
    final value = prefs.getString('${_key}_draft');
    return value == null
        ? null
        : RecordedRun.fromJson(jsonDecode(value) as Map<String, dynamic>);
  }

  Future<void> saveDraft(RecordedRun? run) async {
    if (accountId.trim().isEmpty) return;
    final prefs = await _prefs;
    final saved = run == null
        ? await prefs.remove('${_key}_draft')
        : await prefs.setString('${_key}_draft', jsonEncode(run.toJson()));
    if (!saved) throw StateError('Could not save your recording.');
  }
}
