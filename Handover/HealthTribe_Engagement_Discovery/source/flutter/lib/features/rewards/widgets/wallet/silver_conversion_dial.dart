import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';

/// Interactive rotary dial for selecting how many Silver Coins to convert.
class SilverConversionDial extends StatelessWidget {
  const SilverConversionDial({
    super.key,
    required this.amount,
    required this.gold,
    required this.remaining,
    required this.maximum,
    required this.step,
    required this.onChange,
  });

  final int amount;
  final int gold;
  final int maximum;
  final int step;
  final int? remaining;
  final ValueChanged<double>? onChange;

  static const _start = math.pi * 0.75;
  static const _sweep = math.pi * 1.5;

  void _select(Offset point, double size) {
    final relative = point - Offset(size / 2, size / 2);
    final angle =
        (math.atan2(relative.dy, relative.dx) - _start) % (math.pi * 2);
    final position = angle <= _sweep
        ? angle / _sweep
        : angle - _sweep < 2 * math.pi - angle
        ? 1.0
        : 0.0;
    onChange?.call(position * maximum);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = math.min(346.0, constraints.maxWidth);
      return Center(
        child: SizedBox.square(
          dimension: size,
          child: Semantics(
            label: 'Silver to convert',
            value: coinNumber(amount),
            increasedValue: coinNumber(math.min(maximum, amount + step)),
            decreasedValue: coinNumber(math.max(0, amount - step)),
            onIncrease: onChange == null
                ? null
                : () => onChange!(math.min(maximum, amount + step).toDouble()),
            onDecrease: onChange == null
                ? null
                : () => onChange!(math.max(0, amount - step).toDouble()),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanDown: onChange == null
                  ? null
                  : (d) {
                      final r = (d.localPosition - Offset(size / 2, size / 2))
                          .distance;
                      if (r >= size * .26) _select(d.localPosition, size);
                    },
              onPanUpdate: onChange == null
                  ? null
                  : (d) => _select(d.localPosition, size),
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _DialPainter(
                    maximum: maximum,
                    amount: amount,
                    step: step,
                  ),
                  child: Center(
                    child: SizedBox(
                      width: size * .54,
                      height: size * .64,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const ClubWalletLabel('CONVERTING'),
                            Text(
                              coinNumber(amount),
                              style: const TextStyle(
                                color: clubWalletInk,
                                fontSize: 53,
                                height: 1.05,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const Text('Silver Coins', style: clubWalletBody),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 5),
                              child: Icon(
                                Icons.south_rounded,
                                color: clubWalletMuted,
                                size: 18,
                              ),
                            ),
                            const ClubWalletLabel('RECEIVE'),
                            Text(
                              '+${coinNumber(gold)} Gold Coins',
                              style: const TextStyle(
                                color: clubWalletGold,
                                fontSize: 21,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            if (remaining != null)
                              Text(
                                'Remaining Silver: ${coinNumber(remaining!)}',
                                style: clubWalletBody,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _DialPainter extends CustomPainter {
  const _DialPainter({
    required this.maximum,
    required this.amount,
    required this.step,
  });

  final int maximum;
  final int amount;
  final int step;

  Offset _point(Offset center, double r, double angle) =>
      center + Offset(math.cos(angle) * r, math.sin(angle) * r);

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width * .385;
    final arc = Rect.fromCircle(center: center, radius: radius);
    const start = SilverConversionDial._start;
    const sweep = SilverConversionDial._sweep;
    final progress = maximum == 0 ? 0.0 : (amount / maximum).clamp(0.0, 1.0);
    final track = Paint()
      ..color = clubWalletBorder
      ..strokeWidth = 10
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(arc, start, sweep, false, track);
    if (progress > 0) {
      final fill = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFC8CDD5), Color(0xFFF4F6F8), Color(0xFFF59E0B)],
        ).createShader(arc)
        ..strokeWidth = 10
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(arc, start, sweep * progress, false, fill);
    }
    final tick = Paint()
      ..color = clubWalletMuted
      ..strokeWidth = 1;
    final seen = <int>{};
    for (var i = 0; i <= 35; i++) {
      final angle = start + sweep * i / 35;
      canvas.drawLine(
        _point(center, radius + 10, angle),
        _point(center, radius + (i % 5 == 0 ? 16 : 13), angle),
        tick,
      );
      if (i % 5 != 0) continue;
      final value = ((maximum * i / 35 / step).round() * step).clamp(
        0,
        maximum,
      );
      if (!seen.add(value)) continue;
      final label = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: i == 35 ? '${coinNumber(value)} MAX' : coinNumber(value),
          style: const TextStyle(
            color: clubWalletMuted,
            fontSize: 9,
            fontFamily: 'Roboto',
            fontWeight: FontWeight.w700,
          ),
        ),
      )..layout();
      final position = _point(center, radius + 23, angle);
      final dx = (position.dx - label.width / 2).clamp(
        1.0,
        size.width - label.width - 1,
      );
      label.paint(canvas, Offset(dx, position.dy - label.height / 2));
      label.dispose();
    }
    final knob = _point(center, radius, start + sweep * progress);
    final knobRect = Rect.fromCircle(center: knob, radius: 11);
    canvas.drawCircle(knob, 12, Paint()..color = clubWalletCanvas);
    canvas.drawCircle(
      knob,
      10,
      Paint()..shader = clubSilverGradient.createShader(knobRect),
    );
  }

  @override
  bool shouldRepaint(covariant _DialPainter old) =>
      old.amount != amount || old.maximum != maximum || old.step != step;
}
