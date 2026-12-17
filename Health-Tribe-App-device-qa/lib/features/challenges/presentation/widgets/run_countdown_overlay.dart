import 'dart:async';

import 'package:flutter/material.dart';

import 'run_challenge_ui.dart';
import 'run_route_preview.dart';

/// Full-screen 3-2-1-GO countdown shown before starting a new GPS session.
/// Guarantees at most one [onStart] or [onCancel] callback invocation.
class RunCountdownView extends StatefulWidget {
  const RunCountdownView({
    super.key,
    required this.day,
    required this.onStart,
    required this.onCancel,
  });

  final int day;
  final VoidCallback onStart;
  final VoidCallback onCancel;

  @override
  State<RunCountdownView> createState() => _RunCountdownViewState();
}

class _RunCountdownViewState extends State<RunCountdownView> {
  static const _steps = ['3', '2', '1', 'GO!'];
  int _index = 0;
  Timer? _timer;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _done) return;
      if (_index < _steps.length - 1) {
        setState(() => _index++);
      } else {
        _finish();
      }
    });
  }

  void _finish() {
    if (_done) return;
    _done = true;
    _timer?.cancel();
    widget.onStart();
  }

  void _cancel() {
    if (_done) return;
    _done = true;
    _timer?.cancel();
    widget.onCancel();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = _steps[_index];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: RunPage(
        title: 'Get ready',
        subtitle: 'Day ${widget.day} of 10 · Run your way',
        showBack: false,
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RunButton(
              'Skip countdown',
              _finish,
              key: const ValueKey('run_countdown_skip'),
            ),
            const SizedBox(height: 8),
            RunButton(
              'Cancel',
              _cancel,
              key: const ValueKey('run_countdown_cancel'),
              secondary: true,
            ),
          ],
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 164,
                  height: 164,
                  decoration: const BoxDecoration(
                    color: runGreen,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    label,
                    key: ValueKey('run_countdown_value_$label'),
                    style: const TextStyle(
                      color: runInk,
                      fontSize: 56,
                      fontWeight: FontWeight.w900,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                const RunHeading('Starting GPS tracking…', size: 20),
                const SizedBox(height: 8),
                const Text(
                  'Tap Skip countdown to begin immediately.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: runMuted, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
