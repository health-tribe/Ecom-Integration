import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

class _TrackedArtifact {
  _TrackedArtifact({
    required this.filePath,
    required this.accountId,
    required this.sessionEpoch,
    required this.createdAt,
  });

  final String filePath;
  final String accountId;
  final int sessionEpoch;
  final DateTime createdAt;
}

/// Manages bounded, session-scoped temporary analysis artifacts.
///
/// Original customer-selected evidence files are NEVER modified or deleted.
/// Only temporary preprocessed copies created for OCR/barcode resizing are
/// tracked, overwritten before unlinking, and purged on session change/dispose.
class TempArtifactManager {
  TempArtifactManager({
    Directory? rootDirectory,
    this.ttl = const Duration(minutes: 10),
    this.maxRetainedArtifacts = 12,
  }) : _rootDirectory = rootDirectory;

  final Directory? _rootDirectory;
  final Duration ttl;
  final int maxRetainedArtifacts;
  final List<_TrackedArtifact> _tracked = [];
  int _counter = 0;

  Future<Directory> _ensureRootDir() async {
    if (_rootDirectory != null) {
      if (!await _rootDirectory.exists()) {
        await _rootDirectory.create(recursive: true);
      }
      return _rootDirectory;
    }
    final dir = Directory(
      p.join(Directory.systemTemp.path, 'healthtribe_care_intel_tmp'),
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Writes bounded bytes into an isolated temporary file tied to [accountId]
  /// and [sessionEpoch]. Caller must call [deleteArtifact] in `finally`.
  Future<File> writeTempBytes({
    required Uint8List bytes,
    required String extension,
    required String accountId,
    required int sessionEpoch,
  }) async {
    await purgeExpired();
    final root = await _ensureRootDir();
    final safeExt = extension.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
    final suffix = safeExt.isEmpty ? 'bin' : safeExt;
    _counter += 1;
    final filename =
        'ht_care_${sessionEpoch}_${DateTime.now().microsecondsSinceEpoch}_$_counter.$suffix';
    final file = File(p.join(root.path, filename));
    await file.writeAsBytes(bytes, flush: true);
    _tracked.add(
      _TrackedArtifact(
        filePath: file.path,
        accountId: accountId,
        sessionEpoch: sessionEpoch,
        createdAt: DateTime.now().toUtc(),
      ),
    );
    while (_tracked.length > maxRetainedArtifacts) {
      final oldest = _tracked.removeAt(0);
      await _secureUnlink(oldest.filePath);
    }
    return file;
  }

  int get activeArtifactCount => _tracked.length;

  Future<void> deleteArtifact(String filePath) async {
    _tracked.removeWhere((a) => a.filePath == filePath);
    await _secureUnlink(filePath);
  }

  Future<void> purgeExpired() async {
    final now = DateTime.now().toUtc();
    final expired = _tracked
        .where((a) => now.difference(a.createdAt) >= ttl)
        .toList(growable: false);
    for (final item in expired) {
      _tracked.remove(item);
      await _secureUnlink(item.filePath);
    }
  }

  Future<void> purgeForSession({String? accountId, int? sessionEpoch}) async {
    final matching = _tracked
        .where((a) {
          if (accountId != null && a.accountId != accountId) return false;
          if (sessionEpoch != null && a.sessionEpoch != sessionEpoch) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
    for (final item in matching) {
      _tracked.remove(item);
      await _secureUnlink(item.filePath);
    }
  }

  Future<void> purgeAll() async {
    final all = List<_TrackedArtifact>.from(_tracked);
    _tracked.clear();
    for (final item in all) {
      await _secureUnlink(item.filePath);
    }
  }

  Future<void> _secureUnlink(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return;
      final len = await file.length();
      if (len > 0 && len <= 4 * 1024 * 1024) {
        await file.writeAsBytes(Uint8List(len), flush: true);
      }
      await file.delete();
    } catch (_) {
      // Best-effort cleanup; never throw during disposal/logout.
    }
  }
}
