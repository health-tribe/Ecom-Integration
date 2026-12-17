import 'package:flutter/material.dart';

import '../../services/run_challenge_store.dart';
import 'run_challenge_ui.dart';
import 'run_route_preview.dart';

/// Calendar period filter for recorded activity history using device local time.
/// - [today]: Local calendar midnight `[00:00, next 00:00)`.
/// - [week]: Current Monday-to-Sunday ISO calendar week in local time.
/// - [month]: Current calendar month `[1st 00:00, next month 1st 00:00)`.
enum RunHistoryPeriod { today, week, month }

extension RunHistoryPeriodLabel on RunHistoryPeriod {
  String get label => switch (this) {
    RunHistoryPeriod.today => 'Today',
    RunHistoryPeriod.week => 'Week',
    RunHistoryPeriod.month => 'Month',
  };

  String get emptyLabel => switch (this) {
    RunHistoryPeriod.today => 'No runs recorded today yet.',
    RunHistoryPeriod.week => 'No runs recorded this week yet.',
    RunHistoryPeriod.month => 'No runs recorded this month yet.',
  };
}

enum RunSyncVisualCategory {
  locallyRecorded,
  waitingToSync,
  validationPending,
  serverConfirmed,
  syncFailed,
  oversizedLocalOnly,
  rejectedOrInvalidated,
}

class RunSyncBadgeSpec {
  const RunSyncBadgeSpec({
    required this.category,
    required this.label,
    required this.background,
    required this.foreground,
    required this.icon,
  });

  final RunSyncVisualCategory category;
  final String label;
  final Color background;
  final Color foreground;
  final IconData icon;
}

/// Resolves accurate display state for a recorded run without fabricating server confirmation.
RunSyncBadgeSpec resolveRunSyncBadge(
  RecordedRun run, {
  Map<String, dynamic>? hiveHeader,
}) {
  final rawStateName = hiveHeader?['state'] as String? ?? run.syncState?.name;
  final rawValidation =
      (hiveHeader?['validation_status'] as String? ?? run.validationStatus)
          ?.toUpperCase();
  final errorCategory =
      hiveHeader?['last_error_category'] as String? ?? run.errorCategory;
  final confirmedMeters =
      (hiveHeader?['confirmed_metres'] as num?)?.toDouble() ??
      run.confirmedMeters;
  final serverId = hiveHeader?['session_id'] as String? ?? run.serverSessionId;
  final lastConfirmed =
      hiveHeader?['last_confirmed_at'] as String? ??
      run.lastConfirmedAt?.toIso8601String();

  if (run.rejected ||
      rawStateName == RunState.rejected.name ||
      rawValidation == 'REJECTED' ||
      rawValidation == 'INVALIDATED') {
    return RunSyncBadgeSpec(
      category: RunSyncVisualCategory.rejectedOrInvalidated,
      label: rawValidation == 'INVALIDATED' ? 'Invalidated' : 'Rejected',
      background: runErrorSurface,
      foreground: runErrorInk,
      icon: Icons.cancel_outlined,
    );
  }

  if (rawValidation == 'PENDING' || errorCategory == 'validationPending') {
    return const RunSyncBadgeSpec(
      category: RunSyncVisualCategory.validationPending,
      label: 'Validation pending',
      background: runInfoSurface,
      foreground: runInfoInk,
      icon: Icons.hourglass_top_outlined,
    );
  }

  final hasAuthoritativeConfirm =
      (rawStateName == RunState.synced.name &&
          ((serverId != null && serverId.isNotEmpty) ||
              confirmedMeters != null ||
              lastConfirmed != null)) ||
      (rawValidation == 'ACCEPTED' &&
          serverId != null &&
          serverId.isNotEmpty);

  if (hasAuthoritativeConfirm) {
    return const RunSyncBadgeSpec(
      category: RunSyncVisualCategory.serverConfirmed,
      label: 'Server-confirmed',
      background: runMapColor,
      foreground: runForest,
      icon: Icons.verified_outlined,
    );
  }

  if (errorCategory == 'permanentOversizedPayload') {
    return const RunSyncBadgeSpec(
      category: RunSyncVisualCategory.oversizedLocalOnly,
      label: 'Saved locally · Exceeds 20k limit',
      background: runWarningSurface,
      foreground: runWarningInk,
      icon: Icons.inventory_2_outlined,
    );
  }

  if (rawStateName == RunState.syncFailed.name) {
    return const RunSyncBadgeSpec(
      category: RunSyncVisualCategory.syncFailed,
      label: 'Sync failed',
      background: runErrorSurface,
      foreground: runErrorInk,
      icon: Icons.sync_problem_outlined,
    );
  }

  if (rawStateName == RunState.pendingSync.name ||
      rawStateName == RunState.completed.name) {
    return const RunSyncBadgeSpec(
      category: RunSyncVisualCategory.waitingToSync,
      label: 'Waiting to sync',
      background: runWarningSurface,
      foreground: runWarningInk,
      icon: Icons.schedule,
    );
  }

  return const RunSyncBadgeSpec(
    category: RunSyncVisualCategory.locallyRecorded,
    label: 'Locally recorded',
    background: runSurface,
    foreground: runMuted,
    icon: Icons.smartphone_outlined,
  );
}

