import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:healthtribe_engagement_flutter/healthtribe_engagement_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:timezone/timezone.dart' as tz;

import 'package:health_tribe_app/core/models/meal_reminder_settings.dart';
import 'package:health_tribe_app/core/models/reminder_preferences.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/meal_reminder_service.dart';
import 'package:health_tribe_app/core/services/reminder_preferences_service.dart';

import 'engagement_identity.dart';
import 'engagement_kv_store.dart';
import 'host_external_notification_inventory.dart';
import 'host_navigation_adapter.dart';
import 'host_read_adapters.dart';
import 'host_reward_context.dart';
import 'host_support_suppression_adapter.dart';

/// Host error telemetry record (diagnostics only; never blocks host flows).
class EngagementHostError {
  final String stage;
  final String message;
  final DateTime timestamp;
  const EngagementHostError(this.stage, this.message, this.timestamp);
}

/// Authoritative single host coordinator for Health Tribe Engagement V0.4.2.
///
/// Design invariants:
/// - Production master flag defaults to `false` (`enabled: false`).
/// - Unverified live backend capabilities remain disabled (`liveBackendVerified: false`)
///   until authenticated runtime checks succeed.
/// - Engagement errors never interrupt core application flows.
/// - Account switching/logout cancels engagement-owned notifications `[900000..999000]`
///   and invalidates in-flight async callbacks via [_sessionEpoch].
class EngagementCoordinator {
  EngagementCoordinator._();
  static final EngagementCoordinator instance = EngagementCoordinator._();

  static const int maxPendingNotifications = 60;

  bool _masterEnabled = false;
  bool _liveBackendVerified = false;
  bool _allowNeutralCartRecovery = true;
  Set<String> _localTestAccounts = const {};

  bool _initialized = false;
  int _sessionEpoch = 0;
  String? _activeAccountId;
  String? _activatedServiceAccountId;
  bool _accountLifecycleActive = true;
  Future<void> _serialQueue = Future<void>.value();

  late KeyValuePort _kvStore;
  late EngagementStore _store;
  late NotificationPort _notifications;
  late ExternalNotificationInventory _externalInventory;
  late ReadTransport _readTransport;
  late HostDomainSnapshotAdapter _snapshotAdapter;
  late ActionPort _navigationAdapter;
  late EngagementService _service;
  late CartObserver _cartObserver;
  late HostRewardContextStore _rewardContextStore;
  HostSupportSuppressionAdapter? _supportSuppression;
  late DateTime Function() _clock;
  late CalendarPolicy _calendar;
  late ActivityEvents _activityEvents;
  Future<ReminderPreferences> Function() _prefsLoader =
      ReminderPreferencesService.getPreferences;
  Future<MealReminderSettings> Function() _mealSettingsLoader =
      MealReminderService.instance.getSettings;
  final ListQueue<EngagementHostError> _recentErrors = ListQueue(20);

  bool get isMasterEnabled => _masterEnabled;
  bool get isLiveBackendVerified => _liveBackendVerified;
  String? get activeAccountId => _activeAccountId;
  int get sessionEpoch => _sessionEpoch;
  List<EngagementHostError> get recentErrors =>
      List.unmodifiable(_recentErrors);

  bool isEnabledForAccount(String? accountId) {
    final normalized = EngagementIdentity.normalizeCanonicalProfileId(
      accountId,
    );
    if (normalized == null || !_accountLifecycleActive) return false;
    if (_masterEnabled) {
      if (_localTestAccounts.isEmpty) return true;
      return _localTestAccounts.contains(normalized);
    }
    return false;
  }

