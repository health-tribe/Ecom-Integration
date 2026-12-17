import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/community_draft.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_slide_route.dart';
import 'package:health_tribe_app/features/community/presentation/screens/tribe/tribes_list_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_step2.dart';

class CommunityStep1 extends StatefulWidget {
  final CommunityDraft? draft;

  const CommunityStep1({super.key, this.draft});

  @override
  State<CommunityStep1> createState() => CommunityStep1State();
}

class CommunityStep1State extends State<CommunityStep1> {
  static const double _kMinSwipeVelocity = 250;

  bool _isTabTransitioning = false;
  late final CommunityDraft _draft;
  late final TextEditingController _nameController;
  late final TextEditingController _descController;
  late final Set<String> _selectedTags;

  final List<String> _allTags = const [
    'Fitness',
    'Nutrition',
    'Mental Health',
    'Wellness',
    'Sleep Hygiene',
    'Yoga',
    'Meditation',
    'Running',
    'Strength Training',
    'Weight Loss',
  ];

  @override
  void initState() {
    super.initState();
    _draft = widget.draft ?? CommunityDraft();
    _nameController = TextEditingController(text: _draft.name);
    _descController = TextEditingController(text: _draft.description);
    _selectedTags = {..._draft.tags};
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  void _goNext() {
    _draft.name = _nameController.text.trim();
    _draft.description = _descController.text.trim();
    _draft.tags = _selectedTags.toList();

    final errors = _draft.validateForCreate();
    if (errors.isNotEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errors.first)));
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => CommunityStep2(draft: _draft)),
    );
  }

  Future<void> _openTribes() async {
    if (_isTabTransitioning) return;
    _isTabTransitioning = true;
    FocusScope.of(context).unfocus();
    try {
      await Navigator.pushReplacement(
        context,
        buildCommunitySlideRoute(
          const TribesListPage(),
          direction: CommunitySlideDirection.fromLeft,
        ),
      );
    } finally {
      _isTabTransitioning = false;
    }
  }

  void _handleHorizontalSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity > _kMinSwipeVelocity) {
      _openTribes();
    }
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
              'Step 1 of 6',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
            ),
          ],
        ),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: _handleHorizontalSwipe,
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 12),
                      _buildStepProgress(1, 6),
                      const SizedBox(height: 28),
                      Center(
                        child: CircleAvatar(
                          radius: 40,
                          backgroundColor: const Color(0xFF2196F3),
                          child: const Icon(
                            Icons.people_outline,
                            color: Colors.white,
                            size: 36,
                          ),
                        ),
                      ),
                      const SizedBox(height: 28),
                      const Text(
                        'Community Name',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _nameController,
                        maxLength: 100,
                        onChanged: (_) => setState(() {}),
                        decoration: _inputDecoration('e.g. Morning Runners'),
                      ),
                      Text(
                        '${_nameController.text.length}/100 Characters',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade500,
                        ),
                      ),
                      const SizedBox(height: 24),
                      const Text(
                        'Description',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _descController,
                        maxLength: 2000,
                        maxLines: 4,
                        onChanged: (_) => setState(() {}),
                        decoration: _inputDecoration(
                          'Tell people what this community is about',
                        ),
                      ),
                      Text(
                        '${_descController.text.length}/2000 Characters',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade500,
                        ),
                      ),
                      const SizedBox(height: 24),
                      const Text(
                        'Popular Tags',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: _allTags.map((tag) {
                          final selected = _selectedTags.contains(tag);
                          return GestureDetector(
                            onTap: () {
                              setState(() {
                                if (selected) {
                                  _selectedTags.remove(tag);
                                } else {
                                  _selectedTags.add(tag);
                                }
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? const Color(0xFF34A853)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: selected
                                      ? const Color(0xFF34A853)
                                      : Colors.grey.shade300,
                                ),
                              ),
                              child: Text(
                                tag,
                                style: TextStyle(
                                  color: selected
                                      ? Colors.white
                                      : Colors.black87,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 30),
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
      ),
    );
  }

  InputDecoration _inputDecoration(String hintText) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(color: Colors.grey.shade400),
      counterText: '',
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      focusedBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: Color(0xFF2196F3)),
      ),
    );
  }

  Widget _buildStepProgress(int current, int total) {
    return Row(
      children: List.generate(total, (i) {
        final isCompleted = i < current;
        return Expanded(
          child: Container(
            height: 5,
            margin: EdgeInsets.only(right: i < total - 1 ? 6 : 0),
            decoration: BoxDecoration(
              color: isCompleted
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
