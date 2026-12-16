import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_svg/svg.dart';
import 'package:health_tribe_app/core/services/program_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import '../../../shared/widgets/api_error_state.dart';
import '../../../shared/widgets/hub_gif_loader.dart';
import 'program_detail_screen.dart';

class ProgramsListScreen extends ConsumerStatefulWidget {
  const ProgramsListScreen({super.key});

  @override
  ConsumerState<ProgramsListScreen> createState() => _ProgramsListScreenState();
}

class _ProgramsListScreenState extends ConsumerState<ProgramsListScreen> {
  ProgramListItem? _featuredItem;
  List<ProgramListItem> _items = [];
  Map<String, ProgramEnrollment> _enrollmentsByProgramId = {};
  Map<String, ProgramProgressSummary> _progressByProgramId = {};
  bool _loading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final auth = ref.read(authProvider);
    setState(() => _loading = true);

    try {
      final results = await ProgramService.listPrograms(
        includeUserData: auth.isLoggedIn,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _featuredItem = results.featuredItem;
        _items = results.items;
        _enrollmentsByProgramId = results.enrollmentsByProgramId;
        _progressByProgramId = results.progressByProgramId;
        _errorMessage = null;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _errorMessage = _normalizeError(e);
        });
      }
    }
  }

  String _normalizeError(Object error) {
    final text = error.toString().trim();
    if (text.toLowerCase().startsWith('exception:')) {
      return text.substring('exception:'.length).trim();
    }
    return text;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Programs Hub'), centerTitle: true),
      body: _loading
          ? const HubGifLoader(message: 'Loading Program Hub...')
          : RefreshIndicator(
              onRefresh: _load,
              child: _buildBody(),
            ),
    );
  }

  Widget _buildBody() {
    if (_errorMessage != null && _featuredItem == null && _items.isEmpty) {
      return ApiErrorState(onRetry: _load);
    }

    if (_featuredItem == null && _items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        children: [
          const SizedBox(height: 96),
          Icon(Icons.view_list_outlined, size: 42, color: Colors.grey.shade500),
          const SizedBox(height: 14),
          Text(
            _errorMessage ?? 'No programs available right now.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          Center(
            child: TextButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ),
        ],
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.all(20),
      children: [
        if (_errorMessage != null)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.warning.withOpacity(0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.warning.withOpacity(0.3)),
            ),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: AppColors.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _errorMessage!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        if (_featuredItem != null)
          _ProgramCard(
            item: _featuredItem!,
            enrollment: _enrollmentsByProgramId[_featuredItem!.id],
            progress: _progressByProgramId[_featuredItem!.id],
            isFeatured: true,
            onTap: () => _openDetail(_featuredItem!.id),
          ),
        ..._items.map(
          (item) => _ProgramCard(
            item: item,
            enrollment: _enrollmentsByProgramId[item.id],
            progress: _progressByProgramId[item.id],
            isFeatured: false,
            onTap: () => _openDetail(item.id),
          ),
        ),
      ],
    );
  }

  void _openDetail(String id) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProgramDetailScreen(programId: id)),
    );
  }
}

class _ProgramCard extends StatelessWidget {
  final ProgramListItem item;
  final ProgramEnrollment? enrollment;
  final ProgramProgressSummary? progress;
  final bool isFeatured;
  final VoidCallback onTap;

  const _ProgramCard({
    required this.item,
    required this.enrollment,
    required this.progress,
    required this.isFeatured,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final imageUrl = item.imageUrl;
    final badgeText = item.badgeText;
    final isEnrolled = enrollment?.isActive ?? false;
    final progressValue =
        (((progress?.percentage ?? 0) / 100).clamp(0.0, 1.0)).toDouble();

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.only(bottom: 20),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.border,
            width: 0.5,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withOpacity(0.06),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Media section
            AspectRatio(
              aspectRatio: 16 / 10,
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    child: _buildImage(imageUrl),
                  ),
                  // Badge
                  if (badgeText.isNotEmpty)
                    Positioned(
                      top: 12,
                      right: 12,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              badgeText,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (isEnrolled)
                    Positioned(
                      top: 12,
                      left: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.success.withOpacity(0.92),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'ENROLLED',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // Content section
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          style: Theme.of(context).textTheme.titleLarge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isFeatured)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'FEATURED',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.displaySubtitle,
                    style: Theme.of(context).textTheme.bodyMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (isEnrolled) ...[
                    const SizedBox(height: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.insights_rounded,
                              size: 14,
                              color: Colors.grey.shade600,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              progress == null
                                  ? 'Progress not available yet'
                                  : '${progress!.completed}/${progress!.total} sessions completed',
                              style: TextStyle(
                                color: Colors.grey.shade700,
                                fontSize: 12,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '${progress?.percentage ?? 0}%',
                              style: const TextStyle(
                                color: AppColors.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: progressValue,
                            minHeight: 6,
                            backgroundColor: Colors.grey.shade200,
                            valueColor: const AlwaysStoppedAnimation(
                              AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        Icons.currency_rupee_rounded,
                        size: 16,
                        color: Colors.grey.shade500,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _priceLabel(item.price, item.gstPercent),
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(width: 16),
                      if (item.createdAt != null) ...[
                        Icon(
                          Icons.calendar_today_outlined,
                          size: 14,
                          color: Colors.grey.shade500,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${item.createdAt!.day.toString().padLeft(2, '0')}/'
                          '${item.createdAt!.month.toString().padLeft(2, '0')}/'
                          '${item.createdAt!.year}',
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 12,
                          ),
                        ),
                      ] else ...[
                        Text(
                          'Program',
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 13,
                          ),
                        ),
                      ],
                      const Spacer(),
                      Text(
                        isEnrolled ? 'Continue' : 'Explore',
                        style: const TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      const Icon(
                        Icons.arrow_forward_ios,
                        size: 12,
                        color: AppColors.primary,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImage(String imageUrl) {
    if (imageUrl.trim().isEmpty) {
      return Container(
        color: AppColors.primary.withOpacity(0.18),
        child: const Center(
          child: Icon(
            Icons.health_and_safety_outlined,
            size: 34,
            color: AppColors.primary,
          ),
        ),
      );
    }

    if (imageUrl.toLowerCase().endsWith('.svg')) {
      return SvgPicture.network(
        imageUrl,
        fit: BoxFit.cover,
        width: double.infinity,
        placeholderBuilder: (_) => Container(
          color: AppColors.primary.withOpacity(0.14),
          child: const Center(
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: BoxFit.cover,
      width: double.infinity,
      placeholder: (_, __) => Container(
        color: AppColors.primary.withOpacity(0.14),
        child: const Center(
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      errorWidget: (_, __, ___) => Container(
        color: AppColors.primary.withOpacity(0.14),
        child: const Center(
          child: Icon(
            Icons.broken_image_outlined,
            color: AppColors.primary,
            size: 28,
          ),
        ),
      ),
    );
  }

  String _priceLabel(double price, double gstPercent) {
    if (price <= 0) {
      return 'Free';
    }

    final hasFraction = price % 1 != 0;
    final amount =
        hasFraction ? price.toStringAsFixed(2) : price.toStringAsFixed(0);
    final hasGst = gstPercent > 0;
    final gst = hasGst
        ? ' + ${gstPercent % 1 == 0 ? gstPercent.toStringAsFixed(0) : gstPercent.toStringAsFixed(1)}% GST'
        : '';
    return '\u20B9$amount$gst';
  }
}
