import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class TribeImageEditor extends StatelessWidget {
  final File? newCover;
  final File? newAvatar;
  final String? currentCoverUrl;
  final String? currentAvatarUrl;
  final bool loading;
  final VoidCallback onPickCover;
  final VoidCallback onPickAvatar;

  const TribeImageEditor({
    super.key,
    required this.newCover,
    required this.newAvatar,
    required this.currentCoverUrl,
    required this.currentAvatarUrl,
    required this.loading,
    required this.onPickCover,
    required this.onPickAvatar,
  });

  @override
  Widget build(BuildContext context) {
    final hasCoverImage = _hasImage(newCover, currentCoverUrl);

    return Column(
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            GestureDetector(
              onTap: loading ? null : onPickCover,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: SizedBox(
                  height: 180,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: Colors.grey.shade200),
                      _buildCoverPreview(),
                      _buildCoverOverlay(hasImage: hasCoverImage),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: -44,
              left: 16,
              child: GestureDetector(
                onTap: loading ? null : onPickAvatar,
                child: Stack(
                  children: [
                    CircleAvatar(
                      radius: 46,
                      backgroundColor: Colors.white,
                      child: ClipOval(
                        child: SizedBox(
                          width: 84,
                          height: 84,
                          child: ColoredBox(
                            color: Colors.grey.shade300,
                            child: _buildAvatarPreview(),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: const BoxDecoration(
                          color: Color(0xFF34A853),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.camera_alt,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 56),
      ],
    );
  }

  Widget _buildCoverPreview() {
    if (newCover != null) {
      return Image.file(newCover!, fit: BoxFit.cover);
    }

    final imageUrl = _normalizedUrl(currentCoverUrl);
    if (imageUrl == null) {
      return const SizedBox.shrink();
    }

    return _buildRemoteImage(
      imageUrl,
      fit: BoxFit.cover,
      fallback: const SizedBox.shrink(),
    );
  }

  Widget _buildAvatarPreview() {
    if (newAvatar != null) {
      return Image.file(newAvatar!, fit: BoxFit.cover);
    }

    final imageUrl = _normalizedUrl(currentAvatarUrl);
    if (imageUrl == null) {
      return const Center(child: Icon(Icons.group, size: 36));
    }

    return _buildRemoteImage(
      imageUrl,
      fit: BoxFit.cover,
      fallback: const Center(child: Icon(Icons.group, size: 36)),
    );
  }

  Widget _buildCoverOverlay({required bool hasImage}) {
    return ClipRRect(
      child: Stack(
        children: [
          if (!hasImage)
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFFE7F6EA), Color(0xFFD8EBFF)],
                ),
              ),
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 40,
                      color: Colors.black54,
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Tap to add cover photo',
                      style: TextStyle(color: Colors.black54),
                    ),
                  ],
                ),
              ),
            )
          else
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withOpacity(0.08),
                      Colors.black.withOpacity(0.28),
                    ],
                  ),
                ),
              ),
            ),
          Positioned(
            top: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: Colors.black45,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.edit, size: 16, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRemoteImage(
    String imageUrl, {
    required BoxFit fit,
    required Widget fallback,
  }) {
    if (_isSvg(imageUrl)) {
      return SvgPicture.network(
        imageUrl,
        fit: fit,
        placeholderBuilder: (_) => fallback,
      );
    }

    return Image.network(
      imageUrl,
      fit: fit,
      errorBuilder: (_, __, ___) => fallback,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return fallback;
      },
    );
  }

  bool _hasImage(File? file, String? imageUrl) {
    return file != null || _normalizedUrl(imageUrl) != null;
  }

  String? _normalizedUrl(String? imageUrl) {
    final value = imageUrl?.trim();
    if (value == null || value.isEmpty) {
      return null;
    }
    return value;
  }

  bool _isSvg(String imageUrl) {
    final uri = Uri.tryParse(imageUrl);
    final path = uri?.path.toLowerCase() ?? imageUrl.toLowerCase();
    return path.endsWith('.svg');
  }
}
