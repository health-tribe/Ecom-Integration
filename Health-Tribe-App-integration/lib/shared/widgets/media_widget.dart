import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import 'package:lottie/lottie.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Unified media renderer — auto-detects file type from URL extension.
/// Supports: images, SVG, Lottie JSON, video (mp4/webm)
class MediaWidget extends StatefulWidget {
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final bool autoplay;

  const MediaWidget({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.autoplay = false,
  });

  @override
  State<MediaWidget> createState() => _MediaWidgetState();
}

class _MediaWidgetState extends State<MediaWidget> {
  VideoPlayerController? _videoCtrl;
  ChewieController? _chewieCtrl;

  String get _ext {
    final uri = Uri.parse(widget.url);
    final path = uri.path.toLowerCase();
    if (path.endsWith('.svg')) return 'svg';
    if (path.endsWith('.json')) return 'lottie';
    if (path.endsWith('.mp4') || path.endsWith('.webm')) return 'video';
    return 'image';
  }

  @override
  void initState() {
    super.initState();
    if (_ext == 'video') _initVideo();
  }

  void _initVideo() {
    _videoCtrl = VideoPlayerController.networkUrl(Uri.parse(widget.url))
      ..initialize().then((_) {
        _chewieCtrl = ChewieController(
          videoPlayerController: _videoCtrl!,
          autoPlay: widget.autoplay,
          looping: false,
        );
        if (mounted) setState(() {});
      });
  }

  @override
  void dispose() {
    _chewieCtrl?.dispose();
    _videoCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    switch (_ext) {
      case 'svg':
        return SvgPicture.network(
          widget.url,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
        );
      case 'lottie':
        return Lottie.network(
          widget.url,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
        );
      case 'video':
        if (_chewieCtrl == null)
          return const Center(child: CircularProgressIndicator());
        return SizedBox(
          width: widget.width,
          height: widget.height,
          child: Chewie(controller: _chewieCtrl!),
        );
      default:
        return CachedNetworkImage(
          imageUrl: widget.url,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          placeholder: (_, __) => Container(color: Colors.grey[200]),
          errorWidget: (_, __, ___) => const Icon(Icons.broken_image_outlined),
        );
    }
  }
}
