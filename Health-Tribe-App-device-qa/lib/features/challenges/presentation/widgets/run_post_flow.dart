import 'dart:io';

import 'package:flutter/material.dart';

import '../../services/run_challenge_store.dart';
import 'run_challenge_ui.dart';
import 'run_route_preview.dart';

enum RunPostStage {
  idle,
  preparing,
  uploadingRoute,
  uploadingSelfie,
  publishing,
  reconciling,
  succeeded,
  failed,
}

extension RunPostStageLabel on RunPostStage {
  String get label => switch (this) {
    RunPostStage.idle => 'Ready to post',
    RunPostStage.preparing => 'Preparing your run…',
    RunPostStage.uploadingRoute => 'Uploading activity card…',
    RunPostStage.uploadingSelfie => 'Uploading selfie…',
    RunPostStage.publishing => 'Publishing to Discover…',
    RunPostStage.reconciling => 'Checking publication status…',
    RunPostStage.succeeded => 'Successfully posted!',
    RunPostStage.failed => 'Unable to publish',
  };
}

/// Independent sharing selection separating route visibility from selfie inclusion.
enum RunShareOption {
  statsOnly,
  statsAndRoute,
  statsAndSelfie,
  statsSelfieAndRoute,
  privateOnly,
}

extension RunShareOptionX on RunShareOption {
  RunVisibility get visibility => switch (this) {
    RunShareOption.statsOnly ||
    RunShareOption.statsAndSelfie => RunVisibility.statsOnly,
    RunShareOption.statsAndRoute ||
    RunShareOption.statsSelfieAndRoute => RunVisibility.standard,
    RunShareOption.privateOnly => RunVisibility.privateOnly,
  };

  bool get includePhoto =>
      this == RunShareOption.statsAndSelfie ||
      this == RunShareOption.statsSelfieAndRoute;

  bool get includeRoute =>
      this == RunShareOption.statsAndRoute ||
      this == RunShareOption.statsSelfieAndRoute;
}

/// Displays meaningful publication stages, real upload progress when available,
/// cancellation, and actionable recovery (Retry Posting / Save & Exit).
class RunPostProgressCard extends StatelessWidget {
  const RunPostProgressCard({
    super.key,
    required this.stage,
    this.uploadProgress,
    this.errorMessage,
    this.onCancel,
    this.onRetry,
    this.onSaveAndExit,
  });

  final RunPostStage stage;
  final double? uploadProgress;
  final String? errorMessage;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;
  final VoidCallback? onSaveAndExit;

