import '../../core/config.dart';
import '../../models/models.dart';
import 'wire.dart';

/// Only confirmed domain events enter the timeline. Device sync is not proof of
/// meaningful activity; the caller supplies an authoritative daily target.
class ActivityEvents {
  final CalendarPolicy calendar;
  const ActivityEvents({this.calendar = const CalendarPolicy()});

  EngagementEvent? stepGoal(
      {required String account,
      required Map<String, dynamic> row,
      required DateTime observedAt,
      required int target}) {
    final day = wireString(row['date']);
    final recorded = wireTime(row['recorded_at']);
    final steps = wireInt(row['steps']);
    if (row['success'] != true ||
        row['sync_status'] != 'SYNCED' ||
        day == null ||
        recorded == null ||
        recorded.isAfter(observedAt) ||
        calendar.day(recorded) != day ||
        target <= 0 ||
        steps == null ||
        steps < target) {
      return null;
    }
    return EngagementEvent(
        id: 'step-goal:$day',
        accountId: account,
        type: EventType.stepGoalCompleted,
        occurredAt: recorded,
        activityDay: day,
        syncedAt: observedAt);
  }

  /// Imports historical step records from a verified steps history payload,
  /// strictly separating activity time (`recorded_at`) from synchronization
  /// time (`syncedAt`) and safely ignoring rows with missing/invalid data.
  List<EngagementEvent> stepGoalHistory(
      {required String account,
      required List<Map<String, dynamic>> rows,
      required DateTime syncedAt,
      required int target}) {
    if (target <= 0 || account.trim().isEmpty) {
      return const [];
    }
    final out = <EngagementEvent>[];
    for (final row in rows) {
      final day = wireString(row['date']);
      final recorded = wireTime(row['recorded_at']);
      final steps = wireInt(row['steps']);
      final syncStatus = wireString(row['sync_status']);
      final ok = row['success'] == null ? true : row['success'] == true;
      if (!ok ||
          (syncStatus != null && syncStatus != 'SYNCED') ||
          day == null ||
          recorded == null ||
          recorded.isAfter(syncedAt) ||
          calendar.day(recorded) != day ||
          steps == null ||
          steps < target) {
        continue;
      }
      out.add(EngagementEvent(
          id: 'step-goal:$day',
          accountId: account,
          type: EventType.stepGoalCompleted,
          occurredAt: recorded,
          activityDay: day,
          syncedAt: syncedAt,
          historicalImport: true));
    }
    return out;
  }

  /// Imports historical acknowledged activities (meals, runs, workouts, water,
  /// meditation), skipping rows with missing timestamps, identities or acks.
  List<EngagementEvent> confirmedHistory(
      {required String account,
      required List<Map<String, dynamic>> rows,
      required DateTime syncedAt}) {
    if (account.trim().isEmpty) {
      return const [];
    }
    const allowed = {
      'mealLogged': EventType.mealLogged,
      'runCompleted': EventType.runCompleted,
      'workoutCompleted': EventType.workoutCompleted,
      'waterLogged': EventType.waterLogged,
      'meditationCompleted': EventType.meditationCompleted,
    };
    final out = <EngagementEvent>[];
    for (final row in rows) {
      if (row['acknowledged'] != true) {
        continue;
      }
      final rawType = wireString(row['type']);
      final type = rawType == null ? null : allowed[rawType];
      final entityId = wireString(row['entity_id']);
      final occurredAt = wireTime(row['occurred_at']);
      if (type == null ||
          entityId == null ||
          occurredAt == null ||
          occurredAt.isAfter(syncedAt)) {
        continue;
      }
      out.add(EngagementEvent(
          id: '${type.name}:$entityId',
          accountId: account,
          type: type,
          entityId: entityId,
          occurredAt: occurredAt,
          activityDay: calendar.day(occurredAt),
          syncedAt: syncedAt,
          historicalImport: true));
    }
    return out;
  }

  /// Invoke only after acknowledged meal save / run sync / workout completion.
  /// Never pass an image scan, local-only pending run or a refresh timestamp.
  EngagementEvent? confirmed(
      {required String account,
      required EventType type,
      required String entityId,
      required DateTime occurredAt,
      required DateTime observedAt,
      required bool acknowledged}) {
    if (!acknowledged ||
        entityId.isEmpty ||
        occurredAt.isAfter(observedAt) ||
        !const {
          EventType.mealLogged,
          EventType.runCompleted,
          EventType.workoutCompleted,
          EventType.waterLogged,
          EventType.meditationCompleted
        }.contains(type)) {
      return null;
    }
    return EngagementEvent(
        id: '${type.name}:$entityId',
        accountId: account,
        type: type,
        entityId: entityId,
        occurredAt: occurredAt,
        activityDay: calendar.day(occurredAt),
        syncedAt: observedAt);
  }
}
