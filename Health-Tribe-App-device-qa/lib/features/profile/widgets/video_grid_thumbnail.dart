import 'dart:io';

import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/network/authenticated_media.dart';
import 'package:video_player/video_player.dart';

class VideoGridThumbnail extends StatefulWidget {
  final String videoUrl;
  final bool isDark;

  const VideoGridThumbnail({
    super.key,
    required this.videoUrl,
    this.isDark = false,
  });

  @override
  State<VideoGridThumbnail> createState() => _VideoGridThumbnailState();
}

class _VideoGridThumbnailState extends State<VideoGridThumbnail> {
  VideoPlayerController? _controller;
  bool _isInitialized = false;
  bool _hasError = false;
  int _requestVersion = 0;

  @override
  void initState() {
    super.initState();
    _initThumbnail();
  }

  @override
  void didUpdateWidget(covariant VideoGridThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoUrl != widget.videoUrl) {
      _disposeController();
      _initThumbnail();
    }
  }

  Future<void> _initThumbnail() async {
    final version = ++_requestVersion;
    final source = widget.videoUrl.trim();
    if (source.isEmpty) {
      if (mounted) setState(() => _hasError = true);
      return;
    }

    VideoPlayerController? nextController;
    try {
      if (source.startsWith('http://') || source.startsWith('https://')) {
        final media = await resolveAuthenticatedMediaRequest(source);
        if (!mounted || version != _requestVersion) return;

        nextController = VideoPlayerController.networkUrl(
          Uri.parse(media.url),
          httpHeaders: media.headers ?? const {},
        );
      } else {
        nextController = VideoPlayerController.file(File(source));
      }

      await nextController.initialize();
      if (!mounted || version != _requestVersion) {
        await nextController.dispose();
        return;
      }

      await nextController.setVolume(0);
      await nextController.seekTo(Duration.zero);
      if (!mounted || version != _requestVersion) {
        await nextController.dispose();
        return;
      }

      setState(() {
        _controller = nextController;
        _isInitialized = true;
        _hasError = false;
      });
    } catch (error) {
      if (nextController != null && nextController != _controller) {
        await nextController.dispose();
      }
      if (!mounted || version != _requestVersion) return;
      debugPrint('[VideoGridThumbnail] Preview initialization failed: $error');
      setState(() => _hasError = true);
    }
  }

  void _disposeController() {
    ++_requestVersion;
    final oldController = _controller;
    _controller = null;
    _isInitialized = false;
    _hasError = false;
    if (oldController != null) {
      oldController.dispose();
    }
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isInitialized && _controller != null) {
      final size = _controller!.value.size;
      return SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: size.width > 0 ? size.width : 130,
            height: size.height > 0 ? size.height : 188,
            child: VideoPlayer(_controller!),
          ),
        ),
      );
    }

    return Container(
      color: widget.isDark ? const Color(0xFF1E1E1E) : Colors.grey.shade300,
      child: Center(
        child: _hasError
            ? const Icon(Icons.videocam_off_outlined, color: Colors.grey)
            : SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: widget.isDark
                      ? Colors.white38
                      : const Color(0xFF14AE5C),
                ),
              ),
      ),
    );
  }
}
