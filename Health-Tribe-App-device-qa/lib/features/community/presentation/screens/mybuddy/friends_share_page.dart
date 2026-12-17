import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:health_tribe_app/core/services/share_link_service.dart';

class FriendsSharePage extends StatelessWidget {
  const FriendsSharePage({super.key});

  static const String _inviteLink = 'https://healthtribe.app/invite';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.black,
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: const Text(
          'Share Invite',
          style: TextStyle(
            color: Colors.black,
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.group_add_rounded,
                  size: 78,
                  color: Color(0xFF0B6234),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Invite friends to Health Tribe',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _inviteLink,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
                ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: _ShareBottomNav(inviteLink: _inviteLink),
    );
  }
}

class _ShareBottomNav extends StatelessWidget {
  final String inviteLink;

  const _ShareBottomNav({required this.inviteLink});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Colors.grey.shade100)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _ShareNavButton(
                icon: const FaIcon(FontAwesomeIcons.whatsapp),
                color: const Color(0xFF25D366),
                label: 'WhatsApp',
                onTap: () => ShareLinkService.shareToWhatsApp(inviteLink),
              ),
              _ShareNavButton(
                icon: const FaIcon(FontAwesomeIcons.facebookF),
                color: const Color(0xFF1877F2),
                label: 'Facebook',
                onTap: () => ShareLinkService.shareToFacebook(inviteLink),
              ),
              _ShareNavButton(
                icon: const FaIcon(FontAwesomeIcons.instagram),
                color: const Color(0xFFE4405F),
                label: 'Instagram',
                onTap: () => ShareLinkService.shareInvite(),
              ),
              _ShareNavButton(
                icon: const Icon(Icons.link_rounded),
                color: const Color(0xFF111827),
                label: 'Copy link',
                onTap: () => ShareLinkService.copyToClipboard(
                  context,
                  inviteLink,
                  message: 'Invite link copied.',
                ),
              ),
              _ShareNavButton(
                icon: const Icon(Icons.ios_share_rounded),
                color: const Color(0xFF0B6234),
                label: 'Share',
                onTap: () => ShareLinkService.shareInvite(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShareNavButton extends StatelessWidget {
  final Widget icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  const _ShareNavButton({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: SizedBox(
          width: 54,
          height: 50,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconTheme(
                data: IconThemeData(color: color, size: 23),
                child: icon,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.grey.shade700,
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