  /// Non-blocking startup initialization safe to invoke during `main()`.
  Future<void> initializeAsync({
    KeyValuePort? kvStore,
    NotificationPort? notifications,
    ExternalNotificationInventory? externalInventory,
    ReadTransport? readTransport,
    ActionPort? navigationAdapter,
    DateTime Function()? clock,
    CalendarPolicy? calendar,
    Future<ReminderPreferences> Function()? prefsLoader,
    Future<MealReminderSettings> Function()? mealSettingsLoader,
    Future<SupportStatus> Function(String accountId, String? entityId)?
        supportStatusLookup,
    HostSupportSuppressionAdapter? supportSuppressionAdapter,
    bool forceReinit = false,
  }) async {
    if (_initialized && !forceReinit) return;
    try {
      _clock = clock ?? () => DateTime.now().toUtc();
      _kvStore = kvStore ?? HostEngagementKvStore();
      _store = JsonStore(_kvStore);
      _rewardContextStore = HostRewardContextStore(_kvStore);
      _externalInventory =
          externalInventory ?? HostExternalNotificationInventory(clock: _clock);
      _calendar = calendar ?? _resolveTimezonePolicy();
      _activityEvents = ActivityEvents(calendar: _calendar);
      _prefsLoader = prefsLoader ?? ReminderPreferencesService.getPreferences;
      _mealSettingsLoader =
          mealSettingsLoader ?? MealReminderService.instance.getSettings;

      if (notifications != null) {
        _notifications = notifications;
      } else {
        final rawDriver = FlutterLocalNotificationDriver(
          plugin: FlutterLocalNotificationsPlugin(),
          location: _calendar is TimezoneCalendarPolicy
              ? (_calendar as TimezoneCalendarPolicy).location
              : tz.UTC,
          permissionCheck: () async {
            try {
              return (await Permission.notification.status).isGranted;
            } catch (_) {
              return false;
            }
          },
          maxPending: maxPendingNotifications,
          externalInventory: _externalInventory,
        );
        _notifications = HealthTribeNotificationBridge(
          HostPayloadEnrichingDriver(rawDriver, _rewardContextStore),
          _kvStore,
          firstId: HostExternalNotificationInventory.engagementFirstId,
          lastId: HostExternalNotificationInventory.engagementLastId,
          maxPending: maxPendingNotifications,
          externalInventory: _externalInventory,
          clock: _clock,
        );
      }

      _readTransport = readTransport ??
          HostDioReadTransport(currentAccountProvider: () => _activeAccountId);

      _supportSuppression = supportSuppressionAdapter;
      _snapshotAdapter = HostDomainSnapshotAdapter(
        transport: _readTransport,
        kvStore: _kvStore,
        clock: _clock,
        liveBackendVerified: () => _liveBackendVerified,
        activeAccountProvider: () => _activeAccountId,
        supportStatusLookup:
            supportStatusLookup ?? supportSuppressionAdapter?.call,
      );

      _cartObserver = CartObserver(_kvStore);
      _navigationAdapter = navigationAdapter ??
          buildHostNavigationAdapter(
            currentAccount: () => _activeAccountId,
          );

      _rebuildService();
      _initialized = true;
    } catch (error, stack) {
      _recordError('initializeAsync', error, stack);
    }
  }

  /// Rebuilds [EngagementService] preserving dependencies with updated config.
  void _rebuildService() {
    final config = _buildConfig();
    _service = EngagementService(
      store: _store,
      notifications: _notifications,
      clock: _clock,
      calendar: _calendar,
      config: config,
      externalInventory: _externalInventory,
      onError: _recordError,
    );
  }

  EngagementConfig _buildConfig() => EngagementConfig(
        enabled: _masterEnabled,
        enabledDomains: const {
          Domain.onboarding,
          Domain.health,
          Domain.challenge,
          Domain.wallet,
          Domain.commerce,
          Domain.comeback,
        },
        dailyLimit: 2,
        commerceLimit: 1,
        quietStart: 21,
        quietEnd: 8,
        historyDays: 30,
        maxEvents: 4096,
        minGap: const Duration(hours: 4),
        freshness: const Duration(hours: 24),
        horizon: const Duration(days: 7),
        comebackHorizon: const Duration(days: 37),
        cartHours: const [2, 24, 72],
        comebackDays: const [2, 4, 7, 14, 30],
        priorities: const {
          'payment_failed': 100,
          'payment_pending': 100,
          'streak_risk': 90,
          'challenge_deadline': 85,
          'checkout_recovery': 80,
          'onboarding': 78,
          'cart_recovery': 70,
          'reward_available': 65,
          'step_proximity': 63,
          'welcome_back': 62,
          'comeback_reinforced': 59,
          'comeback_consistency': 58,
          'meal_due': 60,
          'comeback': 55,
          'app_comeback': 54,
        },
        suppressCommerceOnUnknownSupport: true,
        allowNeutralCartRecoveryWhenSupportUnavailable:
            _allowNeutralCartRecovery,
        fatigueAdaptationEnabled: true,
        fatigueUnattributedThreshold: 3,
        fatigueDailyLimit: 1,
        fatigueCooldown: const Duration(days: 2),
        attributionWindow: const Duration(hours: 24),
        maxPendingPlatform: maxPendingNotifications,
      );

