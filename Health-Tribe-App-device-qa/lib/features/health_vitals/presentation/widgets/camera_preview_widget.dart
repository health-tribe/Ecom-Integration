import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class CameraPreviewWidget extends StatelessWidget {
  final CameraController? controller;
  final double screenWidth;
  final double screenHeight;

  const CameraPreviewWidget({
    super.key,
    required this.controller,
    required this.screenWidth,
    required this.screenHeight,
  });

  bool _isLandscape(CameraController ctrl) {
    return <DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ].contains(_getApplicableOrientation(ctrl));
  }

  DeviceOrientation _getApplicableOrientation(CameraController ctrl) {
    return ctrl.value.isRecordingVideo
        ? ctrl.value.recordingOrientation!
        : (ctrl.value.previewPauseOrientation ??
            ctrl.value.lockedCaptureOrientation ??
            ctrl.value.deviceOrientation);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = controller;
    final isInitialized =
        ctrl != null && ctrl.value.isInitialized && !ctrl.value.hasError;
    if (!isInitialized) {
      return Container(
        color: const Color(0xFF1E2430),
      );
    }

    final previewAspect = _isLandscape(ctrl)
        ? ctrl.value.aspectRatio
        : (1 / ctrl.value.aspectRatio);

    final screenAspect = screenWidth / screenHeight;
    double w, h;
    if (screenAspect > previewAspect) {
      w = screenWidth;
      h = screenWidth / previewAspect;
    } else {
      h = screenHeight;
      w = screenHeight * previewAspect;
    }

    return ClipRect(
      child: Center(
        child: SizedBox(
          width: w,
          height: h,
          child: CameraPreview(ctrl),
        ),
      ),
    );
  }
}