class RunHistoryPeriodStats {
  const RunHistoryPeriodStats({
    required this.runsInPeriod,
    required this.validRunCount,
    required this.excludedRunCount,
    required this.totalDistanceMeters,
    required this.totalActiveDuration,
    required this.averagePaceLabel,
  });

  final List<RecordedRun> runsInPeriod;
  final int validRunCount;
  final int excludedRunCount;
  final double totalDistanceMeters;
  final Duration totalActiveDuration;
  final String averagePaceLabel;
}

class RunHistoryCalculator {
  const RunHistoryCalculator._();

  static ({DateTime start, DateTime end}) boundsForPeriod(
    RunHistoryPeriod period, {
    DateTime? now,
  }) {
    final local = (now ?? DateTime.now()).toLocal();
    final todayStart = DateTime(local.year, local.month, local.day);
    return switch (period) {
      RunHistoryPeriod.today => (
        start: todayStart,
        end: DateTime(local.year, local.month, local.day + 1),
      ),
      RunHistoryPeriod.week => () {
        final monday = DateTime(
          local.year,
          local.month,
          local.day - (local.weekday - 1),
        );
        return (
          start: monday,
          end: DateTime(monday.year, monday.month, monday.day + 7),
        );
      }(),
      RunHistoryPeriod.month => (
        start: DateTime(local.year, local.month, 1),
        end: DateTime(local.year, local.month + 1, 1),
      ),
    };
  }

  /// Aggregates valid runs in [period]. Rejected and invalidated runs stay
  /// visible in the list with their badge but are excluded from totals.
  /// Average pace uses aggregate active duration and distance (not mean of paces).
  static RunHistoryPeriodStats summarize(
    Iterable<RecordedRun> allRuns,
    RunHistoryPeriod period, {
    DateTime? now,
    Map<String, Map<String, dynamic>> hiveHeaders = const {},
  }) {
    final bounds = boundsForPeriod(period, now: now);
    final filtered = <RecordedRun>[];
    var validCount = 0;
    var excludedCount = 0;
    var totalMeters = 0.0;
    var totalDuration = Duration.zero;

    for (final run in allRuns) {
      final localStart = run.started.toLocal();
      if (localStart.isBefore(bounds.start) ||
          !localStart.isBefore(bounds.end)) {
        continue;
      }
      filtered.add(run);
      final badge = resolveRunSyncBadge(
        run,
        hiveHeader: hiveHeaders[run.id],
      );
      if (badge.category == RunSyncVisualCategory.rejectedOrInvalidated) {
        excludedCount++;
        continue;
      }
      validCount++;
      if (run.meters.isFinite && run.meters > 0) {
        totalMeters += run.meters;
      }
      if (run.elapsed > Duration.zero) {
        totalDuration += run.elapsed;
      }
    }

    filtered.sort((a, b) => b.started.compareTo(a.started));
    final avgPace = runPace(totalMeters, totalDuration);
    return RunHistoryPeriodStats(
      runsInPeriod: filtered,
      validRunCount: validCount,
      excludedRunCount: excludedCount,
      totalDistanceMeters: totalMeters,
      totalActiveDuration: totalDuration,
      averagePaceLabel: avgPace,
    );
  }
}

/// Reusable Today / Week / Month activity history widget preserving Health Tribe
/// tokens (`RunPanel`, `RunMetric`, `RunStatusChip`).
class RunHistorySection extends StatefulWidget {
  const RunHistorySection({
    super.key,
    required this.runs,
    required this.onSelectRun,
    this.hiveHeaders = const {},
    this.initialPeriod = RunHistoryPeriod.today,
    this.pageSize = 10,
    this.now,
  });

