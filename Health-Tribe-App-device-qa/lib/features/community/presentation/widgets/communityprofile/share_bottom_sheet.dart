import 'package:flutter/material.dart';

class ShareBottomSheet extends StatelessWidget {
  const ShareBottomSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      height: 120,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: const [
          Icon(Icons.g_mobiledata, size: 40),
          Icon(Icons.facebook, size: 40),
          Icon(Icons.camera_alt, size: 40),
          Icon(Icons.link, size: 40),
          Icon(Icons.share, size: 40),
        ],
      ),
    );
  }
}
