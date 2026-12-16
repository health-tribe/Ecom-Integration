import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/run_challenge_store.dart';
import 'run_route_preview.dart';

const runInk = Color(0xFF202321);
const runMuted = Color(0xFF626E67);
const runWarningSurface = Color(0xFFFFF4AE);
const runWarningInk = Color(0xFF904A00);
const runErrorSurface = Color(0xFFFFECEE);
const runErrorInk = Color(0xFFD00416);
const runInfoSurface = Color(0xFFEAF3FF);
const runInfoInk = Color(0xFF174EA6);
const runArtwork = 'assets/images/run_your_way_mascot.png';
const runKettlebellSvg =
    'assets/images/figma/characters/running/mascot_run_kettlebell__12284_25518.svg';
const runMonsterSvg =
    'assets/images/figma/characters/running/mascot_run_monster__12284_25476.svg';

class RunPage extends StatelessWidget {
  const RunPage({
    super.key,
    required this.title,
    this.subtitle,
    required this.child,
    this.bottom,
    this.showBack = true,
    this.headerColor,
    this.actions,
  });
  final String title;
  final String? subtitle;
  final Widget child;
  final Widget? bottom;
  final bool showBack;
  final Color? headerColor;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: runSurface,
    appBar: AppBar(
      automaticallyImplyLeading: showBack,
      backgroundColor: headerColor ?? runSurface,
      systemOverlayStyle: headerColor == null
          ? null
          : SystemUiOverlayStyle.dark,
      foregroundColor: runInk,
      scrolledUnderElevation: 0,
      actions: actions,
      title: Text(
        title,
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
      ),
    ),
    body: SafeArea(
      top: false,
      bottom: bottom == null,
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: runInk),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 3, 20, 12),
                child: Text(
                  subtitle!.toUpperCase(),
                  style: const TextStyle(color: runMuted, fontSize: 11),
                ),
              ),
            Expanded(child: child),
          ],
        ),
      ),
    ),
    bottomNavigationBar: bottom == null
        ? null
        : SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: bottom!,
          ),
  );
}

class RunPanel extends StatelessWidget {
  const RunPanel({
    super.key,
    required this.child,
    this.color = Colors.white,
    this.padding = 16,
  });
  final Widget child;
  final Color color;
  final double padding;

  @override
  Widget build(BuildContext context) => Material(
    color: color,
    borderRadius: BorderRadius.circular(13),
    textStyle: DefaultTextStyle.of(context).style,
    child: Padding(padding: EdgeInsets.all(padding), child: child),
  );
}

class RunButton extends StatelessWidget {
  const RunButton(
    this.label,
    this.onPressed, {
    super.key,
    this.secondary = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool secondary;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        backgroundColor: secondary ? Colors.white : runGreen,
        foregroundColor: runInk,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
      onPressed: onPressed,
      child: Text(label, textAlign: TextAlign.center),
    ),
  );
}

class RunHeading extends StatelessWidget {
  const RunHeading(
    this.label, {
    super.key,
    this.size = 20,
    this.color = runInk,
    this.tabular = false,
  });
  final String label;
  final double size;
  final Color color;
  final bool tabular;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: TextStyle(
      color: color,
      fontSize: size,
      fontWeight: FontWeight.w800,
      fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
    ),
  );
}

class RunMetric extends StatelessWidget {
  const RunMetric(this.value, this.label, {super.key});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: RunHeading(value, size: 22, tabular: true),
      ),
      const SizedBox(height: 6),
      Text(label, style: const TextStyle(color: runMuted, fontSize: 12)),
    ],
  );
}

/// Compact pill for GPS accuracy, connectivity, and sync/validation states.
class RunStatusChip extends StatelessWidget {
  const RunStatusChip({
    super.key,
    required this.label,
    this.icon,
    this.background = runMapColor,
    this.foreground = runForest,
  });
  final String label;
  final IconData? icon;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: foreground),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    ),
  );
}

/// Semantic status banner used for GPS, offline persistence, and sync states.
class RunBanner extends StatelessWidget {
  const RunBanner({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.background = runMapColor,
    this.foreground = runForest,
    this.actionLabel,
    this.onAction,
  });
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color background;
  final Color foreground;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => RunPanel(
    color: background,
    padding: 14,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: foreground),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: foreground,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle!,
                  style: TextStyle(color: foreground, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(width: 8),
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              foregroundColor: foreground,
              minimumSize: const Size(48, 36),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: Text(actionLabel!),
          ),
        ],
      ],
    ),
  );
}

/// Card surfaced when an interrupted run draft exists on device.
class RunDraftRecoveryCard extends StatelessWidget {
  const RunDraftRecoveryCard({
    super.key,
    required this.draft,
    required this.busy,
    required this.onResume,
    required this.onFinish,
    required this.onDiscard,
  });

  final RecordedRun draft;
  final bool busy;
  final VoidCallback onResume;
  final VoidCallback onFinish;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final canSave = draft.meters >= runMinimumSaveMeters;
    return RunPanel(
      color: runWarningSurface,
      padding: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.restore_outlined, size: 18, color: runWarningInk),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Interrupted run saved on device',
                  style: TextStyle(
                    color: runWarningInk,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${runDistance(draft.meters)} · ${runTime(draft.elapsed)} active duration',
            style: const TextStyle(
              color: runWarningInk,
              fontSize: 13,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: busy ? null : onResume,
                style: FilledButton.styleFrom(
                  backgroundColor: runGreen,
                  foregroundColor: runInk,
                  minimumSize: const Size(48, 38),
                ),
                child: const Text('Resume Run'),
              ),
              if (canSave)
                OutlinedButton(
                  onPressed: busy ? null : onFinish,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: runWarningInk,
                    side: const BorderSide(color: runWarningInk),
                    minimumSize: const Size(48, 38),
                  ),
                  child: const Text('Finish & Save'),
                ),
              TextButton(
                onPressed: busy ? null : onDiscard,
                style: TextButton.styleFrom(
                  foregroundColor: runErrorInk,
                  minimumSize: const Size(48, 38),
                ),
                child: const Text('Discard'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
