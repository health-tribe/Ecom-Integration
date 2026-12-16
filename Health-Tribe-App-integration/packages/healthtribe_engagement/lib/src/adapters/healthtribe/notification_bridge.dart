import 'dart:convert';
import '../../models/models.dart';
import '../../scheduler/scheduler.dart';
import '../../storage/store.dart';

/// Adapter to the host's existing flutter_local_notifications singleton.
/// Host callbacks must enumerate only the reserved engagement ID range.
abstract interface class LocalNotificationDriver {
  Future<bool> permitted();
  Future<void> upsert(int id, String channel, String title, String body,
      DateTime utc, String payload);
  Future<void> cancel(int id);
  Future<Set<int>> pendingIds();
}

enum RegistryEntryState { allocating, scheduled, cancelling, released }

class NotificationRegistryEntry {
  final int id;
  final String account;
  final String key;
  final RegistryEntryState state;
  final DateTime due;
  final DateTime expires;
  final String route;
  final DateTime updatedAt;
  const NotificationRegistryEntry({
    required this.id,
    required this.account,
    required this.key,
    required this.state,
    required this.due,
    required this.expires,
    required this.route,
    required this.updatedAt,
  });

  NotificationRegistryEntry copyWith({
    RegistryEntryState? state,
    DateTime? due,
    DateTime? expires,
    String? route,
    DateTime? updatedAt,
  }) =>
      NotificationRegistryEntry(
        id: id,
        account: account,
        key: key,
        state: state ?? this.state,
        due: due ?? this.due,
        expires: expires ?? this.expires,
        route: route ?? this.route,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'account': account,
        'key': key,
        'state': state.name,
        'due': due.toIso8601String(),
        'expires': expires.toIso8601String(),
        'route': route,
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory NotificationRegistryEntry.fromJson(Map<String, dynamic> j) =>
      NotificationRegistryEntry(
        id: j['id'] as int,
        account: j['account'] as String,
        key: j['key'] as String,
        state: RegistryEntryState.values.byName(j['state'] as String),
        due: DateTime.parse(j['due'] as String).toUtc(),
        expires: DateTime.parse(j['expires'] as String).toUtc(),
        route: j['route'] as String,
        updatedAt: DateTime.parse(j['updatedAt'] as String).toUtc(),
      );
}

/// Durable registry written before platform scheduling with two-phase crash
/// recovery, orphan reconciliation, external inventory awareness, and
/// collision-free account-scoped ID allocation.
class HealthTribeNotificationBridge implements ReconcilableNotificationPort {
  final LocalNotificationDriver driver;
  final KeyValuePort storage;
  final int firstId, lastId, maxPending;
  final ExternalNotificationInventory? externalInventory;
  final DateTime Function()? clock;

  HealthTribeNotificationBridge(this.driver, this.storage,
      {this.firstId = 900000,
      this.lastId = 999999,
      this.maxPending = 60,
      this.externalInventory,
      this.clock}) {
    if (firstId < 0 || lastId < firstId || maxPending < 1) {
      throw ArgumentError('Invalid notification bridge ID range or capacity');
    }
    final ownRange = IdRange(firstId, lastId);
    final reserved = externalInventory?.reservedIdRanges ?? const <IdRange>[];
    for (final range in reserved) {
      if (ownRange.overlaps(range)) {
        throw ArgumentError(
            'Engagement notification range [$firstId..$lastId] overlaps external reserved range [${range.start}..${range.end}]');
      }
    }
  }

  static const legacyRegistryKey = 'ht_engagement_notification_ids_v2';
  static const registryKey = 'ht_engagement_notification_registry_v3';
  static const channel = 'health_tribe_engagement';

  Future<Map<String, NotificationRegistryEntry>> _read() async {
    try {
      final raw = await storage.read(registryKey);
      if (raw != null) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        return decoded.map((k, v) => MapEntry(
            k,
            NotificationRegistryEntry.fromJson(
                Map<String, dynamic>.from(v as Map))));
      }
      final legacyRaw = await storage.read(legacyRegistryKey);
      if (legacyRaw == null) {
        return {};
      }
      final legacy = Map<String, int>.from(jsonDecode(legacyRaw) as Map);
      final now = (clock?.call() ?? DateTime.now()).toUtc();
      final migrated = <String, NotificationRegistryEntry>{};
      legacy.forEach((compound, id) {
        final sep = compound.indexOf(':');
        if (sep <= 0) return;
        final encodedAccount = compound.substring(0, sep);
        final key = compound.substring(sep + 1);
        final account = utf8.decode(base64Url.decode(encodedAccount));
        migrated[compound] = NotificationRegistryEntry(
          id: id,
          account: account,
          key: key,
          state: RegistryEntryState.scheduled,
          due: now,
          expires: now.add(const Duration(days: 7)),
          route: 'home',
          updatedAt: now,
        );
      });
      return migrated;
    } on FormatException {
      return {};
    } on TypeError {
      return {};
    }
  }

