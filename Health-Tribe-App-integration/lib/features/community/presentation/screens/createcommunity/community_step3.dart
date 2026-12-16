import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/community_draft.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_step4.dart';

class CommunityStep3 extends StatefulWidget {
  final CommunityDraft draft;

  const CommunityStep3({super.key, required this.draft});

  @override
  State<CommunityStep3> createState() => CommunityStep3State();
}

class CommunityStep3State extends State<CommunityStep3> {
  late PrivacyType _selected;

  final _options = const [
    _PrivacyOption(
      type: PrivacyType.public,
      title: 'Public',
      description: 'Anyone can find and join this community without approval.',
      icon: Icons.public,
      iconColor: Color(0xFF34A853),
    ),
    _PrivacyOption(
      type: PrivacyType.private,
      title: 'Private',
      description:
          'People can find the community, but they must request access.',
      icon: Icons.group_outlined,
      iconColor: Color(0xFF2196F3),
    ),
    _PrivacyOption(
      type: PrivacyType.inviteOnly,
      title: 'Invite Only',
      description: 'Only invited members can join this community.',
      icon: Icons.lock_outline,
      iconColor: Color(0xFFFFA726),
    ),
  ];

  @override
  void initState() {
    super.initState();
    _selected = widget.draft.privacy;
  }

  void _goNext() {
    widget.draft.privacy = _selected;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CommunityStep4(draft: widget.draft),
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
              'Step 3 of 6',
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
                    _buildStepProgress(3, 6),
                    const SizedBox(height: 20),
                    Text(
                      'Choose who can join and find your community.',
                      style: TextStyle(
                        fontSize: 15,
                        color: Colors.grey.shade600,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 24),
                    ..._options.map((opt) {
                      final isSelected = _selected == opt.type;
                      return GestureDetector(
                        onTap: () => setState(() => _selected = opt.type),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isSelected
                                  ? const Color(0xFF34A853)
                                  : Colors.grey.shade200,
                              width: isSelected ? 2.5 : 1,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: opt.iconColor.withOpacity(0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  opt.icon,
                                  color: opt.iconColor,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      opt.title,
                                      style: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.black87,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      opt.description,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: Colors.grey.shade500,
                                        height: 1.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected)
                                const Icon(
                                  Icons.check,
                                  color: Color(0xFF34A853),
                                  size: 24,
                                ),
                            ],
                          ),
                        ),
                      );
                    }),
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

class _PrivacyOption {
  final PrivacyType type;
  final String title;
  final String description;
  final IconData icon;
  final Color iconColor;

  const _PrivacyOption({
    required this.type,
    required this.title,
    required this.description,
    required this.icon,
    required this.iconColor,
  });
}
