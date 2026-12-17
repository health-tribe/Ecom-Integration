import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

class CropRotateParams {
  final String imagePath;
  final int quarterTurns;
  final double scale;
  final double translationX;
  final double translationY;
  final double viewportSize;

  CropRotateParams({
    required this.imagePath,
    required this.quarterTurns,
    this.scale = 1.0,
    this.translationX = 0.0,
    this.translationY = 0.0,
    this.viewportSize = 300.0,
  });
}

// Background isolate worker for high performance image processing
Future<File> _processImage(CropRotateParams params) async {
  final file = File(params.imagePath);
  final bytes = await file.readAsBytes();
  var image = img.decodeImage(bytes);
  if (image == null) return file;

  // Bake orientation to physically rotate pixels and strip EXIF rotation tags
  image = img.bakeOrientation(image);

  // 1. Apply 90-degree rotations if any
  if (params.quarterTurns % 4 != 0) {
    final angle = (params.quarterTurns % 4) * 90;
    image = img.copyRotate(image, angle: angle);
  }

  // 2. Crop to centered square based on scale and translation
  final imgWidth = image.width;
  final imgHeight = image.height;
  final baseDimension = imgWidth < imgHeight ? imgWidth : imgHeight;

  // Compute crop box taking scale into account
  final effectiveScale = params.scale.clamp(0.8, 4.0);
  final cropSize = (baseDimension / effectiveScale).round().clamp(1, baseDimension);

  final centerX = imgWidth ~/ 2;
  final centerY = imgHeight ~/ 2;

  final x = (centerX - cropSize ~/ 2).clamp(0, imgWidth - cropSize);
  final y = (centerY - cropSize ~/ 2).clamp(0, imgHeight - cropSize);

  image = img.copyCrop(image, x: x, y: y, width: cropSize, height: cropSize);

  // 3. Encode and save JPG
  final croppedBytes = img.encodeJpg(image, quality: 92);
  final tempDir = Directory.systemTemp;
  final tempFile = File('${tempDir.path}/cropped_${DateTime.now().millisecondsSinceEpoch}.jpg');
  return await tempFile.writeAsBytes(croppedBytes);
}

class ProfileAvatarPreviewPage extends StatefulWidget {
  final String imagePath;

  const ProfileAvatarPreviewPage({
    super.key,
    required this.imagePath,
  });

  @override
  State<ProfileAvatarPreviewPage> createState() => _ProfileAvatarPreviewPageState();
}

class _ProfileAvatarPreviewPageState extends State<ProfileAvatarPreviewPage> {
  final TransformationController _transformationController = TransformationController();
  int _quarterTurns = 0;
  bool _processing = false;

  void _rotate() {
    setState(() {
      _quarterTurns = (_quarterTurns + 1) % 4;
    });
  }

  void _resetTransform() {
    _transformationController.value = Matrix4.identity();
    setState(() {
      _quarterTurns = 0;
    });
  }

  Future<void> _done() async {
    setState(() {
      _processing = true;
    });

    try {
      final matrix = _transformationController.value;
      final scale = matrix.getMaxScaleOnAxis();
      final translationX = matrix.storage[12];
      final translationY = matrix.storage[13];

      final params = CropRotateParams(
        imagePath: widget.imagePath,
        quarterTurns: _quarterTurns,
        scale: scale,
        translationX: translationX,
        translationY: translationY,
      );

      final croppedFile = await compute(_processImage, params);
      if (!mounted) return;
      Navigator.of(context).pop(croppedFile);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processing = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to process image. Please try again.')),
      );
    }
  }

  @override
  void dispose() {
    _transformationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final cropBoxSize = (screenWidth * 0.82).clamp(260.0, 340.0);

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: false,
        centerTitle: true,
        title: const Text(
          'Crop Photo',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 17,
          ),
        ),
        actions: [
          TextButton(
            onPressed: _processing ? null : _resetTransform,
            child: const Text(
              'Reset',
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // CROP VIEWPORT WITH ZOOMABLE & PAN-ABLE IMAGE BEHIND
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // 1. Zoomable & Movable Photo (Pinch to zoom, Drag to pan)
                  InteractiveViewer(
                    transformationController: _transformationController,
                    minScale: 0.8,
                    maxScale: 4.0,
                    clipBehavior: Clip.none,
                    panEnabled: true,
                    scaleEnabled: true,
                    child: RotatedBox(
                      quarterTurns: _quarterTurns,
                      child: Image.file(
                        File(widget.imagePath),
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),

                  // 2. Dimmed Background Mask (Blocks outside of crop box)
                  IgnorePointer(
                    child: ColorFiltered(
                      colorFilter: ColorFilter.mode(
                        Colors.black.withOpacity(0.65),
                        BlendMode.srcOut,
                      ),
                      child: Stack(
                        children: [
                          Container(
                            decoration: const BoxDecoration(
                              color: Colors.black,
                              backgroundBlendMode: BlendMode.dstOut,
                            ),
                          ),
                          Align(
                            alignment: Alignment.center,
                            child: Container(
                              width: cropBoxSize,
                              height: cropBoxSize,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(20),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 3. 3x3 Rule-of-Thirds Grid Overlay Frame
                  IgnorePointer(
                    child: SizedBox(
                      width: cropBoxSize,
                      height: cropBoxSize,
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: Colors.white.withOpacity(0.9),
                            width: 1.5,
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Stack(
                          children: [
                            // Horizontal Grid Lines
                            Column(
                              children: [
                                Expanded(
                                  child: Container(
                                    decoration: BoxDecoration(
                                      border: Border(
                                        bottom: BorderSide(
                                          color: Colors.white.withOpacity(0.35),
                                          width: 0.8,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Container(
                                    decoration: BoxDecoration(
                                      border: Border(
                                        bottom: BorderSide(
                                          color: Colors.white.withOpacity(0.35),
                                          width: 0.8,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const Expanded(child: SizedBox()),
                              ],
                            ),
                            // Vertical Grid Lines
                            Row(
                              children: [
                                Expanded(
                                  child: Container(
                                    decoration: BoxDecoration(
                                      border: Border(
                                        right: BorderSide(
                                          color: Colors.white.withOpacity(0.35),
                                          width: 0.8,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Container(
                                    decoration: BoxDecoration(
                                      border: Border(
                                        right: BorderSide(
                                          color: Colors.white.withOpacity(0.35),
                                          width: 0.8,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const Expanded(child: SizedBox()),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Fullscreen Processing Loader
                  if (_processing)
                    Positioned.fill(
                      child: Container(
                        color: Colors.black.withOpacity(0.65),
                        child: const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(color: Color(0xFF14AE5C)),
                              SizedBox(height: 16),
                              Text(
                                'Processing photo...',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Help Hint
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Pinch to zoom • Drag to adjust position',
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ),

            // Bottom Action Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _processing ? null : () => Navigator.pop(context),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                  IconButton(
                    onPressed: _processing ? null : _rotate,
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withOpacity(0.14),
                      padding: const EdgeInsets.all(12),
                    ),
                    icon: const Icon(
                      Icons.rotate_right_rounded,
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                  TextButton(
                    onPressed: _processing ? null : _done,
                    child: const Text(
                      'Done',
                      style: TextStyle(
                        color: Color(0xFF14AE5C),
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
