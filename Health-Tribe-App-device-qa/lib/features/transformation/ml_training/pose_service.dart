import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

class MlPoseService {
  PoseDetector? _detector;

  PoseDetector get detector {
    _detector ??= PoseDetector(
      options: PoseDetectorOptions(
        mode: PoseDetectionMode.stream,
        model: PoseDetectionModel.accurate,
      ),
    );
    return _detector!;
  }

  Future<List<Pose>> detectPose(InputImage image) async {
    return detector.processImage(image);
  }

  Future<void> dispose() async {
    await _detector?.close();
    _detector = null;
  }
}
