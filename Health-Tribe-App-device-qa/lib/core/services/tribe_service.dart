import 'dart:io';
import 'dart:convert';

import 'package:image_picker/image_picker.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../models/tribe_model.dart';
import 'app_permission_service.dart';
import 'api_service.dart';
import 'package:health_tribe_app/features/auth/domain/onboarding_routing_snapshot.dart';

enum MyTribesFilter { owned, joined }

class TribeJoinException implements Exception {
  final String message;
  final String? code;
  final String? currentTribeId;
  final String? currentTribeName;
  final int? statusCode;

  const TribeJoinException({
    required this.message,
    this.code,
    this.currentTribeId,
    this.currentTribeName,
    this.statusCode,
  });

  bool get isAlreadyInAnotherHealthTribe =>
      code == 'ALREADY_IN_ANOTHER_HEALTH_TRIBE';

  bool get isAlreadyInThisTribe {
    final lower = message.toLowerCase();
    return (lower.contains('already a member of this tribe') ||
            lower.contains('already a member')) &&
        !isAlreadyInAnotherHealthTribe;
  }

  @override
  String toString() => message;
}

class TribeValidationResult {
  final bool isValid;
  final List<String> errors;

  const TribeValidationResult({required this.isValid, this.errors = const []});

  factory TribeValidationResult.fromJson(Map<String, dynamic> json) {
    return TribeValidationResult(
      isValid: json['valid'] == true,
      errors: (json['errors'] as List<dynamic>? ?? const [])
          .map((item) => item.toString())
          .toList(),
    );
  }
}

class TribeService {
  static const _baseUrl = ApiConstants.tribeBaseUrl;
  static const _tribeImageBucket = ApiConstants.mediaBucket;
  static final _imagePicker = ImagePicker();

