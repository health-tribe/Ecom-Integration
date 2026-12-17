import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Reusable mascot/graphic widget that gracefully handles base64 SVGs,
/// network SVGs, network raster images, asset SVGs, and fallback graphics.
class AppMascotImage extends StatelessWidget {
  final String? iconUri;
  final String? svgRawString;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? fallbackWidget;

  const AppMascotImage({
    super.key,
    this.iconUri,
    this.svgRawString,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.fallbackWidget,
  });

  @override
  Widget build(BuildContext context) {
    // 1. Raw SVG string
    if (svgRawString != null && svgRawString!.isNotEmpty) {
      return SizedBox(
        width: width,
        height: height,
        child: SvgPicture.string(
          svgRawString!,
          fit: fit,
        ),
      );
    }

    final uri = iconUri?.trim();
    if (uri == null || uri.isEmpty) {
      return fallbackWidget ?? _defaultFallback();
    }

    // 2. Data URI SVG (data:image/svg+xml;utf8,... or base64)
    if (uri.startsWith('data:image/svg+xml')) {
      try {
        final decoded = uri.contains(',')
            ? Uri.decodeComponent(uri.split(',').last)
            : uri.replaceFirst('data:image/svg+xml;utf8,', '');
        return SizedBox(
          width: width,
          height: height,
          child: SvgPicture.string(
            decoded,
            fit: fit,
          ),
        );
      } catch (_) {
        return fallbackWidget ?? _defaultFallback();
      }
    }

    // 3. Network SVG
    final isNetworkSvg = uri.startsWith('http') &&
        (uri.toLowerCase().endsWith('.svg') || uri.toLowerCase().contains('.svg?'));
    if (isNetworkSvg) {
      return SizedBox(
        width: width,
        height: height,
        child: SvgPicture.network(
          uri,
          fit: fit,
          placeholderBuilder: (_) => const Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Color(0xFF0FA958),
              ),
            ),
          ),
        ),
      );
    }

    // 4. General Network image
    if (uri.startsWith('http')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Image.network(
          uri,
          width: width,
          height: height,
          fit: fit,
          errorBuilder: (_, __, ___) => fallbackWidget ?? _defaultFallback(),
        ),
      );
    }

    // 5. Local Asset
    if (uri.startsWith('assets/')) {
      if (uri.endsWith('.svg')) {
        return SizedBox(
          width: width,
          height: height,
          child: SvgPicture.asset(uri, fit: fit),
        );
      }
      return Image.asset(uri, width: width, height: height, fit: fit);
    }

    return fallbackWidget ?? _defaultFallback();
  }

  Widget _defaultFallback() {
    return SizedBox(
      width: width ?? 100,
      height: height ?? 100,
      child: SvgPicture.string(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100" fill="none">'
        '<ellipse cx="100" cy="92" rx="90" ry="8" fill="#FDE3C8"/>'
        '<path d="M30 75 C30 45, 55 25, 80 25 C100 25, 112 40, 125 52 L170 64 C180 67, 182 77, 176 82 C170 86, 158 86, 152 80 L142 75 L55 75 C45 84, 35 84, 30 75 Z" fill="#FF7700"/>'
        '<circle cx="50" cy="46" r="7.5" fill="#FFFFFF"/>'
        '<path d="M51 43.5 L47.5 46 L51 48.5" stroke="#000000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" fill="none"/>'
        '</svg>',
        fit: fit,
      ),
    );
  }
}
