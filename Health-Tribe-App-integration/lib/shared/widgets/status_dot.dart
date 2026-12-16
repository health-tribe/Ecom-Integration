import 'package:flutter/material.dart';

/// A small dot overlay for any [child] — useful as a "you have something
/// here" indicator (active/paused workout session, unread notification,
/// pending action, etc.).
///
/// When [active] is `false`, the child is rendered unchanged (no overhead,
/// no Stack). When `true`, a small filled circle is positioned at one corner
/// of the child, with an optional pulsing halo.
///
/// Mirrors the behaviour of `learn-hub/src/components/shared/StatusDot.tsx`
/// on the web side.
class StatusDot extends StatefulWidget {
  final Widget child;
  final bool active;
  final Color? color;
  final double size;
  final bool pulse;
  final Alignment alignment;
  final Offset offset;

  const StatusDot({
    super.key,
    required this.child,
    required this.active,
    this.color,
    this.size = 9,
    this.pulse = true,
    this.alignment = Alignment.topRight,
    this.offset = const Offset(-2, 2),
  });

  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  late final Animation<double> _scale = Tween<double>(begin: 0.85, end: 1.15)
      .chain(CurveTween(curve: Curves.easeInOut))
      .animate(_controller);

  late final Animation<double> _glow = Tween<double>(begin: 0.35, end: 0.0)
      .chain(CurveTween(curve: Curves.easeOut))
      .animate(_controller);

  @override
  void initState() {
    super.initState();
    if (widget.active && widget.pulse) _controller.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant StatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldAnimate = widget.active && widget.pulse;
    if (shouldAnimate && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!shouldAnimate && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;

    final dotColor = widget.color ?? Theme.of(context).colorScheme.error;

    return Stack(
      clipBehavior: Clip.none,
      alignment: widget.alignment,
      children: [
        widget.child,
        Positioned(
          top: widget.alignment.y < 0 ? widget.offset.dy : null,
          bottom: widget.alignment.y > 0 ? widget.offset.dy : null,
          left: widget.alignment.x < 0 ? widget.offset.dx : null,
          right: widget.alignment.x > 0 ? widget.offset.dx : null,
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (_, __) {
                final s = widget.pulse ? _scale.value : 1.0;
                final glowAlpha = widget.pulse ? _glow.value : 0.0;
                return SizedBox(
                  width: widget.size * 2.4,
                  height: widget.size * 2.4,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (widget.pulse)
                        Container(
                          width: widget.size * 2.2 * s,
                          height: widget.size * 2.2 * s,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: dotColor.withValues(alpha: glowAlpha),
                          ),
                        ),
                      Container(
                        width: widget.size,
                        height: widget.size,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: dotColor,
                          border: Border.all(
                            color: Theme.of(context).scaffoldBackgroundColor,
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: dotColor.withValues(alpha: 0.4),
                              blurRadius: 3,
                              spreadRadius: 0.5,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
