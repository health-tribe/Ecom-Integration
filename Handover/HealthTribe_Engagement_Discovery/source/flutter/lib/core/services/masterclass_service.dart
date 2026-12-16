import '../models/masterclass_model.dart';
import 'api_service.dart';

class MasterclassService {
  static const _basePath = 'api/masterclass';

  static Future<List<MasterclassHubItem>> loadHubItems({
    required bool isLoggedIn,
  }) async {
    final listResponse = await ApiService.get('$_basePath/list');
    if (!listResponse.success) {
      throw listResponse.error ?? 'Failed to load masterclasses.';
    }

    final baseItems =
        _extractList(
              listResponse.data,
              preferredKeys: const [
                'masterclasses',
                'items',
                'results',
                'data',
              ],
            )
            .whereType<Map>()
            .map(
              (item) =>
                  MasterclassHubItem.fromJson(Map<String, dynamic>.from(item)),
            )
            .where((item) => item.id.isNotEmpty)
            .toList();

    if (!isLoggedIn || baseItems.isEmpty) {
      return baseItems;
    }

    final accessIds = await _loadAccessIds();
    final mergedById = <String, MasterclassHubItem>{
      for (final item in baseItems)
        item.id: item.copyWith(hasAccess: accessIds.contains(item.id)),
    };

    final accessibleIds = mergedById.values
        .where((item) => item.hasAccess)
        .map((item) => item.id)
        .toList();

    if (accessibleIds.isNotEmpty) {
      final progressById = await _loadProgressSummaries(accessibleIds);
      for (final entry in progressById.entries) {
        final existing = mergedById[entry.key];
        if (existing == null) continue;
        mergedById[entry.key] = existing.copyWith(progress: entry.value);
      }
    }

    return baseItems.map((item) => mergedById[item.id] ?? item).toList();
  }

  static Future<Map<String, dynamic>> loadModuleContent(String moduleId) async {
    final response = await ApiService.authGet('$_basePath/module/$moduleId');
    if (!response.success) {
      throw response.error ?? 'Failed to load module.';
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw 'Module response was invalid.';
    }

    return payload;
  }

  static Future<Set<String>> _loadAccessIds() async {
    final response = await ApiService.authGet('$_basePath/access');
    if (!response.success) {
      // Keep the hub usable even if access fetch fails.
      if (response.statusCode == 401 || response.statusCode == 403) {
        return <String>{};
      }
      return <String>{};
    }

    final rows = _extractList(
      response.data,
      preferredKeys: const [
        'access',
        'items',
        'data',
        'masterclass_ids',
        'ids',
      ],
    );
    final ids = <String>{};
    for (final row in rows) {
      String id = '';
      if (row is String) {
        id = row.trim();
      } else if (row is Map) {
        final map = Map<String, dynamic>.from(row);
        id = _firstNonEmptyString([
          map['masterclass_id'],
          map['masterclassId'],
          map['id'],
        ]);
      }
      if (id.isNotEmpty) {
        ids.add(id);
      }
    }
    return ids;
  }

  static Future<Map<String, MasterclassProgressSummary>> _loadProgressSummaries(
    List<String> masterclassIds,
  ) async {
    final responses = await Future.wait(
      masterclassIds.map(
        (id) => ApiService.authGet('$_basePath/progress-summary/$id'),
      ),
    );

    final summaries = <String, MasterclassProgressSummary>{};
    for (var i = 0; i < responses.length; i++) {
      final response = responses[i];
      if (!response.success) continue;
      final payload = _extractMap(response.data);
      if (payload == null) continue;
      summaries[masterclassIds[i]] = MasterclassProgressSummary.fromJson(
        payload,
      );
    }
    return summaries;
  }

  static List<dynamic> _extractList(
    dynamic data, {
    required List<String> preferredKeys,
  }) {
    if (data is List) return data;
    if (data is Map<String, dynamic>) {
      for (final key in preferredKeys) {
        final nested = data[key];
        if (nested is List) return nested;
        final fromNestedMap = _extractList(
          nested,
          preferredKeys: preferredKeys,
        );
        if (fromNestedMap.isNotEmpty) return fromNestedMap;
      }
      for (final key in const ['data', 'payload', 'result']) {
        final nested = data[key];
        if (nested is List) return nested;
        final fromNestedMap = _extractList(
          nested,
          preferredKeys: preferredKeys,
        );
        if (fromNestedMap.isNotEmpty) return fromNestedMap;
      }
    }
    if (data is Map) {
      return _extractList(
        Map<String, dynamic>.from(data),
        preferredKeys: preferredKeys,
      );
    }
    return const [];
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      for (final key in const ['data', 'payload', 'result', 'summary']) {
        final nested = data[key];
        if (nested is Map) {
          return Map<String, dynamic>.from(nested);
        }
      }
      return data;
    }
    if (data is Map) {
      return _extractMap(Map<String, dynamic>.from(data));
    }
    return null;
  }

  static String _firstNonEmptyString(List<dynamic> values) {
    for (final value in values) {
      if (value == null) continue;
      final normalized = value.toString().trim();
      if (normalized.isNotEmpty) return normalized;
    }
    return '';
  }
}
