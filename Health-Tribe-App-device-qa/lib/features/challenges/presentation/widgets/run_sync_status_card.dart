import 'package:flutter/material.dart';

import '../../providers/running_sync_coordinator.dart';
import 'run_challenge_ui.dart';
import 'run_route_preview.dart';

/// Displays separated local-save, synchronization, and server-validation states
/// derived strictly from [RunningSyncStatus] without fabricating rewards.
class RunSyncStatusCard extends StatelessWidget {
  const RunSyncStatusCard({
    super.key,
    required this.status,
    this.isOffline = false,
    this.onRetry,
    this.compact = false,
  });

  final RunningSyncStatus status;
  final bool isOffline;
  final VoidCallback? onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final phase = status.phase;
    final canRetry = status.canManualRetry && onRetry != null;

    if (compact) {
      if (phase == RunningSyncPhase.idle && !isOffline) {
        return const SizedBox.shrink();
      }
      final (title, subtitle, icon, bg, fg) = _bannerSpec(phase, isOffline);
      return RunBanner(
        title: title,
        subtitle: subtitle,
        icon: icon,
        background: bg,
        foreground: fg,
        actionLabel: canRetry
            ? (phase == RunningSyncPhase.validationPending
                  ? 'Refresh'
                  : 'Retry')
            : null,
        onAction: canRetry ? onRetry : null,
      );
    }

    final (syncLabel, syncIcon, syncBg, syncFg) = _syncChipSpec(
      phase,
      isOffline,
    );
    final validationSpec = _validationChipSpec(phase);