  CalendarPolicy _resolveTimezonePolicy() {
    try {
      return TimezoneCalendarPolicy(tz.local);
    } catch (_) {
      return const CalendarPolicy();
    }
  }

  /// Temporarily enables engagement ONLY for designated local test accounts (I9)
  /// or controlled automated integration tests. Production default stays `false`.
  Future<void> configureForLocalTesting({
    required bool enabled,
    bool liveBackendVerified = false,
    bool allowNeutralCartRecovery = true,
    Set<String> testAccountIds = const {},
  }) async {
    await initializeAsync();
    _masterEnabled = enabled;
    _liveBackendVerified = liveBackendVerified;
    _allowNeutralCartRecovery = allowNeutralCartRecovery;
    _localTestAccounts = testAccountIds;
    _rebuildService();

    final current = _activeAccountId;
    if (current != null && isEnabledForAccount(current)) {
      await _enqueue(() => _activateAndSyncLocked(current));
    } else if (!enabled && current != null) {
      await _enqueue(() async {
        await _service.activate(current);
        await _service.reconcile();
        await _notifications.cancelAccount(current);
      });
    }
  }

  /// Restores production kill-switch (`enabled: false`, `liveBackendVerified: false`)
  /// and cancels any engagement-owned pending notifications cleanly.
  Future<void> restoreProductionDefaults() async {
    await configureForLocalTesting(
      enabled: false,
      liveBackendVerified: false,
      allowNeutralCartRecovery: true,
      testAccountIds: const {},
    );
  }

  /// Configures unit/integration test harness cleanly with isolated stores.
  @visibleForTesting
  Future<void> configureForTestHarness({
    required KeyValuePort kvStore,
    required NotificationPort notifications,
    required DateTime Function() clock,
    ExternalNotificationInventory? externalInventory,
    ReadTransport? readTransport,
    ActionPort? navigationAdapter,
    CalendarPolicy calendar = const CalendarPolicy(),
    Future<ReminderPreferences> Function()? prefsLoader,
    Future<MealReminderSettings> Function()? mealSettingsLoader,
    Future<SupportStatus> Function(String accountId, String? entityId)?
        supportStatusLookup,
    HostSupportSuppressionAdapter? supportSuppressionAdapter,
    bool enabled = false,
    bool liveBackendVerified = false,
    bool allowNeutralCartRecovery = true,
    Set<String> testAccountIds = const {},
  }) async {
    _sessionEpoch++;
    _activeAccountId = null;
    _accountLifecycleActive = true;
    _masterEnabled = enabled;
    _liveBackendVerified = liveBackendVerified;
    _allowNeutralCartRecovery = allowNeutralCartRecovery;
    _localTestAccounts = testAccountIds;
    _recentErrors.clear();
    _serialQueue = Future<void>.value();
    await initializeAsync(
      kvStore: kvStore,
      notifications: notifications,
      externalInventory: externalInventory,
      readTransport: readTransport,
      navigationAdapter: navigationAdapter,
      clock: clock,
      calendar: calendar,
      prefsLoader: prefsLoader,
      mealSettingsLoader: mealSettingsLoader,
      supportStatusLookup: supportStatusLookup,
      supportSuppressionAdapter: supportSuppressionAdapter,
      forceReinit: true,
    );
  }

  /// Activated when [AuthController] confirms an authenticated canonical user.
  Future<void> onAuthenticated(String? rawAccountId) async {
    try {
      await initializeAsync();
      final canonical = EngagementIdentity.normalizeCanonicalProfileId(
        rawAccountId,
      );
      final previous = _activeAccountId;
      _sessionEpoch++;
      final capturedEpoch = _sessionEpoch;

      if (canonical == null) {
        _activeAccountId = null;
        if (previous != null) {
          await _enqueue(() => _cancelOnDeactivateLocked(previous));
        }
        return;
      }

      _activeAccountId = canonical;
      _accountLifecycleActive = true;

      if (previous != null && previous != canonical) {
        await _enqueue(() => _cancelOnDeactivateLocked(previous));
      }

      if (!isEnabledForAccount(canonical)) {
        return; // Master switch disabled: zero unnecessary persistence/work.
      }

      await _enqueue(() async {
        if (_sessionEpoch != capturedEpoch || _activeAccountId != canonical) {
          return;
        }
        await _activateAndSyncLocked(canonical);
      });
    } catch (error, stack) {
      _recordError('onAuthenticated', error, stack);
    }
  }

