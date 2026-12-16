import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:health_tribe_app/core/models/user_profile_extended_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

/// Wraps the `/api/user/*` alias routes (documented in `API.md` §
/// User (alias) API).
///
/// These endpoints share state with `/api/users-v2/*` but expose the
/// extended profile shape (DOB, age, gender, fitness fields) and a new
/// OTP-based password change flow. Per API.md guidance, **new Flutter code
/// should prefer `/api/user/*`** over the older `/api/users-v2/*` paths.
class UserAliasService {
  static const String _basePath = 'api/user';

  /// `GET /api/user/profile`
  static Future<UserProfileExtended> getProfile() async {
    final response = await ApiService.authGet('$_basePath/profile');

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to load profile.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid profile response.');
    }

    return UserProfileExtended.fromJson(payload);
  }

  /// `PUT /api/user/profile`
  ///
  /// **DO NOT** send `age` — server rejects it with 422. Use [dateOfBirth]
  /// (ISO `YYYY-MM-DD`) and read `age` back from the response.
  static Future<UserProfileExtended> updateProfile({
    String? name,
    String? dateOfBirth,
    UserGender? gender,
    String? mobileNo,
    String? avatarUrl,
  }) async {
    final body = <String, dynamic>{
      if (name != null) 'name': name,
      if (dateOfBirth != null) 'date_of_birth': dateOfBirth,
      if (gender != null && gender != UserGender.unknown)
        'gender': gender.apiValue,
      if (mobileNo != null) 'mobile_no': mobileNo,
      if (avatarUrl != null) 'avatar_url': avatarUrl,
    };

    final response = await ApiService.authPut(
      '$_basePath/profile',
      body: body,
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to update profile.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid profile response.');
    }

    return UserProfileExtended.fromJson(payload);
  }

  /// `PUT /api/user/fitness`
  ///
  /// All three fields are required by the server. [goal] must be one of
  /// `weight_loss`, `muscle_gain`, `maintenance`, `endurance`.
  static Future<UserFitnessUpdate> updateFitness({
    required double weight,
    required double height,
    required FitnessGoal goal,
  }) async {
    if (goal == FitnessGoal.unknown) {
      throw Exception(
        'Fitness goal must be weight_loss, muscle_gain, maintenance, or endurance.',
      );
    }

    final response = await ApiService.authPut(
      '$_basePath/fitness',
      body: <String, dynamic>{
        'weight': weight,
        'height': height,
        'goal': goal.apiValue,
      },
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to update fitness profile.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid fitness response.');
    }

    return UserFitnessUpdate.fromJson(payload);
  }

  /// `POST /api/user/profile/image` — multipart file upload.
  ///
  /// Server accepts `image/jpeg`, `image/png`, `image/webp` up to 5 MB.
  /// We use `http.MultipartRequest` here (rather than `ApiService.post`)
  /// because the central client only speaks JSON.
  static Future<ProfileImageUploadResult> uploadProfileImage(File file) async {
    final response = await _sendImageUpload(file);

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to upload profile image.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid image upload response.');
    }

    return ProfileImageUploadResult.fromJson(payload);
  }

  /// `DELETE /api/user/profile/image`
  static Future<void> deleteProfileImage() async {
    final response = await ApiService.authDelete('$_basePath/profile/image');

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to delete profile image.');
    }
  }

  /// `POST /api/user/changepassword/request-otp`
  ///
  /// Step 1 of the OTP-based password change flow. The server reads the
  /// caller's `mobile_no` from the profile and sends a 6-digit SMS OTP.
  static Future<PasswordChangeOtpRequest> requestPasswordChangeOtp() async {
    final response = await ApiService.authPost(
      '$_basePath/changepassword/request-otp',
    );

    if (!response.success) {
      throw Exception(
        response.error ?? 'Failed to request password change OTP.',
      );
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid OTP request response.');
    }

    return PasswordChangeOtpRequest.fromJson(payload);
  }

  /// `POST /api/user/changepassword`
  ///
  /// Step 2. Verifies [otp] and sets [newPassword]. Returns the server's
  /// confirmation message (e.g. `"Password updated"`).
  static Future<String> changePassword({
    required String otp,
    required String newPassword,
  }) async {
    final response = await ApiService.authPost(
      '$_basePath/changepassword',
      body: <String, dynamic>{
        'otp': otp,
        'new_password': newPassword,
      },
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to change password.');
    }

    final payload = _extractMap(response.data) ?? const <String, dynamic>{};
    final message = payload['message']?.toString().trim();
    return (message == null || message.isEmpty) ? 'Password updated' : message;
  }

  /// `GET /api/user/stats`
  static Future<UserFitnessStats> getStats() async {
    final response = await ApiService.authGet('$_basePath/stats');

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to load fitness stats.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid stats response.');
    }

    return UserFitnessStats.fromJson(payload);
  }

  static Future<ApiResponse> _sendImageUpload(File file) async {
    Future<ApiResponse> sendOnce() async {
      final uri = Uri.parse(
        '${ApiService.defaultBaseUrl}/$_basePath/profile/image',
      );
      final request = http.MultipartRequest('POST', uri);
      final token = await ApiService.accessToken;
      final userId = await ApiService.userId;

      if (ApiService.defaultApiKey.isNotEmpty) {
        request.headers['apikey'] = ApiService.defaultApiKey;
      }
      if (token != null && token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      if (userId != null && userId.isNotEmpty) {
        request.headers['x-user-id'] = userId;
      }

      // `MultipartFile.fromPath` auto-detects the MIME type from the file
      // extension (jpg/jpeg -> image/jpeg, png -> image/png, webp ->
      // image/webp), which matches what the server expects.
      request.files.add(await http.MultipartFile.fromPath('image', file.path));

      final streamed = await request.send();
      final rawBody = await streamed.stream.bytesToString();
      final decoded = _decodeBody(rawBody);
      final ok = streamed.statusCode >= 200 && streamed.statusCode < 300;

      return ApiResponse(
        success: ok,
        data: decoded,
        error: ok ? null : _extractError(decoded, rawBody),
        statusCode: streamed.statusCode,
      );
    }

    var response = await sendOnce();
    if (response.statusCode == 401) {
      final refreshed = await ApiService.refreshAccessToken();
      if (refreshed) {
        response = await sendOnce();
      }
    }
    return response;
  }

  static dynamic _decodeBody(String body) {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return body;
    }
  }

  static String _extractError(dynamic body, String rawBody) {
    if (body is Map<String, dynamic>) {
      final detail = body['detail'];
      if (detail is String && detail.isNotEmpty) return detail;
      final error = body['error'];
      if (error is String && error.isNotEmpty) return error;
      final message = body['message'];
      if (message is String && message.isNotEmpty) return message;
    }
    return rawBody.isNotEmpty ? rawBody : 'Unknown error';
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['result'] is Map<String, dynamic>) {
        return data['result'] as Map<String, dynamic>;
      }
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }
}
