import 'dart:ui';

import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

import 'angle_math.dart';
import 'landmark_smoother.dart';

class MlExerciseResult {
  final double percentage;
  final Color color;
  final String statusText;
  final String posture;
  final List<String> feedback;

  const MlExerciseResult({
    required this.percentage,
    required this.color,
    required this.statusText,
    required this.posture,
    required this.feedback,
  });
}

const double _minVisibility = 0.6;

bool _allVisibleSmoothed(
  Map<PoseLandmarkType, SmoothedLandmark> landmarks,
  List<PoseLandmarkType> types,
) {
  return types.every(
    (type) =>
        landmarks.containsKey(type) && landmarks[type]!.likelihood > _minVisibility,
  );
}

List<double> _xy(SmoothedLandmark landmark) => [landmark.x, landmark.y];
List<double> _xyz(SmoothedLandmark landmark) => [landmark.x, landmark.y, landmark.z];

abstract class MlExerciseEvaluator {
  int reps = 0;
  String state = 'UP';
  late LandmarkSmoother smoother;
  final bool isHold;

  double repHighThreshold = 85;
  double repLowThreshold = 20;
  double minRepInterval = 0.4;
  DateTime lastRepTime = DateTime(2000);

  DateTime? holdStartTime;
  double holdDuration = 0.0;
  double holdActiveThreshold = 70;
  double holdResetThreshold = 50;

  MlExerciseEvaluator({double alpha = 0.3, this.isHold = false}) {
    smoother = LandmarkSmoother(alpha: alpha);
  }

  String get name;

  void reset() {
    reps = 0;
    state = 'UP';
    smoother.reset();
    holdStartTime = null;
    holdDuration = 0.0;
    lastRepTime = DateTime(2000);
  }

  void countRep(double percentage) {
    if (state == 'UP' && percentage >= repHighThreshold) {
      state = 'DOWN';
    } else if (state == 'DOWN' && percentage <= repLowThreshold) {
      final now = DateTime.now();
      if (now.difference(lastRepTime).inMilliseconds >=
          (minRepInterval * 1000)) {
        state = 'UP';
        reps++;
        lastRepTime = now;
      }
    }
  }

  void updateHoldTimer(double percentage) {
    if (percentage >= holdActiveThreshold) {
      holdStartTime ??= DateTime.now();
      holdDuration =
          DateTime.now().difference(holdStartTime!).inMilliseconds / 1000.0;
    } else if (percentage < holdResetThreshold) {
      holdStartTime = null;
      holdDuration = 0.0;
    }
  }

  MlExerciseResult evaluate(Map<PoseLandmarkType, PoseLandmark> landmarks);
}

const ls = PoseLandmarkType.leftShoulder;
const rs = PoseLandmarkType.rightShoulder;
const le = PoseLandmarkType.leftElbow;
const re = PoseLandmarkType.rightElbow;
const lw = PoseLandmarkType.leftWrist;
const rw = PoseLandmarkType.rightWrist;
const lh = PoseLandmarkType.leftHip;
const rh = PoseLandmarkType.rightHip;
const lk = PoseLandmarkType.leftKnee;
const rk = PoseLandmarkType.rightKnee;
const la = PoseLandmarkType.leftAnkle;
const ra = PoseLandmarkType.rightAnkle;

class SquatEvaluator extends MlExerciseEvaluator {
  SquatEvaluator() : super(alpha: 0.3);

  @override
  String get name => 'Squat';

