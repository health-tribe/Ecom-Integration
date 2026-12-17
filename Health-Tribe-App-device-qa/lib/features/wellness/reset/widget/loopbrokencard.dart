import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:lottie/lottie.dart';

enum LoopBrokenActionCardShape { workspaceRectangle, relationshipEllipse }

class LoopBrokenActionCard extends StatelessWidget {
  final double maxHeight;
  final String lottieUrl;
  final String? headerSubtitle;
  final String actionText;
  final Color actionTextColor;
  final Color backgroundColor;
  final Color mediaBackgroundColor;
  final LoopBrokenActionCardShape shape;

  const LoopBrokenActionCard({
    super.key,
    required this.maxHeight,
    required this.lottieUrl,
    this.headerSubtitle,
    required this.actionText,
    required this.actionTextColor,
    required this.backgroundColor,
    required this.mediaBackgroundColor,
    this.shape = LoopBrokenActionCardShape.relationshipEllipse,
  });

  @override
  Widget build(BuildContext context) {
    final visibleActionText = actionText
        .replaceAll('"', '')
        .replaceAll(RegExp(r'[^\x00-\x7F]+'), '');
    final visibleHeaderSubtitle = headerSubtitle
        ?.replaceAll('"', '')
        .replaceAll(RegExp(r'[^\x00-\x7F]+'), '');

    final animationUrl = lottieUrl.trim();

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 360),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Take Action',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Color(0xFF7F7F7F),
            ),
          ),
          if (visibleHeaderSubtitle != null) ...[
            const SizedBox(height: 6),
            Text(
              visibleHeaderSubtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.neutral700,
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text(
            visibleActionText,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: actionTextColor,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
          if (animationUrl.isNotEmpty) ...[
            const SizedBox(height: 20),
            SizedBox(
              height: 150,
              child: Lottie.network(
                animationUrl,
                fit: BoxFit.contain,
                decoder: _isDotLottieUrl(animationUrl) ? _decodeDotLottie : null,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _normalizedLottiePath(String url) =>
    url.trim().toLowerCase().split('?').first;

bool _isDotLottieUrl(String url) {
  final path = _normalizedLottiePath(url);
  return path.endsWith('.lottie') || path.endsWith('.dotlottie');
}

Future<LottieComposition?> _decodeDotLottie(List<int> bytes) async {
  return LottieComposition.decodeZip(
    bytes,
    filePicker: (files) {
      dynamic animationJson;
      dynamic fallbackJson;
      dynamic manifestJson;

      for (final file in files) {
        final fileName = file.name.toString().toLowerCase();
        if (!fileName.endsWith('.json')) {
          continue;
        }

        final isManifest = fileName.endsWith('manifest.json');
        final isAnimationPath =
            fileName.contains('/animations/') ||
            fileName.startsWith('animations/') ||
            fileName.contains('/a/') ||
            fileName.startsWith('a/');

        if (isManifest) {
          manifestJson ??= file;
          continue;
        }

        fallbackJson ??= file;

        if (isAnimationPath) {
          animationJson = file;
          break;
        }
      }

      animationJson ??= fallbackJson ?? manifestJson;
      return animationJson;
    },
  );
}