    return RunPanel(
      padding: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              const RunStatusChip(
                label: 'Saved on device',
                icon: Icons.check_circle_outline,
                background: runMapColor,
                foreground: runForest,
              ),
              RunStatusChip(
                label: syncLabel,
                icon: syncIcon,
                background: syncBg,
                foreground: syncFg,
              ),
              if (validationSpec != null)
                RunStatusChip(
                  label: validationSpec.$1,
                  icon: validationSpec.$2,
                  background: validationSpec.$3,
                  foreground: validationSpec.$4,
                ),
            ],
          ),
          if (_detailMessage(phase, isOffline) case final message?) ...[
            const SizedBox(height: 10),
            Text(
              message,
              style: TextStyle(
                color:
                    phase == RunningSyncPhase.rejected ||
                        phase == RunningSyncPhase.retryRequired
                    ? runErrorInk
                    : runMuted,
                fontSize: 12,
              ),
            ),
          ],
          if (canRetry) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('run_sync_retry_button'),
                onPressed: onRetry,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(
                  phase == RunningSyncPhase.validationPending
                      ? 'Check validation status'
                      : 'Retry sync',
                ),
                style: TextButton.styleFrom(
                  foregroundColor: runForest,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(48, 36),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  (String, String?, IconData, Color, Color) _bannerSpec(
    RunningSyncPhase phase,
    bool offline,
  ) {
    if (offline && phase != RunningSyncPhase.rejected) {
      return (
        'Waiting for internet · Saved on device',
        'Your run is safely stored and will sync when connected.',
        Icons.cloud_off_outlined,
        runWarningSurface,
        runWarningInk,
      );
    }
    return switch (phase) {
      RunningSyncPhase.waitingForInternet => (
        'Waiting for internet',
        status.bannerMessage,
        Icons.cloud_off_outlined,
        runWarningSurface,
        runWarningInk,
      ),
      RunningSyncPhase.syncing => (
        'Synchronization in progress',
        status.bannerMessage,
        Icons.sync,
        runInfoSurface,
        runInfoInk,
      ),
      RunningSyncPhase.waitingForRetry => (
        'Synchronization failed',
        status.lastErrorMessage ?? status.bannerMessage,
        Icons.sync_problem_outlined,
        runWarningSurface,
        runWarningInk,
      ),
      RunningSyncPhase.retryRequired => (
        'Synchronization failed',
        status.lastErrorMessage ?? status.bannerMessage,
        Icons.error_outline,
        runErrorSurface,
        runErrorInk,
      ),
      RunningSyncPhase.authRequired => (
        'Sign in to synchronize',
        status.bannerMessage,
        Icons.lock_outline,
        runWarningSurface,
        runWarningInk,
      ),
      RunningSyncPhase.validationPending => (
        'Server validation pending',
        'Upload succeeded. Challenge progress is pending verification.',
        Icons.hourglass_top_outlined,
        runInfoSurface,
        runInfoInk,
      ),
      RunningSyncPhase.rejected => (
        'Activity rejected',
        status.lastErrorMessage ??
            'This activity could not be verified for challenge credit.',
        Icons.cancel_outlined,
        runErrorSurface,
        runErrorInk,
      ),
      RunningSyncPhase.synced => (
        'Synchronization successful',
        'Activity accepted and challenge progress confirmed.',
        Icons.verified_outlined,
        runMapColor,
        runForest,
      ),
      RunningSyncPhase.idle => (
        'Saved on device',
        null,
        Icons.check_circle_outline,
        runMapColor,
        runForest,
      ),
    };
  }

  (String, IconData, Color, Color) _syncChipSpec(
    RunningSyncPhase phase,
    bool offline,
  ) {
    if (offline &&
        phase != RunningSyncPhase.synced &&
        phase != RunningSyncPhase.rejected &&
        phase != RunningSyncPhase.validationPending) {
      return (
        'Waiting for internet',
        Icons.cloud_off_outlined,
        runWarningSurface,
        runWarningInk,
      );
    }
    return switch (phase) {
      RunningSyncPhase.idle => (
        status.pendingCount > 0 ? 'Synchronization pending' : 'Saved locally',
        Icons.schedule,
        runInfoSurface,
        runInfoInk,
      ),
      RunningSyncPhase.waitingForInternet => (
        'Waiting for internet',
        Icons.cloud_off_outlined,
        runWarningSurface,
        runWarningInk,
      ),
      RunningSyncPhase.syncing => (
        'Synchronizing…',
        Icons.sync,
        runInfoSurface,
        runInfoInk,
      ),
      RunningSyncPhase.waitingForRetry || RunningSyncPhase.retryRequired => (
        'Synchronization failed',
        Icons.sync_problem_outlined,
        runErrorSurface,
        runErrorInk,
      ),
      RunningSyncPhase.authRequired => (
        'Sign in required',
        Icons.lock_outline,
        runWarningSurface,
        runWarningInk,
      ),
      RunningSyncPhase.synced ||
      RunningSyncPhase.validationPending ||
      RunningSyncPhase.rejected => (
        'Synchronization successful',
        Icons.cloud_done_outlined,
        runMapColor,
        runForest,
      ),
    };
  }

  (String, IconData, Color, Color)? _validationChipSpec(
    RunningSyncPhase phase,
  ) {
    return switch (phase) {
      RunningSyncPhase.validationPending => (
        'Server validation pending',
        Icons.hourglass_top_outlined,
        runInfoSurface,
        runInfoInk,
      ),
      RunningSyncPhase.rejected => (
        'Activity rejected',
        Icons.cancel_outlined,
        runErrorSurface,
        runErrorInk,
      ),
      RunningSyncPhase.synced => (
        'Activity accepted',
        Icons.verified_outlined,
        runMapColor,
        runForest,
      ),
      _ => null,
    };
  }

  String? _detailMessage(RunningSyncPhase phase, bool offline) {
    if (offline &&
        phase != RunningSyncPhase.synced &&
        phase != RunningSyncPhase.rejected &&
        phase != RunningSyncPhase.validationPending) {
      return "You're offline. Your run is saved on this device and will sync automatically when connected.";
    }
    return switch (phase) {
      RunningSyncPhase.validationPending =>
        'Challenge progress is pending server verification.',
      RunningSyncPhase.rejected =>
        status.lastErrorMessage ??
            'This activity was not accepted for challenge credit.',
      RunningSyncPhase.waitingForRetry =>
        status.lastErrorMessage ??
            'Synchronization failed. Tap Retry sync or wait for automatic retry.',
      RunningSyncPhase.retryRequired =>
        status.lastErrorMessage ??
            'This run is saved on your device but could not be synchronized.',
      RunningSyncPhase.synced => 'Challenge progress confirmed.',
      _ => status.bannerMessage,
    };
  }
}