  static Future<List<Tribe>> listTribes({
    String? search,
    int page = 1,
    int limit = 10,
  }) async {
    final res = await ApiService.get(
      'api/tribes',
      baseUrl: _baseUrl,
      params: {
        'page': '$page',
        'limit': '$limit',
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
    if (!res.success) throw res.error ?? 'Failed to fetch tribes';

    final raw = res.data is List ? res.data as List : const [];
    return raw
        .map((item) => Tribe.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  static Future<List<Tribe>> getMyTribes({MyTribesFilter? type}) async {
    final res = await ApiService.authGet(
      'api/tribes/me',
      baseUrl: _baseUrl,
      params: {if (type != null) 'type': type.name},
    );
    if (!res.success) {
      if (_isAuthFailure(res)) return const [];
      throw res.error ?? 'Failed to fetch my tribes';
    }

    final raw = res.data is List ? res.data as List : const [];
    final role = type == MyTribesFilter.owned ? MemberRole.owner : null;
    final status = type == MyTribesFilter.owned
        ? MemberStatus.owner
        : MemberStatus.joined;

    return raw.map((item) {
      final tribe = Tribe.fromJson(item as Map<String, dynamic>);
      return tribe.copyWith(
        membership:
            tribe.membership ??
            TribeMembership(role: role ?? MemberRole.member, status: status),
      );
    }).toList();
  }

  static Future<Tribe> getTribeDetail(String tribeId) async {
    final res = await ApiService.get('api/tribes/$tribeId', baseUrl: _baseUrl);
    if (!res.success) throw res.error ?? 'Tribe not found';
    return Tribe.fromJson(res.data as Map<String, dynamic>);
  }

  static Future<MemberStatus> getTribeStatus(String tribeId) async {
    final res = await ApiService.authGet(
      'api/tribes/$tribeId/status',
      baseUrl: _baseUrl,
    );
    if (!res.success) throw res.error ?? 'Failed to fetch tribe status';
    final data = res.data as Map<String, dynamic>;
    return memberStatusFromString(data['status']?.toString());
  }

  static Future<TribeMembership?> getCurrentMembership(String tribeId) async {
    final status = await getTribeStatus(tribeId);
    if (status == MemberStatus.none || status == MemberStatus.unknown) {
      return null;
    }

    MemberRole role = status == MemberStatus.owner
        ? MemberRole.owner
        : MemberRole.member;
    final currentUserId = await ApiService.userId;

    if (currentUserId != null && currentUserId.isNotEmpty) {
      try {
        final members = await getMembers(tribeId);
        final currentMember = members
            .where((m) => m.userId == currentUserId)
            .firstOrNull;
        if (currentMember != null) {
          role = currentMember.role;
          return TribeMembership(role: role, status: currentMember.status);
        }
      } catch (_) {
        // Fallback to the dedicated status endpoint when members lookup fails.
      }
    }

    return TribeMembership(role: role, status: status);
  }

  static Future<Tribe> getTribeDetailWithMembership(String tribeId) async {
    final tribe = await getTribeDetail(tribeId);
    final currentUserId = await ApiService.userId;
    if (currentUserId == null || currentUserId.isEmpty) {
      return tribe;
    }

    final membership = await getCurrentMembership(tribeId);
    return tribe.copyWith(
      membership: membership,
      clearMembership: membership == null,
    );
  }

  static Future<TribeValidationResult> validateTribe({
    required String name,
    required String description,
  }) async {
    final res = await ApiService.post(
      'api/tribes/validate',
      baseUrl: _baseUrl,
      body: {'name': name, 'description': description},
    );
    if (!res.success) throw res.error ?? 'Failed to validate tribe';
    return TribeValidationResult.fromJson(res.data as Map<String, dynamic>);
  }

  static Future<bool> isTribeNameTaken(
    String name, {
    String? excludeTribeId,
    int maxPages = 5,
    int pageSize = 50,
  }) async {
    final normalizedName = _normalizeTribeName(name);
    if (normalizedName.isEmpty) return false;

    final searchTerms = <String>{name.trim(), normalizedName}
      ..removeWhere((term) => term.isEmpty);

    for (final term in searchTerms) {
      var page = 1;
      while (page <= maxPages) {
        final tribes = await listTribes(
          search: term,
          page: page,
          limit: pageSize,
        );

        final hasMatch = tribes.any((tribe) {
          if (excludeTribeId != null && tribe.id == excludeTribeId) {
            return false;
          }
          return _normalizeTribeName(tribe.name) == normalizedName;
        });

        if (hasMatch) return true;
        if (tribes.length < pageSize) break;
        page += 1;
      }
    }

    return false;
  }

  static Future<Tribe> createTribe(Map<String, dynamic> data) async {
    final res = await ApiService.authPost(
      'api/tribes/',
      baseUrl: _baseUrl,
      body: data,
    );
    if (!res.success) throw res.error ?? 'Failed to create tribe';
    return Tribe.fromJson(res.data as Map<String, dynamic>).copyWith(
      membership: const TribeMembership(
        role: MemberRole.owner,
        status: MemberStatus.owner,
      ),
    );
  }

  static Future<Tribe> updateTribe(
    String tribeId,
    Map<String, dynamic> data,
  ) async {
    final res = await ApiService.authPatch(
      'api/tribes/$tribeId',
      baseUrl: _baseUrl,
      body: data,
    );
    if (!res.success) throw res.error ?? 'Failed to update tribe';
    return Tribe.fromJson(res.data as Map<String, dynamic>);
  }

  static Future<File?> pickImage({
    bool isCover = true,
    ImageSource source = ImageSource.gallery,
  }) async {
    if (source == ImageSource.camera &&
        !await AppPermissionService.requestCamera()) {
      return null;
    }

    if (source == ImageSource.gallery &&
        !await AppPermissionService.requestGalleryImages()) {
      return null;
    }

    final picked = await _imagePicker.pickImage(
      source: source,
      // Preserve original resolution/quality so saved community images
      // keep the full source image.
    );
    return picked == null ? null : File(picked.path);
  }

  static Future<String> uploadTribeImage({
    required File file,
    required String tribeId,
    required bool isCover,
  }) async {
    final accessToken = await ApiService.accessToken;
    if (accessToken == null || accessToken.isEmpty) {
      throw 'Please sign in again before uploading tribe images.';
    }

    final extension = _normalizedFileExtension(file.path);
    final contentType = _contentTypeForExtension(extension);
    final kind = isCover ? 'cover' : 'avatar';

    Future<http.Response> sendUpload(String token) async {
      final uri = Uri.parse(
        '${ApiConstants.tribeBaseUrl}/api/tribes/$tribeId/image',
      );

      final request = http.MultipartRequest('POST', uri)
        ..headers['Authorization'] = 'Bearer $token'
        ..fields['kind'] = kind
        ..files.add(
          await http.MultipartFile.fromPath(
            'file',
            file.path,
            contentType: MediaType.parse(contentType),
          ),
        );

      final streamed = await request.send();
      return http.Response.fromStream(streamed);
    }

    var response = await sendUpload(accessToken);

    if (response.statusCode == 401) {
      final refreshed = await ApiService.refreshAccessToken();
      if (refreshed) {
        final retryToken = await ApiService.accessToken;
        if (retryToken != null && retryToken.isNotEmpty) {
          response = await sendUpload(retryToken);
        }
      }
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'Failed to upload tribe image';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['detail'] != null) {
          message = decoded['detail'].toString();
        }
      } catch (_) {}

      throw '$message (${response.statusCode})';
    }

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        final url = decoded['url']?.toString() ?? '';
        if (url.isNotEmpty) {
          return url;
        }
      }
    } catch (_) {}

    throw 'Image upload succeeded but the server did not return a URL.';
  }