  /// Updates account lifecycle status from `AccountLifecycleGate` (`/api/v1/account/status`).
  Future<void> onAccountLifecycleStatus({
    required String? accountId,
    required String? status,
  }) async {
    try {
      await initializeAsync();
      final canonical = EngagementIdentity.normalizeCanonicalProfileId(accountId);
      if (canonical == null || canonical != _activeAccountId) return;
      final isActive = status == 'active';
      _accountLifecycleActive = isActive;
      if (!isActive) {
        await _enqueue(() => _cancelOnDeactivateLocked(canonical));
      } else if (isEnabledForAccount(canonical)) {
        final epoch = _sessionEpoch;
        await _enqueue(() async {
          if (_sessionEpoch != epoch || _activeAccountId != canonical) return;
          await _activateAndSyncLocked(canonical);
        });
      }
    } catch (error, stack) {
      _recordError('onAccountLifecycleStatus', error, stack);
    }
  }

  /// Called on logout or session expiry. Cancels engagement-owned notifications
  /// and invalidates any pending async work from the ended session.
  Future<void> onLoggedOut({String? previousAccountId}) async {
    try {
      await initializeAsync();
      final target = EngagementIdentity.normalizeCanonicalProfileId(
        previousAccountId ?? _activeAccountId,
      );
      _sessionEpoch++;
      _activeAccountId = null;
      _accountLifecycleActive = false;
      await _enqueue(() async {
        if (target != null) {
          _supportSuppression?.clearAccount(target);
          await _notifications.cancelAccount(target);
        }
        if (_activatedServiceAccountId != null) {
          await _service.logout();
          _activatedServiceAccountId = null;
        }
      });
    } catch (error, stack) {
      _recordError('onLoggedOut', error, stack);
    }
  }

  /// Called when an account is deleted: cancels notifications and removes stored engagement state.
  Future<void> onAccountDeleted(String? accountId) async {
    try {
      await initializeAsync();
      final target = EngagementIdentity.normalizeCanonicalProfileId(accountId);
      await onLoggedOut(previousAccountId: target);
      if (target != null && _kvStore is HostEngagementKvStore) {
        await (_kvStore as HostEngagementKvStore).clearAccount(target);
      }
    } catch (error, stack) {
      _recordError('onAccountDeleted', error, stack);
    }
  }

  /// Connects host app launch/resume/background transitions without blocking UI.
  Future<void> onAppLifecycleChanged(AppLifecycleState state) async {
    try {
      if (!_initialized) await initializeAsync();
      final account = _activeAccountId;
      if (account == null || !isEnabledForAccount(account)) return;

      final type = switch (state) {
        AppLifecycleState.resumed => EventType.appResumed,
        AppLifecycleState.paused => EventType.appBackgrounded,
        _ => null,
      };
      if (type == null) return;

      final now = _clock().toUtc();
      await recordDomainEvent(
        id: '${type.name}:${now.millisecondsSinceEpoch}',
        type: type,
        occurredAt: now,
      );
    } catch (error, stack) {
      _recordError('onAppLifecycleChanged', error, stack);
    }
  }

  /// Synchronizes updated notification preferences into the engagement profile.
  Future<void> syncPreferences(
    ReminderPreferences prefs, {
    MealReminderSettings? mealSettings,
  }) async {
    try {
      if (!_initialized) await initializeAsync();
      final account = _activeAccountId;
      if (account == null || !isEnabledForAccount(account)) return;
      final epoch = _sessionEpoch;
      await _enqueue(() async {
        if (_sessionEpoch != epoch || _activeAccountId != account) return;
        await _ensureActivatedLocked(account);
        var resolvedMeal = mealSettings;
        if (resolvedMeal == null) {
          try {
            resolvedMeal = await _mealSettingsLoader();
          } catch (_) {}
        }
        if (_sessionEpoch != epoch || _activeAccountId != account) return;
        await _service.setPreferences(
          _mapPreferences(prefs, mealSettings: resolvedMeal),
        );
      });
    } catch (error, stack) {
      _recordError('syncPreferences', error, stack);
    }
  }

