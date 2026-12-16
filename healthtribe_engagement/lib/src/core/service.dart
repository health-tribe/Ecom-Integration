import 'dart:async';
import 'dart:math' as math;
import '../adapters/contracts.dart';
import '../analytics/metrics.dart';
import '../cart_recovery/cart_recovery.dart';
import '../checkout_recovery/checkout_recovery.dart';
import '../comeback/app_comeback.dart';
import '../comeback/comeback.dart';
import '../habit_formation/daily_mission.dart';
import '../lifecycle/lifecycle.dart';
import '../messages/catalog.dart';
import '../models/models.dart';
import '../models/snapshots.dart';
import '../payment_recovery/payment_recovery.dart';
import '../rules/context.dart';
import '../rules/domain_rules.dart';
import '../scheduler/scheduler.dart';
import '../scheduler/selector.dart';
import '../storage/profile.dart';
import '../storage/store.dart';
import 'config.dart';

/// One service instance per host process. All public operations are serialized.
/// Storage, platform, and notification driver failures are isolated so the
/// engagement module never disrupts host application execution.
class EngagementService {
  final EngagementStore store;
  final NotificationPort notifications;
  final DateTime Function() clock;
  final CalendarPolicy calendar;
  final EngagementConfig config;
  final List<EngagementRule> rules;
  final ExternalNotificationInventory? externalInventory;
  final void Function(String stage, Object error, StackTrace stackTrace)?
      onError;

  Future<void> _tail = Future.value();
  String? _account;
  Profile? _profile;
  DomainSnapshots _snapshots = const DomainSnapshots();
  Selection? _lastSelection;
  final Map<String, DateTime> _fences = {};
  String? _lastError;

  EngagementService(
      {required this.store,
      required this.notifications,
      required this.clock,
      this.calendar = const CalendarPolicy(),
      this.config = const EngagementConfig(),
      this.externalInventory,
      this.onError,
      List<EngagementRule>? rules})
      : rules = rules ??
            [
              HealthRule(),
              ChallengeRule(),
              WalletRule(),
              CartRecoveryRule(),
              CheckoutRecoveryRule(),
              PaymentRecoveryRule(),
              ComebackRule(),
              AppComebackRule(),
              MilestoneRule()
            ] {
    config.validate();
  }

  Future<T> _serial<T>(Future<T> Function() op) {
    final result = _tail.then((_) => op());
    _tail = result.then<void>((_) {}, onError: (Object e, StackTrace s) {});
    return result;
  }

  void _recordError(String stage, Object error, StackTrace st) {
    _lastError = '$stage: $error';
    _profile?.count('error.$stage');
    onError?.call(stage, error, st);
  }

  Future<T?> _guardIo<T>(String stage, Future<T> Function() op) async {
    try {
      return await op();
    } on NotificationCapacityException {
      rethrow;
    } on Exception catch (e, st) {
      _recordError(stage, e, st);
      return null;
    } on StateError catch (e, st) {
      _recordError(stage, e, st);
      return null;
    }
  }

  Future<bool> _safeSave(Profile p, {String stage = 'storage_save'}) async {
    try {
      await store.save(p);
      return true;
    } on Exception catch (e, st) {
      _recordError(stage, e, st);
      return false;
    } on StateError catch (e, st) {
      _recordError(stage, e, st);
      return false;
    }
  }

  Profile get _p =>
      _profile ?? (throw StateError('No active engagement account'));
  String? get activeAccount => _account;
  String? get lastError => _lastError;