  static Future<Tribe> updateTribeProfile({
    required String tribeId,
    required String name,
    required String description,
    String? coverImageUrl,
    String? avatarImageUrl,
  }) async {
    final requiresImagePersistenceCheck =
        coverImageUrl != null || avatarImageUrl != null;
    final payloads = _buildUpdatePayloadVariants(
      name: name,
      description: description,
      coverImageUrl: coverImageUrl,
      avatarImageUrl: avatarImageUrl,
    );

    String? lastError;
    for (final body in payloads) {
      final res = await ApiService.authPatch(
        'api/tribes/$tribeId',
        baseUrl: _baseUrl,
        body: body,
      );

      if (res.success) {
        if (requiresImagePersistenceCheck) {
          final refreshed = await _fetchUpdatedTribe(
            tribeId,
            fallbackData: res.data,
          );
          if (_didPersistImageUpdates(
            refreshed,
            coverImageUrl: coverImageUrl,
            avatarImageUrl: avatarImageUrl,
          )) {
            return refreshed;
          }
          lastError =
              'Community details were saved, but image fields were ignored by the server.';
          continue;
        }

        final map = _extractTribeMap(res.data);
        if (map != null) {
          return Tribe.fromJson(map);
        }
        return getTribeDetailWithMembership(tribeId);
      }

      lastError = res.error;
      if (res.statusCode != 404 && res.statusCode != 422) {
        break;
      }
    }

    throw lastError ?? 'Failed to update tribe';
  }

  static Future<Tribe> saveTribeProfileChanges({
    required String tribeId,
    required String name,
    required String description,
    File? coverImageFile,
    File? avatarImageFile,
  }) async {
    String? coverImageUrl;
    String? avatarImageUrl;

    if (coverImageFile != null) {
      try {
        coverImageUrl = await uploadTribeImage(
          file: coverImageFile,
          tribeId: tribeId,
          isCover: true,
        );
      } catch (error) {
        throw 'Cover image upload failed: $error';
      }
    }

    if (avatarImageFile != null) {
      try {
        avatarImageUrl = await uploadTribeImage(
          file: avatarImageFile,
          tribeId: tribeId,
          isCover: false,
        );
      } catch (error) {
        throw 'Profile image upload failed: $error';
      }
    }

    return updateTribeProfile(
      tribeId: tribeId,
      name: name,
      description: description,
      coverImageUrl: coverImageUrl,
      avatarImageUrl: avatarImageUrl,
    );
  }

  static Future<void> deleteTribe(String tribeId) async {
    final res = await ApiService.authDelete(
      'api/tribes/$tribeId',
      baseUrl: _baseUrl,
    );
    if (!res.success) throw res.error ?? 'Failed to delete tribe';
  }

  static Future<MemberStatus> joinTribe(String tribeId) async {
    final res = await ApiService.authPost(
      'api/tribes/$tribeId/join',
      baseUrl: _baseUrl,
    );
    if (!res.success) {
      if (res.data is Map<String, dynamic> &&
          res.data['error'] is Map<String, dynamic>) {
        final err = res.data['error'] as Map<String, dynamic>;
        throw TribeJoinException(
          message: err['message']?.toString() ??
              res.error ??
              'Failed to join tribe',
          code: err['code']?.toString(),
          currentTribeId: err['current_tribe_id']?.toString(),
          currentTribeName: err['current_tribe_name']?.toString(),
          statusCode: res.statusCode,
        );
      }
      throw TribeJoinException(
        message: res.error ?? 'Failed to join tribe',
        statusCode: res.statusCode,
      );
    }
    final data = res.data is Map<String, dynamic>
        ? res.data as Map<String, dynamic>
        : <String, dynamic>{};
    await OnboardingSnapshotStore.instance.clearForAccount(
      await ApiService.userId,
    );
    return memberStatusFromString(data['status']?.toString());
  }

  static Future<void> leaveTribe(String tribeId) async {
    final res = await ApiService.authDelete(
      'api/tribes/$tribeId/leave',
      baseUrl: _baseUrl,
    );
    if (!res.success) throw res.error ?? 'Failed to leave tribe';
    await OnboardingSnapshotStore.instance.clearForAccount(
      await ApiService.userId,
    );
  }