  /// Records a confirmed domain event for the active canonical account.
  /// No-op when disabled or unauthenticated.
  Future<bool> recordDomainEvent({
    required String id,
    required EventType type,
    DateTime? occurredAt,
    String? entityId,
    String? activityDay,
    DateTime? syncedAt,
    String? expectedAccountId,
  }) async {
    try {
      if (!_initialized) await initializeAsync();
      final account = EngagementIdentity.normalizeCanonicalProfileId(
        expectedAccountId ?? _activeAccountId,
      );
      if (account == null ||
          account != _activeAccountId ||
          !isEnabledForAccount(account)) {
        return false;
      }
      final epoch = _sessionEpoch;
      final instant = (occurredAt ?? _clock()).toUtc();
      return await _enqueue(() async {
        if (_sessionEpoch != epoch ||
            _activeAccountId != account ||
            !isEnabledForAccount(account)) {
          return false;
        }
        await _ensureActivatedLocked(account);
        return await _service.record(
          EngagementEvent(
            id: id,
            accountId: account,
            type: type,
            occurredAt: instant,
            entityId: entityId,
            activityDay: activityDay ?? _calendar.day(instant),
            syncedAt: syncedAt?.toUtc(),
          ),
        );
      });
    } catch (error, stack) {
      _recordError('recordDomainEvent:$type', error, stack);
      return false;
    }
  }

  /// Imports historical confirmed step or activity records without corrupting live streaks.
  Future<int> importHistoricalActivities(List<EngagementEvent> events) async {
    try {
      if (!_initialized) await initializeAsync();
      final account = _activeAccountId;
      if (account == null ||
          !isEnabledForAccount(account) ||
          events.isEmpty) {
        return 0;
      }
      final epoch = _sessionEpoch;
      final scoped =
          events.where((e) => e.accountId == account).toList(growable: false);
      if (scoped.isEmpty) return 0;
      return await _enqueue(() async {
        if (_sessionEpoch != epoch || _activeAccountId != account) return 0;
        await _ensureActivatedLocked(account);
        return await _service.importHistorical(scoped);
      });
    } catch (error, stack) {
      _recordError('importHistoricalActivities', error, stack);
      return 0;
    }
  }

  /// Builds normalized `ActivityEvents` step-goal history entries without altering backend contracts.
  Future<int> importHistoricalStepRows({
    required List<Map<String, dynamic>> rows,
    required int stepTarget,
    DateTime? syncedAt,
  }) async {
    final account = _activeAccountId;
    if (account == null || !isEnabledForAccount(account)) return 0;
    final events = _activityEvents.stepGoalHistory(
      account: account,
      rows: rows,
      syncedAt: (syncedAt ?? _clock()).toUtc(),
      target: stepTarget,
    );
    return importHistoricalActivities(events);
  }

  /// Updates normalized [DomainSnapshots] for the active canonical account.
  Future<void> refreshSnapshots(
    DomainSnapshots Function(String accountId, DateTime observedAt) builder, {
    String? expectedAccountId,
  }) async {
    try {
      if (!_initialized) await initializeAsync();
      final account = EngagementIdentity.normalizeCanonicalProfileId(
        expectedAccountId ?? _activeAccountId,
      );
      if (account == null ||
          account != _activeAccountId ||
          !isEnabledForAccount(account)) {
        return;
      }
      final epoch = _sessionEpoch;
      await _enqueue(() async {
        if (_sessionEpoch != epoch ||
            _activeAccountId != account ||
            !isEnabledForAccount(account)) {
          return;
        }
        await _ensureActivatedLocked(account);
        final snapshots = builder(account, _clock().toUtc());
        await _service.refresh(snapshots);
      });
    } catch (error, stack) {
      _recordError('refreshSnapshots', error, stack);
    }
  }