  Future<void> activate(String account) => _serial(() async {
        if (account.trim().isEmpty) {
          throw ArgumentError('Empty account');
        }
        final previousAccount = _account;
        final previousProfile = _profile;
        if (previousAccount != null) {
          await _guardIo('cancel_previous_account',
              () => notifications.cancelAccount(previousAccount));
          if (previousProfile != null && previousAccount != account) {
            previousProfile.scheduled.clear();
            await _safeSave(previousProfile, stage: 'save_previous_account');
          }
        }
        _account = null;
        _profile = null;
        _snapshots = const DomainSnapshots();
        _lastSelection = null;
        _fences.clear();

        Profile? loaded;
        var loadFailed = false;
        try {
          loaded = await store.load(account);
        } on Exception catch (e, st) {
          _recordError('storage_load', e, st);
          loadFailed = true;
        } on StateError catch (e, st) {
          _recordError('storage_load', e, st);
          loadFailed = true;
        }
        if (loadFailed) {
          await _guardIo('cancel_on_load_failure',
              () => notifications.cancelAccount(account));
          return;
        }
        final p = loaded ?? Profile(account);
        if (p.accountId != account) {
          _recordError(
              'account_mismatch',
              StateError(
                  'Account mismatch: expected $account, got ${p.accountId}'),
              StackTrace.current);
          await _guardIo(
              'cancel_on_mismatch', () => notifications.cancelAccount(account));
          return;
        }
        final now = clock().toUtc();
        if (notifications is ReconcilableNotificationPort) {
          final reconciler = notifications as ReconcilableNotificationPort;
          final rec = await _guardIo(
              'reconcile',
              () => reconciler.reconcile(
                    activeAccount: account,
                    validKeys: p.scheduled.keys.toSet(),
                    now: now,
                  ));
          if (rec != null) {
            for (final entry in p.scheduled.entries.toList()) {
              if (!entry.value.due.isAfter(now)) {
                if (rec.activeKeys.contains(entry.key)) {
                  await _guardIo('cancel_due_elapsed',
                      () => notifications.cancel(account, entry.key));
                }
                p.handled[entry.key] = entry.value.due;
                p.elapsed[entry.key] = entry.value;
                p.scheduled.remove(entry.key);
                p.count('notification.due_elapsed');
              } else if (!entry.value.expires.isAfter(now)) {
                if (rec.activeKeys.contains(entry.key)) {
                  await _guardIo('cancel_expired',
                      () => notifications.cancel(account, entry.key));
                }
                p.scheduled.remove(entry.key);
                p.count('notification.expired');
                p.recordCancellation(
                    'expired:${entry.key}@${now.toIso8601String()}');
              } else if (!rec.activeKeys.contains(entry.key)) {
                // Missing on platform (dropped by OS or interrupted write); allow reschedule.
                p.scheduled.remove(entry.key);
              }
            }
          } else {
            p.scheduled.clear();
          }
        } else {
          await _guardIo('cancel_account_startup',
              () => notifications.cancelAccount(account));
          for (final entry in p.scheduled.entries) {
            if (!entry.value.due.isAfter(now)) {
              p.handled[entry.key] = entry.value.due;
              p.elapsed[entry.key] = entry.value;
            }
          }
          p.scheduled.clear();
        }
        _account = account;
        _profile = p;
        await _evaluate();
      });

  Future<NotificationReconciliation?> reconcile() => _serial(() async {
        final p = _profile;
        if (p == null) {
          return null;
        }
        if (notifications is! ReconcilableNotificationPort) {
          return null;
        }
        final rec = await _guardIo(
            'reconcile',
            () => (notifications as ReconcilableNotificationPort).reconcile(
                  activeAccount: p.accountId,
                  validKeys: p.scheduled.keys.toSet(),
                  now: clock().toUtc(),
                ));
        if (rec != null) {
          for (final key in p.scheduled.keys.toList()) {
            if (!rec.activeKeys.contains(key)) {
              p.scheduled.remove(key);
            }
          }
        }
        await _evaluate();
        return rec;
      });

  Future<void> logout() => _serial(() async {
        if (_account == null) {
          return;
        }
        final acct = _account!;
        final profile = _profile;
        await _guardIo(
            'logout_cancel', () => notifications.cancelAccount(acct));
        if (profile != null) {
          profile.scheduled.clear();
          await _safeSave(profile, stage: 'logout_save');
        }
        _account = null;
        _profile = null;
        _snapshots = const DomainSnapshots();
        _lastSelection = null;
        _fences.clear();
      });

  Future<void> setPreferences(Preferences value) => _serial(() async {
        final p = _profile;
        if (p == null) {
          return;
        }
        p.preferences = value;
        await _evaluate();
      });

