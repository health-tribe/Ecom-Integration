import 'package:dio/dio.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/features/discover/domain/models/discovery_models.dart';

/// Client for Dynamic Discovery endpoints.
///
/// All endpoints return `Cache-Control: private, no-store`, so HTTP responses
/// are never cached via Hive (`useCache: false`).
class DiscoveryApiService {
  final Dio? _overrideDio;

  DiscoveryApiService({Dio? dio}) : _overrideDio = dio;

  Dio get _dio => _overrideDio ?? DioClient.instance.dio;

  static final Options _noCacheOptions = Options(
    extra: {'useCache': false},
  );

  /// `GET /api/discovery/filters`
  Future<List<DiscoveryFilter>> fetchActiveFilters() async {
    try {
      final response = await _dio.get(
        '/api/discovery/filters',
        options: _noCacheOptions,
      );
      final data = _asMap(response.data);
      final rawFilters = (data['filters'] as List<dynamic>?) ?? const [];
      return rawFilters
          .whereType<Map>()
          .map((f) => DiscoveryFilter.fromJson(Map<String, dynamic>.from(f)))
          .where((f) => f.id.isNotEmpty)
          .toList(growable: false);
    } on DioException catch (e) {
      throw _toDiscoveryException(e);
    }
  }

  /// `GET /api/discovery/filters/{filter_id}/content?page=1&limit=20`
  Future<DiscoveryContentPage> fetchFilterContent(
    String filterId, {
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final response = await _dio.get(
        '/api/discovery/filters/$filterId/content',
        queryParameters: {'page': page, 'limit': limit},
        options: _noCacheOptions,
      );
      return DiscoveryContentPage.fromJson(_asMap(response.data));
    } on DioException catch (e) {
      throw _toDiscoveryException(e);
    }
  }

  /// `GET /api/discovery/profiles/{user_id}/stories/latest`
  Future<LatestAccessibleStoryResult> fetchLatestStory(String userId) async {
    try {
      final response = await _dio.get(
        '/api/discovery/profiles/$userId/stories/latest',
        options: _noCacheOptions,
      );
      return LatestAccessibleStoryResult.fromJson(_asMap(response.data));
    } on DioException catch (e) {
      throw _toDiscoveryException(e);
    }
  }

  Map<String, dynamic> _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return const {};
  }

  DiscoveryException _toDiscoveryException(DioException error) {
    final statusCode = error.response?.statusCode;
    final body = error.response?.data;
    if (body is Map) {
      final err = body['error'];
      if (err is Map) {
        return DiscoveryException(
          statusCode: statusCode,
          code: (err['code'] ?? 'DISCOVERY_ERROR').toString(),
          message: (err['message'] ?? 'Unable to load discovery').toString(),
        );
      }
      if (body['detail'] != null) {
        return DiscoveryException(
          statusCode: statusCode,
          code: 'HTTP_ERROR',
          message: body['detail'].toString(),
        );
      }
    }
    return DiscoveryException(
      statusCode: statusCode,
      code: 'NETWORK_ERROR',
      message: error.message ?? 'Network request failed',
    );
  }
}