  /// Observes confirmed cart / checkout / order transitions cleanly via [CartObserver].
  Future<void> observeCommerceState({
    required CartWire cart,
    required bool userInteraction,
    required bool checkoutLookupSucceeded,
    CheckoutWire? checkout,
    SupportStatus supportStatus = SupportStatus.unavailable,
    bool orderConfirmed = false,
    bool verifiedFailed = false,
    required EventType triggerEvent,
    String? triggerEntityId,
    String? expectedAccountId,
  }) async {
    try {
      if (!_initialized) await initializeAsync();
      final account = EngagementIdentity.normalizeCanonicalProfileId(
        expectedAccountId ?? _activeAccountId,
      );
      if (account == null ||
          account != _activeAccountId ||
          !isEnabledForAccount(account)) {
        return;
      }
      final epoch = _sessionEpoch;
      await _enqueue(() async {
        if (_sessionEpoch != epoch ||
            _activeAccountId != account ||
            !isEnabledForAccount(account)) {
          return;
        }
        await _ensureActivatedLocked(account);
        final resolvedSupportStatus =
            (supportStatus == SupportStatus.unavailable &&
                    _supportSuppression != null)
                ? await _supportSuppression!(
                    account,
                    triggerEntityId ?? checkout?.id,
                  )
                : supportStatus;
        final now = _clock().toUtc();
        final snap = await _cartObserver.observe(
          account: account,
          now: now,
          cart: cart,
          userInteraction: userInteraction,
          checkoutLookupSucceeded: checkoutLookupSucceeded,
          checkout: checkout,
          supportStatus: resolvedSupportStatus,
          orderConfirmed: orderConfirmed,
          verifiedFailed: verifiedFailed,
        );
        if (_sessionEpoch != epoch || _activeAccountId != account) return;
        // Record the domain event BEFORE refreshing the snapshot so event-time
        // staleness fences do not evict the freshly observed snapshot.
        await _service.record(
          EngagementEvent(
            id: '${triggerEvent.name}:${now.millisecondsSinceEpoch}:${snap.cartRevision ?? '0'}',
            accountId: account,
            type: triggerEvent,
            occurredAt: now,
            entityId: triggerEntityId ?? snap.checkoutId ?? snap.cartId,
          ),
        );
        if (_sessionEpoch != epoch || _activeAccountId != account) return;
        await _service.refresh(
          DomainSnapshots(commerce: Snapshot<CommerceSnapshot>(account, now, snap)),
        );
      });
    } catch (error, stack) {
      _recordError('observeCommerceState', error, stack);
    }
  }

  /// Observes authoritative reward eligibility (INT-08), keeping challenge ID
  /// and reward eligibility/claim ID strictly separate and disabling reward
  /// interventions whenever authoritative identity or claimability is absent.
  Future<bool> observeRewardEligibility({
    required String? challengeId,
    required HostRewardEligibility eligibility,
    int? silver,
    int? gold,
    String? expectedAccountId,
  }) async {
    try {
      if (!_initialized) await initializeAsync();
      final account = EngagementIdentity.normalizeCanonicalProfileId(
        expectedAccountId ?? _activeAccountId,
      );
      if (account == null ||
          account != _activeAccountId ||
          !isEnabledForAccount(account)) {
        return false;
      }
      final validContext = challengeId != null &&
          EngagementIdentity.isUuid(challengeId) &&
          eligibility.claimable == true &&
          eligibility.eligibilityId != null &&
          eligibility.eligibilityId!.trim().isNotEmpty &&
          eligibility.eligibilityId != challengeId &&
          (eligibility.challengeId == null ||
              eligibility.challengeId == challengeId);

      final epoch = _sessionEpoch;
      return await _enqueue(() async {
        if (_sessionEpoch != epoch ||
            _activeAccountId != account ||
            !isEnabledForAccount(account)) {
          return false;
        }
        await _ensureActivatedLocked(account);
        final now = _clock().toUtc();
        if (!validContext) {
          await _service.refresh(
            DomainSnapshots(
              wallet: Snapshot<WalletSnapshot>(
                account,
                now,
                WalletSnapshot(
                  silver: silver,
                  gold: gold,
                  redeemable: false,
                ),
              ),
            ),
          );
          return false;
        }

        final ctx = HostRewardContext(
          challengeId: challengeId,
          eligibilityId: eligibility.eligibilityId!,
          rewardRuleId: eligibility.rewardRuleId,
          rewardClaimId: eligibility.rewardClaimId,
        );
        await _rewardContextStore.save(account, ctx);
        await _service.record(
          EngagementEvent(
            id: 'reward_elig:$challengeId:${ctx.eligibilityId}:${now.millisecondsSinceEpoch}',
            accountId: account,
            type: EventType.rewardEligibilityUpdated,
            occurredAt: now,
            entityId: ctx.eligibilityId,
          ),
        );
        if (_sessionEpoch != epoch || _activeAccountId != account) return false;
        await _service.refresh(
          DomainSnapshots(
            wallet: Snapshot<WalletSnapshot>(
              account,
              now,
              WalletSnapshot(
                silver: silver,
                gold: gold,
                eligibilityId: ctx.eligibilityId,
                redeemable: true,
              ),
            ),
          ),
        );
        return true;
      });
    } catch (error, stack) {
      _recordError('observeRewardEligibility', error, stack);
      return false;
    }
  }

