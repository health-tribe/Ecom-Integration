import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
 
/// Thin, testable wrapper over the platform keystore.
/// iOS  -> Apple Keychain (kSecClass GenericPassword)
/// Android -> EncryptedSharedPreferences (AES-256 GCM)
class SecureStore {
  SecureStore(this._s);
  final FlutterSecureStorage _s;

  /// Global static singleton instance for static context access.
  static final SecureStore instance = SecureStore(const FlutterSecureStorage());
 
  static const _iosOpts = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    synchronizable: false,              // never leaves the device
    accountName: 'app.healthtribe',
  );

  static const _iosUnlockedOpts = IOSOptions(
    accessibility: KeychainAccessibility.unlocked_this_device,
    synchronizable: false,              // never leaves the device
    accountName: 'app.healthtribe',
  );
 
  static const _androidOpts = AndroidOptions(
    encryptedSharedPreferences: true,
    resetOnError: true,
  );

  IOSOptions _getIosOpts(String key) {
    if (key == 'ht.encryption_key') {
      return _iosUnlockedOpts;
    }
    return _iosOpts;
  }
 
  Future<String?> read(String key) =>
      _s.read(key: key, iOptions: _getIosOpts(key), aOptions: _androidOpts);
 
  Future<void> write(String key, String value) =>
      _s.write(key: key, value: value, iOptions: _getIosOpts(key), aOptions: _androidOpts);
 
  Future<void> delete(String key) =>
      _s.delete(key: key, iOptions: _getIosOpts(key), aOptions: _androidOpts);
 
  Future<void> wipe() => _s.deleteAll(iOptions: _iosOpts, aOptions: _androidOpts);
}
 
final secureStoreProvider = Provider<SecureStore>((ref) {
  return SecureStore.instance;
});
