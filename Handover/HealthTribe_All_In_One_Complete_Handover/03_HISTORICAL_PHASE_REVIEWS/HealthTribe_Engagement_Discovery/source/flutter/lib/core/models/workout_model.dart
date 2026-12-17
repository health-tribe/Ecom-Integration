class SessionModel {
  final String id;
  final String title;
  final String description;
  final String audioUrl;
  final String videoUrl;
  final bool videoMute;
  final String imageUrl;
  final int durationSeconds;
  final String author;
  final double rating;
  final int ratingCount;
  final String filterTag;
  final String levelType;
  final DateTime createdAt;
  final double lottieOffsetX;
  final double lottieOffsetY;

  SessionModel({
    required this.id,
    required this.title,
    required this.description,
    required this.audioUrl,
    required this.videoUrl,
    required this.videoMute,
    required this.imageUrl,
    required this.durationSeconds,
    required this.author,
    required this.rating,
    required this.ratingCount,
    required this.filterTag,
    required this.levelType,
    required this.createdAt,
    this.lottieOffsetX = 0.0,
    this.lottieOffsetY = 0.0,
  });

  factory SessionModel.fromJson(Map<String, dynamic> json) {
    final id =
        (json['id'] ??
                json['session_id'] ??
                json['sessionId'] ??
                json['uuid'] ??
                '')
            .toString();
    final title = (json['title'] ?? '').toString();
    final description = (json['description'] ?? '').toString();
    final mediaUrl = (json['media_url'] ?? json['mediaUrl'] ?? json['mediaURL'])
        ?.toString();
    final audioCandidate = (json['audio_url'] ?? json['audioUrl'])?.toString();
    final videoCandidate =
        (json['video_url'] ??
                json['videoUrl'] ??
                json['videoURL'] ??
                json['video_uri'] ??
                json['videoUri'] ??
                json['video_file'] ??
                json['videoFile'])
            ?.toString();
    final audioUrl = _firstNonEmptyString([
      audioCandidate,
      if (_looksLikeAudioUrl(mediaUrl)) mediaUrl,
    ]);
    final videoUrl = _firstNonEmptyString([
      videoCandidate,
      if (_looksLikeVideoUrl(mediaUrl)) mediaUrl,
    ]);
    final videoMuteValue = json['video_mute'] ?? json['videoMute'] ?? false;
    final imageUrl =
        (json['image_url'] ??
                json['imageUrl'] ??
                json['thumbnail_url'] ??
                json['thumbnailUrl'] ??
                '')
            .toString();
    final durationValue =
        json['duration_seconds'] ?? json['durationSeconds'] ?? 0;
    final ratingValue = json['rating'] ?? 0;
    final ratingCountValue = json['rating_count'] ?? json['ratingCount'] ?? 0;

    return SessionModel(
      id: id,
      title: title,
      description: description,
      audioUrl: audioUrl,
      videoUrl: videoUrl,
      videoMute:
          _boolValue(videoMuteValue) ||
          videoMuteValue.toString().trim().toUpperCase() == 'MUTE',
      imageUrl: imageUrl,
      durationSeconds: durationValue is num
          ? durationValue.toInt()
          : int.tryParse(durationValue.toString()) ?? 0,
      author:
          (json['author'] ??
                  json['instructor'] ??
                  json['author_name'] ??
                  'Mind Mirror')
              .toString(),
      rating: ratingValue is num
          ? ratingValue.toDouble()
          : double.tryParse(ratingValue.toString()) ?? 0,
      ratingCount: ratingCountValue is num
          ? ratingCountValue.toInt()
          : int.tryParse(ratingCountValue.toString()) ?? 0,
      filterTag: (json['filter_tag'] ?? json['category'] ?? '').toString(),
      levelType: _mindMirrorLevelValue(json['level_type'] ?? json['level']),
      createdAt:
          DateTime.tryParse(
            (json['created_at'] ?? json['createdAt'] ?? '').toString(),
          ) ??
          DateTime.now(),
      lottieOffsetX: (json['lottie_offset_x'] ?? json['lottieOffsetX'] ?? 0.0) is num
          ? (json['lottie_offset_x'] ?? json['lottieOffsetX'] ?? 0.0).toDouble()
          : double.tryParse((json['lottie_offset_x'] ?? json['lottieOffsetX'] ?? 0.0).toString()) ?? 0.0,
      lottieOffsetY: (json['lottie_offset_y'] ?? json['lottieOffsetY'] ?? 0.0) is num
          ? (json['lottie_offset_y'] ?? json['lottieOffsetY'] ?? 0.0).toDouble()
          : double.tryParse((json['lottie_offset_y'] ?? json['lottieOffsetY'] ?? 0.0).toString()) ?? 0.0,
    );
  }
}

