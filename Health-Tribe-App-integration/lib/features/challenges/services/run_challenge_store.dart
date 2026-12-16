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
    const radians = math.pi / 180;
    final lat = (other.latitude - latitude) * radians;
    final lon = (other.longitude - longitude) * radians;
    final a =
        math.pow(math.sin(lat / 2), 2) +
        math.cos(latitude * radians) *
            math.cos(other.latitude * radians) *
            math.pow(math.sin(lon / 2), 2);
    return 12742000 * math.asin(math.sqrt(a.clamp(0, 1)));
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

class RecordedRun {
  const RecordedRun({
    required this.id,
    required this.started,
    required this.elapsed,
    required this.meters,
    required this.route,
    this.rejected = false,
    this.sharePhoto = false,
    this.visibility = RunVisibility.privateOnly,
    this.publicRoute = const [],
    this.photoPath,
    this.storyId,
    this.uploadedMedia = const [],
  });

  final String id;
  final DateTime started;
  final Duration elapsed;
  final double meters;
  final List<List<RunCoordinate>> route;
  final bool rejected;
  final bool sharePhoto;
  final RunVisibility visibility;
  final List<List<RunCoordinate>> publicRoute;
  final String? photoPath;
  final String? storyId;
  final List<String> uploadedMedia;

  // Keep local sharing choices when a background sync changes validation.
  RecordedRun withValidation(RecordedRun result) => RecordedRun(
    id: id,
    started: started,
    elapsed: elapsed,
    meters: result.meters,
    route: route,
    rejected: result.rejected,
    sharePhoto: sharePhoto,
    visibility: visibility,
    publicRoute: publicRoute,
    photoPath: photoPath,
    storyId: storyId,
    uploadedMedia: uploadedMedia,
  );

  RecordedRun withPhoto(String? path) => RecordedRun(
    id: id,
    started: started,
    elapsed: elapsed,
    meters: meters,
    route: route,
    rejected: rejected,
    sharePhoto: sharePhoto,
    visibility: visibility,
    publicRoute: publicRoute,
    photoPath: path,
    storyId: storyId,
    uploadedMedia: uploadedMedia,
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
    elapsed: elapsed,
    meters: meters,
    route: route,
    rejected: rejected,
    sharePhoto: chosen != RunVisibility.privateOnly && (includePhoto ?? sharePhoto),
    visibility: chosen,
    publicRoute: shared,
    photoPath: photoPath,
    storyId: storyId,
    uploadedMedia: uploadedMedia,
  );

  factory RecordedRun.fromJson(Map<String, dynamic> json) => RecordedRun(
    id: json['id'] as String,
    started: DateTime.parse(json['started'] as String),
    elapsed: Duration(milliseconds: json['elapsed'] as int),
    meters: (json['meters'] as num).toDouble(),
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
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'started': started.toIso8601String(),
    'elapsed': elapsed.inMilliseconds,
    'meters': meters,
    'route': _routeToJson(route),
    if (rejected) 'rejected': true,
    'sharePhoto': sharePhoto,
    'visibility': visibility.name,
    'publicRoute': _routeToJson(publicRoute),
    'photo': photoPath,
    'story': storyId,
    'media': uploadedMedia,
  };
}

int runDayIndex(DateTime start, DateTime date) {
  DateTime day(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);
  return day(date).difference(day(start)).inDays + 1;
}

// Promotional Run Your Way only. Credit distance on the local start date.
const runChallengeDays = 10;
const int runChallengeGoalMeters = 1;
const double runMinimumSaveMeters = 1;

class RunDailyProgress {
  RunDailyProgress(DateTime? joined, Iterable<RecordedRun> runs) {
    if (joined == null) return;
    final start = joined.toLocal();
    for (final run in runs) {
      final day = runDayIndex(start, run.started.toLocal());
      if (run.rejected ||
          day < 1 ||
          day > runChallengeDays ||
          !run.meters.isFinite ||
          run.meters <= 0)
        continue;
      _meters[day] = metersOn(day) + run.meters;
    }
  }

