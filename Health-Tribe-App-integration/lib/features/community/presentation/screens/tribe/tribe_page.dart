import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_slide_route.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_step1.dart';
import 'package:health_tribe_app/features/community/presentation/screens/tribe/my_tribe_list_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/tribe/tribes_list_page.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';

class TribePage extends StatefulWidget {
  const TribePage({super.key});

  @override
  State<TribePage> createState() => _TribePageState();
}

class _TribePageState extends State<TribePage> {
  bool _loading = true;
  bool _hasMyTribes = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadTribeAvailability();
  }

  Future<void> _loadTribeAvailability() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final tribes = await Future.wait([
        TribeService.getMyTribes(type: MyTribesFilter.owned),
        TribeService.getMyTribes(type: MyTribesFilter.joined),
      ]);
      if (!mounted) return;

      setState(() {
        _hasMyTribes = tribes.any((items) => items.isNotEmpty);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return _buildScaffold(
        const Center(child: CircularProgressIndicator()),
      );
    }

    if (_hasMyTribes) {
      return const MyTribeListPage();
    }

    return _buildScaffold(
      _error != null ? _buildErrorState() : _buildEmptyState(context),
    );
  }

  Widget _buildScaffold(Widget body) {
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
        title: const Text(
          'Community',
          style: TextStyle(
            color: Colors.black,
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: SafeArea(child: body),
    );
  }

  Widget _buildErrorState() {
    return ApiErrorState(onRetry: _loadTribeAvailability);
  }

  Widget _buildEmptyState(BuildContext context) {
    return Column(
      children: [
        const Spacer(flex: 2),
        Icon(
          Icons.info_outline,
          size: 36,
          color: const Color(0xFF2196F3).withOpacity(0.6),
        ),
        const SizedBox(height: 14),
        Text(
          "You haven't joined a tribe yet",
          style: TextStyle(
            fontSize: 18,
            color: Colors.grey.shade400,
            fontWeight: FontWeight.w400,
          ),
        ),
        SizedBox(
          width: double.infinity,
          child: SvgPicture.asset(
            'assets/images/community.svg',
            height: 300,
            fit: BoxFit.fitWidth,
          ),
        ),
        const Spacer(flex: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(
            children: [
              SizedBox(
                width: double.infinity,
                height: 54,
                child: OutlinedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      buildCommunitySlideRoute(
                        const CommunityStep1(),
                        direction: CommunitySlideDirection.fromRight,
                      ),
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF34A853),
                    backgroundColor: Colors.white,
                    side: const BorderSide(
                      color: Color(0xFF34A853),
                      width: 1.4,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add, size: 22, color: Color(0xFF34A853)),
                      SizedBox(width: 8),
                      Text(
                        'Create',
                        style: TextStyle(
                          color: Color(0xFF34A853),
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      buildCommunitySlideRoute(
                        const TribesListPage(),
                        direction: CommunitySlideDirection.fromRight,
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF34A853),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    'Join Now',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
