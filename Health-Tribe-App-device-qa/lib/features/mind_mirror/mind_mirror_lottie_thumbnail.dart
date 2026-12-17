import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:lottie/lottie.dart';

bool isMindMirrorLottiePreviewUrl(String source) {
  final uri = Uri.tryParse(source.trim());
  final path = (uri?.path ?? source).toLowerCase();
  return path.endsWith('.lottie') ||
      path.endsWith('.dotlottie') ||
      path.endsWith('.json');
}

/// Loads the same animation file as the player and displays a frozen frame.
/// A .lottie archive must be decoded as ZIP, not passed to Lottie.network.
class MindMirrorLottieThumbnail extends StatefulWidget {
  const MindMirrorLottieThumbnail({required this.source});

  final String source;

  @override
  State<MindMirrorLottieThumbnail> createState() =>
      MindMirrorLottieThumbnailState();
}

class MindMirrorLottieThumbnailState extends State<MindMirrorLottieThumbnail> {
  late Future<LottieComposition?> _composition;

  @override
  void initState() {
    super.initState();
    _composition = _loadComposition();
  }

  @override
  void didUpdateWidget(covariant MindMirrorLottieThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _composition = _loadComposition();
    }
  }

  Future<LottieComposition?> _loadComposition() async {
    try {
      final source = widget.source.trim();
      final List<int> bytes;
      if (source.startsWith('assets/')) {
        final data = await rootBundle.load(source);
        bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } else {
        final uri = Uri.parse(source);
        if (uri.scheme != 'https' && uri.scheme != 'http') return null;
        final response = await http.get(uri);
        if (response.statusCode != 200) return null;
        bytes = response.bodyBytes;
      }
      if (bytes.length < 2) return null;
      if (bytes[0] == 0x50 && bytes[1] == 0x4b) {
        return await LottieComposition.decodeZip(
          bytes,
          filePicker: (files) {
            dynamic preferred;
            dynamic fallback;
            for (final file in files) {
              final name = file.name.toString().toLowerCase();
              if (!name.endsWith('.json') ||
                  name.endsWith('manifest.json') ||
                  name.contains('__macosx') ||
                  name.startsWith('.') ||
                  name.contains('/.')) {
                continue;
              }
              fallback ??= file;
              if (name.startsWith('animations/') ||
                  name.contains('/animations/') ||
                  name.startsWith('a/') ||
                  name.contains('/a/')) {
                preferred = file;
                break;
              }
            }
            return preferred ?? fallback;
          },
        );
      }
      return LottieComposition.parseJsonBytes(bytes);
    } catch (error) {
      debugPrint('Mind Mirror thumbnail could not load: $error');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<LottieComposition?>(
      future: _composition,
      builder: (context, snapshot) {
        final composition = snapshot.data;
        if (composition == null) {
          return const ColoredBox(
            color: Color(0xFFE8F5E9),
            child: Center(
              child: Icon(
                Icons.self_improvement,
                size: 48,
                color: Color(0xFF34A853),
              ),
            ),
          );
        }
        return ColoredBox(
          color: const Color(0xFFE8F5E9),
          child: Lottie(
            composition: composition,
            controller: const AlwaysStoppedAnimation<double>(0.5),
            fit: BoxFit.cover,
            repeat: false,
          ),
        );
      },
    );
  }
}
