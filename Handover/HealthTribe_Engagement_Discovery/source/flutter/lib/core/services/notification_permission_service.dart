import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import 'push_notification_service.dart';

class NotificationPermissionService {
  const NotificationPermissionService._();

  static Future<void> requestPermission(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final initialStatus = await PushNotificationService.getPermissionStatus();

    if (initialStatus == PushPermissionStatus.granted) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Notifications are already turned on.'),
          backgroundColor: Colors.green,
        ),
      );
      return;
    }

    final status = await PushNotificationService.requestPermission();

    if (!context.mounted) return;

    if (status == PushPermissionStatus.granted) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Notifications are turned on!'),
          backgroundColor: Colors.green,
        ),
      );
      return;
    }

    if (status == PushPermissionStatus.notConfigured) {
      final configurationIssue =
          PushNotificationService.configurationIssueMessage ??
          'Push notifications need a valid OneSignal app ID before phone popups can work.';
      messenger.showSnackBar(
        SnackBar(
          content: Text(configurationIssue),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    final osStatus = await Permission.notification.status;
    if (status == PushPermissionStatus.permanentlyDenied ||
        osStatus.isPermanentlyDenied) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Please enable notifications from device settings.'),
          backgroundColor: Colors.orange,
        ),
      );
      await openAppSettings();
      return;
    }

    messenger.showSnackBar(
      const SnackBar(
        content: Text('Notification permission denied.'),
        backgroundColor: Colors.redAccent,
      ),
    );
  }
}