  final _meters = <int, double>{};
  double metersOn(int day) => _meters[day] ?? 0;
  late final completedDays = _meters.keys
      .where((day) => metersOn(day) >= runChallengeGoalMeters)
      .toSet();
  // Excess distance cannot satisfy a later day's goal.
  double get creditedMeters => _meters.values.fold<double>(
    0, (sum, meters) => sum + math.min(meters, runChallengeGoalMeters.toDouble()),
  );
  bool get complete => completedDays.length == runChallengeDays;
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
    final prefs = await _prefs;
    final value = prefs.getString(_key);
    return value == null ? {} : jsonDecode(value) as Map<String, dynamic>;
  }

  Future<void> save(Map<String, dynamic> data) async {
    final prefs = await _prefs;
    if (!await prefs.setString(_key, jsonEncode(data))) {
      throw StateError('Could not save your run.');
    }
  }

  // The promotion keeps its original private history and sharing format.
  // Only this account's journal contains raw samples and sync metadata.
  Future<Box> get _journal =>
      _boxOpener?.call() ?? HiveService.instance.getBox('running_v1');
  String get _prefix => '${Uri.encodeComponent(accountId)}:session:';
  String _point(String id, int index) =>
      '${Uri.encodeComponent(accountId)}:fix:$id:$index';

  Future<void> record(
    RecordedRun run,
    RunState state,
    int count,
    Map<int, (int, RunCoordinate)> additions, {
    DateTime? end,
  }) async {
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
      return;
    }
    await box.putAll({
      for (final e in additions.entries)
        _point(run.id, e.key): [e.value.$1, ...e.value.$2.sample],
      key: {
        'id': run.id,
        'started': run.started.toUtc().toIso8601String(),
        'elapsed': run.elapsed.inMilliseconds,
        'meters': run.meters,
        'count': count,
        'state': state.name,
        if (end != null) 'ended_at': end.toUtc().toIso8601String(),
      },
    });
    await box.flush();
  }

  Future<List<Map>> sessions(Set<RunState> states) async {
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
    for (var i = 0; i < header['count']; i++) {
      final row = box.get(_point(header['id'], i)) as List;
      if (row.first == legs.length) legs.add([]);
      legs[row.first].add(RunCoordinate.fromJson(row.sublist(1)));
    }
    return RecordedRun(
      id: header['id'],
      started: DateTime.parse(header['started']).toLocal(),
      elapsed: Duration(milliseconds: header['elapsed']),
      meters: header['meters'],
      route: legs,
    );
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

  // Reconcile a process exit between journal commit and promotion review.
  Future<Map<String, dynamic>> recoverHistory() async {
    final data = await load();
    final history = List<dynamic>.of(data['runs'] as List? ?? []);
    final byId = {for (final row in history) row['id']: row};
    var changed = false;
    final committed = await sessions({
      RunState.completed,
      RunState.pendingSync,
      RunState.syncFailed,
      RunState.synced,
      RunState.rejected,
    });
    for (final header in committed) {
      final id = header['id'];
      if (header['state'] == RunState.completed.name)
        await mark(id, RunState.pendingSync);
      if (!byId.containsKey(id)) {
        final run = await restore(header);
        history.add(byId[id] = run.toJson());
        data['joined'] ??= run.started.toIso8601String();
        changed = true;
      }
      if (header['state'] == RunState.rejected.name &&
          byId[id]['rejected'] != true) {
        byId[id]['rejected'] = true;
        changed = true;
      }
      final confirmed = header['confirmed_metres'];
      if (header['state'] == RunState.synced.name &&
          confirmed != null &&
          byId[id]['meters'] != confirmed) {
        byId[id]['meters'] = confirmed;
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
    final drafts = await sessions({RunState.running, RunState.paused});
    if (drafts.isNotEmpty) return restore(drafts.last);
    final prefs = await _prefs;
    final value = prefs.getString('${_key}_draft');
    return value == null
        ? null
        : RecordedRun.fromJson(jsonDecode(value) as Map<String, dynamic>);
  }

  Future<void> saveDraft(RecordedRun? run) async {
    final prefs = await _prefs;
    final saved = run == null
        ? await prefs.remove('${_key}_draft')
        : await prefs.setString('${_key}_draft', jsonEncode(run.toJson()));
    if (!saved) throw StateError('Could not save your recording.');
  }
}
