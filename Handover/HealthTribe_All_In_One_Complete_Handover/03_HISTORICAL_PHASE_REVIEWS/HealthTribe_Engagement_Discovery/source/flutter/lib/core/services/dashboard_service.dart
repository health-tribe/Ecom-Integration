import 'package:health_tribe_app/core/models/dashboard_summary_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

/// Wraps the single `GET /api/dashboard` endpoint.
///
/// This is the **fitness** dashboard available to all authenticated users —
/// it is intentionally separate from `/api/users-v2/dashboard-summary`,
/// which is the programs/appointments dashboard for paid users.
class DashboardService {
  static const String _path = 'api/dashboard';

  static Future<DashboardSummary> getSummary() async {
    final response = await ApiService.authGet(_path);

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to load dashboard.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid dashboard response.');
    }

    return DashboardSummary.fromJson(payload);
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
