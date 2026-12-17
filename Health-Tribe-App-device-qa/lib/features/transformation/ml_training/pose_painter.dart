import 'package:flutter/material.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

class MlPosePainter extends CustomPainter {
  final List<Pose> poses;
  final Size imageSize;
  final bool isFrontCamera;

  MlPosePainter({
    required this.poses,
    required this.imageSize,
    required this.isFrontCamera,
  });

  static const List<List<PoseLandmarkType>> _connections = [
    [PoseLandmarkType.leftShoulder, PoseLandmarkType.rightShoulder],
    [PoseLandmarkType.leftShoulder, PoseLandmarkType.leftElbow],
    [PoseLandmarkType.leftElbow, PoseLandmarkType.leftWrist],
    [PoseLandmarkType.rightShoulder, PoseLandmarkType.rightElbow],
    [PoseLandmarkType.rightElbow, PoseLandmarkType.rightWrist],
    [PoseLandmarkType.leftShoulder, PoseLandmarkType.leftHip],
    [PoseLandmarkType.rightShoulder, PoseLandmarkType.rightHip],
    [PoseLandmarkType.leftHip, PoseLandmarkType.rightHip],
    [PoseLandmarkType.leftHip, PoseLandmarkType.leftKnee],
    [PoseLandmarkType.leftKnee, PoseLandmarkType.leftAnkle],
    [PoseLandmarkType.rightHip, PoseLandmarkType.rightKnee],
    [PoseLandmarkType.rightKnee, PoseLandmarkType.rightAnkle],
    [PoseLandmarkType.leftAnkle, PoseLandmarkType.leftHeel],
    [PoseLandmarkType.rightAnkle, PoseLandmarkType.rightHeel],
    [PoseLandmarkType.leftHeel, PoseLandmarkType.leftFootIndex],
    [PoseLandmarkType.rightHeel, PoseLandmarkType.rightFootIndex],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final pointPaint = Paint()
      ..color = Colors.redAccent
      ..strokeWidth = 6
      ..style = PaintingStyle.fill;

    final linePaint = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;

    for (final pose in poses) {
      for (final connection in _connections) {
        final first = pose.landmarks[connection[0]];
        final second = pose.landmarks[connection[1]];
        if (first != null &&
            second != null &&
            first.likelihood > 0.5 &&
            second.likelihood > 0.5) {
          canvas.drawLine(
            _scaledPoint(first, size),
            _scaledPoint(second, size),
            linePaint,
          );
        }
      }

      for (final landmark in pose.landmarks.values) {
        if (landmark.likelihood > 0.5) {
          canvas.drawCircle(_scaledPoint(landmark, size), 4, pointPaint);
        }
      }
    }
  }

  Offset _scaledPoint(PoseLandmark landmark, Size canvasSize) {
    final x = isFrontCamera
        ? canvasSize.width -
            (landmark.x / imageSize.width * canvasSize.width)
        : landmark.x / imageSize.width * canvasSize.width;
    final y = landmark.y / imageSize.height * canvasSize.height;
    return Offset(x, y);
  }

  @override
  bool shouldRepaint(covariant MlPosePainter oldDelegate) {
    return oldDelegate.poses != poses ||
        oldDelegate.imageSize != imageSize ||
        oldDelegate.isFrontCamera != isFrontCamera;
  }
}
