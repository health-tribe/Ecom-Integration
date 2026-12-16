import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path/path.dart' as path;

import '../models/workout_model.dart';
import 'api_service.dart';

enum TransformationErrorSource { api, auth, app }

class TransformationException implements Exception {
  final TransformationErrorSource source;
  final String operation;
  final String endpoint;
  final String message;
  final int? statusCode;
  final Object? cause;

  const TransformationException({
    required this.source,
    required this.operation,
    required this.endpoint,
    required this.message,
    this.statusCode,
    this.cause,
  });

  String get sourceLabel => switch (source) {
    TransformationErrorSource.api => 'API',
    TransformationErrorSource.auth => 'AUTH',
    TransformationErrorSource.app => 'APP',
  };

  String get displayMessage {
    final statusText = statusCode == null ? '' : ' [$statusCode]';
    return '$sourceLabel$statusText: $message';
  }

  @override
  String toString() {
    return '$displayMessage ($operation -> $endpoint)';
  }

  factory TransformationException.fromApiResponse({
    required ApiResponse response,
    required String operation,
    required String endpoint,
    required String fallbackMessage,
  }) {
    final status = response.statusCode;
    final responseError = response.error?.trim();
    final source = status == 401 || status == 403
        ? TransformationErrorSource.auth
        : TransformationErrorSource.api;
    return TransformationException(
      source: source,
      operation: operation,
      endpoint: endpoint,
      message: responseError != null && responseError.isNotEmpty
          ? responseError
          : fallbackMessage,
      statusCode: status,
      cause: response.data,
    );
  }

  factory TransformationException.app({
    required String operation,
    required String endpoint,
    required String message,
    Object? cause,
  }) {
    return TransformationException(
      source: TransformationErrorSource.app,
      operation: operation,
      endpoint: endpoint,
      message: message,
      cause: cause,
    );
  }

  factory TransformationException.fromUnexpected({
    required Object error,
    required String operation,
    required String endpoint,
    String? fallbackMessage,
  }) {
    if (error is TransformationException) {
      return error;
    }

    if (error is SocketException || error is http.ClientException) {
      return TransformationException.app(
        operation: operation,
        endpoint: endpoint,
        message:
            fallbackMessage ??
            'Could not reach the transformation service. Check the network or server.',
        cause: error,
      );
    }

    if (error is FormatException || error is TypeError) {
      return TransformationException.app(
        operation: operation,
        endpoint: endpoint,
        message:
            fallbackMessage ??
            'The app could not read the transformation response correctly.',
        cause: error,
      );
    }

    return TransformationException.app(
      operation: operation,
      endpoint: endpoint,
      message: fallbackMessage != null
          ? '$fallbackMessage ($error)'
          : error.toString(),
      cause: error,
    );
  }
}

class TransformationService {
  // Static list to store user-created custom plans in memory
  static final List<WorkoutPlan> userPlans = [];

  static const String _browseEndpoint = 'api/v1/workouts/browse';
  static const String _categoriesEndpoint = 'api/v1/workouts/categories';
  static const String _plansBaseEndpoint = 'api/v1/plans';
  static const String _favoritesBaseEndpoint = 'api/v1/user/favorites';
  static const String _exercisesBaseEndpoint = 'api/v1/exercises';
  static const String _adminExercisesEndpoint = 'api/admin/tf/exercises';

  static Future<BrowseResponse> browseWorkouts({
    String? type,
    String? intensity,
  }) async {
    const operation = 'browse workouts';
    try {
      final response = await ApiService.get(
        _browseEndpoint,
        params: {
          if (type != null && type.trim().isNotEmpty) 'type': type.trim(),
          if (intensity != null && intensity.trim().isNotEmpty)
            'intensity': intensity.trim(),
        },
      );

      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: _browseEndpoint,
          fallbackMessage: 'Failed to load transformation workouts.',
        );
      }