  static Future<List<MemberInfo>> getMembers(String tribeId) async {
    final res = await ApiService.get(
      'api/tribes/$tribeId/members',
      baseUrl: _baseUrl,
    );
    if (!res.success) throw res.error ?? 'Failed to fetch members';

    final raw = res.data is List ? res.data as List : const [];
    return raw
        .map((item) => MemberInfo.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  static Future<void> inviteMembers(
    String tribeId,
    List<String> userIds,
  ) async {
    final sanitizedIds = userIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    if (sanitizedIds.isEmpty) return;

    final res = await ApiService.authPost(
      'api/tribes/$tribeId/invites',
      baseUrl: _baseUrl,
      body: {'userIds': sanitizedIds},
    );
    if (!res.success) throw res.error ?? 'Failed to invite members';
  }

  static Future<void> updateMemberRole(
    String tribeId,
    String targetUserId,
    MemberRole role,
  ) async {
    final res = await ApiService.authPatch(
      'api/tribes/$tribeId/members/$targetUserId/role',
      baseUrl: _baseUrl,
      body: {'role': memberRoleToApi(role)},
    );
    if (!res.success) throw res.error ?? 'Failed to update member role';
  }

  static Future<void> removeMember(String tribeId, String targetUserId) async {
    final res = await ApiService.authDelete(
      'api/tribes/$tribeId/members/$targetUserId',
      baseUrl: _baseUrl,
    );
    if (!res.success) throw res.error ?? 'Failed to remove member';
  }

  static Future<List<SuggestedUser>> getUserSuggestions() async {
    final currentUserId = (await ApiService.userId)?.trim();
    final isAuthenticated = currentUserId != null && currentUserId.isNotEmpty;

    // Fetch backend API suggestions with strict timeout

    Future<List<Map<String, dynamic>>> apiSuggestionsFuture() async {
      try {
        ApiResponse resolved;
        if (isAuthenticated) {
          resolved = await ApiService.authGet(
            'api/users/suggestions',
            baseUrl: _baseUrl,
          ).timeout(const Duration(seconds: 3));
          if (!resolved.success && resolved.statusCode == 404) {
            resolved = await ApiService.authGet(
              'api/users-v2/suggestions',
              baseUrl: _baseUrl,
            ).timeout(const Duration(seconds: 3));
          }
        } else {
          resolved = await ApiService.get(
            'api/users/suggestions',
            baseUrl: _baseUrl,
          ).timeout(const Duration(seconds: 3));
        }
        return _extractSuggestionList(resolved.data);
      } catch (_) {
        return const <Map<String, dynamic>>[];
      }
    }

    final sourceItems = await apiSuggestionsFuture();

    final seenIds = <String>{};
    final seenMobiles = <String>{};
    final suggestions = <SuggestedUser>[];

    for (final item in sourceItems) {
      final user = SuggestedUser.fromJson(item);
      if (user.id.isEmpty) continue;
      if (currentUserId != null && user.id == currentUserId) continue;

      final mobileKey = _normalizedMobileKey(user.mobileNo);
      final duplicateById = !seenIds.add(user.id);
      final duplicateByMobile =
          mobileKey.isNotEmpty && !seenMobiles.add(mobileKey);
      if (duplicateById || duplicateByMobile) continue;

      suggestions.add(user);
    }

    return suggestions;
  }

  static String _normalizedMobileKey(String? value) =>
      value?.replaceAll(RegExp(r'\D'), '') ?? '';

  static List<Map<String, dynamic>> _extractSuggestionList(dynamic data) {
    List<dynamic> list = const <dynamic>[];

    if (data is List<dynamic>) {
      list = data;
    } else if (data is Map<String, dynamic>) {
      final direct = _firstSuggestionListFromMap(data);
      if (direct != null) {
        list = direct;
      } else if (data['data'] is Map<String, dynamic>) {
        list =
            _firstSuggestionListFromMap(data['data'] as Map<String, dynamic>) ??
            const <dynamic>[];
      }
    }

    return list
        .map((item) => item is Map<String, dynamic> ? item : null)
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  static List<dynamic>? _firstSuggestionListFromMap(Map<String, dynamic> map) {
    final candidates = [
      map['data'],
      map['items'],
      map['results'],
      map['users'],
      map['suggestions'],
    ];

    for (final value in candidates) {
      if (value is List<dynamic>) return value;
    }
    return null;
  }

  static List<Map<String, dynamic>> _buildUpdatePayloadVariants({
    required String name,
    required String description,
    String? coverImageUrl,
    String? avatarImageUrl,
  }) {
    final normalizedName = name.trim();
    final normalizedDescription = description.trim();

    final variants = <Map<String, dynamic>>[
      {
        'name': normalizedName,
        'description': normalizedDescription,
        if (coverImageUrl != null) 'cover_image': coverImageUrl,
        if (avatarImageUrl != null) 'avatar_image': avatarImageUrl,
      },
      {
        'name': normalizedName,
        'description': normalizedDescription,
        if (coverImageUrl != null) 'coverImage': coverImageUrl,
        if (avatarImageUrl != null) 'avatarImage': avatarImageUrl,
      },
      {
        'name': normalizedName,
        'description': normalizedDescription,
        if (coverImageUrl != null) 'cover_image_url': coverImageUrl,
        if (avatarImageUrl != null) 'avatar_image_url': avatarImageUrl,
      },
      {
        'name': normalizedName,
        'description': normalizedDescription,
        if (coverImageUrl != null) 'coverImageUrl': coverImageUrl,
        if (avatarImageUrl != null) 'avatarUrl': avatarImageUrl,
      },
      {
        'name': normalizedName,
        'description': normalizedDescription,
        if (coverImageUrl != null) 'cover_url': coverImageUrl,
        if (avatarImageUrl != null) 'avatar_url': avatarImageUrl,
      },
      {
        'name': normalizedName,
        'description': normalizedDescription,
        if (coverImageUrl != null) 'cover': coverImageUrl,
        if (avatarImageUrl != null) 'avatar': avatarImageUrl,
      },
    ];

    final seen = <String>{};
    return variants.where((variant) => seen.add(variant.toString())).toList();
  }

  static Future<Tribe> _fetchUpdatedTribe(
    String tribeId, {
    dynamic fallbackData,
  }) async {
    try {
      return await getTribeDetailWithMembership(tribeId);
    } catch (_) {
      final fallbackMap = _extractTribeMap(fallbackData);
      if (fallbackMap != null) {
        return Tribe.fromJson(fallbackMap);
      }
      rethrow;
    }
  }

  static bool _didPersistImageUpdates(
    Tribe tribe, {
    String? coverImageUrl,
    String? avatarImageUrl,
  }) {
    final coverOk =
        coverImageUrl == null || _urlsMatch(tribe.coverImage, coverImageUrl);
    final avatarOk =
        avatarImageUrl == null || _urlsMatch(tribe.avatarImage, avatarImageUrl);
    return coverOk && avatarOk;
  }

  static bool _urlsMatch(String? serverUrl, String? expectedUrl) {
    final normalizedServer = _normalizeComparableUrl(serverUrl);
    final normalizedExpected = _normalizeComparableUrl(expectedUrl);
    if (normalizedServer.isEmpty || normalizedExpected.isEmpty) {
      return false;
    }
    final serverFileName = normalizedServer.split('/').last;
    final expectedFileName = normalizedExpected.split('/').last;
    return normalizedServer == normalizedExpected ||
        normalizedServer.endsWith(normalizedExpected) ||
        normalizedExpected.endsWith(normalizedServer) ||
        (serverFileName.isNotEmpty &&
            expectedFileName.isNotEmpty &&
            serverFileName == expectedFileName);
  }

  static String _normalizeComparableUrl(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return trimmed;

    final normalizedPath = uri.path.replaceFirst(RegExp(r'^/+'), '');
    if (normalizedPath.isEmpty) {
      return uri.toString().toLowerCase();
    }
    return normalizedPath.toLowerCase();
  }

  static Map<String, dynamic>? _extractTribeMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['tribe'] is Map<String, dynamic>) {
        return data['tribe'] as Map<String, dynamic>;
      }
      return data;
    }

    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }

    return null;
  }

  static String _normalizedFileExtension(String filePath) {
    final dotIndex = filePath.lastIndexOf('.');
    if (dotIndex == -1 || dotIndex == filePath.length - 1) {
      return 'jpg';
    }

    final extension = filePath.substring(dotIndex + 1).toLowerCase();
    return extension == 'jpeg' ? 'jpg' : extension;
  }

  static String _contentTypeForExtension(String extension) {
    switch (extension) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      default:
        return 'image/jpeg';
    }
  }

  static bool _isAuthFailure(ApiResponse response) {
    if (response.statusCode == 401 || response.statusCode == 403) {
      return true;
    }

    final error = (response.error ?? '').toLowerCase();
    return error.contains('unauthorized') ||
        error.contains('authorization') ||
        error.contains('bearer token') ||
        error.contains('forbidden') ||
        error.contains('jwt');
  }

  static String _normalizeTribeName(String value) {
    return value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