  Future<void> refresh(DomainSnapshots value) => _serial(() async {
        final p = _p;
        for (final s in [
          value.health,
          value.challenges,
          value.wallet,
          value.commerce
        ]) {
          if (s != null && s.accountId != p.accountId) {
            throw StateError('Cross-account snapshot');
          }
        }
        _snapshots = DomainSnapshots(
            health: _newer(_snapshots.health, value.health, 'health'),
            challenges:
                _newer(_snapshots.challenges, value.challenges, 'challenges'),
            wallet: _newer(_snapshots.wallet, value.wallet, 'wallet'),
            commerce: _newer(_snapshots.commerce, value.commerce, 'commerce'));
        await _evaluate();
      });

  Snapshot<T>? _newer<T>(Snapshot<T>? old, Snapshot<T>? next, String domain) =>
      next == null ||
              (_fences[domain]?.isAfter(next.observedAt) ?? false) ||
              next.observedAt.isAfter(clock())
          ? old
          : old == null || !next.observedAt.isBefore(old.observedAt)
              ? next
              : old;

  Future<void> tick() => _serial(() async {
        if (_profile == null) {
          return;
        }
        await _evaluate();
      });

  Future<bool> record(EngagementEvent e) => _serial(() async {
        if (_profile == null) {
          throw StateError('No active engagement account');
        }
        final ok = _applyEvent(e);
        if (!ok) {
          return false;
        }
        await _evaluate();
        return true;
      });

  /// Batch-imports verified historical events sorted chronologically without
  /// triggering false return detection, inactivity resets, or post-open credit.
  /// Events older than `historyDays` update scalar health anchors without
  /// bloating detailed retention history.
  Future<int> importHistorical(List<EngagementEvent> events) =>
      _serial(() async {
        if (!config.enabled || _profile == null) {
          return 0;
        }
        final ordered = events.toList()
          ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
        var imported = 0;
        for (final raw in ordered) {
          final e = raw.historicalImport
              ? raw
              : EngagementEvent(
                  id: raw.id,
                  accountId: raw.accountId,
                  type: raw.type,
                  occurredAt: raw.occurredAt,
                  entityId: raw.entityId,
                  activityDay: raw.activityDay,
                  syncedAt: raw.syncedAt ?? clock().toUtc(),
                  historicalImport: true);
          if (_applyEvent(e)) {
            imported++;
          }
        }
        if (imported > 0) {
          await _evaluate();
        }
        return imported;
      });