class MindMirrorSessionPayload {
  final String title;
  final String description;
  final String audioUrl;
  final String videoUrl;
  final bool videoMute;
  final String imageUrl;
  final int durationSeconds;
  final String author;
  final String filterTag;
  final String levelType;
  final double lottieOffsetX;
  final double lottieOffsetY;

  const MindMirrorSessionPayload({
    required this.title,
    required this.description,
    this.audioUrl = '',
    this.videoUrl = '',
    this.videoMute = false,
    this.imageUrl = '',
    required this.durationSeconds,
    required this.author,
    required this.filterTag,
    required this.levelType,
    this.lottieOffsetX = 0.0,
    this.lottieOffsetY = 0.0,
  });

  factory MindMirrorSessionPayload.fromSession(SessionModel session) {
    return MindMirrorSessionPayload(
      title: session.title,
      description: session.description,
      audioUrl: session.audioUrl,
      videoUrl: session.videoUrl,
      videoMute: session.videoMute,
      imageUrl: session.imageUrl,
      durationSeconds: session.durationSeconds,
      author: session.author,
      filterTag: session.filterTag,
      levelType: session.levelType,
      lottieOffsetX: session.lottieOffsetX,
      lottieOffsetY: session.lottieOffsetY,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'title': title.trim(),
      'description': description.trim(),
      'audio_url': audioUrl.trim(),
      'video_url': videoUrl.trim(),
      'video_mute': videoMute ? 'MUTE' : 'UNMUTE',
      'image_url': imageUrl.trim(),
      'duration_seconds': durationSeconds,
      'author': author.trim(),
      'filter_tag': filterTag.trim(),
      'level_type': levelType.trim(),
      'lottie_offset_x': lottieOffsetX,
      'lottie_offset_y': lottieOffsetY,
    };
  }
}

bool _looksLikeAudioUrl(String? value) {
  final normalized = _normalizedMediaPath(value);
  return normalized.endsWith('.mp3') ||
      normalized.endsWith('.m4a') ||
      normalized.endsWith('.aac') ||
      normalized.endsWith('.wav') ||
      normalized.endsWith('.ogg');
}

bool _looksLikeLottieUrl(String? value) {
  final normalized = _normalizedMediaPath(value);
  return normalized.endsWith('.json') ||
      normalized.endsWith('.lottie') ||
      normalized.endsWith('.dotlottie');
}

bool _looksLikeVideoUrl(String? value) {
  final normalized = _normalizedMediaPath(value);
  return normalized.endsWith('.mp4') ||
      normalized.endsWith('.mov') ||
      normalized.endsWith('.m4v') ||
      normalized.endsWith('.webm') ||
      normalized.endsWith('.m3u8') ||
      _looksLikeLottieUrl(value);
}

String _normalizedMediaPath(String? value) {
  final trimmed = value?.trim() ?? '';
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  return (uri?.path ?? trimmed).toLowerCase();
}

