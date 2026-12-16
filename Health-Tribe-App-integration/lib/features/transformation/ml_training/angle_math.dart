import 'dart:math';

double calculateAngle(List<double> a, List<double> b, List<double> c) {
  final radians =
      atan2(c[1] - b[1], c[0] - b[0]) - atan2(a[1] - b[1], a[0] - b[0]);
  var angle = (radians * 180.0 / pi).abs();
  if (angle > 180.0) {
    angle = 360.0 - angle;
  }
  return angle;
}

double calculateAngle3D(List<double> a, List<double> b, List<double> c) {
  final ba = [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
  final bc = [c[0] - b[0], c[1] - b[1], c[2] - b[2]];

  final dot = ba[0] * bc[0] + ba[1] * bc[1] + ba[2] * bc[2];
  final magBa = sqrt(ba[0] * ba[0] + ba[1] * ba[1] + ba[2] * ba[2]);
  final magBc = sqrt(bc[0] * bc[0] + bc[1] * bc[1] + bc[2] * bc[2]);

  if (magBa * magBc == 0) {
    return 0.0;
  }

  final cosAngle = (dot / (magBa * magBc)).clamp(-1.0, 1.0);
  return acos(cosAngle) * 180.0 / pi;
}

double calculatePercentage(
  double angle, {
  required double minAngle,
  required double maxAngle,
}) {
  double percentage;
  if (minAngle < maxAngle) {
    if (angle <= minAngle) {
      return 100.0;
    }
    if (angle >= maxAngle) {
      return 0.0;
    }
    percentage = 100.0 * (1.0 - (angle - minAngle) / (maxAngle - minAngle));
  } else {
    if (angle >= minAngle) {
      return 100.0;
    }
    if (angle <= maxAngle) {
      return 0.0;
    }
    percentage = 100.0 * (angle - maxAngle) / (minAngle - maxAngle);
  }
  return percentage.clamp(0.0, 100.0).toDouble();
}

double torsoVerticalAngle(List<double> shoulder, List<double> hip) {
  final dx = shoulder[0] - hip[0];
  final dy = shoulder[1] - hip[1];
  return (atan2(dx, -dy) * 180.0 / pi).abs();
}
