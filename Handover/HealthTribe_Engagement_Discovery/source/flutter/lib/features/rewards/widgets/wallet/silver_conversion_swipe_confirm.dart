import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';

/// Swipe-to-confirm slider for executing a Silver -> Gold coin conversion.
class SilverConversionSwipeConfirm extends StatefulWidget {
  const SilverConversionSwipeConfirm({
    super.key,
    required this.enabled,
    required this.onConfirm,
  });

  final bool enabled;
  final VoidCallback onConfirm;

  @override
  State<SilverConversionSwipeConfirm> createState() =>
      _SilverConversionSwipeConfirmState();
}

class _SilverConversionSwipeConfirmState
    extends State<SilverConversionSwipeConfirm> {
  double _value = 0;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Confirm coin conversion',
    button: true,
    onTap: widget.enabled ? widget.onConfirm : null,
    child: ExcludeSemantics(
      child: Container(
        height: 56,
        decoration: BoxDecoration(
          color: clubWalletSlate,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: clubWalletBorder),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            IgnorePointer(
              child: Text(
                'SWIPE RIGHT TO CONVERT',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: widget.enabled ? clubWalletInk : clubWalletMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  letterSpacing: .9,
                ),
              ),
            ),
            Directionality(
              textDirection: TextDirection.ltr,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: clubWalletEmerald.withValues(alpha: .30),
                  inactiveTrackColor: Colors.transparent,
                  disabledInactiveTrackColor: Colors.transparent,
                  overlayShape: SliderComponentShape.noOverlay,
                  trackHeight: 48,
                  thumbShape: const _SwipeThumb(),
                ),
                child: Slider(
                  value: _value,
                  allowedInteraction: SliderInteraction.slideOnly,
                  onChanged: widget.enabled
                      ? (v) => setState(() => _value = v)
                      : null,
                  onChangeEnd: widget.enabled
                      ? (v) {
                          setState(() => _value = 0);
                          if (v >= .9) widget.onConfirm();
                        }
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SwipeThumb extends RoundSliderThumbShape {
  const _SwipeThumb() : super(enabledThumbRadius: 21);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final rect = Rect.fromCircle(center: center, radius: 20);
    canvas.drawCircle(
      center,
      20,
      Paint()..shader = clubSilverGradient.createShader(rect),
    );
    final arrow = Path()
      ..moveTo(center.dx - 2, center.dy - 5)
      ..lineTo(center.dx + 3, center.dy)
      ..lineTo(center.dx - 2, center.dy + 5);
    canvas.drawPath(
      arrow,
      Paint()
        ..color = clubWalletCanvas
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }
}