  @override
  MlExerciseResult evaluate(Map<PoseLandmarkType, PoseLandmark> raw) {
    final landmarks = smoother.smooth(raw);
    final leftAngle =
        calculateAngle3D(_xyz(landmarks[lh]!), _xyz(landmarks[lk]!), _xyz(landmarks[la]!));
    final rightAngle =
        calculateAngle3D(_xyz(landmarks[rh]!), _xyz(landmarks[rk]!), _xyz(landmarks[ra]!));
    final averageKnee = (leftAngle + rightAngle) / 2.0;
    final percentage =
        calculatePercentage(averageKnee, minAngle: 90, maxAngle: 170);

    String posture;
    if (averageKnee > 160) {
      posture = 'Standing upright';
    } else if (averageKnee > 130) {
      posture = 'Quarter squat';
    } else if (averageKnee > 110) {
      posture = 'Half squat';
    } else if (averageKnee > 95) {
      posture = 'Parallel squat';
    } else {
      posture = 'Deep squat';
    }

    final feedback = <String>[];
    final trusted = _allVisibleSmoothed(
      landmarks,
      [lh, rh, lk, rk, la, ra, ls, rs],
    );
    if (averageKnee < 130 && trusted) {
      final averageShoulder = [
        (landmarks[ls]!.x + landmarks[rs]!.x) / 2,
        (landmarks[ls]!.y + landmarks[rs]!.y) / 2,
      ];
      final averageHip = [
        (landmarks[lh]!.x + landmarks[rh]!.x) / 2,
        (landmarks[lh]!.y + landmarks[rh]!.y) / 2,
      ];
      if (torsoVerticalAngle(averageShoulder, averageHip) > 35) {
        feedback.add('Keep your chest up, you are leaning forward too much');
      }
      if ((leftAngle - rightAngle).abs() > 15) {
        feedback.add('Your knees are uneven, try to squat symmetrically');
      }
    }

    if (feedback.isEmpty) {
      feedback.add('Good form, keep it up');
    }

    countRep(percentage);

    return MlExerciseResult(
      percentage: percentage,
      color: percentage > 90
          ? const Color(0xFF00FF00)
          : percentage > 50
              ? const Color(0xFFFFA500)
              : const Color(0xFFFF0000),
      statusText: 'Reps: $reps | State: $state',
      posture: posture,
      feedback: feedback,
    );
  }
}

class PushUpEvaluator extends MlExerciseEvaluator {
  PushUpEvaluator() : super(alpha: 0.3);

  @override
  String get name => 'Push-Up';

  @override
  MlExerciseResult evaluate(Map<PoseLandmarkType, PoseLandmark> raw) {
    final landmarks = smoother.smooth(raw);

    final averageShoulderY = (landmarks[ls]!.y + landmarks[rs]!.y) / 2.0;
    final averageHipY = (landmarks[lh]!.y + landmarks[rh]!.y) / 2.0;
    final isProne = (averageHipY - averageShoulderY) < 0.35;

    final leftAngle =
        calculateAngle3D(_xyz(landmarks[ls]!), _xyz(landmarks[le]!), _xyz(landmarks[lw]!));
    final rightAngle =
        calculateAngle3D(_xyz(landmarks[rs]!), _xyz(landmarks[re]!), _xyz(landmarks[rw]!));
    final averageElbow = (leftAngle + rightAngle) / 2.0;
    final percentage =
        calculatePercentage(averageElbow, minAngle: 90, maxAngle: 160);

    if (!isProne) {
      return const MlExerciseResult(
        percentage: 0,
        color: Color(0xFFFF0000),
        statusText: 'Reps: 0 | Get in position',
        posture: 'Standing - not in push-up position',
        feedback: ['Get into a plank position to start push-ups'],
      );
    }

    String posture;
    if (averageElbow > 150) {
      posture = 'Plank position (arms extended)';
    } else if (averageElbow > 120) {
      posture = 'Lowering down';
    } else if (averageElbow > 100) {
      posture = 'Almost at the bottom';
    } else {
      posture = 'Bottom of push-up';
    }

    final feedback = <String>[];
    final trusted = _allVisibleSmoothed(landmarks, [ls, rs, lh, rh, la, ra]);
    if (trusted) {
      final averageShoulder = [
        (landmarks[ls]!.x + landmarks[rs]!.x) / 2,
        (landmarks[ls]!.y + landmarks[rs]!.y) / 2,
      ];
      final averageHip = [
        (landmarks[lh]!.x + landmarks[rh]!.x) / 2,
        (landmarks[lh]!.y + landmarks[rh]!.y) / 2,
      ];
      final averageAnkle = [
        (landmarks[la]!.x + landmarks[ra]!.x) / 2,
        (landmarks[la]!.y + landmarks[ra]!.y) / 2,
      ];
      final bodyAngle =
          calculateAngle(averageShoulder, averageHip, averageAnkle);
      if (bodyAngle < 155) {
        if (averageHipY > averageShoulderY) {
          feedback.add('Your hips are sagging, tighten your core');
        } else {
          feedback.add('Your hips are piked too high, lower them');
        }
      }
      if ((leftAngle - rightAngle).abs() > 20) {
        feedback.add('Your arms are uneven, push evenly');
      }
    }

    if (feedback.isEmpty) {
      feedback.add('Good form, keep it up');
    }

    countRep(percentage);

    return MlExerciseResult(
      percentage: percentage,
      color: percentage > 85
          ? const Color(0xFFFF0000)
          : const Color(0xFFFFA500),
      statusText: 'Reps: $reps | State: $state',
      posture: posture,
      feedback: feedback,
    );
  }
}

