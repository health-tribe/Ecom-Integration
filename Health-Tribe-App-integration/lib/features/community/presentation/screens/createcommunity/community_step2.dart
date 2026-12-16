import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/community_draft.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_step3.dart';

class CommunityStep2 extends StatefulWidget {
  final CommunityDraft draft;

  const CommunityStep2({super.key, required this.draft});

  @override
  State<CommunityStep2> createState() => CommunityStep2State();
}

class CommunityStep2State extends State<CommunityStep2> {
  late final Set<GoalType> _selectedGoals;
  late ExperienceLevel _selectedExp;

  final _goals = const [
    _GoalData(
      GoalType.weightLoss,
      Icons.monitor_weight_outlined,
      Color(0xFFFFF3E0),
    ),
    _GoalData(
      GoalType.stayAccountable,
      Icons.group_outlined,
      Color(0xFFE8F5E9),
    ),
    _GoalData(
      GoalType.betterSleep,
      Icons.nightlight_outlined,
      Color(0xFFE3F2FD),
    ),
    _GoalData(GoalType.stressRelief, Icons.spa_outlined, Color(0xFFF3E5F5)),
    _GoalData(
      GoalType.muscleBuilding,
      Icons.fitness_center_outlined,
      Color(0xFFFFF8E1),
    ),
    _GoalData(GoalType.endurance, Icons.timer_outlined, Color(0xFFE0F7FA)),
  ];

  final _expLevels = const [
    ExperienceLevel.beginner,
    ExperienceLevel.intermediate,
    ExperienceLevel.advanced,
    ExperienceLevel.expert,
  ];

  @override
  void initState() {
    super.initState();
    _selectedGoals = {...widget.draft.goals};
    _selectedExp = widget.draft.experience;
  }

  void _goNext() {
    widget.draft.goals = _selectedGoals.toList();
    widget.draft.experience = _selectedExp;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CommunityStep3(draft: widget.draft),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: Colors.black, size: 20),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Column(
          children: [
            const Text(
              'Create Community',
              style: TextStyle(
                color: Colors.black,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              'Step 2 of 6',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 12),
                    _buildStepProgress(2, 6),
                    const SizedBox(height: 24),
                    const Text(
                      'Community Goals',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _buildGoalsGrid(),
                    const SizedBox(height: 30),
                    const Text(
                      'Community Experience',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ..._expLevels.map(_buildExpTile),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: _goNext,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF34A853),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    'Next',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGoalsGrid() {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.85,
      ),
      itemCount: _goals.length,
      itemBuilder: (context, index) {
        final goal = _goals[index];
        final selected = _selectedGoals.contains(goal.type);
        return GestureDetector(
          onTap: () {
            setState(() {
              if (selected) {
                _selectedGoals.remove(goal.type);
              } else {
                _selectedGoals.add(goal.type);
              }
            });
          },
          child: Container(
            decoration: BoxDecoration(
              color: goal.bgColor,
              borderRadius: BorderRadius.circular(16),
              border: selected
                  ? Border.all(color: const Color(0xFF34A853), width: 2.5)
                  : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                  child: Text(
                    goalTypeLabel(goal.type),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.black87,
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Icon(goal.icon, size: 46, color: Colors.black45),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildExpTile(ExperienceLevel level) {
    final selected = _selectedExp == level;
    return GestureDetector(
      onTap: () => setState(() => _selectedExp = level),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? const Color(0xFF34A853) : Colors.grey.shade200,
            width: selected ? 2.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                experienceLevelLabel(level),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: selected ? Colors.black87 : Colors.grey.shade600,
                ),
              ),
            ),
            if (selected)
              const Icon(Icons.check_circle, color: Color(0xFF34A853)),
          ],
        ),
      ),
    );
  }

  Widget _buildStepProgress(int current, int total) {
    return Row(
      children: List.generate(total, (i) {
        return Expanded(
          child: Container(
            height: 5,
            margin: EdgeInsets.only(right: i < total - 1 ? 6 : 0),
            decoration: BoxDecoration(
              color: i < current
                  ? const Color(0xFF34A853)
                  : Colors.grey.shade300,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        );
      }),
    );
  }
}

class _GoalData {
  final GoalType type;
  final IconData icon;
  final Color bgColor;

  const _GoalData(this.type, this.icon, this.bgColor);
}