String _mindMirrorLevelValue(dynamic value) {
  final normalized = value?.toString().trim() ?? '';
  switch (normalized.toUpperCase()) {
    case 'BEGINNER':
    case 'CLASSICAL':
      return 'Classical';
    case 'INTERMEDIATE':
    case 'SLEEP':
      return 'Sleep';
    case 'ADVANCED':
    case 'CALM':
      return 'Calm';
    default:
      return normalized.isEmpty ? 'Classical' : normalized;
  }
}

enum WorkoutTypeTab {
  gymWorkout('GYM_WORKOUT'),
  withWeight('WITH_WEIGHT'),
  workout('WORKOUT'),
  freeWorkout('FREE_WORKOUT');

  const WorkoutTypeTab(this.apiValue);

  final String apiValue;
}

enum IntensityLevel {
  low('LOW'),
  medium('MEDIUM'),
  high('HIGH');

  const IntensityLevel(this.apiValue);

  final String apiValue;
}

enum ItemTag {
  workouts('WORKOUTS'),
  rehab('REHAB'),
  topRated('TOP_RATED');

  const ItemTag(this.apiValue);

  final String apiValue;
}

enum SplitType {
  threeDaySplit('THREE_DAY_SPLIT'),
  fullBody('FULL_BODY'),
  upperLower('UPPER_LOWER'),
  pushPullLegs('PUSH_PULL_LEGS'),
  broSplit('BRO_SPLIT'),
  custom('CUSTOM');

  const SplitType(this.apiValue);

  final String apiValue;
}

class BrowseResponse {
  final BrowseItem? featuredItem;
  final List<BrowseItem> items;

  const BrowseResponse({required this.featuredItem, required this.items});

  factory BrowseResponse.fromJson(Map<String, dynamic> json) {
    final featuredRaw = json['featuredItem'] ?? json['featured_item'];
    final itemsRaw = json['items'] ?? json['results'] ?? json['workouts'];
    return BrowseResponse(
      featuredItem: featuredRaw is Map
          ? BrowseItem.fromJson(Map<String, dynamic>.from(featuredRaw))
          : null,
      items: (itemsRaw as List? ?? const [])
          .whereType<Map>()
          .map((item) => BrowseItem.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
    );
  }
}

class WorkoutCategories {
  final List<String> tabs;
  final List<String> tags;

  const WorkoutCategories({required this.tabs, required this.tags});

  factory WorkoutCategories.fromJson(Map<String, dynamic> json) {
    return WorkoutCategories(
      tabs: _stringList(json['tabs'] ?? json['types'] ?? json['categories']),
      tags: _stringList(json['tags'] ?? json['labels']),
    );
  }
}

class BrowseItem {
  final String id;
  final String browseItemId;
  final String planId;
  final List<String> planIdCandidates;
  final String title;
  final String description;
  final int durationMins;
  final String intensityLevel;
  final String tag;
  final String workoutType;
  final String heroImageUrl;
  final bool isFeatured;
  final bool isFavorite;
  final int durationDays;

  List<String> get detailPlanIdCandidates =>
      _normalizedUuidCandidates([planId, ...planIdCandidates]);
  String get detailPlanId =>
      detailPlanIdCandidates.isEmpty ? '' : detailPlanIdCandidates.first;
  bool get hasPlan => detailPlanIdCandidates.isNotEmpty;
  bool get canFavorite => browseItemId.isNotEmpty;

  BrowseItem({
    required this.id,
    required this.browseItemId,
    required this.planId,
    this.planIdCandidates = const [],
    required this.title,
    required this.description,
    required this.durationMins,
    required this.intensityLevel,
    required this.tag,
    required this.workoutType,
    required this.heroImageUrl,
    required this.isFeatured,
    this.isFavorite = false,
    this.durationDays = 7,
  });