  bool _applyEvent(EngagementEvent e) {
    final p = _p;
    final now = clock().toUtc();
    if (e.accountId != p.accountId) {
      throw StateError('Cross-account event');
    }
    if (!config.enabled) {
      return false;
    }
    if (e.id.trim().isEmpty ||
        e.id.length > 256 ||
        e.occurredAt.isAfter(now) ||
        (e.syncedAt != null && e.occurredAt.isAfter(e.syncedAt!))) {
      throw ArgumentError('Invalid event');
    }

    final beyondRetention =
        now.difference(e.occurredAt) > Duration(days: config.historyDays);
    if (beyondRetention) {
      if (!e.historicalImport || !e.meaningful) {
        return false;
      }
      final day = e.activityDay ?? calendar.day(e.occurredAt);
      if (day != calendar.day(e.occurredAt)) {
        return false;
      }
      if (p.lastHealth == null || e.occurredAt.isAfter(p.lastHealth!)) {
        p.lastHealth = e.occurredAt;
      }
      p.count('activity.${e.type.name}');
      return true;
    }

    if (p.eventIds.containsKey(e.id)) {
      return false;
    }
    _prune(now);
    _enforceBoundedHistory(p);
    p.eventIds[e.id] = e.occurredAt;
    p.count('event.${e.type.name}');

    if (!e.historicalImport &&
        (e.type == EventType.appOpened || e.type == EventType.appResumed)) {
      if (p.firstOpen == null || e.occurredAt.isBefore(p.firstOpen!)) {
        p.firstOpen = e.occurredAt;
      }
      if (p.lastOpen == null || e.occurredAt.isAfter(p.lastOpen!)) {
        if (p.lastOpen != null &&
            calendar.day(p.lastOpen!) != calendar.day(e.occurredAt)) {
          final gap = calendar.daysBetween(p.lastOpen!, e.occurredAt);
          p.previousOpen = p.lastOpen;
          if (gap >= 2) {
            p.appReturnAt = e.occurredAt;
            p.appReturnGapDays = gap;
            p.consecutiveUnattributed.remove(Domain.comeback.name);
            p.domainCooldownUntil.remove(Domain.comeback.name);
            p.count('comeback.app_return');
          }
        }
        p.lastOpen = e.occurredAt;
      }
    }

    if (e.meaningful) {
      final day = e.activityDay ?? calendar.day(e.occurredAt);
      if (day == calendar.day(e.occurredAt)) {
        if (p.healthDays[day] == null ||
            e.occurredAt.isAfter(p.healthDays[day]!)) {
          p.healthDays[day] = e.occurredAt;
        }
        final isLiveToday =
            !e.historicalImport && calendar.daysBetween(e.occurredAt, now) < 2;
        if (p.lastHealth == null || e.occurredAt.isAfter(p.lastHealth!)) {
          if (isLiveToday &&
              p.lastHealth != null &&
              calendar.daysBetween(p.lastHealth!, e.occurredAt) >= 2) {
            p.healthReturnAt = e.occurredAt;
            p.healthReturnGapDays =
                calendar.daysBetween(p.lastHealth!, e.occurredAt);
            p.consistencyCompletedAt = null;
            p.consecutiveUnattributed.remove(Domain.comeback.name);
            p.domainCooldownUntil.remove(Domain.comeback.name);
            p.count('comeback.health_return');
          }
          p.lastHealth = e.occurredAt;
        }
        if (isLiveToday &&
            ((p.healthReturnAt == e.occurredAt) ||
                (p.appReturnAt != null &&
                    (p.firstActivityAfterInactivityAt == null ||
                        p.firstActivityAfterInactivityAt!
                            .isBefore(p.appReturnAt!)) &&
                    !e.occurredAt.isBefore(p.appReturnAt!)))) {
          p.firstActivityAfterInactivityAt = e.occurredAt;
          p.count('comeback.first_confirmed_activity');
        }
        if (isLiveToday &&
            p.healthReturnAt != null &&
            p.consistencyCompletedAt == null &&
            !e.occurredAt.isBefore(p.healthReturnAt!)) {
          final returnDay = calendar.day(p.healthReturnAt!);
          final activeSinceReturn = p.healthDays.entries
              .where((d) =>
                  !d.value.isBefore(p.healthReturnAt!) || d.key == returnDay)
              .map((d) => d.key)
              .toSet();
          if (activeSinceReturn.length >= 3 &&
              calendar.daysBetween(p.healthReturnAt!, e.occurredAt) <= 3) {
            p.consistencyCompletedAt = e.occurredAt;
            p.count('comeback.consistency_3day_completed');
          }
        }
        p.count('activity.${e.type.name}');
        final hour = calendar.local(e.occurredAt).hour.toString();
        p.activityHours[hour] = (p.activityHours[hour] ?? 0) + 1;
      }
    }

    if (const {
      EventType.challengeCompleted,
      EventType.rankUpgraded,
      EventType.rewardEarned
    }.contains(e.type)) {
      final key = 'milestone:${e.type.name}:${e.entityId ?? e.id}';
      p.milestones[key] = e.occurredAt;
    }

    if (!e.historicalImport) {
      // Explicit authoritative event invalidates affected cached state.
      if (const {
            EventType.cartUpdated,
            EventType.cartEmptied,
            EventType.checkoutStarted,
            EventType.checkoutUpdated,
            EventType.paymentPending,
            EventType.paymentFailed,
            EventType.paymentSucceeded,
            EventType.orderConfirmed,
            EventType.orderCancelled,
            EventType.supportCaseUpdated
          }.contains(e.type) &&
          !(_snapshots.commerce?.observedAt.isAfter(e.occurredAt) ?? false)) {
        if (_fences['commerce'] == null ||
            e.occurredAt.isAfter(_fences['commerce']!)) {
          _fences['commerce'] = e.occurredAt;
        }
        _snapshots = DomainSnapshots(
            health: _snapshots.health,
            challenges: _snapshots.challenges,
            wallet: _snapshots.wallet);
      }
      if (const {
            EventType.challengeCompleted,
            EventType.challengeProgressUpdated,
            EventType.challengeExpired,
            EventType.streakUpdated,
            EventType.streakBroken,
            EventType.streakRepaired
          }.contains(e.type) &&
          !(_snapshots.challenges?.observedAt.isAfter(e.occurredAt) ?? false)) {
        if (_fences['challenges'] == null ||
            e.occurredAt.isAfter(_fences['challenges']!)) {
          _fences['challenges'] = e.occurredAt;
        }
        _snapshots = DomainSnapshots(
            health: _snapshots.health,
            wallet: _snapshots.wallet,
            commerce: _snapshots.commerce);
      }
      if (const {
            EventType.mealLogged,
            EventType.mealUpdated,
            EventType.mealDeleted,
            EventType.stepsSynced,
            EventType.stepGoalCompleted,
            EventType.onboardingCompleted,
            EventType.profileUpdated,
            EventType.healthDeviceConnected,
            EventType.healthDeviceDisconnected
          }.contains(e.type) &&
          !(_snapshots.health?.observedAt.isAfter(e.occurredAt) ?? false)) {
        if (_fences['health'] == null ||
            e.occurredAt.isAfter(_fences['health']!)) {
          _fences['health'] = e.occurredAt;
        }
        _snapshots = DomainSnapshots(
            challenges: _snapshots.challenges,
            wallet: _snapshots.wallet,
            commerce: _snapshots.commerce);
      }
      if (const {
            EventType.walletUpdated,
            EventType.rewardRedeemed,
            EventType.rewardEligibilityUpdated
          }.contains(e.type) &&
          !(_snapshots.wallet?.observedAt.isAfter(e.occurredAt) ?? false)) {
        if (_fences['wallet'] == null ||
            e.occurredAt.isAfter(_fences['wallet']!)) {
          _fences['wallet'] = e.occurredAt;
        }
        _snapshots = DomainSnapshots(
            health: _snapshots.health,
            challenges: _snapshots.challenges,
            commerce: _snapshots.commerce);
      }
      observePostOpenAction(p, e,
          window: AttributionWindow(duration: config.attributionWindow));
    }
    return true;
  }

