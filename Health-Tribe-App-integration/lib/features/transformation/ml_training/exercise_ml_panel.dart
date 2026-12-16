import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:permission_handler/permission_handler.dart';

import 'exercise_models.dart';
import 'pose_painter.dart';
import 'pose_service.dart';

class ExerciseMlPanel extends StatefulWidget {
  final Exercise exercise;

  const ExerciseMlPanel({super.key, required this.exercise});

  @override
  State<ExerciseMlPanel> createState() => _ExerciseMlPanelState();
}

class _ExerciseMlPanelState extends State<ExerciseMlPanel> {
  final MlPoseService _poseService = MlPoseService();
  CameraController? _cameraController;
  late MlExerciseEvaluator _evaluator;

  bool _initializing = true;
  bool _permissionDenied = false;
  bool _isProcessing = false;
  bool _isFrontCamera = true;
  String? _errorMessage;
  List<Pose> _poses = const [];
  MlExerciseResult? _result;
  Size _imageSize = const Size(480, 640);

  @override
  void initState() {
    super.initState();
    _evaluator = createEvaluatorForExerciseName(widget.exercise.name);
    _start();
  }

  @override
  void didUpdateWidget(covariant ExerciseMlPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.exercise.name != widget.exercise.name) {
      _evaluator = createEvaluatorForExerciseName(widget.exercise.name);
      _evaluator.reset();
      _result = null;
    }
  }

  Future<void> _start() async {
    setState(() {
      _initializing = true;
      _permissionDenied = false;
      _errorMessage = null;
    });

    try {
      final permission = await Permission.camera.request();
      if (!mounted) {
        return;
      }
      if (!permission.isGranted) {
        setState(() {
          _permissionDenied = true;
          _initializing = false;
        });
        return;
      }

      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        setState(() {
          _errorMessage = 'No camera was found on this device.';
          _initializing = false;
        });
        return;
      }

      final preferredCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      _isFrontCamera =
          preferredCamera.lensDirection == CameraLensDirection.front;

      final controller = CameraController(
        preferredCamera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: (!kIsWeb && Platform.isAndroid)
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );

      await controller.initialize();
      await controller.startImageStream(_processImage);
      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _cameraController = controller;
        _initializing = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = 'Could not start the ML camera preview.\n$error';
        _initializing = false;
      });
    }
  }

  Future<void> _processImage(CameraImage image) async {
    if (_isProcessing || !mounted || _cameraController == null) {
      return;
    }

    final inputImage = _convertCameraImage(image);
    if (inputImage == null) {
      return;
    }

    _isProcessing = true;
    try {
      final poses = await _poseService.detectPose(inputImage);
      if (!mounted) {
        return;
      }

      MlExerciseResult? result;
      if (poses.isNotEmpty) {
        result = _evaluator.evaluate(poses.first.landmarks);
      }

      setState(() {
        _poses = poses;
        _result = result;
        _imageSize = Size(image.width.toDouble(), image.height.toDouble());
      });
    } catch (_) {
      if (mounted && _errorMessage == null) {
        setState(() {
          _errorMessage = 'Pose tracking could not continue on this frame.';
        });
      }
    } finally {
      _isProcessing = false;
    }
  }

  InputImage? _convertCameraImage(CameraImage image) {
    final controller = _cameraController;
    if (controller == null) {
      return null;
    }

    final rotation = InputImageRotationValue.fromRawValue(
      controller.description.sensorOrientation,
    );
    if (rotation == null) {
      return null;
    }

    final format = InputImageFormatValue.fromRawValue(image.format.raw as int);
    if (format == null) {
      return null;
    }

    return InputImage.fromBytes(
      bytes: image.planes.first.bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes.first.bytesPerRow,
      ),
    );
  }

  Future<void> _disposeCamera() async {
    final controller = _cameraController;
    _cameraController = null;
    if (controller != null) {
      try {
        if (controller.value.isStreamingImages) {
          await controller.stopImageStream();
        }
      } catch (_) {}
      await controller.dispose();
    }
  }

  @override
  void dispose() {
    _disposeCamera();
    _poseService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0E1117),
        borderRadius: BorderRadius.circular(22),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_initializing)
            const Center(child: CircularProgressIndicator(color: Colors.white))
          else if (_permissionDenied)
            _PermissionPlaceholder(onRetry: _start)
          else if (_errorMessage != null && _cameraController == null)
            _StatusPlaceholder(
              icon: Icons.videocam_off,
              title: 'ML camera unavailable',
              message: _errorMessage!,
              actionLabel: 'Try again',
              onPressed: _start,
            )
          else if (_cameraController != null &&
              _cameraController!.value.isInitialized) ...[
            CameraPreview(_cameraController!),
            if (_poses.isNotEmpty)
              CustomPaint(
                painter: MlPosePainter(
                  poses: _poses,
                  imageSize: _imageSize,
                  isFrontCamera: _isFrontCamera,
                ),
              ),
          ] else
            const SizedBox(),
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Row(
              children: [
                const Expanded(
                  child: _Badge(
                    icon: Icons.auto_awesome,
                    text: 'Live Assistance',
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: _Badge(
                    icon: Icons.fitness_center,
                    text: widget.exercise.name.isEmpty
                        ? 'Exercise'
                        : widget.exercise.name,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: _ResultCard(result: result, fallbackMessage: _errorMessage),
          ),
        ],
      ),
    );
  }
}

class _PermissionPlaceholder extends StatelessWidget {
  final Future<void> Function() onRetry;

  const _PermissionPlaceholder({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return _StatusPlaceholder(
      icon: Icons.camera_alt_outlined,
      title: 'Camera permission needed',
      message:
          'Allow camera access to show the solo-training ML view under this exercise.',
      actionLabel: 'Allow camera',
      onPressed: () async {
        final status = await Permission.camera.request();
        if (status.isPermanentlyDenied) {
          await openAppSettings();
          return;
        }
        await onRetry();
      },
    );
  }
}

class _StatusPlaceholder extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final Future<void> Function() onPressed;

  const _StatusPlaceholder({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white70, size: 40),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            ElevatedButton(
              onPressed: onPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF34A853),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Badge({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final MlExerciseResult? result;
  final String? fallbackMessage;

  const _ResultCard({required this.result, required this.fallbackMessage});

  @override
  Widget build(BuildContext context) {
    final activeResult = result;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.68),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white24),
      ),
      child: activeResult == null
          ? Text(
              fallbackMessage ??
                  'Stand back a little so the full body is visible for the ML tracker.',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                height: 1.4,
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        activeResult.statusText,
                        style: TextStyle(
                          color: activeResult.color,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      '${activeResult.percentage.toInt()}%',
                      style: TextStyle(
                        color: activeResult.color,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: activeResult.percentage / 100.0,
                    minHeight: 7,
                    backgroundColor: Colors.white24,
                    valueColor: AlwaysStoppedAnimation(activeResult.color),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  activeResult.posture,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  activeResult.feedback.first,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ),
    );
  }
}
