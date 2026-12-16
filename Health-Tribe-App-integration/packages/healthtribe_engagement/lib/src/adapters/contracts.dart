import '../models/snapshots.dart';
import '../models/models.dart';

/// Host must normalize authenticated, existing domain data. Never poll or mutate.
abstract interface class DomainSnapshotPort {
  Future<DomainSnapshots> readCached(String accountId);
}

abstract interface class ActionPort {
  Future<bool> open(String accountId, RouteTarget target, {String? entityId});
}

class KnownPaths {
  static const stepsSync = '/api/v1/activity/steps/sync';
  static const stepsToday = '/api/v1/activity/steps/today';
  static const stepsHistory = '/api/v1/activity/steps/history';
  static const scanFood = '/api/nutrition/scan-food';
}

class FixtureSnapshotPort implements DomainSnapshotPort {
  final Map<String, DomainSnapshots> fixtures = {};
  @override
  Future<DomainSnapshots> readCached(String accountId) async =>
      fixtures[accountId] ?? const DomainSnapshots();
}