  void _evictOldest(Map<String, DateTime> map, int targetSize) {
    if (map.length <= targetSize) {
      return;
    }
    final removeCount = map.length - targetSize;
    final entries = map.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    for (var i = 0; i < removeCount; i++) {
      map.remove(entries[i].key);
    }
  }

  void _enforceBoundedHistory(Profile p) {
    final cap = config.maxEvents;
    if (p.eventIds.length >= cap) {
      final keep = math.max(1, (cap * 0.9).floor());
      final before = p.eventIds.length;
      _evictOldest(p.eventIds, keep);
      if (p.eventIds.length < before) {
        p.count('history.evicted_oldest');
      }
    }
    for (final m in [
      p.handled,
      p.opened,
      p.destinationOpened,
      p.expiredAttributionWindows,
      p.milestones,
      p.attributed,
    ]) {
      if (m.length > cap) {
        _evictOldest(m, (cap * 0.9).floor());
      }
    }
    if (p.elapsed.length > cap) {
      final sorted = p.elapsed.entries.toList()
        ..sort((a, b) => a.value.expires.compareTo(b.value.expires));
      final removeCount = p.elapsed.length - (cap * 0.9).floor();
      for (var i = 0; i < removeCount; i++) {
        p.elapsed.remove(sorted[i].key);
      }
    }
    p.attributedConversions
        .removeWhere((_, key) => !p.attributed.containsKey(key));
  }

  void _prune(DateTime now) {
    final cutoff = now.subtract(Duration(days: config.historyDays));
    _p.elapsed.removeWhere((_, v) => v.expires.isBefore(cutoff));
    for (final m in [
      _p.eventIds,
      _p.healthDays,
      _p.handled,
      _p.opened,
      _p.destinationOpened,
      _p.expiredAttributionWindows,
      _p.milestones,
      _p.attributed,
      _p.domainCooldownUntil
    ]) {
      m.removeWhere((_, v) => v.isBefore(cutoff));
    }
    _p.attributedConversions
        .removeWhere((_, key) => !_p.attributed.containsKey(key));
  }