  /// Revalidates Customer Support suppression state and immediately cancels active
  /// promotional interventions when an unresolved complaint becomes active (ENG-07).
  Future<SupportSuppressionSnapshot?> refreshSupportSuppression({
    String? entityId,
    String? expectedAccountId,
  }) async {
    try {
      if (!_initialized) await initializeAsync();
      final account = EngagementIdentity.normalizeCanonicalProfileId(
        expectedAccountId ?? _activeAccountId,
      );
      if (account == null ||
          account != _activeAccountId ||
          !isEnabledForAccount(account) ||
          _supportSuppression == null) {
        return null;
      }
      final epoch = _sessionEpoch;
      return await _enqueue(() async {
        if (_sessionEpoch != epoch ||
            _activeAccountId != account ||
            !isEnabledForAccount(account)) {
          return null;
        }
        await _ensureActivatedLocked(account);
        final snap = await _supportSuppression!.evaluate(
          account,
          entityId: entityId,
          allowCached: false,
        );
        if (_sessionEpoch != epoch || _activeAccountId != account) return null;
        final now = _clock().toUtc();
        if (snap.status == SupportStatus.unresolvedComplaint) {
          // Immediately push suppressed commerce & wallet snapshots and tick to cancel active promo nudges.
          await _service.refresh(
            DomainSnapshots(
              commerce: Snapshot<CommerceSnapshot>(
                account,
                now,
                const CommerceSnapshot(
                  unresolvedSupport: true,
                  supportStatus: SupportStatus.unresolvedComplaint,
                ),
              ),
              wallet: Snapshot<WalletSnapshot>(
                account,
                now,
                const WalletSnapshot(redeemable: false),
              ),
            ),
          );
          await _service.tick();
        } else if (snap.status == SupportStatus.clear) {
          await _service.refresh(
            DomainSnapshots(
              commerce: Snapshot<CommerceSnapshot>(
                account,
                now,
                const CommerceSnapshot(
                  unresolvedSupport: false,
                  supportStatus: SupportStatus.clear,
                ),
              ),
            ),
          );
          await _service.tick();
        }
        return snap;
      });
    } catch (error, stack) {
      _recordError('refreshSupportSuppression', error, stack);
      return null;
    }
  }

  /// Handles notification taps queued by `NotificationActionCoordinator`.
  ///
  /// Enforces:
  /// - Account matching (`accountId == _activeAccountId`)
  /// - Master enabled check
  /// - Mandatory fresh authenticated revalidation for commerce/reward interventions
  /// - Fail-closed rejection if backend snapshot is unavailable/stale/mismatched
  Future<bool> handleNotificationTap({
    required String accountId,
    required String key,
    required String routeName,
    String? entityId,
    String? challengeId,
    Future<DomainSnapshots?> Function()? revalidateOverride,
  }) async {
    try {
      if (!_initialized) await initializeAsync();
      final normalized =
          EngagementIdentity.normalizeCanonicalProfileId(accountId);
      if (normalized == null ||
          normalized != _activeAccountId ||
          !isEnabledForAccount(normalized)) {
        return false;
      }
      final RouteTarget route;
      try {
        route = RouteTarget.values.byName(routeName);
      } catch (_) {
        return false;
      }

      final epoch = _sessionEpoch;
      return await _enqueue(() async {
        if (_sessionEpoch != epoch ||
            _activeAccountId != normalized ||
            !isEnabledForAccount(normalized)) {
          return false;
        }
        await _ensureActivatedLocked(normalized);

        var resolvedChallengeId = challengeId;
        var resolvedEntityId = entityId;
        if (route == RouteTarget.rewards) {
          final storedCtx = await _rewardContextStore.lookup(
            normalized,
            key: key,
            eligibilityId: entityId,
          );
          resolvedChallengeId ??= storedCtx?.challengeId;
          resolvedEntityId ??= storedCtx?.eligibilityId;
          // INT-08: Never substitute reward eligibilityId for challengeId.
          if (resolvedChallengeId == null ||
              !EngagementIdentity.isUuid(resolvedChallengeId) ||
              resolvedEntityId == null ||
              resolvedEntityId.trim().isEmpty ||
              resolvedEntityId == resolvedChallengeId) {
            return false;
          }
        }

        final requiresMandatoryRevalidation = route == RouteTarget.cart ||
            route == RouteTarget.checkout ||
            route == RouteTarget.paymentStatus ||
            route == RouteTarget.rewards ||
            route == RouteTarget.wallet;

        Future<DomainSnapshots?> Function()? revalidator;
        if (revalidateOverride != null) {
          revalidator = revalidateOverride;
        } else if (requiresMandatoryRevalidation) {
          revalidator = () => _snapshotAdapter.revalidateForNotification(
                accountId: normalized,
                route: route,
                entityId: resolvedEntityId,
                challengeId: resolvedChallengeId,
              );
        }

        final opened = await _service.dispatchNotification(
          normalized,
          key,
          route,
          _navigationAdapter,
          revalidate: revalidator,
        );
        if (_sessionEpoch != epoch || _activeAccountId != normalized) {
          return false;
        }
        return opened;
      });
    } catch (error, stack) {
      _recordError('handleNotificationTap', error, stack);
      return false;
    }
  }

