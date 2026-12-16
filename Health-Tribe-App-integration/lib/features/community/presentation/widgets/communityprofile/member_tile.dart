import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/report_content_dialog.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/block_user_dialog.dart';

class MemberTile extends StatelessWidget {
  final String name;
  final String role;
  final bool active;
  final String? userId;

  const MemberTile({
    super.key,
    required this.name,
    required this.role,
    this.active = false,
    this.userId,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ListTile(
        leading: const CircleAvatar(),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Row(
          children: [
            if (role == "Creator") _badge("CREATOR", Colors.blue.shade100),
            if (role == "Admin") _badge("ADMIN", Colors.grey.shade200),
            if (active)
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Text(
                  "• Active Now",
                  style: TextStyle(color: Colors.green),
                ),
              ),
          ],
        ),
        trailing: PopupMenuButton<String>(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          onSelected: (value) async {
            final targetUserId = userId ?? name;
            if (value == 'report') {
              ReportContentDialog.show(
                context,
                reportedUserId: targetUserId,
                contentType: ContentReportType.userProfile,
                targetTitle: name,
              );
            } else if (value == 'block') {
              final blocked = await BlockUserDialog.show(
                context,
                userId: targetUserId,
                userName: name,
              );
              if (blocked == true && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('$name has been blocked.'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'select', child: Text("Select")),
            PopupMenuItem(value: 'remove', child: Text("Remove")),
            PopupMenuItem(value: 'admin', child: Text("Make Admin")),
            PopupMenuItem(value: 'report', child: Text("Report")),
            PopupMenuItem(
              value: 'block',
              child: Text("Block User", style: TextStyle(color: Colors.redAccent)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text, style: const TextStyle(fontSize: 12)),
    );
  }
}