  final List<RecordedRun> runs;
  final Map<String, Map<String, dynamic>> hiveHeaders;
  final ValueChanged<RecordedRun> onSelectRun;
  final RunHistoryPeriod initialPeriod;
  final int pageSize;
  final DateTime Function()? now;

  @override
  State<RunHistorySection> createState() => _RunHistorySectionState();
}

class _RunHistorySectionState extends State<RunHistorySection> {
  late RunHistoryPeriod _period = widget.initialPeriod;
  late int _visibleLimit = widget.pageSize;

  @override
  Widget build(BuildContext context) {
    final stats = RunHistoryCalculator.summarize(
      widget.runs,
      _period,
      now: widget.now?.call(),
      hiveHeaders: widget.hiveHeaders,
    );
    final shownRuns = stats.runsInPeriod.take(_visibleLimit).toList();
    final hasMore = stats.runsInPeriod.length > shownRuns.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: RunHeading('Your activity history')),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFDDE6E0)),
          ),
          child: Row(
            children: [
              for (final period in RunHistoryPeriod.values)
                Expanded(
                  child: InkWell(
                    key: ValueKey('run_history_period_${period.name}'),
                    borderRadius: BorderRadius.circular(9),
                    onTap: () => setState(() {
                      _period = period;
                      _visibleLimit = widget.pageSize;
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: _period == period ? runGreen : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        period.label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: _period == period
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: _period == period ? runInk : runMuted,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        RunPanel(
          padding: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: RunMetric(
                      runDistance(stats.totalDistanceMeters),
                      'Distance',
                    ),
                  ),
                  Expanded(
                    child: RunMetric(
                      runTime(
                        stats.totalActiveDuration,
                        hours: stats.totalActiveDuration.inHours > 0,
                      ),
                      'Active time',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: RunMetric(
                      stats.averagePaceLabel,
                      'Avg pace',
                    ),
                  ),
                  Expanded(
                    child: RunMetric(
                      '${stats.validRunCount}',
                      stats.validRunCount == 1 ? 'Run' : 'Runs',
                    ),
                  ),
                ],
              ),
              if (stats.excludedRunCount > 0) ...[
                const SizedBox(height: 8),
                Text(
                  '${stats.excludedRunCount} rejected ${stats.excludedRunCount == 1 ? 'run' : 'runs'} excluded from totals.',
                  style: const TextStyle(color: runErrorInk, fontSize: 11),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (shownRuns.isEmpty)
          RunPanel(
            child: Text(
              _period.emptyLabel,
              style: const TextStyle(color: runMuted, fontSize: 13),
            ),
          )
        else ...[
          for (final run in shownRuns)
            _buildRunItem(
              run,
              resolveRunSyncBadge(run, hiveHeader: widget.hiveHeaders[run.id]),
            ),
          if (hasMore)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('run_history_show_more'),
                onPressed: () =>
                    setState(() => _visibleLimit += widget.pageSize),
                child: Text(
                  'Show more runs (${stats.runsInPeriod.length - shownRuns.length} remaining)',
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildRunItem(RecordedRun run, RunSyncBadgeSpec badge) {
    final local = run.started.toLocal();
    final timeStr =
        '${local.day}/${local.month} · ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    final isRejected =
        badge.category == RunSyncVisualCategory.rejectedOrInvalidated;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: RunPanel(
        padding: 12,
        child: InkWell(
          key: ValueKey('run_history_item_${run.id}'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => widget.onSelectRun(run),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      run.started.toLocal().hour < 12
                          ? 'Morning run'
                          : 'Afternoon run',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: runInk,
                      ),
                    ),
                  ),
                  Text(
                    timeStr,
                    style: const TextStyle(color: runMuted, fontSize: 12),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right, size: 18, color: runMuted),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                isRejected
                    ? '${runDistance(run.meters)} · ${runTime(run.elapsed)} · Excluded from totals'
                    : '${runDistance(run.meters)} · ${runTime(run.elapsed)} · ${runPace(run.meters, run.elapsed)}',
                style: TextStyle(
                  color: isRejected ? runErrorInk : runMuted,
                  fontSize: 13,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  RunStatusChip(
                    label: badge.label,
                    icon: badge.icon,
                    background: badge.background,
                    foreground: badge.foreground,
                  ),
                  if (run.photoPath != null)
                    const RunStatusChip(
                      label: 'Selfie saved',
                      icon: Icons.camera_alt_outlined,
                      background: runSurface,
                      foreground: runForest,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
