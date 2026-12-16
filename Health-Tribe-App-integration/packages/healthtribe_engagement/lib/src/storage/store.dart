import 'dart:convert';
import 'profile.dart';

abstract interface class EngagementStore {
  Future<Profile?> load(String accountId);
  Future<void> save(Profile profile);
}

class MemoryStore implements EngagementStore {
  final Map<String, String> _data = {};
  @override
  Future<Profile?> load(String accountId) async {
    final s = _data[accountId];
    return s == null
        ? null
        : Profile.fromJson(jsonDecode(s) as Map<String, dynamic>);
  }

  @override
  Future<void> save(Profile p) async {
    _data[p.accountId] = jsonEncode(p.toJson());
  }
}

/// Host supplies an atomic, account-scoped string persistence implementation.
abstract interface class KeyValuePort {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class JsonStore implements EngagementStore {
  final KeyValuePort port;
  JsonStore(this.port);
  String key(String id) =>
      'ht_engagement_v1_${base64Url.encode(utf8.encode(id))}';
  @override
  Future<Profile?> load(String accountId) async {
    final raw = await port.read(key(accountId));
    if (raw == null) return null;
    final p = Profile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    if (p.accountId != accountId) {
      throw const FormatException('Account mismatch');
    }
    return p;
  }

  @override
  Future<void> save(Profile p) =>
      port.write(key(p.accountId), jsonEncode(p.toJson()));
}
