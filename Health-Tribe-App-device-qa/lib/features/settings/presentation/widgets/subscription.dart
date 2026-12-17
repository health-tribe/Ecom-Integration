import 'package:flutter/material.dart';

class SubscribeBanner extends StatelessWidget {
  final VoidCallback onTap;

  const SubscribeBanner({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(
              colors: [Color(0xFFFFEB69), Color(0xFFFFDF3F)],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFFFD94B).withOpacity(0.35),
                blurRadius: 18,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: const Row(
            children: [
              Expanded(
                child: Text(
                  'SUBSCRIBE',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF225235),
                    letterSpacing: 0.3,
                  ),
                ),
              ),
              Icon(
                Icons.workspace_premium_outlined,
                color: Color(0xFF225235),
                size: 30,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
