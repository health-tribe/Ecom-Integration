import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/community_draft.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_step5.dart';

class CommunityStep4 extends StatefulWidget {
  final CommunityDraft draft;

  const CommunityStep4({super.key, required this.draft});

  @override
  State<CommunityStep4> createState() => CommunityStep4State();
}

class CommunityStep4State extends State<CommunityStep4> {
  final TextEditingController _customRuleController = TextEditingController();
  late final List<String> _guidelines;
  late final Set<int> _selected;

  @override
  void initState() {
    super.initState();
    _guidelines = [
      'Be respectful and supportive',
      'Embrace diversity and inclusion',
      'Communicate openly and honestly',
      'Foster a culture of collaboration',
      'Encourage innovation and creativity',
    ];

    if (widget.draft.guidelines.isNotEmpty) {
      for (final rule in widget.draft.guidelines) {
        if (!_guidelines.contains(rule)) {
          _guidelines.add(rule);
        }
      }
    }

    _selected = {
      for (int i = 0; i < _guidelines.length; i++)
        if (widget.draft.guidelines.contains(_guidelines[i])) i,
    };
    if (_selected.isEmpty) {
      _selected.add(0);
    }
  }

  @override
  void dispose() {
    _customRuleController.dispose();
    super.dispose();
  }

  void _addCustomRule(String value) {
    final text = value.trim();
    if (text.isEmpty) return;

    setState(() {
      _guidelines.add(text);
      _selected.add(_guidelines.length - 1);
      _customRuleController.clear();
    });
  }

  void _toggleRule(int index) {
    setState(() {
      if (_selected.contains(index)) {
        _selected.remove(index);
      } else {
        _selected.add(index);
      }
    });
  }

  Future<void> _showAddRuleDialog() async {
    _customRuleController.clear();
    final shouldAdd = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Add custom rule'),
          content: TextField(
            controller: _customRuleController,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'Write a community guideline',
            ),
            onSubmitted: (_) => Navigator.pop(context, true),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Add'),
            ),
          ],
        );
      },
    );

    if (shouldAdd == true && mounted) {
      _addCustomRule(_customRuleController.text);
    }
  }

  void _goNext() {
    widget.draft.guidelines = _selected
        .map((index) => _guidelines[index])
        .toList();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CommunityStep5(draft: widget.draft),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9F9F9),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF9F9F9),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            color: Colors.black,
            size: 20,
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Column(
          children: [
            const Text(
              'Create Community',
              style: TextStyle(
                color: Colors.black,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              'Step 4 of 6',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 10),
                    _buildStepProgress(4, 6),
                    const SizedBox(height: 16),
                    Text(
                      'Set clear guidelines to keep your community positive and '
                      'supportive (select at least 3)',
                      style: TextStyle(
                        fontSize: 13,
                        color: const Color(0xFF8A8A8A),
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ...List.generate(_guidelines.length, (i) {
                      return _buildGuidelineTile(
                        text: _guidelines[i],
                        selected: _selected.contains(i),
                        onTap: () => _toggleRule(i),
                      );
                    }),
                    const SizedBox(height: 2),
                    _DashedOutline(
                      radius: 18,
                      color: const Color(0xFFE2E2E2),
                      dashWidth: 6,
                      dashSpace: 5,
                      strokeWidth: 1.3,
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: _showAddRuleDialog,
                          child: SizedBox(
                            height: 58,
                            child: Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: const [
                                  Icon(
                                    Icons.add,
                                    color: Color(0xFF9A9A9A),
                                    size: 20,
                                  ),
                                  SizedBox(width: 10),
                                  Text(
                                    'Add custom rule',
                                    style: TextStyle(
                                      color: Color(0xFF8D8D8D),
                                      fontWeight: FontWeight.w600,
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.info_outline,
                            size: 16,
                            color: Color(0xFF4E8DF6),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${_selected.length} Rules Selected '
                              'Keep your community safe and welcoming.',
                              style: const TextStyle(
                                color: Color(0xFF4E8DF6),
                                fontWeight: FontWeight.w600,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: TextButton(
                  onPressed: _goNext,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: Colors.grey.shade200),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                  ),
                  child: const Text(
                    'Skip',
                    style: TextStyle(
                      color: Color(0xFF1E73BE),
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.underline,
                      decorationColor: Color(0xFF1E73BE),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 5),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: _goNext,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1FB35B),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    'Continue',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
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
                  ? const Color(0xFF1FB35B)
                  : const Color(0xFFE2E2E2),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildGuidelineTile({
    required String text,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: selected ? const Color(0xFFDDEAFF) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected
                    ? const Color(0xFF6EA9FF)
                    : const Color(0xFFE5E5E5),
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: selected
                        ? const Color(0xFF1677E8)
                        : const Color(0xFFF3F3F3),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    Icons.check,
                    size: 18,
                    color: selected ? Colors.white : const Color(0xFFEBEBEB),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    text,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF2C2C2C),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedOutline extends StatelessWidget {
  final Widget child;
  final double radius;
  final Color color;
  final double dashWidth;
  final double dashSpace;
  final double strokeWidth;

  const _DashedOutline({
    required this.child,
    required this.radius,
    required this.color,
    required this.dashWidth,
    required this.dashSpace,
    required this.strokeWidth,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedRectPainter(
        radius: radius,
        color: color,
        dashWidth: dashWidth,
        dashSpace: dashSpace,
        strokeWidth: strokeWidth,
      ),
      child: child,
    );
  }
}

class _DashedRectPainter extends CustomPainter {
  final double radius;
  final Color color;
  final double dashWidth;
  final double dashSpace;
  final double strokeWidth;

  const _DashedRectPainter({
    required this.radius,
    required this.color,
    required this.dashWidth,
    required this.dashSpace,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final nextDistance = distance + dashWidth > metric.length
            ? metric.length
            : distance + dashWidth;
        canvas.drawPath(metric.extractPath(distance, nextDistance), paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRectPainter oldDelegate) {
    return oldDelegate.radius != radius ||
        oldDelegate.color != color ||
        oldDelegate.dashWidth != dashWidth ||
        oldDelegate.dashSpace != dashSpace ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}
