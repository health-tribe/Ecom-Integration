import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:health_tribe_app/core/models/masterclass_model.dart';
import 'package:health_tribe_app/core/services/masterclass_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import '../../../shared/widgets/api_error_state.dart';
import '../../../shared/widgets/hub_gif_loader.dart';
import 'masterclass_detail_screen.dart';

class MasterHubScreen extends ConsumerStatefulWidget {
  const MasterHubScreen({super.key});

  @override
  ConsumerState<MasterHubScreen> createState() => _MasterHubScreenState();
}

class _MasterHubScreenState extends ConsumerState<MasterHubScreen> {
  List<MasterclassHubItem> _masterclasses = [];
  bool _loading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final auth = ref.read(authProvider);
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    try {
      final items = await MasterclassService.loadHubItems(
        isLoggedIn: auth.isLoggedIn,
      );

      if (!mounted) return;
      setState(() {
        _masterclasses = items;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _masterclasses = [];
        _errorMessage = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Learning Hub'), centerTitle: true),
      body: _loading
          ? const HubGifLoader(message: 'Loading Learning Hub...')
          : SafeArea(
              top: false,
              child: RefreshIndicator(
                onRefresh: _load,
                child: _buildBody(auth.isLoggedIn),
              ),
            ),
    );
  }

  Widget _buildBody(bool isLoggedIn) {
    final bottomPadding = 24 + MediaQuery.viewPaddingOf(context).bottom;

    if (_errorMessage != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: bottomPadding),
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.72,
            child: ApiErrorState(
              message: ApiErrorState.defaultMessage,
              onRetry: _load,
            ),
          ),
        ],
      );
    }

    if (_masterclasses.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(24, 24, 24, bottomPadding),
        children: const [
          SizedBox(height: 120),
          Icon(
            Icons.play_lesson_outlined,
            size: 48,
            color: AppColors.textMuted,
          ),
          SizedBox(height: 12),
          Text(
            'No masterclasses available right now.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ],
      );
    }

    return GridView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(20, 20, 20, bottomPadding),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
        childAspectRatio: 0.62,
      ),
      itemCount: _masterclasses.length,
      itemBuilder: (_, i) {
        final mc = _masterclasses[i];
        return _MasterclassCard(
          masterclass: mc,
          isLoggedIn: isLoggedIn,
          onTap: () {
            if (mc.id.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Masterclass ID is missing.')),
              );
              return;
            }

            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => MasterclassDetailScreen(masterclassId: mc.id),
              ),
            );
          },
        );
      },
    );
  }
}

Widget _buildImage(String url) {
  if (url.toLowerCase().endsWith('.svg')) {
    return SvgPicture.network(
      url,
      fit: BoxFit.cover,
      width: double.infinity,
      placeholderBuilder: (_) => Container(color: Colors.grey.shade300),
    );
  }

  return CachedNetworkImage(
    imageUrl: url,
    fit: BoxFit.cover,
    width: double.infinity,
    errorWidget: (_, __, ___) => const Icon(Icons.broken_image),
  );
}

class _MasterclassCard extends StatelessWidget {
  final MasterclassHubItem masterclass;
  final bool isLoggedIn;
  final VoidCallback onTap;

  const _MasterclassCard({
    required this.masterclass,
    required this.isLoggedIn,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final imageUrl = masterclass.thumbnailUrl;
    final hasAccess = masterclass.hasAccess;
    final progress = masterclass.progress;
    final showProgress = hasAccess && progress != null && progress.total > 0;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.border,
            width: 0.5,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withOpacity(0.04),
              blurRadius: 12,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 10,
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    child: imageUrl.isNotEmpty
                        ? _buildImage(imageUrl)
                        : Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  AppColors.primary,
                                  AppColors.primaryGlow,
                                ],
                              ),
                            ),
                            child: const Center(
                              child: Icon(
                                Icons.play_circle_outline,
                                size: 32,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                  ),
                  if (showProgress)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.45),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${progress.percentage}%',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  if (hasAccess)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.success.withOpacity(0.85),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.check,
                          color: Colors.white,
                          size: 14,
                        ),
                      ),
                    ),
                  if (!hasAccess && !isLoggedIn)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.lock_outline,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      masterclass.title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (masterclass.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        masterclass.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                    const Spacer(),
                    Row(
                      children: [
                        if (showProgress)
                          Text(
                            '${progress.completed}/${progress.total} modules',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                            ),
                          )
                        else if (masterclass.moduleCount > 0)
                          Text(
                            '${masterclass.moduleCount} modules',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        const Spacer(),
                        Text(
                          hasAccess ? 'Continue ->' : 'Preview',
                          style: TextStyle(
                            fontSize: 12,
                            color: hasAccess
                                ? AppColors.primary
                                : AppColors.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    if (!hasAccess && !isLoggedIn)
                      const Text(
                        'Login to unlock',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
