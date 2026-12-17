import 'package:flutter/foundation.dart';

enum BoardApiMutation {
  saveBoard,
  uploadBackground,
  createMemory,
  editMemory,
  reorderMemories,
  deleteMemory,
}

extension BoardApiMutationDetails on BoardApiMutation {
  String get actionLabel {
    switch (this) {
      case BoardApiMutation.saveBoard:
        return 'save board updates';
      case BoardApiMutation.uploadBackground:
        return 'upload a board background';
      case BoardApiMutation.createMemory:
        return 'add a board memory';
      case BoardApiMutation.editMemory:
        return 'edit a board memory';
      case BoardApiMutation.reorderMemories:
        return 'reorder board memories';
      case BoardApiMutation.deleteMemory:
        return 'delete a board memory';
    }
  }
}

class BoardApiPermissionDeniedException implements Exception {
  final BoardApiMutation mutation;

  BoardApiPermissionDeniedException(this.mutation);

  @override
  String toString() {
    return 'Board API write call blocked. Permission denied for '
        '${mutation.actionLabel}.';
  }
}

typedef BoardApiPermissionResolver =
    Future<bool> Function(BoardApiMutation mutation);

class BoardApiOrchestrator extends ChangeNotifier {
  bool _isWriteUnlocked = false;
  DateTime? _writeUnlockedAt;

  bool get isWriteUnlocked => _isWriteUnlocked;
  DateTime? get writeUnlockedAt => _writeUnlockedAt;

  void lockWrites() {
    if (!_isWriteUnlocked) return;
    _isWriteUnlocked = false;
    _writeUnlockedAt = null;
    notifyListeners();
  }

  Future<T> runWrite<T>({
    required BoardApiMutation mutation,
    required BoardApiPermissionResolver permissionResolver,
    required Future<T> Function() action,
  }) async {
    if (!_isWriteUnlocked) {
      final allowed = await permissionResolver(mutation);
      if (!allowed) {
        throw BoardApiPermissionDeniedException(mutation);
      }
      _isWriteUnlocked = true;
      _writeUnlockedAt = DateTime.now();
      notifyListeners();
    }

    return action();
  }
}