  factory BrowseItem.fromJson(Map<String, dynamic> json) {
    final planMap = _mapValue(json['plan']);
    final linkedPlanMap = _mapValue(
      json['workout_plan'] ??
          json['workoutPlan'] ??
          json['linked_plan'] ??
          json['linkedPlan'],
    );
    final browseItemId = _firstNonEmptyString([
      json['browse_item_id'],
      json['browseItemId'],
      json['item_id'],
      json['itemId'],
      json['item_uuid'],
      json['favorite_item_id'],
      json['favoriteItemId'],
      json['workout_id'],
      json['workoutId'],
      json['workout_uuid'],
      json['id'],
      json['uuid'],
    ]);
    final planIdCandidatesFromLists = <String>[
      ..._uuidCandidatesFromDynamic(
        json['plan_id_candidates'] ?? json['planIdCandidates'],
      ),
      ..._uuidCandidatesFromDynamic(json['plan_ids'] ?? json['planIds']),
      ..._uuidCandidatesFromDynamic(
        json['linked_plan_ids'] ?? json['linkedPlanIds'],
      ),
      ..._uuidCandidatesFromDynamic(
        json['workout_plan_ids'] ?? json['workoutPlanIds'],
      ),
    ];
    final resolvedPlanIdCandidates = _normalizedUuidCandidates([
      json['plan_id'],
      json['planId'],
      json['plan_uuid'],
      json['detail_plan_id'],
      json['detailPlanId'],
      json['workout_plan_uuid'],
      json['workout_plan_id'],
      json['workoutPlanId'],
      json['linked_plan_uuid'],
      json['linkedPlanUuid'],
      json['linked_plan_id'],
      json['linkedPlanId'],
      json['movement_plan_uuid'],
      json['movementPlanUuid'],
      json['movement_plan_id'],
      json['movementPlanId'],
      planMap?['uuid'],
      planMap?['plan_uuid'],
      planMap?['planId'],
      planMap?['plan_id'],
      planMap?['id'],
      linkedPlanMap?['uuid'],
      linkedPlanMap?['plan_uuid'],
      linkedPlanMap?['planId'],
      linkedPlanMap?['plan_id'],
      linkedPlanMap?['id'],
      json['plan'],
      json['linked_plan'],
      json['linkedPlan'],
      ...planIdCandidatesFromLists,
    ]);
    final resolvedPlanId = resolvedPlanIdCandidates.isEmpty
        ? ''
        : resolvedPlanIdCandidates.first;
    final durationValue =
        json['durationMins'] ??
        json['duration_mins'] ??
        json['duration_minutes'] ??
        json['minutes'] ??
        0;
    final durationDaysValue = json['duration_days'] ??
        json['durationDays'] ??
        planMap?['duration_days'] ??
        planMap?['durationDays'] ??
        linkedPlanMap?['duration_days'] ??
        linkedPlanMap?['durationDays'] ??
        7;

    return BrowseItem(
      id: _firstNonEmptyString([
        json['id'],
        json['uuid'],
        browseItemId,
        json['plan_id'],
        json['planId'],
        json['plan_uuid'],
        planMap?['id'],
        planMap?['uuid'],
      ]),
      browseItemId: browseItemId,
      planId: resolvedPlanId,
      planIdCandidates: resolvedPlanIdCandidates,
      title: _stringValue(json['title'] ?? json['name']),
      description: _stringValue(
        json['description'] ?? json['subtitle'] ?? json['caption'],
      ),
      durationMins: _intValue(durationValue),
      intensityLevel: _stringValue(
        json['intensityLevel'] ?? json['intensity_level'] ?? json['intensity'],
      ),
      tag: _stringValue(json['tag'] ?? json['item_tag']),
      workoutType: _stringValue(
        json['workoutType'] ?? json['workout_type'] ?? json['type'],
      ),
      heroImageUrl: _stringValue(
        json['heroImageUrl'] ??
            json['hero_image_uri'] ??
            json['hero_image_url'] ??
            json['image_url'] ??
            json['thumbnail_url'] ??
            json['image'],
      ),
      isFeatured: _boolValue(json['is_featured'] ?? json['isFeatured']),
      isFavorite: _boolValue(
        json['is_favorite'] ??
            json['isFavorite'] ??
            json['favorited'] ??
            json['is_favorited'],
      ),
      durationDays: _intValue(durationDaysValue),
    );
  }