  void _pruneReleased(
      Map<String, NotificationRegistryEntry> entries, DateTime now,
      [Set<int> occupied = const <int>{}]) {
    final cutoff = now.subtract(const Duration(days: 7));
    entries.removeWhere((_, entry) =>
        entry.state == RegistryEntryState.released &&
        entry.expires.isBefore(cutoff) &&
        !occupied.contains(entry.id));
  }

  Future<void> _write(Map<String, NotificationRegistryEntry> entries) =>
      storage.write(registryKey,
          jsonEncode(entries.map((k, v) => MapEntry(k, v.toJson()))));

  String _scope(String account) => '${base64Url.encode(utf8.encode(account))}:';
  String _key(String account, String key) => '${_scope(account)}$key';

  bool _isExternalReserved(int id) {
    final ranges = externalInventory?.reservedIdRanges ?? const <IdRange>[];
    for (final range in ranges) {
      if (range.contains(id)) return true;
    }
    return false;
  }

  @override
  Future<List<ExternalNotificationEntry>> externalEntries() async =>
      externalInventory == null
          ? const <ExternalNotificationEntry>[]
          : await externalInventory!.activeEntries();

  Future<Set<int>> _externalIds() async {
    final items = await externalEntries();
    return items.map((e) => e.id).toSet();
  }

  @override
  Future<bool> permitted() => driver.permitted();

  @override
  Future<int?> availableCapacity() async {
    final driverPending = await driver.pendingIds();
    final extIds = await _externalIds();
    final occupied = <int>{...driverPending, ...extIds};
    final remaining = maxPending - occupied.length;
    return remaining < 0 ? 0 : remaining;
  }

  int _allocateId(
      Map<String, NotificationRegistryEntry> entries, Set<int> occupied) {
    final reserved = entries.values.map((e) => e.id).toSet()..addAll(occupied);
    for (var n = firstId; n <= lastId; n++) {
      if (!reserved.contains(n) && !_isExternalReserved(n)) {
        return n;
      }
    }
    final released = entries.values
        .where((e) =>
            e.state == RegistryEntryState.released &&
            !occupied.contains(e.id) &&
            !_isExternalReserved(e.id))
        .toList()
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    if (released.isNotEmpty) {
      final candidate = released.first;
      entries.remove(_key(candidate.account, candidate.key));
      return candidate.id;
    }
    throw StateError('Engagement notification IDs exhausted');
  }

  @override
  Future<void> schedule(String account, Candidate candidate, String message,
      DateTime time) async {
    final now = (clock?.call() ?? time).toUtc();
    if (!candidate.expires.isAfter(now) || !candidate.expires.isAfter(time)) {
      return;
    }
    final entries = await _read();
    final k = _key(account, candidate.key);
    final driverPending = await driver.pendingIds();
    final extIds = await _externalIds();
    final occupied = <int>{...driverPending, ...extIds};

    var existing = entries[k];
    int id;
    if (existing != null &&
        !extIds.contains(existing.id) &&
        !_isExternalReserved(existing.id)) {
      id = existing.id;
    } else {
      id = _allocateId(entries, occupied);
    }

    if (!occupied.contains(id) && occupied.length >= maxPending) {
      throw NotificationCapacityException(
          'Pending notification capacity reached ($maxPending)');
    }

    final pendingEntry = NotificationRegistryEntry(
      id: id,
      account: account,
      key: candidate.key,
      state: RegistryEntryState.allocating,
      due: time.toUtc(),
      expires: candidate.expires.toUtc(),
      route: candidate.route.name,
      updatedAt: now,
    );
    _pruneReleased(entries, now, occupied);
    entries[k] = pendingEntry;
    await _write(entries);

    await driver.upsert(
        id,
        channel,
        'Health Tribe',
        message,
        time.toUtc(),
        jsonEncode({
          'v': 1,
          'account': account,
          'key': candidate.key,
          'route': candidate.route.name
        }));

    entries[k] = pendingEntry.copyWith(
        state: RegistryEntryState.scheduled,
        updatedAt: (clock?.call() ?? time).toUtc());
    await _write(entries);
  }

  @override
  Future<void> cancel(String account, String key) async {
    final entries = await _read();
    final k = _key(account, key);
    final entry = entries[k];
    if (entry == null) return;
    if (entry.state == RegistryEntryState.released) return;

    entries[k] = entry.copyWith(
        state: RegistryEntryState.cancelling,
        updatedAt: (clock?.call() ?? DateTime.now()).toUtc());
    await _write(entries);

    await driver.cancel(entry.id);

    entries[k] = entry.copyWith(
        state: RegistryEntryState.released,
        updatedAt: (clock?.call() ?? DateTime.now()).toUtc());
    _pruneReleased(entries, (clock?.call() ?? DateTime.now()).toUtc());
    await _write(entries);
  }

