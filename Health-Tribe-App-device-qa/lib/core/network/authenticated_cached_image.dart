import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'authenticated_media.dart';

/// Resolves protected Health Tribe image URLs before loading them.
///
/// Uses the authenticated media redirect mechanism when the backend redirects
/// to a signed URL, and only forwards Authorization headers when the target
/// remains on the configured Health Tribe API origin.
class AuthenticatedCachedImage extends StatefulWidget {
  final String imageUrl;
  final BoxFit? fit;
  final double? width;
  final double? height;
  final int? memCacheWidth;
  final int? memCacheHeight;
  final int? maxWidthDiskCache;
  final int? maxHeightDiskCache;
  final Widget Function(BuildContext, String)? placeholder;
  final Widget Function(BuildContext, String, dynamic)? errorWidget;

  const AuthenticatedCachedImage({
    super.key,
    required this.imageUrl,
    this.fit,
    this.width,
    this.height,
    this.memCacheWidth,
    this.memCacheHeight,
    this.maxWidthDiskCache,
    this.maxHeightDiskCache,
    this.placeholder,
    this.errorWidget,
  });

  @override
  State<AuthenticatedCachedImage> createState() =>
      _AuthenticatedCachedImageState();
}

class _AuthenticatedCachedImageState extends State<AuthenticatedCachedImage> {
  late Future<AuthenticatedMediaRequest> _resolvedRequest;

  @override
  void initState() {
    super.initState();
    _resolvedRequest = _resolve(widget.imageUrl);
  }

  @override
  void didUpdateWidget(covariant AuthenticatedCachedImage oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.imageUrl != widget.imageUrl) {
      _resolvedRequest = _resolve(widget.imageUrl);
    }
  }

  Future<AuthenticatedMediaRequest> _resolve(String url) async {
    final normalized = ApiConstants.normalizeMediaUrl(url);
    if (!isProtectedApiMediaUrl(normalized)) {
      return AuthenticatedMediaRequest(url: normalized);
    }

    return resolveAuthenticatedMediaRequest(normalized);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AuthenticatedMediaRequest>(
      future: _resolvedRequest,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          if (snapshot.hasError) {
            return widget.errorWidget?.call(
                  context,
                  widget.imageUrl,
                  snapshot.error!,
                ) ??
                const Icon(Icons.broken_image_rounded);
          }

          return widget.placeholder?.call(context, widget.imageUrl) ??
              const SizedBox.shrink();
        }

        final resolved = snapshot.data!;
        if (resolved.url.isEmpty) {
          return widget.errorWidget?.call(
                context,
                widget.imageUrl,
                'Empty image URL',
              ) ??
              const Icon(Icons.broken_image_rounded);
        }

        return CachedNetworkImage(
          imageUrl: resolved.url,
          httpHeaders: resolved.headers,
          fit: widget.fit,
          width: widget.width,
          height: widget.height,
          memCacheWidth: widget.memCacheWidth,
          memCacheHeight: widget.memCacheHeight,
          maxWidthDiskCache: widget.maxWidthDiskCache,
          maxHeightDiskCache: widget.maxHeightDiskCache,
          placeholder: widget.placeholder,
          errorWidget: widget.errorWidget,
        );
      },
    );
  }
}
