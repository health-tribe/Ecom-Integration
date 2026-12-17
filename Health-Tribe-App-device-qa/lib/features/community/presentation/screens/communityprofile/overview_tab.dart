import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import '../../widgets/communityprofile/chips_widget.dart';

class OverviewTab extends StatelessWidget {
  final Tribe tribe;
  const OverviewTab({super.key, required this.tribe});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      children: [
        // ── About ──────────────────────────────────────
        const Text(
          'About',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        Text(
          tribe.description.isNotEmpty
              ? tribe.description
              : 'No description provided.',
          style: const TextStyle(
            fontSize: 14,
            height: 1.65,
            color: Color(0xFF4A4A4A),
          ),
        ),

        // ── Guidelines ─────────────────────────────────
        if (tribe.guidelines.isNotEmpty) ...[
          const SizedBox(height: 24),
          ChipsWidget(title: 'Guidelines', chips: tribe.guidelines),
        ],

        // ── Goals ──────────────────────────────────────
        if (tribe.goals.isNotEmpty) ...[
          const SizedBox(height: 24),
          const Text(
            'Goals',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: tribe.goals
                .map(
                  (g) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0EAFF),
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          goalTypeLabel(g),
                          style: const TextStyle(
                            color: Color(0xFF7B5EA7),
                            fontWeight: FontWeight.w500,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ],

        const SizedBox(height: 32),
      ],
    );
  }
}