class LungeEvaluator extends MlExerciseEvaluator {
  LungeEvaluator() : super(alpha: 0.3);

  @override
  String get name => 'Lunge';

  @override
  MlExerciseResult evaluate(Map<PoseLandmarkType, PoseLandmark> raw) {
    final landmarks = smoother.smooth(raw);
    final leftAngle =
        calculateAngle(_xy(landmarks[lh]!), _xy(landmarks[lk]!), _xy(landmarks[la]!));
    final rightAngle =
        calculateAngle(_xy(landmarks[rh]!), _xy(landmarks[rk]!), _xy(landmarks[ra]!));
    final averageKnee = (leftAngle + rightAngle) / 2.0;
    final percentage =
        calculatePercentage(averageKnee, minAngle: 95, maxAngle: 160);

    String posture;
    if (averageKnee > 155) {
      posture = 'Standing upright';
    } else if (averageKnee > 130) {
      posture = 'Starting lunge descent';
    } else if (averageKnee > 110) {
      posture = 'Mid lunge';
    } else {
      posture = 'Deep lunge position';
    }

    final feedback = <String>[];
    final trusted = _allVisibleSmoothed(landmarks, [lh, rh, lk, rk, ls, rs]);
    if (averageKnee < 140 && trusted) {
      final averageShoulder = [
        (landmarks[ls]!.x + landmarks[rs]!.x) / 2,
        (landmarks[ls]!.y + landmarks[rs]!.y) / 2,
      ];
      final averageHip = [
        (landmarks[lh]!.x + landmarks[rh]!.x) / 2,
        (landmarks[lh]!.y + landmarks[rh]!.y) / 2,
      ];
      if (torsoVerticalAngle(averageShoulder, averageHip) > 25) {
        feedback.add('Keep your torso upright, you are leaning forward');
      }
    }

    if (feedback.isEmpty) {
      feedback.add('Good form, keep it up');
    }

    countRep(percentage);

    return MlExerciseResult(
      percentage: percentage,
      color: percentage > 85
          ? const Color(0xFFFF00FF)
          : const Color(0xFF800080),
      statusText: 'Reps: $reps | State: $state',
      posture: posture,
      feedback: feedback,
    );
  }
}

class PlankEvaluator extends MlExerciseEvaluator {
  PlankEvaluator() : super(alpha: 0.2, isHold: true);

  @override
  String get name => 'Plank';

