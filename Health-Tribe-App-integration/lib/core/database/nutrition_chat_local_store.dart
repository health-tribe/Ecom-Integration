import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';

/// Account-scoped local persistence for KliK interactive nutrition chat sessions.
class NutritionChatLocalStore {
  const NutritionChatLocalStore._();

  static const String _activeSessionPrefix = 'nutrition_chat_active_session';
  static const String _conversationsListPrefix =
      'nutrition_chat_conversations_list';

  static String? _resolveAccountId(String? accountId) {
    final candidate =
        accountId?.trim() ?? KlikSessionGuard.capture().accountId?.trim();
    if (candidate == null || candidate.isEmpty) return null;
    return candidate;
  }

  static String _activeKey(String accountId) =>
      '$_activeSessionPrefix:$accountId';

  static String _listKey(String accountId) =>
      '$_conversationsListPrefix:$accountId';

  /// Save current active conversation ID and message list scoped to [accountId].
  static Future<void> saveActiveConversation({
    required String? conversationId,
    required List<Map<String, dynamic>> messages,
    String? accountId,
  }) async {
    final resolvedAccount = _resolveAccountId(accountId);
    if (resolvedAccount == null) return;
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

      await LocalCacheStore.writeMap(_activeKey(resolvedAccount), {
        'account_id': resolvedAccount,
        if (conversationId != null) 'conversation_id': conversationId,
        'messages': serializedMessages,
        'updated_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  /// Retrieve active conversation ID and messages for [accountId].
  static Future<Map<String, dynamic>?> getActiveConversation({
    String? accountId,
  }) async {
    final resolvedAccount = _resolveAccountId(accountId);
    if (resolvedAccount == null) return null;
    try {
      final data = await LocalCacheStore.readMap(_activeKey(resolvedAccount));
      if (data == null) return null;
      if (data['account_id']?.toString() != resolvedAccount) return null;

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

  /// Clear all nutrition chat caches across accounts (used on logout).
  static Future<void> clearAll() async {
    await LocalCacheStore.deleteByPrefix('nutrition_chat_');
  }

  /// Clear active conversation for "New Topic" within the active account.
  static Future<void> clearActiveConversation({String? accountId}) async {
    final resolvedAccount = _resolveAccountId(accountId);
    if (resolvedAccount == null) return;
    try {
      await LocalCacheStore.writeMap(_activeKey(resolvedAccount), {
        'account_id': resolvedAccount,
        'messages': <Map<String, dynamic>>[],
        'updated_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  /// Cache past conversation summaries scoped to [accountId].
  static Future<void> saveConversationsList(
    List<Map<String, dynamic>> conversations, {
    String? accountId,
  }) async {
    final resolvedAccount = _resolveAccountId(accountId);
    if (resolvedAccount == null) return;
    try {
      await LocalCacheStore.writeMap(_listKey(resolvedAccount), {
        'account_id': resolvedAccount,
        'conversations': conversations,
        'updated_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  /// Read cached past conversation summaries scoped to [accountId].
  static Future<List<Map<String, dynamic>>> getCachedConversationsList({
    String? accountId,
  }) async {
    final resolvedAccount = _resolveAccountId(accountId);
    if (resolvedAccount == null) return const [];
    try {
      final data = await LocalCacheStore.readMap(_listKey(resolvedAccount));
      if (data == null || data['conversations'] is! List) return const [];
      if (data['account_id']?.toString() != resolvedAccount) return const [];
      return List<Map<String, dynamic>>.from(
        (data['conversations'] as List).whereType<Map>(),
      );
    } catch (_) {
      return const [];
    }
  }
}
