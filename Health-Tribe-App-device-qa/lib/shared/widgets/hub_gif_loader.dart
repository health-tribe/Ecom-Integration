import 'package:flutter/material.dart';

class HubGifLoader extends StatelessWidget {
  static const String assetPath = 'assets/animations/man_cycling.gif';

  final String? message;
  final double width;

  const HubGifLoader({
    super.key,
    this.message,
    this.width = 220,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            assetPath,
            width: width,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          ),
          if (message != null) ...[
            const SizedBox(height: 12),
            Text(
              message!,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.black54,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}