  BrowseItem copyWith({
    String? id,
    String? browseItemId,
    String? planId,
    List<String>? planIdCandidates,
    String? title,
    String? description,
    int? durationMins,
    String? intensityLevel,
    String? tag,
    String? workoutType,
    String? heroImageUrl,
    bool? isFeatured,
    bool? isFavorite,
    int? durationDays,
  }) {
    return BrowseItem(
      id: id ?? this.id,
      browseItemId: browseItemId ?? this.browseItemId,
      planId: planId ?? this.planId,
      planIdCandidates: planIdCandidates ?? this.planIdCandidates,
      title: title ?? this.title,
      description: description ?? this.description,
      durationMins: durationMins ?? this.durationMins,
      intensityLevel: intensityLevel ?? this.intensityLevel,
      tag: tag ?? this.tag,
      workoutType: workoutType ?? this.workoutType,
      heroImageUrl: heroImageUrl ?? this.heroImageUrl,
      isFeatured: isFeatured ?? this.isFeatured,
      isFavorite: isFavorite ?? this.isFavorite,
      durationDays: durationDays ?? this.durationDays,
    );
  }
}

class WorkoutPlan {
  final String id;
  final String title;
  final String description;
  final String splitType;
  final String heroImageUri;
  final int durationDays;
  final List<WorkoutDay> days;

  WorkoutPlan({
    required this.id,
    required this.title,
    required this.description,
    required this.splitType,
    required this.heroImageUri,
    required this.durationDays,
    required this.days,
  });

  factory WorkoutPlan.fromJson(Map<String, dynamic> json) {
    final daysRaw = json['days'] ?? json['plan_days'] ?? json['schedule'];
    return WorkoutPlan(
      id: _firstNonEmptyString([
        json['id'],
        json['uuid'],
        json['plan_id'],
        json['planId'],
        json['plan_uuid'],
      ]),
      title: _stringValue(json['title'] ?? json['name']),
      description: _stringValue(
        json['description'] ?? json['subtitle'] ?? json['caption'],
      ),
      splitType: _stringValue(json['splitType'] ?? json['split_type']),
      heroImageUri: _stringValue(
        json['heroImageUri'] ??
            json['hero_image_uri'] ??
            json['hero_image_url'] ??
            json['image_url'] ??
            json['thumbnail_url'],
      ),
      durationDays: json['durationDays'] ?? json['duration_days'] ?? 30,
      days: (daysRaw as List? ?? const [])
          .whereType<Map>()
          .map((d) => WorkoutDay.fromJson(Map<String, dynamic>.from(d)))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'split_type': splitType,
      'hero_image_uri': heroImageUri,
      'duration_days': durationDays,
      'days': days.map((day) => day.toJson()).toList(),
    };
  }

  WorkoutPlan copyWith({
    String? id,
    String? title,
    String? description,
    String? splitType,
    String? heroImageUri,
    int? durationDays,
    List<WorkoutDay>? days,
  }) {
    return WorkoutPlan(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      splitType: splitType ?? this.splitType,
      heroImageUri: heroImageUri ?? this.heroImageUri,
      durationDays: durationDays ?? this.durationDays,
      days: days ?? this.days,
    );
  }
}

String _firstNonEmptyString(List<dynamic> values) {
  for (final value in values) {
    final text = _stringValue(value);
    if (text.isNotEmpty) {
      return text;
    }
  }
  return '';
}

class WorkoutDay {
  final String id;
  final int dayNumber;
  final String label;
  final String muscleGroup;
  final int durationMins;
  final bool isRestDay;
  final List<Exercise> exercises;

