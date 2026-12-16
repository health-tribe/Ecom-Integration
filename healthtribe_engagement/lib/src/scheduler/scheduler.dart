import '../models/models.dart';

/// Inclusive integer ID range reserved for a notification subsystem.
class IdRange {
  final int start;
  final int end;
  const IdRange(this.start, this.end);

  bool contains(int id) => id >= start && id <= end;
  bool overlaps(IdRange other) => start <= other.end && other.start <= end;
}

/// Active notification entry owned by an external reminder service
/// (for example meal or challenge reminders) outside the engagement engine.
class ExternalNotificationEntry {
  final int id;
  final String source;
  final DateTime? scheduledAt;
  final String? channel;
  const ExternalNotificationEntry(
      {required this.id, required this.source, this.scheduledAt, this.channel});
}

/// Read-only inventory interface allowing future integration to account for
/// existing meal and challenge reminders without modifying those services.
abstract interface class ExternalNotificationInventory {
  Future<List<ExternalNotificationEntry>> activeEntries();
  List<IdRange> get reservedIdRanges;
}

class NotificationCapacityException extends StateError {
  NotificationCapacityException(super.message);
}

class NotificationReconciliation {
  final Set<String> activeKeys;
  final int cancelledOrphans;
  final int recoveredCancels;
  final int recoveredSchedules;
  final int externalOccupied;
  const NotificationReconciliation(
      {required this.activeKeys,
      this.cancelledOrphans = 0,
      this.recoveredCancels = 0,
      this.recoveredSchedules = 0,
      this.externalOccupied = 0});
}

abstract interface class NotificationPort {
  Future<bool> permitted();

  /// Idempotent upsert by account + candidate key. Must not use unstable hashes.
  Future<void> schedule(
      String account, Candidate candidate, String message, DateTime time);
  Future<void> cancel(String account, String key);
  Future<void> cancelAccount(String account);
}

/// Optional reconciliation and capacity interface implemented by hardened ports.
abstract interface class ReconcilableNotificationPort
    implements NotificationPort {
  Future<NotificationReconciliation> reconcile(
      {String? activeAccount, Set<String> validKeys = const {}, DateTime? now});
  Future<int?> availableCapacity();
  Future<List<ExternalNotificationEntry>> externalEntries();
}

class ScheduledNotice {
  final String account;
  final Candidate candidate;
  final String message;
  final DateTime time;
  const ScheduledNotice(this.account, this.candidate, this.message, this.time);
}

class FakeNotificationPort implements ReconcilableNotificationPort {
  bool permission = true;
  int maxPending;
  final ExternalNotificationInventory? externalInventory;
  final Map<String, ScheduledNotice> pending = {};
  final List<String> cancelledLog = [];
  FakeNotificationPort({this.maxPending = 60, this.externalInventory});
  String _id(String a, String k) => '$a\u0000$k';
  @override
  Future<bool> permitted() async => permission;

  @override
  Future<List<ExternalNotificationEntry>> externalEntries() async =>
      externalInventory == null
          ? const <ExternalNotificationEntry>[]
          : await externalInventory!.activeEntries();

  @override
  Future<int?> availableCapacity() async {
    final ext = (await externalEntries()).length;
    final remaining = maxPending - pending.length - ext;
    return remaining < 0 ? 0 : remaining;
  }

  @override
  Future<void> schedule(String account, Candidate candidate, String message,
      DateTime time) async {
    final id = _id(account, candidate.key);
    if (!pending.containsKey(id)) {
      final avail = await availableCapacity();
      if (avail != null && avail <= 0) {
        throw NotificationCapacityException(
            'Pending notification capacity reached');
      }
    }
    pending[id] = ScheduledNotice(account, candidate, message, time);
  }

  @override
  Future<void> cancel(String account, String key) async {
    final removed = pending.remove(_id(account, key));
    if (removed != null) {
      cancelledLog.add('$account:$key');
    }
  }

  @override
  Future<void> cancelAccount(String account) async {
    final keys = pending.entries
        .where((e) => e.value.account == account)
        .map((e) => e.key)
        .toList();
    for (final k in keys) {
      final removed = pending.remove(k);
      if (removed != null) {
        cancelledLog.add('${removed.account}:${removed.candidate.key}');
      }
    }
  }

  @override
  Future<NotificationReconciliation> reconcile(
      {String? activeAccount,
      Set<String> validKeys = const {},
      DateTime? now}) async {
    var orphans = 0;
    final active = <String>{};
    for (final entry in pending.entries.toList()) {
      final n = entry.value;
      final expired = now != null && !n.candidate.expires.isAfter(now);
      final keep = activeAccount != null &&
          n.account == activeAccount &&
          validKeys.contains(n.candidate.key) &&
          !expired;
      if (!keep) {
        pending.remove(entry.key);
        cancelledLog.add('${n.account}:${n.candidate.key}');
        orphans++;
      } else {
        active.add(n.candidate.key);
      }
    }
    final ext = externalInventory == null
        ? 0
        : (await externalInventory!.activeEntries()).length;
    return NotificationReconciliation(
        activeKeys: active, cancelledOrphans: orphans, externalOccupied: ext);
  }
}