      final payload = _extractMap(response.data);
      if (payload == null) {
        if (response.data is List) {
          final items = (response.data as List)
              .whereType<Map>()
              .map(
                (item) => BrowseItem.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList();
          return _buildBrowseResponse(items);
        }
        throw TransformationException.app(
          operation: operation,
          endpoint: _browseEndpoint,
          message:
              'The app expected a workout list payload but received a different response shape.',
          cause: response.data,
        );
      }

      final directItems =
          payload['items'] ?? payload['results'] ?? payload['workouts'];
      if (directItems is List) {
        return BrowseResponse.fromJson(payload);
      }

      if (payload['data'] is List) {
        final items = (payload['data'] as List)
            .whereType<Map>()
            .map((item) => BrowseItem.fromJson(Map<String, dynamic>.from(item)))
            .toList();
        return _buildBrowseResponse(items);
      }

      throw TransformationException.app(
        operation: operation,
        endpoint: _browseEndpoint,
        message:
            'The app could not find transformation items in the browse response.',
        cause: response.data,
      );
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: _browseEndpoint,
        fallbackMessage: 'Failed to load transformation workouts.',
      );
    }
  }

  static Future<WorkoutCategories> getWorkoutCategories() async {
    const operation = 'load workout categories';
    try {
      final response = await ApiService.get(_categoriesEndpoint);
      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: _categoriesEndpoint,
          fallbackMessage: 'Failed to load transformation categories.',
        );
      }

      final payload = _extractMap(response.data);
      if (payload == null) {
        throw TransformationException.app(
          operation: operation,
          endpoint: _categoriesEndpoint,
          message:
              'The app expected category data but received an unsupported response format.',
          cause: response.data,
        );
      }

      return WorkoutCategories.fromJson(payload);
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: _categoriesEndpoint,
        fallbackMessage: 'Failed to load transformation categories.',
      );
    }
  }

  static Future<WorkoutPlan> getPlanDetail(String planId) async {
    const operation = 'load workout plan';
    final trimmedPlanId = planId.trim();
    if (!_isUuid(trimmedPlanId)) {
      throw TransformationException.app(
        operation: operation,
        endpoint: _plansBaseEndpoint,
        message:
            'The app tried to open a transformation plan without a valid UUID plan id.',
        cause: planId,
      );
    }

    final endpoint = '$_plansBaseEndpoint/$trimmedPlanId';

    try {
      final response = await ApiService.get(endpoint);
      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: endpoint,
          fallbackMessage: 'Failed to load the transformation plan.',
        );
      }

      final payload = _extractMap(response.data, preferredKeys: const ['plan']);
      if (payload == null) {
        throw TransformationException.app(
          operation: operation,
          endpoint: endpoint,
          message:
              'The app expected plan details but received an unsupported response format.',
          cause: response.data,
        );
      }

      final plan = WorkoutPlan.fromJson(payload);
      return await _hydratePlanExercises(plan);
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: endpoint,
        fallbackMessage: 'Failed to load the transformation plan.',
      );
    }
  }

  static Future<List<WorkoutPlan>> getUserCustomPlans() async {
    const operation = 'load custom plans';
    const endpoint = _plansBaseEndpoint;

    try {
      final response = await ApiService.authGet(endpoint);

      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: endpoint,
          fallbackMessage: 'Failed to load custom plans.',
        );
      }

      final raw = response.data;
      List<dynamic>? rows;

      if (raw is List) {
        rows = raw;
      } else if (raw is Map && raw['plans'] is List) {
        rows = raw['plans'] as List;
      }

      if (rows == null) {
        throw TransformationException.app(
          operation: operation,
          endpoint: endpoint,
          message: 'The app expected a list of custom plans.',
          cause: raw,
        );
      }

      final plans = <WorkoutPlan>[];

      for (final item in rows) {
        if (item is! Map) continue;

        final plan = WorkoutPlan.fromJson(Map<String, dynamic>.from(item));

        plans.add(await _hydratePlanExercises(plan));
      }

      userPlans
        ..clear()
        ..addAll(plans);

      return plans;
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: endpoint,
        fallbackMessage: 'Failed to load custom plans.',
      );
    }
  }

  static Future<WorkoutPlan> saveCustomPlan(WorkoutPlan plan) async {
    const operation = 'save custom plan';

    String heroImageUri = plan.heroImageUri;

    try {
      if (heroImageUri.isNotEmpty &&
          !heroImageUri.startsWith('http://') &&
          !heroImageUri.startsWith('https://')) {
        var filePath = heroImageUri;

        if (filePath.startsWith('file://')) {
          try {
            filePath = Uri.parse(filePath).toFilePath();
          } catch (_) {
            filePath = filePath.replaceFirst('file://', '');
          }
        }

        final file = File(filePath);

        if (await file.exists()) {
          heroImageUri = await _uploadPlanPoster(file);
        }
      }

      final payload = _planPayload(plan, heroImageUri: heroImageUri);

      ApiResponse response;
      String endpoint;

      if (_isUuid(plan.id)) {
        endpoint = '$_plansBaseEndpoint/${plan.id}';

        response = await ApiService.authPut(endpoint, body: payload);

        // A locally-created plan may already carry a
        // UUID even though it has not been persisted.
        if (!response.success && response.statusCode == 404) {
          endpoint = _plansBaseEndpoint;

          response = await ApiService.authPost(endpoint, body: payload);
        }
      } else {
        endpoint = _plansBaseEndpoint;

        response = await ApiService.authPost(endpoint, body: payload);
      }

      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: endpoint,
          fallbackMessage: 'Failed to save custom plan.',
        );
      }

      final raw = response.data;

      if (raw is! Map) {
        throw TransformationException.app(
          operation: operation,
          endpoint: endpoint,
          message: 'The app expected a saved workout plan.',
          cause: raw,
        );
      }

      var savedPlan = WorkoutPlan.fromJson(Map<String, dynamic>.from(raw));

      savedPlan = await _hydratePlanExercises(savedPlan);

      final existingIndex = userPlans.indexWhere(
        (item) => item.id == savedPlan.id || item.id == plan.id,
      );

      if (existingIndex >= 0) {
        userPlans[existingIndex] = savedPlan;
      } else {
        userPlans.insert(0, savedPlan);
      }

      return savedPlan;
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: _plansBaseEndpoint,
        fallbackMessage: 'Failed to save custom plan.',
      );
    }
  }

  static Map<String, dynamic> _planPayload(
    WorkoutPlan plan, {
    required String heroImageUri,
  }) {
    final cleanPlanId = plan.id.trim();

    return <String, dynamic>{
      'id': cleanPlanId.isEmpty ? 'new' : cleanPlanId,
      'title': plan.title,
      'splitType': plan.splitType.trim().isEmpty
          ? 'CUSTOM'
          : plan.splitType.trim(),
      'heroImageUri': heroImageUri,
      'days': plan.days
          .map(
            (day) => <String, dynamic>{
              'dayNumber': day.dayNumber,
              'label': day.label,
              'muscleGroup': day.muscleGroup,
              'isRestDay': day.isRestDay,
              'exercises': day.exercises
                  .map(
                    (exercise) => <String, dynamic>{
                      'id': exercise.id,
                      'name': exercise.name,
                      'reps': exercise.reps,
                      'sets': exercise.sets,
                      'thumbnailUri': exercise.thumbnailUri,
                    },
                  )
                  .toList(),
            },
          )
          .toList(),
    };
  }

  static Future<String> _uploadPlanPoster(File file) async {
    final extension = path
        .extension(file.path)
        .replaceFirst('.', '')
        .toLowerCase();

    final MediaType mediaType;

    switch (extension) {
      case 'png':
        mediaType = MediaType('image', 'png');
        break;

      case 'webp':
        mediaType = MediaType('image', 'webp');
        break;

      case 'jpg':
      case 'jpeg':
        mediaType = MediaType('image', 'jpeg');
        break;

      default:
        throw TransformationException.app(
          operation: 'upload plan poster',
          endpoint: '$_plansBaseEndpoint/image',
          message: 'Plan posters must be JPEG, PNG, or WebP.',
        );
    }

    var response = await _sendPlanImage(file, mediaType);

    if (response.statusCode == 401) {
      final refreshed = await ApiService.refreshAccessToken();

      if (refreshed) {
        response = await _sendPlanImage(file, mediaType);
      }
    }

    final decoded = _decodeMultipartBody(response.body);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TransformationException(
        source: response.statusCode == 401 || response.statusCode == 403
            ? TransformationErrorSource.auth
            : TransformationErrorSource.api,
        operation: 'upload plan poster',
        endpoint: '$_plansBaseEndpoint/image',
        message: _multipartErrorMessage(
          decoded,
          response.body,
          response.statusCode,
        ),
        statusCode: response.statusCode,
        cause: decoded,
      );
    }

    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);

      final url = (map['hero_image_uri'] ?? map['url'])?.toString() ?? '';

      if (url.isNotEmpty) {
        return url;
      }
    }

    throw TransformationException.app(
      operation: 'upload plan poster',
      endpoint: '$_plansBaseEndpoint/image',
      message: 'Plan image upload did not return a URL.',
      cause: decoded,
    );
  }

  static Future<http.Response> _sendPlanImage(
    File file,
    MediaType mediaType,
  ) async {
    final base = ApiService.defaultBaseUrl.replaceAll(RegExp(r'/$'), '');

    final endpoint = '$_plansBaseEndpoint/image'.replaceFirst(
      RegExp(r'^/'),
      '',
    );

    final uri = Uri.parse('$base/$endpoint');

    final headers = <String, String>{};

    if (ApiService.defaultApiKey.isNotEmpty) {
      headers['apikey'] = ApiService.defaultApiKey;
    }

    final token = await ApiService.accessToken;

    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }

    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(headers)
      ..files.add(
        await http.MultipartFile.fromPath(
          'file',
          file.path,
          filename: path.basename(file.path),
          contentType: mediaType,
        ),
      );

    final streamed = await request.send().timeout(const Duration(seconds: 180));

    return http.Response.fromStream(streamed);
  }

  static dynamic _decodeMultipartBody(String body) {
    if (body.trim().isEmpty) {
      return null;
    }

    try {
      return jsonDecode(body);
    } catch (_) {
      return body;
    }
  }

  static String _multipartErrorMessage(
    dynamic decoded,
    String raw,
    int statusCode,
  ) {
    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);

      final detail = map['detail']?.toString() ?? '';

      if (detail.isNotEmpty) {
        return detail;
      }

      final error = map['error'];

      if (error is String && error.isNotEmpty) {
        return error;
      }

      if (error is Map) {
        final message = error['message']?.toString() ?? '';

        if (message.isNotEmpty) {
          return message;
        }
      }
    }

    final clean = raw.trim();

    if (clean.isNotEmpty) {
      return 'Upload failed '
          '($statusCode): $clean';
    }

    return 'Upload failed '
        '($statusCode).';
  }

  static Future<void> deleteCustomPlan(String planId) async {
    const operation = 'delete custom plan';

    final cleanId = planId.trim();

    if (cleanId.isEmpty) {
      throw TransformationException.app(
        operation: operation,
        endpoint: _plansBaseEndpoint,
        message: 'The app tried to delete a custom plan without a valid id.',
      );
    }

    try {
      if (_isUuid(cleanId)) {
        final endpoint = '$_plansBaseEndpoint/$cleanId';

        final response = await ApiService.authDelete(endpoint);

        if (!response.success) {
          throw TransformationException.fromApiResponse(
            response: response,
            operation: operation,
            endpoint: endpoint,
            fallbackMessage: 'Failed to delete custom plan.',
          );
        }
      }

      userPlans.removeWhere((plan) => plan.id == cleanId);
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: '$_plansBaseEndpoint/$cleanId',
        fallbackMessage: 'Failed to delete custom plan.',
      );
    }
  }

  static Future<FavoriteToggleResult> favoriteItem(String itemId) async {
    const operation = 'toggle favorite';
    final trimmedItemId = itemId.trim();
    if (trimmedItemId.isEmpty) {
      throw TransformationException.app(
        operation: operation,
        endpoint: _favoritesBaseEndpoint,
        message:
            'The app tried to favorite an item without a valid browse item id.',
      );
    }

    final endpoint = '$_favoritesBaseEndpoint/$trimmedItemId';

    try {
      final response = await ApiService.authPost(endpoint);
      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: endpoint,
          fallbackMessage: 'Failed to update the transformation favorite.',
        );
      }

      final payload = _extractMap(response.data);
      return FavoriteToggleResult(
        isFavorite: _favoriteStateFromPayload(payload),
        message: _firstNonEmptyString([
          payload?['message'],
          payload?['status'],
          payload?['detail'],
          'Favorite updated.',
        ]),
      );
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: endpoint,
        fallbackMessage: 'Failed to update the transformation favorite.',
      );
    }
  }

  static Future<Exercise> getExerciseDetail(String exerciseId) async {
    const operation = 'load exercise detail';
    final trimmedExerciseId = exerciseId.trim();
    if (trimmedExerciseId.isEmpty) {
      throw TransformationException.app(
        operation: operation,
        endpoint: _exercisesBaseEndpoint,
        message:
            'The app tried to load an exercise without a valid exercise id.',
      );
    }

    final endpoint = '$_exercisesBaseEndpoint/$trimmedExerciseId';

    try {
      final response = await ApiService.get(endpoint);
      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: endpoint,
          fallbackMessage: 'Failed to load the exercise details.',
        );
      }

      final payload = _extractMap(
        response.data,
        preferredKeys: const ['exercise'],
      );
      if (payload == null) {
        throw TransformationException.app(
          operation: operation,
          endpoint: endpoint,
          message:
              'The app expected exercise details but received an unsupported response format.',
          cause: response.data,
        );
      }

      return Exercise.fromJson(payload);
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: endpoint,
        fallbackMessage: 'Failed to load the exercise details.',
      );
    }
  }

  static Future<List<Exercise>> getAllExercises({
    String? muscleGroup,
    int page = 1,
    int limit = 100,
  }) async {
    const operation = 'load exercises';
    final safePage = page < 1 ? 1 : page;
    final safeLimit = limit < 1 ? 1 : (limit > 100 ? 100 : limit);

    try {
      final params = <String, String>{
        if (muscleGroup != null && muscleGroup.trim().isNotEmpty)
          'muscle_group': muscleGroup.trim(),
        'page': safePage.toString(),
        'limit': safeLimit.toString(),
      };

      var response = await ApiService.authGet(
        _adminExercisesEndpoint,
        params: params,
      );
      if (!response.success &&
          (response.statusCode == 401 || response.statusCode == 403)) {
        final publicResponse = await ApiService.get(
          _exercisesBaseEndpoint,
          params: params,
        );
        if (publicResponse.success) {
          response = publicResponse;
        }
      }

      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: _adminExercisesEndpoint,
          fallbackMessage: 'Failed to load exercises.',
        );
      }

      final listPayload = _extractList(
        response.data,
        preferredKeys: const ['exercises', 'items', 'data', 'results'],
      );
      if (listPayload == null) {
        throw TransformationException.app(
          operation: operation,
          endpoint: _adminExercisesEndpoint,
          message:
              'The app expected an exercises list but received an unsupported response format.',
          cause: response.data,
        );
      }

      final seen = <String>{};
      return listPayload
          .whereType<Map>()
          .map((item) => Exercise.fromJson(Map<String, dynamic>.from(item)))
          .where((exercise) {
            final id = exercise.id.trim().toLowerCase();
            final name = exercise.name.trim().toLowerCase();
            if (id.isEmpty && name.isEmpty) {
              return false;
            }
            return seen.add('${id}_$name');
          })
          .toList();
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: _adminExercisesEndpoint,
        fallbackMessage: 'Failed to load exercises.',
      );
    }
  }

  static Future<List<Exercise>> getExercisesFromPublicWorkouts({
    String? type,
    String? intensity,
  }) async {
    const operation = 'load public exercises';
    try {
      final browseResponse = await browseWorkouts(
        type: type,
        intensity: intensity,
      );

      final browseItems = <BrowseItem>[
        if (browseResponse.featuredItem != null) browseResponse.featuredItem!,
        ...browseResponse.items,
      ];
      final planIds = <String>{
        for (final item in browseItems) ...item.detailPlanIdCandidates,
      }.where((id) => id.trim().isNotEmpty).toList();

      if (planIds.isEmpty) {
        return const [];
      }

      final plans = await Future.wait(
        planIds.map((planId) async {
          try {
            return await getPlanDetail(planId);
          } catch (_) {
            return null;
          }
        }),
      );

      final seen = <String>{};
      final exercises = <Exercise>[];

      for (final plan in plans.whereType<WorkoutPlan>()) {
        for (final day in plan.days) {
          for (final exercise in day.exercises) {
            final dedupeKey = _exerciseDedupeKey(exercise);
            if (dedupeKey.isEmpty || !seen.add(dedupeKey)) {
              continue;
            }
            exercises.add(exercise);
          }
        }
      }

      return exercises;
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: _browseEndpoint,
        fallbackMessage: 'Failed to load exercises.',
      );
    }
  }

  static Future<Exercise> createAdminExercise(
    Map<String, dynamic> payload,
  ) async {
    const operation = 'create admin exercise';
    try {
      final response = await ApiService.authPost(
        _adminExercisesEndpoint,
        body: payload,
      );
      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: _adminExercisesEndpoint,
          fallbackMessage: 'Failed to create exercise.',
        );
      }

      final map = _extractMap(
        response.data,
        preferredKeys: const ['exercise', 'item', 'data'],
      );
      if (map == null) {
        throw TransformationException.app(
          operation: operation,
          endpoint: _adminExercisesEndpoint,
          message:
              'The app expected an exercise object in the create response.',
          cause: response.data,
        );
      }

      return Exercise.fromJson(map);
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: _adminExercisesEndpoint,
        fallbackMessage: 'Failed to create exercise.',
      );
    }
  }

  static Future<List<Exercise>> bulkCreateAdminExercises(
    List<Map<String, dynamic>> payload,
  ) async {
    const operation = 'bulk create admin exercises';
    const endpoint = '$_adminExercisesEndpoint/bulk';
    try {
      final response = await ApiService.authPost(
        endpoint,
        body: {'exercises': payload},
      );
      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: endpoint,
          fallbackMessage: 'Failed to bulk create exercises.',
        );
      }

      final listPayload = _extractList(
        response.data,
        preferredKeys: const ['exercises', 'items', 'data', 'results'],
      );
      if (listPayload == null) {
        throw TransformationException.app(
          operation: operation,
          endpoint: endpoint,
          message: 'The app expected an exercises list from bulk create.',
          cause: response.data,
        );
      }

      return listPayload
          .whereType<Map>()
          .map((item) => Exercise.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: endpoint,
        fallbackMessage: 'Failed to bulk create exercises.',
      );
    }
  }

  static Future<Exercise> updateAdminExercise(
    String exerciseId,
    Map<String, dynamic> payload,
  ) async {
    const operation = 'update admin exercise';
    final trimmedExerciseId = exerciseId.trim();
    if (trimmedExerciseId.isEmpty) {
      throw TransformationException.app(
        operation: operation,
        endpoint: _adminExercisesEndpoint,
        message: 'The app tried to update an exercise without a valid id.',
      );
    }

    final endpoint = '$_adminExercisesEndpoint/$trimmedExerciseId';
    try {
      final response = await ApiService.authPut(endpoint, body: payload);
      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: endpoint,
          fallbackMessage: 'Failed to update exercise.',
        );
      }

      final map = _extractMap(
        response.data,
        preferredKeys: const ['exercise', 'item', 'data'],
      );
      if (map == null) {
        throw TransformationException.app(
          operation: operation,
          endpoint: endpoint,
          message:
              'The app expected an exercise object in the update response.',
          cause: response.data,
        );
      }

      return Exercise.fromJson(map);
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: endpoint,
        fallbackMessage: 'Failed to update exercise.',
      );
    }
  }

  static Future<void> deleteAdminExercise(String exerciseId) async {
    const operation = 'delete admin exercise';
    final trimmedExerciseId = exerciseId.trim();
    if (trimmedExerciseId.isEmpty) {
      throw TransformationException.app(
        operation: operation,
        endpoint: _adminExercisesEndpoint,
        message: 'The app tried to delete an exercise without a valid id.',
      );
    }

    final endpoint = '$_adminExercisesEndpoint/$trimmedExerciseId';
    try {
      final response = await ApiService.authDelete(endpoint);
      if (!response.success) {
        throw TransformationException.fromApiResponse(
          response: response,
          operation: operation,
          endpoint: endpoint,
          fallbackMessage: 'Failed to delete exercise.',
        );
      }
    } catch (error) {
      throw TransformationException.fromUnexpected(
        error: error,
        operation: operation,
        endpoint: endpoint,
        fallbackMessage: 'Failed to delete exercise.',
      );
    }
  }

  static BrowseResponse _buildBrowseResponse(List<BrowseItem> items) {
    BrowseItem? featuredItem;
    final remaining = <BrowseItem>[];

    for (final item in items) {
      if (featuredItem == null && item.isFeatured) {
        featuredItem = item;
        continue;
      }
      remaining.add(item);
    }

    return BrowseResponse(featuredItem: featuredItem, items: remaining);
  }

  static Map<String, dynamic>? _extractMap(
    dynamic data, {
    List<String> preferredKeys = const [],
  }) {
    if (data is Map<String, dynamic>) {
      for (final key in preferredKeys) {
        final nested = data[key];
        if (nested is Map) {
          return Map<String, dynamic>.from(nested);
        }
      }

      for (final key in const ['data', 'result', 'payload']) {
        final nested = data[key];
        if (nested is Map) {
          return Map<String, dynamic>.from(nested);
        }
      }

      return data;
    }

    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }

    return null;
  }

  static List<dynamic>? _extractList(
    dynamic data, {
    List<String> preferredKeys = const [],
  }) {
    if (data is List) {
      return data;
    }

    if (data is Map<String, dynamic>) {
      for (final key in preferredKeys) {
        final nested = data[key];
        if (nested is List) {
          return nested;
        }
        if (nested is Map<String, dynamic>) {
          final nestedList = _extractList(nested, preferredKeys: preferredKeys);
          if (nestedList != null) {
            return nestedList;
          }
        }
        if (nested is Map) {
          final nestedList = _extractList(
            Map<String, dynamic>.from(nested),
            preferredKeys: preferredKeys,
          );
          if (nestedList != null) {
            return nestedList;
          }
        }
      }

      for (final key in const ['data', 'payload', 'result']) {
        final nested = data[key];
        if (nested is List) {
          return nested;
        }
        if (nested is Map<String, dynamic>) {
          final nestedList = _extractList(nested, preferredKeys: preferredKeys);
          if (nestedList != null) {
            return nestedList;
          }
        }
        if (nested is Map) {
          final nestedList = _extractList(
            Map<String, dynamic>.from(nested),
            preferredKeys: preferredKeys,
          );
          if (nestedList != null) {
            return nestedList;
          }
        }
      }
    }

    if (data is Map) {
      return _extractList(
        Map<String, dynamic>.from(data),
        preferredKeys: preferredKeys,
      );
    }

    return null;
  }

  static String _firstNonEmptyString(List<dynamic> values) {
    for (final value in values) {
      final text = value?.toString().trim() ?? '';
      if (text.isNotEmpty) {
        return text;
      }
    }
    return '';
  }

  static String _exerciseDedupeKey(Exercise exercise) {
    final id = exercise.id.trim().toLowerCase();
    if (id.isNotEmpty) {
      return 'id:$id';
    }

    final name = exercise.name.trim().toLowerCase();
    if (name.isNotEmpty) {
      return 'name:$name';
    }

    return '';
  }

  static bool? _favoriteStateFromPayload(Map<String, dynamic>? payload) {
    if (payload == null) {
      return null;
    }

    final explicitState =
        payload['is_favorite'] ??
        payload['isFavorite'] ??
        payload['favorited'] ??
        payload['favorite'];
    if (explicitState != null) {
      return _asBool(explicitState);
    }

    final statusText = _firstNonEmptyString([
      payload['status'],
      payload['message'],
      payload['detail'],
    ]).toLowerCase();
    if (statusText.contains('unfavorite') ||
        statusText.contains('removed from favorite')) {
      return false;
    }
    if (statusText.contains('favorite') || statusText.contains('saved')) {
      return true;
    }

    return null;
  }

  static bool? _asBool(dynamic value) {
    if (value is bool) {
      return value;
    }

    final normalized = value?.toString().trim().toLowerCase();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    if (normalized == 'true' || normalized == '1' || normalized == 'yes') {
      return true;
    }
    if (normalized == 'false' || normalized == '0' || normalized == 'no') {
      return false;
    }

    return null;
  }

  static bool _isUuid(String value) {
    return RegExp(
      r'^[0-9a-fA-F]{8}-'
      r'[0-9a-fA-F]{4}-'
      r'[0-9a-fA-F]{4}-'
      r'[89abAB][0-9a-fA-F]{3}-'
      r'[0-9a-fA-F]{12}$',
    ).hasMatch(value);
  }

  static Future<WorkoutPlan> _hydratePlanExercises(WorkoutPlan plan) async {
    final missingDetailIds = plan.days
        .expand((day) => day.exercises)
        .where(_needsExerciseDetail)
        .map((exercise) => exercise.id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    if (missingDetailIds.isEmpty) {
      return plan;
    }

    final detailEntries = await Future.wait(
      missingDetailIds.map((id) async {
        try {
          return MapEntry<String, Exercise?>(id, await getExerciseDetail(id));
        } catch (_) {
          return MapEntry<String, Exercise?>(id, null);
        }
      }),
    );

    final detailMap = <String, Exercise>{
      for (final entry in detailEntries)
        if (entry.value != null) entry.key: entry.value!,
    };

    if (detailMap.isEmpty) {
      return plan;
    }

    return plan.copyWith(
      days: plan.days
          .map(
            (day) => day.copyWith(
              exercises: day.exercises.map((exercise) {
                final detail = detailMap[exercise.id.trim()];
                if (detail == null) {
                  return exercise;
                }
                return detail.copyWith(
                  id: exercise.id.isEmpty ? detail.id : exercise.id,
                  reps: exercise.reps > 0 ? exercise.reps : detail.reps,
                  sets: exercise.sets > 0 ? exercise.sets : detail.sets,
                );
              }).toList(),
            ),
          )
          .toList(),
    );
  }

  static bool _needsExerciseDetail(Exercise exercise) {
    final hasId = exercise.id.trim().isNotEmpty;
    if (!hasId) {
      return false;
    }

    // Plan payloads already include reps/sets/title/thumbnail for rendering.
    // Only fetch detail when core identity/media fields are missing.
    return exercise.name.trim().isEmpty || exercise.thumbnailUri.trim().isEmpty;
  }
}

class FavoriteToggleResult {
  final bool? isFavorite;
  final String message;

  const FavoriteToggleResult({required this.isFavorite, required this.message});
}