  WorkoutDay({
    required this.id,
    required this.dayNumber,
    required this.label,
    required this.muscleGroup,
    required this.durationMins,
    required this.isRestDay,
    required this.exercises,
  });

  factory WorkoutDay.fromJson(Map<String, dynamic> json) {
    final dayNumberValue = json['dayNumber'] ?? json['day_number'] ?? 0;
    final dayDurationValue =
        json['durationMins'] ??
        json['duration_mins'] ??
        json['duration_minutes'] ??
        json['estimated_duration_mins'] ??
        json['estimatedDurationMins'] ??
        0;
    final exercisesRaw =
        json['exercises'] ?? json['items'] ?? json['workout_exercises'];
    return WorkoutDay(
      id: _firstNonEmptyString([
        json['id'],
        json['uuid'],
        json['day_id'],
        json['dayId'],
        json['plan_day_id'],
        json['planDayId'],
      ]),
      dayNumber: _intValue(dayNumberValue),
      label: _stringValue(json['label']).isEmpty
          ? 'Day ${_intValue(dayNumberValue)}'
          : _stringValue(json['label']),
      muscleGroup: _stringValue(
        json['muscleGroup'] ?? json['muscle_group'] ?? json['focus_area'],
      ),
      durationMins: _intValue(dayDurationValue),
      isRestDay: _boolValue(json['isRestDay'] ?? json['is_rest_day']),
      exercises: (exercisesRaw as List? ?? const [])
          .whereType<Map>()
          .map((e) => Exercise.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'day_number': dayNumber,
      'label': label,
      'muscle_group': muscleGroup,
      'duration_mins': durationMins,
      'is_rest_day': isRestDay,
      'exercises': exercises.map((exercise) => exercise.toJson()).toList(),
    };
  }

  WorkoutDay copyWith({
    String? id,
    int? dayNumber,
    String? label,
    String? muscleGroup,
    int? durationMins,
    bool? isRestDay,
    List<Exercise>? exercises,
  }) {
    return WorkoutDay(
      id: id ?? this.id,
      dayNumber: dayNumber ?? this.dayNumber,
      label: label ?? this.label,
      muscleGroup: muscleGroup ?? this.muscleGroup,
      durationMins: durationMins ?? this.durationMins,
      isRestDay: isRestDay ?? this.isRestDay,
      exercises: exercises ?? this.exercises,
    );
  }
}

class Exercise {
  final String id;
  final String name;
  final int reps;
  final int sets;
  final String thumbnailUri;
  final String description;
  final String targetMuscle;
  final String equipment;
  final List<String> instructions;

  Exercise({
    required this.id,
    required this.name,
    required this.reps,
    required this.sets,
    required this.thumbnailUri,
    this.description = '',
    this.targetMuscle = '',
    this.equipment = '',
    this.instructions = const [],
  });

