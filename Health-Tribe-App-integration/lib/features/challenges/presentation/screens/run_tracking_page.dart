import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../rewards/providers/wallet_provider.dart';

import '../../providers/running_sync_coordinator.dart';
import '../../services/run_challenge_store.dart';
import '../../services/run_tracker.dart';
import '../widgets/run_challenge_ui.dart';
import '../widgets/run_countdown_overlay.dart';
import '../widgets/run_route_preview.dart';

class RunTrackingPage extends ConsumerStatefulWidget {
  const RunTrackingPage({
    super.key,
    required this.store,
    required this.day,
    required this.metersBeforeRun,
    required this.zones,
    this.destination,
    this.draft,
    this.skipCountdown = false,
    this.subtitleOverride,
    this.autoPauseEnabled = false,
    this.batterySaverMode = false,
  });
  final RunChallengeStore store;
  final int day;
  final double metersBeforeRun;
  final List<RunPrivacyZone> zones;
  final RunPlace? destination;
  final RecordedRun? draft;
  final bool skipCountdown;
  final String? subtitleOverride;
  final bool autoPauseEnabled;
  final bool batterySaverMode;

  @override
  ConsumerState<RunTrackingPage> createState() => _RunTrackingPageState();
}

class _RunTrackingPageState extends ConsumerState<RunTrackingPage>
    with WidgetsBindingObserver {
  late final _tracker = RunTracker(
    store: widget.store,
    draft: widget.draft,
    autoPauseEnabled: widget.autoPauseEnabled,
    batterySaverMode: widget.batterySaverMode,
  );
  late final _elapsedNotifier = ValueNotifier<Duration>(_tracker.elapsed);
  Timer? _ticker;
  Timer? _restoredTimer;
  Timer? _unlockTimer;
  bool _countingDown = false;
  bool _leaving = false;
  bool _saving = false;
  bool _pocketLocked = false;
  double _unlockProgress = 0;
  bool _wasInZone = false;
  bool _clearedZone = false;
  bool _arrived = false;
  bool _wasWeakOrLost = false;
  bool _gpsRestoredNotice = false;
  bool _showMapGeography = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tracker.addListener(_update);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _tracker.active) {
        _elapsedNotifier.value = _tracker.elapsed;
      }
    });
    if (widget.draft == null &&
        ref.read(walletAccountProvider) == widget.store.accountId) {
      if (widget.skipCountdown) {
        unawaited(_tracker.resume());
      } else {
        _countingDown = true;
      }
    }
  }

  void _startAfterCountdown() {
    if (!mounted || !_countingDown) return;
    setState(() => _countingDown = false);
    if (ref.read(walletAccountProvider) == widget.store.accountId) {
      unawaited(_tracker.resume());
    }
  }

  void _cancelCountdown() {
    if (!mounted) return;
    setState(() {
      _countingDown = false;
      _leaving = true;
    });
    Navigator.of(context).pop();
  }

  void _update() {
    if (!mounted) return;
    _elapsedNotifier.value = _tracker.elapsed;
    final point = _tracker.position;
    var changed = false;

    if (_tracker.error != null) {
      _wasWeakOrLost = true;
      if (_gpsRestoredNotice) {
        _gpsRestoredNotice = false;
        changed = true;
      }
    } else if (_wasWeakOrLost && point != null && _tracker.active) {
      _wasWeakOrLost = false;
      _gpsRestoredNotice = true;
      changed = true;
      _restoredTimer?.cancel();
      _restoredTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && _gpsRestoredNotice) {
          setState(() => _gpsRestoredNotice = false);
        }
      });
    }

    if (point != null) {
      final zone = widget.zones.any((zone) => zone.contains(point));
      if (_wasInZone && !zone && !_clearedZone) {
        _clearedZone = true;
        changed = true;
      }
      if (zone) _wasInZone = true;
      final destination = widget.destination;
      if (!_arrived &&
          destination != null &&
          destination.coordinate.distanceTo(point) <= 150) {
        _arrived = true;
        changed = true;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('You reached your destination.')),
        );
      }
    }
    if (changed) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.inactive ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        (_tracker.active || _tracker.isAutoPaused)) {
      unawaited(_tracker.checkpoint());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _restoredTimer?.cancel();
    _unlockTimer?.cancel();
    _elapsedNotifier.dispose();
    _tracker.removeListener(_update);
    _tracker.dispose();
    super.dispose();
  }

  void _beginUnlockHold() {
    _unlockTimer?.cancel();
    setState(() => _unlockProgress = 0.05);
    _unlockTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = _unlockProgress + (50 / 700);
      if (next >= 1.0) {
        timer.cancel();
        setState(() {
          _unlockProgress = 0;
          _pocketLocked = false;
        });
      } else {
        setState(() => _unlockProgress = next);
      }
    });
  }

  void _cancelUnlockHold() {
    _unlockTimer?.cancel();
    if (mounted && _unlockProgress != 0) {
      setState(() => _unlockProgress = 0);
    }
  }

  Future<void> _end() async {
    if (_leaving || _saving || _pocketLocked) return;
    if (_tracker.meters < runMinimumSaveMeters) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Discard this run?'),
          content: const Text(
            'There is not enough GPS distance recorded to save this run.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Keep running'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
      await _finishAndPop(discardRequested: true);
      return;
    }

    final choice = await showDialog<_EndRunChoice>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('End this run?'),
        content: Text(
          'Recorded ${runDistance(_tracker.meters)} in ${runTime(_tracker.elapsed)}. Choose how you want to continue.',
        ),
        actions: [
          TextButton(
            key: const ValueKey('run_end_resume'),
            onPressed: () => Navigator.pop(dialog, _EndRunChoice.resume),
            child: const Text('Resume Running'),
          ),
          TextButton(
            key: const ValueKey('run_end_discard'),
            onPressed: () => Navigator.pop(dialog, _EndRunChoice.discard),
            style: TextButton.styleFrom(foregroundColor: runErrorInk),
            child: const Text('Discard Run'),
          ),
          FilledButton(
            key: const ValueKey('run_end_save'),
            onPressed: () => Navigator.pop(dialog, _EndRunChoice.save),
            style: FilledButton.styleFrom(
              backgroundColor: runGreen,
              foregroundColor: runInk,
            ),
            child: const Text('Save & Finish'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == _EndRunChoice.resume) return;

    if (choice == _EndRunChoice.discard) {
      final confirmDiscard = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Permanently discard run?'),
          content: Text(
            'This will delete ${runDistance(_tracker.meters)} recorded in this session and cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('run_discard_confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              style: FilledButton.styleFrom(
                backgroundColor: runErrorInk,
                foregroundColor: Colors.white,
              ),
              child: const Text('Discard permanently'),
            ),
          ],
        ),
      );
      if (confirmDiscard != true || !mounted) return;
      await _finishAndPop(discardRequested: true);
      return;
    }

    await _finishAndPop(discardRequested: false);
  }

  Future<void> _finishAndPop({required bool discardRequested}) async {
    setState(() {
      _leaving = true;
      _saving = true;
    });
    try {
      final result = await _tracker.finish();
      final canSave =
          !discardRequested && result.meters >= runMinimumSaveMeters;
      if (!canSave) {
        await widget.store.saveDraft(null);
      } else {
        ref.read(runningSyncCoordinatorProvider).onRunCompleted();
      }
      if (mounted) Navigator.of(context).pop(canSave ? result : null);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _leaving = false;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not finish saving the run. Your progress is still recoverable.',
          ),
        ),
      );
    }
  }

  String _averageSpeedLabel(double meters, Duration elapsed) {
    if (meters < 20 || elapsed <= Duration.zero) return '— km/h';
    final hours = elapsed.inMilliseconds / 3600000;
    if (hours <= 0) return '— km/h';
    return '${((meters / 1000) / hours).toStringAsFixed(1)} km/h';
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(walletAccountProvider) != widget.store.accountId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_tracker.pause());
        Navigator.of(context).removeRoute(ModalRoute.of(context)!);
      });
      return const SizedBox.shrink();
    }

    if (_countingDown) {
      return RunCountdownView(
        day: widget.day,
        onStart: _startAfterCountdown,
        onCancel: _cancelCountdown,
      );
    }

    final isOnline = ref.watch(
      runningSyncCoordinatorProvider.select((c) => c.isOnline),
    );

    return PopScope(
      canPop: _leaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_pocketLocked && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Use End run to finish or discard your run.'),
            ),
          );
        }
      },
      child: Stack(
        children: [
          ListenableBuilder(
            listenable: _tracker,
            builder: (context, staticChild) {
              final isPaused = !_tracker.active && !_tracker.busy;
              return RunPage(
                title: _saving
                    ? 'Saving run…'
                    : _tracker.active
                    ? 'Run in progress'
                    : _tracker.busy
                    ? 'Starting GPS'
                    : 'Run paused',
                subtitle: widget.subtitleOverride ??
                    'Day ${widget.day} of 10 · Run your way',
                showBack: false,
                actions: [
                  if (!_saving && !_leaving)
                    IconButton(
                      key: const ValueKey('run_pocket_lock_button'),
                      tooltip: 'Pocket lock',
                      onPressed: () => setState(() => _pocketLocked = true),
                      icon: const Icon(Icons.lock_outline),
                    ),
                ],
                bottom: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: RunButton(
                            _tracker.active ? 'Pause run' : 'Resume run',
                            _tracker.busy || _leaving || _pocketLocked
                                ? null
                                : _tracker.active
                                ? _tracker.pause
                                : _tracker.resume,
                            key: const ValueKey('run_pause_resume_button'),
                            secondary: true,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: RunButton(
                            _saving ? 'Saving…' : 'End run',
                            _tracker.busy || _leaving || _pocketLocked
                                ? null
                                : _end,
                            key: const ValueKey('run_end_button'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      isPaused
                          ? 'Paused · Tap Resume run or End run to review.'
                          : 'Tap End run to review and save your activity.',
                      style: const TextStyle(color: runMuted, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
                child: staticChild!,
              );
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              children: [
                ListenableBuilder(
                  listenable: _tracker,
                  builder: (context, _) {
                    final point = _tracker.position;
                    final destination = widget.destination;
                    final remaining = point != null && destination != null
                        ? point.distanceTo(destination.coordinate)
                        : null;
                    final isPaused = !_tracker.active && !_tracker.busy;
                    final accuracy = _tracker.accuracy;
                    final hasError = _tracker.error != null;

                    final (
                      statusTitle,
                      statusBg,
                      statusFg,
                      statusIcon,
                    ) = hasError
                        ? (
                            _tracker.error!,
                            isPaused ? runErrorSurface : runWarningSurface,
                            isPaused ? runErrorInk : runWarningInk,
                            isPaused
                                ? Icons.gps_off_outlined
                                : Icons.warning_amber_rounded,
                          )
                        : _gpsRestoredNotice
                        ? (
                            'GPS signal restored',
                            runMapColor,
                            runForest,
                            Icons.gps_fixed,
                          )
                        : isPaused
                        ? (
                            'Run paused · Active time frozen',
                            runWarningSurface,
                            runWarningInk,
                            Icons.pause_circle_outline,
                          )
                        : point == null
                        ? (
                            'Acquiring GPS signal',
                            runWarningSurface,
                            runWarningInk,
                            Icons.gps_not_fixed,
                          )
                        : _tracker.waitingForMovement
                        ? (
                            'Checking movement',
                            runWarningSurface,
                            runWarningInk,
                            Icons.directions_run,
                          )
                        : (
                            _arrived
                                ? 'You reached your destination.'
                                : _clearedZone
                                ? 'You’ve cleared a privacy zone.'
                                : 'GPS ready',
                            runMapColor,
                            runForest,
                            Icons.check_circle_outline,
                          );

                    final accuracyText = accuracy == null || !accuracy.isFinite
                        ? 'GPS —'
                        : 'GPS ± ${accuracy.round()} m';

                    final subtitleParts = <String>[
                      if (isPaused)
                        'Paused time is excluded. Resuming starts a new segment.',
                      if (remaining != null && !_arrived)
                        'Destination · ${runDistance(remaining)} away',
                      if (_tracker.checkpointFailed)
                        'Latest checkpoint could not be saved locally.',
                    ];

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        RunPanel(
                          color: statusBg,
                          padding: 14,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(statusIcon, size: 18, color: statusFg),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      statusTitle,
                                      style: TextStyle(
                                        color: statusFg,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  RunStatusChip(
                                    label: accuracyText,
                                    background: Colors.white.withValues(
                                      alpha: 0.72,
                                    ),
                                    foreground: statusFg,
                                  ),
                                ],
                              ),
                              if (subtitleParts.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  subtitleParts.join(' · '),
                                  style: TextStyle(
                                    color: statusFg,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (!isOnline && !_tracker.checkpointFailed) ...[
                          const SizedBox(height: 10),
                          const RunBanner(
                            title:
                                "You're offline. Your run is being saved on this device.",
                            icon: Icons.cloud_off_outlined,
                            background: runInfoSurface,
                            foreground: runInfoInk,
                          ),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                // Hero Elapsed Time Card (Figma 11808:2545)
                RunPanel(
                  padding: 18,
                  child: Column(
                    children: [
                      const Text(
                        'ELAPSED TIME',
                        style: TextStyle(
                          color: runMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ValueListenableBuilder<Duration>(
                        valueListenable: _elapsedNotifier,
                        builder: (context, elapsed, _) => FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            runTime(elapsed, hours: true),
                            key: const ValueKey('run_hero_elapsed_time'),
                            style: const TextStyle(
                              color: runInk,
                              fontSize: 40,
                              fontWeight: FontWeight.w800,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      ListenableBuilder(
                        listenable: _tracker,
                        builder: (context, _) => Text(
                          widget.metersBeforeRun > 0
                              ? '${runDistance(widget.metersBeforeRun + _tracker.meters)} recorded today'
                              : 'Active duration excludes pauses',
                          style: const TextStyle(color: runMuted, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 2x2 Primary Metrics Grid (Figma 11808:2545)
                ListenableBuilder(
                  listenable: _tracker,
                  builder: (context, _) {
                    final speed = _tracker.currentSpeed;
                    return Column(
                      children: [
                        _metrics(
                          RunMetric(
                            '${(_tracker.meters / 1000).toStringAsFixed(3)} km',
                            'Distance',
                          ),
                          RunMetric(_tracker.averagePace, 'Average pace'),
                        ),
                        const SizedBox(height: 10),
                        _metrics(
                          RunMetric(
                            speed == null || speed < 0.3
                                ? '— /km'
                                : '${runTime(Duration(seconds: (1000 / speed).round()))} /km',
                            'Current pace',
                          ),
                          RunMetric(
                            _averageSpeedLabel(
                              _tracker.meters,
                              _tracker.elapsed,
                            ),
                            'Average speed',
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                // Live Route Map Card with Line only / Show map toggle
                ListenableBuilder(
                  listenable: _tracker,
                  builder: (context, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RunPanel(
                        padding: 0,
                        child: SizedBox(
                          height: 156,
                          child: LiveRunMap(
                            _tracker.route,
                            showMapGeography: _showMapGeography,
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          key: const ValueKey('run_map_geography_toggle'),
                          onPressed: () => setState(
                            () => _showMapGeography = !_showMapGeography,
                          ),
                          icon: Icon(
                            _showMapGeography
                                ? Icons.layers_clear_outlined
                                : Icons.map_outlined,
                            size: 16,
                            color: runForest,
                          ),
                          label: Text(
                            _showMapGeography ? 'Line only' : 'Show map',
                            style: const TextStyle(
                              color: runForest,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                RunPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Location privacy',
                        style: TextStyle(
                          color: runForest,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        widget.zones.isEmpty
                            ? 'You can hide the map before sharing.'
                            : 'Privacy zones trim the start and end of shared maps.',
                        style: const TextStyle(color: runMuted, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_pocketLocked)
            Positioned.fill(
              child: Material(
                key: const ValueKey('run_pocket_lock_overlay'),
                color: runInk.withValues(alpha: 0.9),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.lock_outline,
                          color: runGreen,
                          size: 56,
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Pocket lock active',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Pause, End run, and Discard controls are protected against accidental touches.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white70, fontSize: 14),
                        ),
                        const SizedBox(height: 28),
                        GestureDetector(
                          key: const ValueKey('run_pocket_unlock'),
                          onLongPressStart: (_) => _beginUnlockHold(),
                          onLongPressEnd: (_) => _cancelUnlockHold(),
                          onLongPressCancel: _cancelUnlockHold,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              vertical: 16,
                              horizontal: 20,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white12,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: runGreen, width: 1.5),
                            ),
                            child: Column(
                              children: [
                                const Text(
                                  'Hold to unlock',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                LinearProgressIndicator(
                                  value: _unlockProgress,
                                  backgroundColor: Colors.white24,
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                        runGreen,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _metrics(Widget first, Widget second) => Row(
    children: [
      Expanded(child: RunPanel(child: first)),
      const SizedBox(width: 8),
      Expanded(child: RunPanel(child: second)),
    ],
  );
}

enum _EndRunChoice { save, resume, discard }
