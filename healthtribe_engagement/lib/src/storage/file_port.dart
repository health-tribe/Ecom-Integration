import 'dart:io';
import 'store.dart';

/// Standalone CLI/mobile sandbox only; not exported from the core barrel.
/// Single writer required. Host integration should use its existing persistence.
class FilePort implements KeyValuePort {
  final Directory directory;
  FilePort(this.directory);
  File _file(String key) {
    if (!RegExp(r'^[a-zA-Z0-9_=-]+$').hasMatch(key)) {
      throw ArgumentError('Unsafe key');
    }
    return File('${directory.path}/$key.json');
  }

  @override
  Future<String?> read(String key) async {
    final f = _file(key);
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> write(String key, String value) async {
    await directory.create(recursive: true);
    final f = _file(key);
    final temp = File('${f.path}.tmp');
    await temp.writeAsString(value, flush: true);
    await temp.rename(f.path);
  }
}
