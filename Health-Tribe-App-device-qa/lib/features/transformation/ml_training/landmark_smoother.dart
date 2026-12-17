import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

class SmoothedLandmark {
  double x;
  double y;
  double z;
  final double likelihood;
  final PoseLandmarkType type;

  SmoothedLandmark({
    required this.x,
    required this.y,
    required this.z,
    required this.likelihood,
    required this.type,
  });
}

class LandmarkSmoother {
  final double alpha;
  Map<PoseLandmarkType, List<double>>? _smoothed;

  LandmarkSmoother({this.alpha = 0.3});

  Map<PoseLandmarkType, SmoothedLandmark> smooth(
    Map<PoseLandmarkType, PoseLandmark> landmarks,
  ) {
    final raw = <PoseLandmarkType, List<double>>{};
    for (final entry in landmarks.entries) {
      raw[entry.key] = [entry.value.x, entry.value.y, entry.value.z];
    }

    if (_smoothed == null) {
      _smoothed = Map<PoseLandmarkType, List<double>>.from(raw);
    } else {
      final inverseAlpha = 1.0 - alpha;
      for (final key in raw.keys) {
        if (_smoothed!.containsKey(key)) {
          final smoothedValue = _smoothed![key]!;
          final rawValue = raw[key]!;
          for (var index = 0; index < 3; index++) {
            smoothedValue[index] =
                alpha * rawValue[index] + inverseAlpha * smoothedValue[index];
          }
        } else {
          _smoothed![key] = List<double>.from(raw[key]!);
        }
      }
    }

    final result = <PoseLandmarkType, SmoothedLandmark>{};
    for (final entry in landmarks.entries) {
      final smoothedValue = _smoothed![entry.key]!;
      result[entry.key] = SmoothedLandmark(
        x: smoothedValue[0],
        y: smoothedValue[1],
        z: smoothedValue[2],
        likelihood: entry.value.likelihood,
        type: entry.key,
      );
    }
    return result;
  }

  void reset() {
    _smoothed = null;
  }
}
