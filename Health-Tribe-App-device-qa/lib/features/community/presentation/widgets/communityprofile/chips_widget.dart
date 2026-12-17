import 'package:flutter/material.dart';

class ChipsWidget extends StatelessWidget {
  final String title;
  final List<String> chips;

  const ChipsWidget({
    super.key,
    required this.title,
    required this.chips,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: chips
              .map(
                (c) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0EAFF), // lavender matching design
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Text(
                    c,
                    style: const TextStyle(
                      color: Color(0xFF7B5EA7),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}
