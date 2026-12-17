import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Shows the Silver membership activation celebration modal bottom sheet.
///
/// Returns `true` when the user taps `Continue`.
Future<bool> showSilverActivationSuccess(BuildContext context) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0xB3000000),
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (sheetContext) => const SilverActivationSheet(),
  );
  return result ?? false;
}

/// Celebration bottom sheet animating from the silver gift SVG to the red
/// celebration gift SVG.
class SilverActivationSheet extends StatelessWidget {
  const SilverActivationSheet({super.key});

  static const String _silverSprinklesAsset =
      'assets/images/Silver gift celebration.svg';
  static const String _redSprinklesAsset =
      'assets/images/red gift celebration.svg';
  static const String _silverGiftBoxAsset = 'assets/images/silver_gift_box.png';
  static const String _redGiftBoxAsset = 'assets/images/red_gift_box.png';

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: Colors.white70)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2D3035), Color(0xFF101113)],
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 42, 24, 44),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 340),
                  child: AspectRatio(
                    aspectRatio: 340 / 206,
                    child: ExcludeSemantics(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(
                          begin: reduceMotion ? 1.0 : 0.0,
                          end: 1.0,
                        ),
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 1450),
                        builder: (context, value, child) {
                          // Hold the silver frame before crossfading to red.
                          final fade = const Interval(
                            0.25,
                            0.92,
                            curve: Curves.easeInOut,
                          ).transform(value);
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              Opacity(
                                opacity: 1.0 - fade,
                                child: const _GiftCelebrationFrame(
                                  giftBoxAsset: _silverGiftBoxAsset,
                                  sprinklesAsset: _silverSprinklesAsset,
                                ),
                              ),
                              Opacity(
                                opacity: fade,
                                child: const _GiftCelebrationFrame(
                                  giftBoxAsset: _redGiftBoxAsset,
                                  sprinklesAsset: _redSprinklesAsset,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Semantics(
                header: true,
                child: const Text(
                  'Congratulations!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 27,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'You’ve successfully activated\nyour Basic Membership.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 28),
              Material(
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: Ink(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFFB8BABD),
                        Colors.white,
                        Color(0xFFC9CACD),
                        Color(0xFFF4F4F4),
                      ],
                      stops: [0, 0.43, 0.69, 1],
                    ),
                  ),
                  child: TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 50),
                      foregroundColor: const Color(0xFF17181A),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text(
                      'Continue',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GiftCelebrationFrame extends StatelessWidget {
  const _GiftCelebrationFrame({
    required this.giftBoxAsset,
    required this.sprinklesAsset,
  });

  final String giftBoxAsset;
  final String sprinklesAsset;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: w * (92 / 340),
              top: h * (25 / 206),
              width: w * (156 / 340),
              height: h * (156 / 206),
              child: Image.asset(
                giftBoxAsset,
                fit: BoxFit.fill,
              ),
            ),
            SvgPicture.asset(
              sprinklesAsset,
              fit: BoxFit.contain,
            ),
          ],
        );
      },
    );
  }
}
