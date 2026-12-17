import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Centralized service for generating and sharing deep links.
class ShareLinkService {
  ShareLinkService._();

  static const String baseUrl = 'https://healthtribe.app';

  /// Story / Post link
  static String storyUrl(String storyId) => '$baseUrl/stories/$storyId';

  /// Challenge link
  static String challengeUrl(String challengeId) => '$baseUrl/challenges/$challengeId';

  /// User profile link
  static String profileUrl(String username) {
    final clean = username.trim().replaceAll(' ', '_');
    return '$baseUrl/user/$clean';
  }

  /// App Invite link with optional referral code
  static String inviteUrl({String? referralCode}) {
    if (referralCode != null && referralCode.trim().isNotEmpty) {
      return '$baseUrl/invite?ref=${referralCode.trim()}';
    }
    return '$baseUrl/invite';
  }

  /// Share a story/post via the native system share sheet
  static Future<ShareResult> shareStory({
    required String storyId,
    String? title,
    Rect? sharePositionOrigin,
  }) async {
    final url = storyUrl(storyId);
    final text = (title != null && title.trim().isNotEmpty)
        ? '$title\n\nCheck out this post on Health Tribe:\n$url'
        : 'Check out this post on Health Tribe:\n$url';

    return await Share.share(
      text,
      subject: 'Health Tribe Post',
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  /// Share a challenge via the native system share sheet
  static Future<ShareResult> shareChallenge({
    required String challengeId,
    String? challengeName,
    Rect? sharePositionOrigin,
  }) async {
    final url = challengeUrl(challengeId);
    final text = (challengeName != null && challengeName.trim().isNotEmpty)
        ? 'Join me in the "$challengeName" challenge on Health Tribe!\n$url'
        : 'Join me in this challenge on Health Tribe!\n$url';

    return await Share.share(
      text,
      subject: 'Health Tribe Challenge',
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  /// Share a user profile via the native system share sheet
  static Future<ShareResult> shareProfile({
    required String username,
    Rect? sharePositionOrigin,
  }) async {
    final url = profileUrl(username);
    final text = 'Connect with $username on Health Tribe!\n$url';

    return await Share.share(
      text,
      subject: '$username on Health Tribe',
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  /// Share app invite via the native system share sheet
  static Future<ShareResult> shareInvite({
    String? referralCode,
    Rect? sharePositionOrigin,
  }) async {
    final url = inviteUrl(referralCode: referralCode);
    const text = 'Join me on Health Tribe to stay fit, track nutrition, and achieve wellness goals together!';
    final fullMessage = '$text\n\n$url';

    return await Share.share(
      fullMessage,
      subject: 'Join Health Tribe',
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  /// Share directly to WhatsApp
  static Future<void> shareToWhatsApp(String url, {String? text}) async {
    final message = (text != null && text.isNotEmpty) ? '$text\n$url' : url;
    final encoded = Uri.encodeComponent(message);
    final waUri = Uri.parse('whatsapp://send?text=$encoded');
    final webWaUri = Uri.parse('https://wa.me/?text=$encoded');

    try {
      if (await canLaunchUrl(waUri)) {
        await launchUrl(waUri, mode: LaunchMode.externalApplication);
        return;
      }
      if (await canLaunchUrl(webWaUri)) {
        await launchUrl(webWaUri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {
      // Fallback to system share
    }
    await Share.share(message);
  }

  /// Share directly to Facebook Web Sharer
  static Future<void> shareToFacebook(String url) async {
    final fbUri = Uri.parse('https://www.facebook.com/sharer/sharer.php?u=${Uri.encodeComponent(url)}');
    try {
      if (await canLaunchUrl(fbUri)) {
        await launchUrl(fbUri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}
    await Share.share(url);
  }

  /// Copy link to clipboard with optional user snackbar feedback
  static Future<void> copyToClipboard(
    BuildContext context,
    String url, {
    String message = 'Link copied to clipboard!',
  }) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }
}