  @override
  Widget build(BuildContext context) {
    if (stage == RunPostStage.idle) return const SizedBox.shrink();

    final isFailed = stage == RunPostStage.failed;
    final isSucceeded = stage == RunPostStage.succeeded;
    final bg = isFailed
        ? runErrorSurface
        : isSucceeded
        ? runMapColor
        : runInfoSurface;
    final fg = isFailed
        ? runErrorInk
        : isSucceeded
        ? runForest
        : runInfoInk;

    return RunPanel(
      color: bg,
      padding: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (!isFailed && !isSucceeded)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: uploadProgress,
                    color: fg,
                  ),
                )
              else
                Icon(
                  isSucceeded
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                  size: 18,
                  color: fg,
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  stage.label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!isFailed && !isSucceeded && onCancel != null)
                TextButton(
                  key: const ValueKey('run_post_cancel'),
                  onPressed: onCancel,
                  style: TextButton.styleFrom(
                    foregroundColor: fg,
                    minimumSize: const Size(48, 34),
                  ),
                  child: const Text('Cancel'),
                ),
            ],
          ),
          if (uploadProgress != null &&
              (stage == RunPostStage.uploadingRoute ||
                  stage == RunPostStage.uploadingSelfie)) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: uploadProgress!.clamp(0.0, 1.0),
              backgroundColor: Colors.white.withValues(alpha: 0.6),
              color: fg,
            ),
          ],
          if (isFailed) ...[
            const SizedBox(height: 6),
            Text(
              errorMessage ??
                  'Could not publish right now. Your run remains saved on this device.',
              style: TextStyle(color: fg, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Text(
              'Your run remains saved on this device.',
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (onRetry != null)
                  FilledButton(
                    key: const ValueKey('run_post_retry'),
                    onPressed: onRetry,
                    style: FilledButton.styleFrom(
                      backgroundColor: runGreen,
                      foregroundColor: runInk,
                      minimumSize: const Size(48, 38),
                    ),
                    child: const Text('Retry Posting'),
                  ),
                if (onSaveAndExit != null)
                  OutlinedButton(
                    key: const ValueKey('run_post_save_exit'),
                    onPressed: onSaveAndExit,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: fg,
                      side: BorderSide(color: fg),
                      minimumSize: const Size(48, 38),
                    ),
                    child: const Text('Save and Exit'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Prominent optional post-run selfie prompt shown after saving an eligible run.
class RunSelfiePromptSheet extends StatelessWidget {
  const RunSelfiePromptSheet({
    super.key,
    required this.run,
    required this.onTakeSelfie,
    required this.onSkip,
  });

  final RecordedRun run;
  final VoidCallback onTakeSelfie;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const RunHeading('Add a post-run selfie?', size: 22),
          const SizedBox(height: 8),
          Text(
            'Your ${runDistance(run.meters)} run is saved. Capture an optional front-camera selfie to include with your run or keep private.',
            style: const TextStyle(color: runMuted, fontSize: 13),
          ),
          const SizedBox(height: 18),
          RunButton(
            'Take Selfie',
            onTakeSelfie,
            key: const ValueKey('run_selfie_prompt_take'),
          ),
          const SizedBox(height: 8),
          RunButton(
            'Skip',
            onSkip,
            key: const ValueKey('run_selfie_prompt_skip'),
            secondary: true,
          ),
        ],
      ),
    ),
  );
}

/// Exact pre-publication preview showing stats, optional selfie, trimmed map,
/// audience, and privacy selection before posting to Discover.
class RunPostPreviewCard extends StatelessWidget {
  const RunPostPreviewCard({
    super.key,
    required this.run,
    required this.trimmedRoute,
    required this.option,
    required this.dateLabel,
    required this.audienceLabel,
    this.challengeTitle,
    this.showMapGeography = true,
  });

  final RecordedRun run;
  final List<List<RunCoordinate>> trimmedRoute;
  final RunShareOption option;
  final String dateLabel;
  final String audienceLabel;
  final String? challengeTitle;
  final bool showMapGeography;

  @override
  Widget build(BuildContext context) {
    final photoPath = option.includePhoto ? run.photoPath : null;
    final hasPhoto = photoPath != null && File(photoPath).existsSync();
    final showRoute = option.includeRoute && trimmedRoute.isNotEmpty;

    return RunPanel(
      padding: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'POST PREVIEW',
                  style: TextStyle(
                    color: runMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              RunStatusChip(
                label: option == RunShareOption.privateOnly
                    ? 'Private only'
                    : audienceLabel,
                background: option == RunShareOption.privateOnly
                    ? runSurface
                    : runMapColor,
                foreground: runForest,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            challengeTitle == null
                ? 'Run your way · $dateLabel'
                : '$challengeTitle · $dateLabel',
            style: const TextStyle(
              color: runInk,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${runDistance(run.meters)}  ·  ${runTime(run.elapsed)}  ·  ${runPace(run.meters, run.elapsed)}',
            style: const TextStyle(
              color: runMuted,
              fontSize: 13,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          if (showRoute) ...[
            const SizedBox(height: 10),
            RunRoutePreview(
              route: trimmedRoute,
              height: 132,
              showMapGeography: showMapGeography,
            ),
          ],
          if (option.includePhoto) ...[
            const SizedBox(height: 10),
            if (hasPhoto)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.file(
                  File(photoPath),
                  height: 160,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const RunBanner(
                    title: 'Selected selfie file could not be loaded',
                    icon: Icons.broken_image_outlined,
                    background: runWarningSurface,
                    foreground: runWarningInk,
                  ),
                ),
              )
            else
              const RunBanner(
                title: 'Selected selfie file is missing on this device',
                icon: Icons.broken_image_outlined,
                background: runWarningSurface,
                foreground: runWarningInk,
              ),
          ],
          const SizedBox(height: 8),
          Text(switch (option) {
            RunShareOption.statsOnly =>
              'Statistics only · Route hidden · No selfie',
            RunShareOption.statsAndRoute =>
              'Statistics & privacy-trimmed route · No selfie',
            RunShareOption.statsAndSelfie =>
              'Statistics & selfie · Route hidden for privacy',
            RunShareOption.statsSelfieAndRoute =>
              'Statistics, selfie & privacy-trimmed route',
            RunShareOption.privateOnly =>
              'Saved privately on your device · Not published',
          }, style: const TextStyle(color: runForest, fontSize: 12)),
        ],
      ),
    );
  }
}