  Future<List<ExternalNotificationEntry>> _collectExternalEntries() async {
    final byId = <int, ExternalNotificationEntry>{};
    if (notifications is ReconcilableNotificationPort) {
      final portEntries = await _guardIo(
          'external_inventory_port',
          () => (notifications as ReconcilableNotificationPort)
              .externalEntries());
      if (portEntries != null) {
        for (final entry in portEntries) {
          byId[entry.id] = entry;
        }
      }
    }
    if (externalInventory != null) {
      final directEntries = await _guardIo(
          'external_inventory', () => externalInventory!.activeEntries());
      if (directEntries != null) {
        for (final entry in directEntries) {
          byId[entry.id] = entry;
        }
      }
    }
    return byId.values.toList();
  }

  Future<void> _evaluate() async {
    final p = _p;
    final now = clock().toUtc();
    _prune(now);
    final state = classifyLifecycle(p, now, calendar);
    if (state != p.lifecycle) {
      p.lifecycle = state;
      p.count('lifecycle.${state.name}');
    }
    for (final entry in p.scheduled.entries.toList()) {
      if (entry.value.due.isBefore(now)) {
        await _guardIo(
            'cancel_due', () => notifications.cancel(p.accountId, entry.key));
        p.handled[entry.key] = entry.value.due;
        p.elapsed[entry.key] = entry.value;
        p.scheduled.remove(entry.key);
        p.count('notification.due_elapsed');
      } else if (!entry.value.expires.isAfter(now)) {
        await _guardIo('cancel_expired',
            () => notifications.cancel(p.accountId, entry.key));
        p.scheduled.remove(entry.key);
        p.count('notification.expired');
        p.recordCancellation('expired:${entry.key}@${now.toIso8601String()}');
      }
    }
    evaluateAttributionWindowsAndFatigue(p, now, config);

    final permitted =
        await _guardIo('permission_check', () => notifications.permitted()) ??
            false;
    final allowed = config.enabled &&
        p.preferences.enabled &&
        (p.preferences.maxDailyNotifications == null ||
            p.preferences.maxDailyNotifications! > 0) &&
        permitted;
    final ctx = RuleContext(p, now, config, calendar, _snapshots);
    final candidates =
        allowed ? rules.expand((r) => r.evaluate(ctx)).toList() : <Candidate>[];
    final extEntries = await _collectExternalEntries();
    final selection = selectCandidates(candidates, p, now, config, calendar,
        externalEntries: extEntries);
    final suppressed = Map<String, String>.from(selection.suppressed);

    for (final key in p.scheduled.keys.toList()) {
      if (!selection.planned.containsKey(key)) {
        await _guardIo(
            'cancel_obsolete', () => notifications.cancel(p.accountId, key));
        final removed = p.scheduled.remove(key);
        if (removed != null && p.opened.containsKey(key)) {
          p.elapsed[key] = removed;
        }
        p.count('notification.cancelled');
        p.recordCancellation('cancelled:$key@${now.toIso8601String()}');
      }
    }
    await _safeSave(p, stage: 'storage_save_pre_schedule');

    for (final e in selection.planned.entries) {
      final old = p.scheduled[e.key];
      if (old != null &&
          old.due == e.value.due &&
          old.messageId == e.value.messageId &&
          old.route == e.value.route) {
        continue;
      }
      try {
        await notifications.schedule(
            p.accountId, e.value, messageFor(e.value.messageId), e.value.due);
      } on NotificationCapacityException {
        suppressed[e.key] = 'capacity_exceeded';
        p.count('notification.suppressed_capacity');
        continue;
      } on Exception catch (err, st) {
        _recordError('schedule', err, st);
        suppressed[e.key] = 'schedule_failed';
        p.count('notification.schedule_failed');
        continue;
      } on StateError catch (err, st) {
        _recordError('schedule', err, st);
        suppressed[e.key] = 'schedule_failed';
        p.count('notification.schedule_failed');
        continue;
      }
      p.scheduled[e.key] = e.value;
      p.count('notification.scheduled');
      final saved = await _safeSave(p, stage: 'storage_save_post_schedule');
      if (!saved) {
        // Keep in-memory scheduled aligned with persisted state so restart or
        // next tick reconciles cleanly without leaving silent divergence.
        p.scheduled.remove(e.key);
      }
    }
    _lastSelection = Selection(selection.planned, suppressed);
  }