  factory Exercise.fromJson(Map<String, dynamic> json) {
    final nestedExercise = json['exercise'];
    final merged = <String, dynamic>{
      if (nestedExercise is Map) ...Map<String, dynamic>.from(nestedExercise),
      ...json,
    };
    final repsValue = merged['reps'] ?? 0;
    final setsValue = merged['sets'] ?? 0;
    return Exercise(
      id: _firstNonEmptyString([
        merged['id'],
        merged['uuid'],
        merged['exercise_id'],
        merged['exerciseId'],
      ]),
      name: _stringValue(
        merged['name'] ??
            merged['title'] ??
            merged['exercise_name'] ??
            merged['exercise_title'],
      ),
      reps: _intValue(repsValue),
      sets: _intValue(setsValue),
      thumbnailUri: _stringValue(
        merged['thumbnailUri'] ??
            merged['thumbnail_uri'] ??
            merged['thumbnail_url'] ??
            merged['image_url'] ??
            merged['thumbnail'],
      ),
      description: _stringValue(
        merged['description'] ?? merged['summary'] ?? merged['details'],
      ),
      targetMuscle: _stringValue(
        merged['targetMuscle'] ??
            merged['target_muscle'] ??
            merged['muscle_group'] ??
            merged['target_area'],
      ),
      equipment: _equipmentValue(merged['equipment']),
      instructions: _stringList(
        merged['instructions'] ?? merged['steps'] ?? merged['how_to'],
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'reps': reps,
      'sets': sets,
      'thumbnail_uri': thumbnailUri,
      'description': description,
      'target_muscle': targetMuscle,
      'equipment': equipment,
      'instructions': instructions,
    };
  }

  Exercise copyWith({
    String? id,
    String? name,
    int? reps,
    int? sets,
    String? thumbnailUri,
    String? description,
    String? targetMuscle,
    String? equipment,
    List<String>? instructions,
  }) {
    return Exercise(
      id: id ?? this.id,
      name: name ?? this.name,
      reps: reps ?? this.reps,
      sets: sets ?? this.sets,
      thumbnailUri: thumbnailUri ?? this.thumbnailUri,
      description: description ?? this.description,
      targetMuscle: targetMuscle ?? this.targetMuscle,
      equipment: equipment ?? this.equipment,
      instructions: instructions ?? this.instructions,
    );
  }
}

List<String> _stringList(dynamic raw) {
  if (raw is List) {
    return raw
        .map((item) => item?.toString().trim() ?? '')
        .where((item) => item.isNotEmpty)
        .toList();
  }
  return const [];
}

String _stringValue(dynamic value) => value?.toString().trim() ?? '';

Map<String, dynamic>? _mapValue(dynamic value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  return null;
}

String _uuidOrEmpty(String value) {
  final normalized = _stringValue(value);
  if (normalized.isEmpty) {
    return '';
  }

  final lowered = normalized.toLowerCase();
  if (lowered == 'null' ||
      lowered == 'empty' ||
      lowered == 'undefined' ||
      lowered == 'nil' ||
      lowered == 'none') {
    return '';
  }

  return _isUuid(normalized) ? normalized : '';
}

List<String> _normalizedUuidCandidates(List<dynamic> values) {
  final seen = <String>{};
  final candidates = <String>[];
  for (final value in values) {
    final uuid = _uuidOrEmpty(_stringValue(value));
    if (uuid.isEmpty) {
      continue;
    }
    final dedupeKey = uuid.toLowerCase();
    if (seen.add(dedupeKey)) {
      candidates.add(uuid);
    }
  }
  return candidates;
}

List<String> _uuidCandidatesFromDynamic(dynamic raw) {
  if (raw is List) {
    return raw.expand((item) => _uuidCandidatesFromDynamic(item)).toList();
  }

  if (raw is Map) {
    return _normalizedUuidCandidates([
      raw['id'],
      raw['uuid'],
      raw['plan_id'],
      raw['planId'],
      raw['plan_uuid'],
    ]);
  }

  final candidate = _uuidOrEmpty(_stringValue(raw));
  return candidate.isEmpty ? const [] : [candidate];
}

bool _isUuid(String value) {
  return RegExp(
    r'^[0-9a-fA-F]{8}-'
    r'[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-'
    r'[89abAB][0-9a-fA-F]{3}-'
    r'[0-9a-fA-F]{12}$',
  ).hasMatch(value);
}

int _intValue(dynamic value) {
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

bool _boolValue(dynamic value) {
  if (value is bool) {
    return value;
  }
  final normalized = value?.toString().trim().toLowerCase();
  return normalized == 'true' || normalized == '1' || normalized == 'yes';
}

String _equipmentValue(dynamic value) {
  if (value is List) {
    return value
        .map((item) => item?.toString().trim() ?? '')
        .where((item) => item.isNotEmpty)
        .join(', ');
  }
  return _stringValue(value);
}
