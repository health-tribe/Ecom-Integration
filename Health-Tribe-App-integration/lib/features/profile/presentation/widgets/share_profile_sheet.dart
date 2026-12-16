import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/services/share_link_service.dart';

class ShareProfileSheet extends StatefulWidget {
  final String userName;
  final String avatarUrl;

  const ShareProfileSheet({
    super.key,
    required this.userName,
    required this.avatarUrl,
  });

  @override
  State<ShareProfileSheet> createState() => _ShareProfileSheetState();
}

class _ShareProfileSheetState extends State<ShareProfileSheet> {
  bool _isCopied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _copyLink() {
    final profileUrl = ShareLinkService.profileUrl(widget.userName);
    Clipboard.setData(ClipboardData(text: profileUrl));
    
    setState(() {
      _isCopied = true;
    });

    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() {
          _isCopied = false;
        });
      }
    });
  }

  void _shareProfile() {
    Navigator.of(context).maybePop();
    ShareLinkService.shareProfile(username: widget.userName);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Row with Title and Close X Button
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SizedBox(width: 32), // Balance the close button
              Expanded(
                child: Center(
                  child: Text(
                    'Share profile',
                    style: GoogleFonts.inter(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF202020),
                    ),
                  ),
                ),
              ),
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: Colors.grey[100],
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close,
                    color: Colors.black54,
                    size: 18,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Large Portrait Preview Card
          Container(
            height: 320,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(32),
              color: const Color(0xFFF2F2F2),
            ),
            clipBehavior: Clip.antiAlias,
            child: widget.avatarUrl.trim().isNotEmpty
                ? AuthenticatedCachedImage(
                    imageUrl: widget.avatarUrl,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => _buildAvatarFallback(),
                  )
                : _buildAvatarFallback(),
          ),
          const SizedBox(height: 20),

          // User Name Title
          Text(
            widget.userName,
            style: GoogleFonts.inter(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF202020),
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 32),

          // Action Buttons Row (Copy Link & Share)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Copy Link / Copied button
              GestureDetector(
                onTap: _copyLink,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: _isCopied
                            ? const Color(0xFF1DB954) // Solid Green
                            : const Color(0xFFE8F5E9), // Light Green
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        _isCopied ? Icons.check : Icons.link,
                        color: _isCopied ? Colors.white : const Color(0xFF1DB954),
                        size: 24,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _isCopied ? 'Copied' : 'Copy link',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: _isCopied ? const Color(0xFF1DB954) : Colors.grey[600],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 48),

              // Share button
              GestureDetector(
                onTap: _shareProfile,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: Colors.grey[200],
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.ios_share,
                        color: Colors.black87,
                        size: 24,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Share',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Colors.grey[600],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAvatarFallback() {
    final initials = widget.userName.trim().isEmpty
        ? 'NL'
        : widget.userName
            .trim()
            .split(RegExp(r'\s+'))
            .where((part) => part.isNotEmpty)
            .take(2)
            .map((part) => part[0].toUpperCase())
            .join();

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFE9E6E0), Color(0xFFDCD7CC)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Text(
          initials,
          style: GoogleFonts.inter(
            fontSize: 64,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF585858),
          ),
        ),
      ),
    );
  }
}
