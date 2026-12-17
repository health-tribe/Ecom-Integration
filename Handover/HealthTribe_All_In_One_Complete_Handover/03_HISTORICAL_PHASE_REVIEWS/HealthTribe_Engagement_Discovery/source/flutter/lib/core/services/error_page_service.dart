import 'package:health_tribe_app/core/models/error_page_content.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

class ErrorPageService {
  static Future<ErrorPageContent?> getRandomErrorPage() async {
    final response = await ApiService.get('api/bug-reports/error-pages/random');
    if (!response.success || response.data == null) return null;

    final data = response.data;
    final payload = data is Map<String, dynamic> ? data['data'] : data;
    if (payload is! Map<String, dynamic>) return null;

    final page = ErrorPageContent.fromJson(payload);
    return page.isUsable ? page : null;
  }
}
