import 'api_service.dart';

class AuthService {
  static Future<Map<String, dynamic>> login(
    String email,
    String password,
  ) async {
    final response = await ApiService.post(
      'api/auth/login',
      body: {
        'email': email,
        'password': password,
      },
    );

    if (!response.success || response.data is! Map<String, dynamic>) {
      throw Exception(response.error ?? 'Login failed.');
    }

    return Map<String, dynamic>.from(response.data as Map);
  }
}
