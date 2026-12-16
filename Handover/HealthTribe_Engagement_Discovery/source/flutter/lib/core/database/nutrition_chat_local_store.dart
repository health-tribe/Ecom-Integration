import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';

class NutritionChatLocalStore {
  const NutritionChatLocalStore._();

  static const String _activeSessionKey = 'nutrition_chat_active_session';
  static const String _conversationsListKey =
      'nutrition_chat_conversations_list';

  /// Save current active conversation ID and message list
  static Future<void> saveActiveConversation({
    required String? conversationId,
    required List<Map<String, dynamic>> messages,
  }) async {
    try {
      final serializedMessages = messages.map((m) {
        final copy = Map<String, dynamic>.from(m);
        // Do not persist transient loading states
        copy['isLoading'] = false;
        final scanResult = copy['scanResult'];
        if (scanResult is NutritionScanResult) {
          copy['scanResult'] = scanResult.toJson();
        }
        return copy;
      }).toList();

      await LocalCacheStore.writeMap(_activeSessionKey, {
        if (conversationId != null) 'conversation_id': conversationId,
        'messages': serializedMessages,
        'updated_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  /// Retrieve active conversation ID and messages
  static Future<Map<String, dynamic>?> getActiveConversation() async {
    try {
      final data = await LocalCacheStore.readMap(_activeSessionKey);
      if (data == null) return null;

      final rawMessages = data['messages'];
      final List<Map<String, dynamic>> messages = [];
      if (rawMessages is List) {
        for (final item in rawMessages) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            map['isLoading'] = false;
            final rawScan = map['scanResult'];
            if (rawScan is Map) {
              map['scanResult'] = NutritionScanResult.fromJson(
                Map<String, dynamic>.from(rawScan),
              );
            }
            messages.add(map);
          }
        }
      }

      return {
        'conversation_id': data['conversation_id']?.toString(),
        'messages': messages,
      };
    } catch (_) {
      return null;
    }
  }

  ///Clear chat cache
  static Future<void> clearAll() async {
    await LocalCacheStore.deleteByPrefix('nutrition_chat_');
  }

  /// Clear active conversation for "New Topic"
  static Future<void> clearActiveConversation() async {
    try {
      await LocalCacheStore.writeMap(_activeSessionKey, {
        'messages': <Map<String, dynamic>>[],
        'updated_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  /// Cache past conversation summaries
  static Future<void> saveConversationsList(
    List<Map<String, dynamic>> conversations,
  ) async {
    try {
      await LocalCacheStore.writeMap(_conversationsListKey, {
        'conversations': conversations,
        'updated_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  /// Read cached past conversation summaries
  static Future<List<Map<String, dynamic>>> getCachedConversationsList() async {
    try {
      final data = await LocalCacheStore.readMap(_conversationsListKey);
      if (data == null || data['conversations'] is! List) return const [];
      return List<Map<String, dynamic>>.from(
        (data['conversations'] as List).whereType<Map>(),
      );
    } catch (_) {
      return const [];
    }
  }
}