  Future<RouteTarget?> notificationOpened(
          String account, String key, RouteTarget route) =>
      _serial(() async {
        if (account != _account ||
            _profile == null ||
            !config.enabled ||
            !_p.preferences.enabled) {
          return null;
        }
        final p = _p;
        final now = clock().toUtc();
        final c = p.scheduled[key] ?? p.elapsed[key];
        if (c == null ||
            c.route != route ||
            !_p.preferences.allows(c.domain, now) ||
            !c.expires.isAfter(now)) {
          return null;
        }
        if (p.opened.containsKey(key)) {
          return c.route;
        }
        p.opened[key] = now;
        p.count('notification.opened');
        await _safeSave(p, stage: 'storage_save_opened');
        return c.route;
      });

  bool _requiresMandatoryRevalidation(Candidate c) =>
      c.domain == Domain.commerce ||
      c.route == RouteTarget.cart ||
      c.route == RouteTarget.checkout ||
      c.route == RouteTarget.paymentStatus ||
      c.route == RouteTarget.rewards ||
      c.key.startsWith('reward_available:');

  bool _revalidatedTargetStillValid(
      String account, Candidate c, DateTime now, DomainSnapshots? revalidated) {
    if (_requiresMandatoryRevalidation(c) && revalidated == null) {
      return false;
    }
    if (c.domain == Domain.commerce ||
        c.route == RouteTarget.cart ||
        c.route == RouteTarget.checkout ||
        c.route == RouteTarget.paymentStatus) {
      final com = revalidated?.commerce;
      if (com == null || !com.fresh(account, now, config.freshness)) {
        return false;
      }
      final snap = com.value;
      if (c.route == RouteTarget.cart) {
        if (c.entityId == null || snap.cartId != c.entityId) {
          return false;
        }
        if (snap.itemCount == null ||
            snap.itemCount! <= 0 ||
            snap.orderConfirmed != false ||
            snap.payment != PaymentState.none ||
            snap.checkoutId != null ||
            !supportPermitsRecovery(snap, config)) {
          return false;
        }
      } else if (c.route == RouteTarget.checkout) {
        if (c.entityId == null || snap.checkoutId != c.entityId) {
          return false;
        }
        if (snap.orderConfirmed != false ||
            snap.payment != PaymentState.none ||
            (snap.checkoutExpiresAt != null &&
                !snap.checkoutExpiresAt!.isAfter(now)) ||
            !supportPermitsRecovery(snap, config)) {
          return false;
        }
      } else if (c.route == RouteTarget.paymentStatus) {
        if (c.entityId == null ||
            (snap.checkoutId != c.entityId &&
                snap.paymentAttemptId != c.entityId)) {
          return false;
        }
        if (snap.orderConfirmed == true ||
            !(snap.payment == PaymentState.pending ||
                snap.payment == PaymentState.failed)) {
          return false;
        }
      }
    } else if (c.route == RouteTarget.rewards ||
        c.key.startsWith('reward_available:')) {
      final wal = revalidated?.wallet;
      if (wal == null || !wal.fresh(account, now, config.freshness)) {
        return false;
      }
      if (wal.value.redeemable != true ||
          c.entityId == null ||
          wal.value.eligibilityId != c.entityId) {
        return false;
      }
    }
    return true;
  }