  /// Runs a scheduled tick on demand (for foreground refresh and deterministic tests).
  Future<void> tick() async {
    try {
      if (!_initialized) await initializeAsync();
      final account = _activeAccountId;
      if (account == null || !isEnabledForAccount(account)) return;
      final epoch = _sessionEpoch;
      await _enqueue(() async {
        if (_sessionEpoch != epoch || _activeAccountId != account) return;
        await _ensureActivatedLocked(account);
        await _service.tick();
      });
    } catch (error, stack) {
      _recordError('tick', error, stack);
    }
  }

  /// Exposes read-only diagnostic state for integration testing and I9 verification.
  Future<Map<String, dynamic>?> inspect() async {
    if (!_initialized || _activatedServiceAccountId == null) return null;
    try {
      return await _service.inspect();
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> analyticsReport() async {
    if (!_initialized || _activatedServiceAccountId == null) return null;
    try {
      return await _service.analyticsReport();
    } catch (_) {
      return null;
    }
  }

  Future<void> _activateAndSyncLocked(String canonicalAccountId) async {
    await _service.activate(canonicalAccountId);
    _activatedServiceAccountId = canonicalAccountId;
    try {
      final prefs = await _prefsLoader();
      MealReminderSettings? mealSettings;
      try {
        mealSettings = await _mealSettingsLoader();
      } catch (_) {}
      if (_activeAccountId != canonicalAccountId) return;
      await _service.setPreferences(
        _mapPreferences(prefs, mealSettings: mealSettings),
      );
    } catch (_) {
      // Preserve defaults if host ReminderPreferences fail to load.
    }
    if (_activeAccountId != canonicalAccountId) return;
    await _service.reconcile();
  }

  Future<void> _ensureActivatedLocked(String canonicalAccountId) async {
    if (_activatedServiceAccountId == canonicalAccountId) return;
    await _activateAndSyncLocked(canonicalAccountId);
  }

  Future<void> _cancelOnDeactivateLocked(String accountId) async {
    await _notifications.cancelAccount(accountId);
    if (_activatedServiceAccountId == accountId) {
      await _service.logout();
      _activatedServiceAccountId = null;
    }
  }

  Preferences _mapPreferences(
    ReminderPreferences hostPrefs, {
    MealReminderSettings? mealSettings,
  }) {
    final anyHostReminderEnabled = hostPrefs.dailyReminderEnabled ||
        hostPrefs.inactivityNudgeEnabled ||
        hostPrefs.milestoneReminderEnabled ||
        hostPrefs.deadlineReminderEnabled ||
        (mealSettings?.masterEnabled ?? false);

    final muted = <Domain>{};
    if (!hostPrefs.inactivityNudgeEnabled) {
      muted.add(Domain.comeback);
    }
    if (!hostPrefs.dailyReminderEnabled && !hostPrefs.deadlineReminderEnabled) {
      muted.add(Domain.challenge);
    }
    if (!hostPrefs.milestoneReminderEnabled) {
      muted.add(Domain.wallet);
    }
    if (mealSettings != null &&
        !mealSettings.masterEnabled &&
        !hostPrefs.dailyReminderEnabled) {
      muted.add(Domain.health);
    }

    return Preferences(
      enabled: anyHostReminderEnabled,
      muted: muted,
      maxDailyNotifications: 2,
    );
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialQueue = _serialQueue.then((_) async {
      try {
        final result = await action();
        if (!completer.isCompleted) completer.complete(result);
      } catch (e, s) {
        _recordError('serialQueue', e, s);
        if (!completer.isCompleted) completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  void _recordError(String stage, Object error, StackTrace stack) {
    debugPrint('[EngagementCoordinator] ($stage) isolated error: $error');
    if (_recentErrors.length >= 20) {
      _recentErrors.removeFirst();
    }
    _recentErrors.addLast(
      EngagementHostError(stage, error.toString(), _clock().toUtc()),
    );
  }
}