  @override
  MlExerciseResult evaluate(Map<PoseLandmarkType, PoseLandmark> raw) {
    final landmarks = smoother.smooth(raw);
    final averageShoulderY = (landmarks[ls]!.y + landmarks[rs]!.y) / 2.0;
    final averageHipY = (landmarks[lh]!.y + landmarks[rh]!.y) / 2.0;
    final isProne = (averageHipY - averageShoulderY) < 0.35;

    if (!isProne) {
      return const MlExerciseResult(
        percentage: 0,
        color: Color(0xFFFF0000),
        statusText: 'Hold Pose',
        posture: 'Not in plank position',
        feedback: ['Get into a plank position'],
      );
    }

    final averageShoulder = [
      (landmarks[ls]!.x + landmarks[rs]!.x) / 2,
      (landmarks[ls]!.y + landmarks[rs]!.y) / 2,
    ];
    final averageHip = [
      (landmarks[lh]!.x + landmarks[rh]!.x) / 2,
      (landmarks[lh]!.y + landmarks[rh]!.y) / 2,
    ];
    final averageAnkle = [
      (landmarks[la]!.x + landmarks[ra]!.x) / 2,
      (landmarks[la]!.y + landmarks[ra]!.y) / 2,
    ];
    final bodyAngle = calculateAngle(averageShoulder, averageHip, averageAnkle);
    final percentage =
        calculatePercentage(bodyAngle, minAngle: 170, maxAngle: 130);

    String posture;
    if (bodyAngle > 165) {
      posture = 'Perfect plank alignment';
    } else if (bodyAngle > 150) {
      posture = 'Good plank position';
    } else {
      posture = 'Body not aligned';
    }

    final feedback = <String>[];
    if (bodyAngle < 155) {
      if (averageHipY > averageShoulderY) {
        feedback.add('Hips sagging, engage your core');
      } else {
        feedback.add('Hips piked too high, lower them');
      }
    }
    if (feedback.isEmpty) {
      feedback.add('Great plank, keep holding');
    }

    updateHoldTimer(percentage);
    final holdSuffix = holdDuration > 0 ? ' | Hold: ${holdDuration.toInt()}s' : '';

    return MlExerciseResult(
      percentage: percentage,
      color: percentage > 85
          ? const Color(0xFF00FF80)
          : const Color(0xFF00B45A),
      statusText: 'Hold Pose$holdSuffix',
      posture: posture,
      feedback: feedback,
    );
  }
}

class GenericFullBodyEvaluator extends MlExerciseEvaluator {
  GenericFullBodyEvaluator({required this.label}) : super(alpha: 0.25);

  final String label;

  @override
  String get name => label;

  @override
  MlExerciseResult evaluate(Map<PoseLandmarkType, PoseLandmark> raw) {
    final landmarks = smoother.smooth(raw);
    final visibleCount = landmarks.values
        .where((landmark) => landmark.likelihood > _minVisibility)
        .length;
    final percentage =
        (visibleCount / 18.0 * 100.0).clamp(0.0, 100.0).toDouble();
    final fullBodyVisible = _allVisibleSmoothed(
      landmarks,
      [ls, rs, lh, rh, lk, rk, la, ra],
    );

    return MlExerciseResult(
      percentage: percentage,
      color: fullBodyVisible
          ? const Color(0xFF00E5FF)
          : const Color(0xFFFFB300),
      statusText:
          fullBodyVisible ? 'Live pose detected' : 'Adjust your framing',
      posture:
          fullBodyVisible ? 'Body aligned in frame' : 'Need full-body view',
      feedback: fullBodyVisible
          ? const [
              'Pose detected. Keep the full body inside the frame.',
              'This exercise uses live pose preview instead of a custom rep counter.',
            ]
          : const [
              'Step back a little so your full body stays visible.',
            ],
    );
  }
}

typedef _EvaluatorFactory = MlExerciseEvaluator Function();

MlExerciseEvaluator createEvaluatorForExerciseName(String name) {
  final normalizedName = _normalize(name);
  final aliases = <MapEntry<List<String>, _EvaluatorFactory>>[
    MapEntry(<String>['pushup', 'push up', 'push-up'], PushUpEvaluator.new),
    MapEntry(<String>['squat'], SquatEvaluator.new),
    MapEntry(<String>['lunge'], LungeEvaluator.new),
    MapEntry(<String>['plank'], PlankEvaluator.new),
  ];

  for (final entry in aliases) {
    if (entry.key.any((alias) => normalizedName.contains(_normalize(alias)))) {
      return entry.value();
    }
  }

  return GenericFullBodyEvaluator(
    label: name.trim().isEmpty ? 'Exercise' : name.trim(),
  );
}

String _normalize(String value) {
  return value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