  @override
  Future<void> cancelAccount(String account) async {
    final entries = await _read();
    final scope = _scope(account);
    final activeKeys = entries.entries
        .where((e) =>
            e.key.startsWith(scope) &&
            e.value.state != RegistryEntryState.released)
        .map((e) => e.key)
        .toList();
    if (activeKeys.isEmpty) return;

    final now = (clock?.call() ?? DateTime.now()).toUtc();
    for (final k in activeKeys) {
      entries[k] = entries[k]!
          .copyWith(state: RegistryEntryState.cancelling, updatedAt: now);
    }
    await _write(entries);

    final cancelled = <String>[];
    Object? firstError;
    for (final k in activeKeys) {
      try {
        await driver.cancel(entries[k]!.id);
        cancelled.add(k);
      } catch (e) {
        firstError ??= e;
      }
    }

    final doneAt = (clock?.call() ?? DateTime.now()).toUtc();
    for (final k in cancelled) {
      entries[k] = entries[k]!
          .copyWith(state: RegistryEntryState.released, updatedAt: doneAt);
    }
    await _write(entries);
    if (firstError != null) {
      throw firstError;
    }
  }

  /// Reconcile local persistent registry with the platform's pending IDs,
  /// completing interrupted schedules/cancellations and removing orphans.
  @override
  Future<NotificationReconciliation> reconcile(
      {String? activeAccount,
      Set<String> validKeys = const {},
      DateTime? now}) async {
    final currentNow = (now ?? clock?.call() ?? DateTime.now()).toUtc();
    final entries = await _read();
    final driverPending = await driver.pendingIds();
    final extIds = await _externalIds();

    final ownedActiveIds = <int>{};
    final activeKeys = <String>{};
    var cancelledOrphans = 0;
    var recoveredCancels = 0;
    var recoveredSchedules = 0;

    for (final mapEntry in entries.entries.toList()) {
      final k = mapEntry.key;
      final entry = mapEntry.value;
      final isActiveAccount =
          activeAccount != null && entry.account == activeAccount;
      final isValid = isActiveAccount &&
          validKeys.contains(entry.key) &&
          entry.expires.isAfter(currentNow);

      switch (entry.state) {
        case RegistryEntryState.cancelling:
          if (driverPending.contains(entry.id)) {
            await driver.cancel(entry.id);
          }
          entries[k] = entry.copyWith(
              state: RegistryEntryState.released, updatedAt: currentNow);
          recoveredCancels++;
        case RegistryEntryState.allocating:
          if (isValid && driverPending.contains(entry.id)) {
            entries[k] = entry.copyWith(
                state: RegistryEntryState.scheduled, updatedAt: currentNow);
            ownedActiveIds.add(entry.id);
            activeKeys.add(entry.key);
            recoveredSchedules++;
          } else {
            if (driverPending.contains(entry.id)) {
              await driver.cancel(entry.id);
              cancelledOrphans++;
            }
            entries[k] = entry.copyWith(
                state: RegistryEntryState.released, updatedAt: currentNow);
          }
        case RegistryEntryState.scheduled:
          if (!isValid) {
            if (driverPending.contains(entry.id)) {
              await driver.cancel(entry.id);
              cancelledOrphans++;
            }
            entries[k] = entry.copyWith(
                state: RegistryEntryState.released, updatedAt: currentNow);
          } else if (driverPending.contains(entry.id)) {
            ownedActiveIds.add(entry.id);
            activeKeys.add(entry.key);
          } else {
            entries[k] = entry.copyWith(
                state: RegistryEntryState.released, updatedAt: currentNow);
          }
        case RegistryEntryState.released:
          break;
      }
    }

    for (final id in driverPending) {
      if (id >= firstId &&
          id <= lastId &&
          !_isExternalReserved(id) &&
          !extIds.contains(id) &&
          !ownedActiveIds.contains(id)) {
        await driver.cancel(id);
        cancelledOrphans++;
      }
    }

    final pruneCutoff = currentNow.subtract(const Duration(days: 7));
    entries.removeWhere((_, entry) =>
        entry.state == RegistryEntryState.released &&
        entry.expires.isBefore(pruneCutoff) &&
        !driverPending.contains(entry.id));

    await _write(entries);
    return NotificationReconciliation(
      activeKeys: activeKeys,
      cancelledOrphans: cancelledOrphans,
      recoveredCancels: recoveredCancels,
      recoveredSchedules: recoveredSchedules,
      externalOccupied: extIds.length,
    );
  }

  /// Inspect the current persisted registry entries (read-only).
  Future<List<NotificationRegistryEntry>> inspectRegistry() async =>
      (await _read()).values.toList();

  /// Recover from a crash between persistence and platform scheduling. Host calls
  /// at startup before activating an account; the service then recomputes plans.
  Future<void> resetOwnedSchedules() async {
    final entries = await _read();
    final driverPending = await driver.pendingIds();
    final extIds = await _externalIds();
    final toCancel = <int>{
      ...entries.values
          .where((e) => e.state != RegistryEntryState.released)
          .map((e) => e.id),
      ...driverPending.where((id) =>
          id >= firstId &&
          id <= lastId &&
          !_isExternalReserved(id) &&
          !extIds.contains(id)),
    };
    for (final id in toCancel) {
      await driver.cancel(id);
    }
    await _write({});
  }
}