  /// Resolve a recorded notification using its stored candidate, not arbitrary
  /// route or entity arguments in a payload. Interaction-time revalidation is
  /// mandatory for commerce and eligibility-dependent reward interventions and
  /// fails closed without falling back to cached eligibility.
  Future<bool> dispatchNotification(
      String account, String key, RouteTarget route, ActionPort actions,
      {Future<DomainSnapshots?> Function()? revalidate}) async {
    final preCheck = await _serial(() async {
      if (_account != account ||
          _profile == null ||
          !config.enabled ||
          !_p.preferences.enabled) {
        return null;
      }
      final now = clock().toUtc();
      final c = _p.scheduled[key] ?? _p.elapsed[key];
      if (c == null ||
          c.route != route ||
          !_p.preferences.allows(c.domain, now) ||
          !c.expires.isAfter(now)) {
        return null;
      }
      return c;
    });
    if (preCheck == null) {
      return false;
    }

    final mandatory = _requiresMandatoryRevalidation(preCheck);
    if (mandatory && revalidate == null) {
      return false;
    }

    DomainSnapshots? revalidated;
    if (revalidate != null) {
      final fresh = await _guardIo('revalidate_before_navigate', revalidate);
      if (fresh == null) {
        return false;
      }
      var accountMismatch = false;
      for (final s in [
        fresh.health,
        fresh.challenges,
        fresh.wallet,
        fresh.commerce
      ]) {
        if (s != null && s.accountId != account) {
          accountMismatch = true;
          break;
        }
      }
      if (accountMismatch) {
        return false;
      }
      final stillActive = await _serial(() async {
        if (_account != account || _profile == null) {
          return false;
        }
        _snapshots = DomainSnapshots(
            health: _newer(_snapshots.health, fresh.health, 'health'),
            challenges:
                _newer(_snapshots.challenges, fresh.challenges, 'challenges'),
            wallet: _newer(_snapshots.wallet, fresh.wallet, 'wallet'),
            commerce: _newer(_snapshots.commerce, fresh.commerce, 'commerce'));
        await _evaluate();
        return true;
      });
      if (!stillActive) {
        return false;
      }
      revalidated = fresh;
    }

    final validForNavigation = await _serial(() async {
      if (_account != account || _profile == null) {
        return false;
      }
      final now = clock().toUtc();
      final c = _p.scheduled[key] ?? _p.elapsed[key];
      if (c == null ||
          c.route != route ||
          !_p.preferences.allows(c.domain, now) ||
          !c.expires.isAfter(now)) {
        return false;
      }
      return _revalidatedTargetStillValid(account, c, now, revalidated);
    });
    if (!validForNavigation) {
      return false;
    }

    final resolved = await notificationOpened(account, key, route);
    if (resolved == null) {
      return false;
    }
    final candidate = await _serial(() async {
      if (_account != account || _profile == null) {
        return null;
      }
      return _p.scheduled[key] ?? _p.elapsed[key];
    });
    if (candidate == null || _account != account) {
      return false;
    }
    final opened = await _guardIo(
            'actions_open',
            () => actions.open(account, candidate.route,
                entityId: candidate.entityId)) ??
        false;
    if (opened) {
      await _serial(() async {
        if (_account == account && _profile != null) {
          _p.destinationOpened[key] = clock().toUtc();
          _p.count('notification.destination_opened');
          await _safeSave(_p, stage: 'storage_save_destination_opened');
        }
      });
    }
    return opened;
  }

  Future<Map<String, dynamic>> analyticsReport() =>
      _serial(() async => buildAnalyticsReport(_p, clock().toUtc()));

  Future<Map<String, dynamic>> inspect() => _serial(() async {
        final p = _p;
        final now = clock().toUtc();
        return {
          'profile': p.toJson(),
          'healthRisk': classifyRisk(p.lastHealth, now, calendar).name,
          'appRisk': classifyRisk(p.lastOpen, now, calendar).name,
          'suppressed': _lastSelection?.suppressed ?? {},
          'cartState': classifyCart(_snapshots.commerce?.value, now).name,
          'dailyMission': selectDailyMission(
                  RuleContext(p, now, config, calendar, _snapshots))
              ?.toJson(),
          'healthComebackAt': p.healthReturnAt?.toIso8601String(),
          'appComebackAt': p.appReturnAt?.toIso8601String(),
          'firstActivityAfterInactivityAt':
              p.firstActivityAfterInactivityAt?.toIso8601String(),
          'consistencyCompletedAt': p.consistencyCompletedAt?.toIso8601String(),
          'analytics': buildAnalyticsReport(p, now),
          'cancellationHistory': List<String>.from(p.cancellationHistory),
          'lastError': _lastError,
        };
      });
}
