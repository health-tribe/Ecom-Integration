import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/providers/moderation_refresh_provider.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';

class BlockUserDialog extends ConsumerStatefulWidget {
  final String userId;
  final String userName;
  final String? avatarUrl;

  const BlockUserDialog({
    super.key,
    required this.userId,
    required this.userName,
    this.avatarUrl,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String userId,
    required String userName,
    String? avatarUrl,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => BlockUserDialog(
        userId: userId,
        userName: userName,
        avatarUrl: avatarUrl,
      ),
    );
  }

  @override
  ConsumerState<BlockUserDialog> createState() => _BlockUserDialogState();
}

class _BlockUserDialogState extends ConsumerState<BlockUserDialog> {
  bool _isBlocking = false;
  String? _errorMessage;

  Future<void> _handleBlock() async {
    if (_isBlocking) return;

    setState(() {
      _isBlocking = true;
      _errorMessage = null;
    });

    try {
      final blockResult = await ref
          .read(blockedUsersNotifierProvider.notifier)
          .blockUser(
            userId: widget.userId,
            userName: widget.userName,
            avatarUrl: widget.avatarUrl,
            reason: 'User initiated block',
          );

      if (!mounted) return;

      if (!blockResult.success || !blockResult.isServerConfirmed) {
        setState(() {
          _isBlocking = false;
          _errorMessage = blockResult.errorMessage ?? 'Failed to block user.';
        });
        return;
      }

      // Immediately purge their content from current feed and caches
      try {
        await ref
            .read(storyProvider.notifier)
            .hideBlockedUserContent(widget.userId);
      } catch (feedErr) {
        debugPrint('[BlockUser] Feed filtering note: $feedErr');
      }

      try {
        await ref.read(moderationRelationshipRefreshProvider)(widget.userId);
      } catch (relErr) {
        debugPrint('[BlockUser] Relationship refresh note: $relErr');
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isBlocking = false;
        _errorMessage = 'An unexpected error occurred: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.redAccent.withOpacity(0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.block_rounded,
              color: Colors.redAccent,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Block ${widget.userName.isNotEmpty ? widget.userName : "User"}?',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Color(0xFF222222),
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Their posts, comments, and profile will be immediately hidden from your feed and experience. '
            'They will not be able to see your content or interact with you, and they will not be notified that you blocked them.',
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: Colors.grey.shade700,
            ),
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFEBEE),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFFCDD2)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: Colors.redAccent,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      key: const Key('block_error_text'),
                      style: const TextStyle(
                        color: Color(0xFFC62828),
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
      actions: [
        OutlinedButton(
          key: const Key('block_cancel_button'),
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: Colors.grey.shade300),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: _isBlocking
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text(
            'Cancel',
            style: TextStyle(
              color: Color(0xFF555555),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        ElevatedButton(
          key: const Key('block_confirm_button'),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFD60C18),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: _isBlocking ? null : _handleBlock,
          child: _isBlocking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text(
                  'Block',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
        ),
      ],
    );
  }
}
