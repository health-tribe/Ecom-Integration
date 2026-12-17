import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import '../../../shared/widgets/api_error_state.dart';
import 'module_player_screen.dart';

class MasterclassDetailScreen extends ConsumerStatefulWidget {
  final String masterclassId;
  const MasterclassDetailScreen({super.key, required this.masterclassId});

  @override
  ConsumerState<MasterclassDetailScreen> createState() =>
      _MasterclassDetailScreenState();
}

class _MasterclassDetailScreenState
    extends ConsumerState<MasterclassDetailScreen> {
  Map<String, dynamic>? _masterclass;
  List<dynamic> _modules = [];
  Map<String, dynamic>? _progressSummary;
  Set<String> _completedModuleIds = {};
  bool _hasAccess = false;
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
      _hasAccess = false;
      _completedModuleIds = {};
      _progressSummary = null;
    });

    final futures = <Future<ApiResponse>>[
      ApiService.get('api/masterclass/detail/${widget.masterclassId}'),
    ];
    if (auth.isLoggedIn) {
      futures.add(
        ApiService.authGet(
          'api/auth/validate-access/masterclass/${widget.masterclassId}',
        ),
      );
      futures.add(
        ApiService.authGet('api/masterclass/progress/${widget.masterclassId}'),
      );
      futures.add(
        ApiService.authGet(
          'api/masterclass/progress-summary/${widget.masterclassId}',
        ),
      );
    }

    final results = await Future.wait(futures);
    if (!mounted) return;

    final detailResponse = results[0];
    if (!detailResponse.success) {
      setState(() {
        _masterclass = null;
        _modules = [];
        _loading = false;
        _errorMessage = detailResponse.error ?? 'Failed to load masterclass.';
      });
      return;
    }

    final masterclass = _extractMap(detailResponse.data);
    if (masterclass == null) {
      setState(() {
        _masterclass = null;
        _modules = [];
        _loading = false;
        _errorMessage = 'Masterclass response was invalid.';
      });
      return;
    }

    setState(() {
      _masterclass = masterclass;
      _modules = (_masterclass?['modules'] as List?) ?? [];
      if (results.length > 1) {
        final accessData = _extractMap(results[1].data);
        _hasAccess = accessData?['has_access'] == true;
        final progress = _extractList(results[2].data);
        _completedModuleIds = progress
            .map((p) => p['module_id'].toString())
            .toSet();
        _progressSummary = _extractMap(results[3].data);
      }
      _loading = false;
    });
  }

  List<Map<String, dynamic>> _extractList(dynamic data) {
    if (data is List) {
      return data
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    if (data is Map) {
      final map = Map<String, dynamic>.from(data);
      for (final key in const ['data', 'payload', 'result', 'progress']) {
        final nested = map[key];
        if (nested is List) {
          return nested
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList();
        }
      }
    }
    return const [];
  }

  Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      for (final key in const ['data', 'payload', 'result', 'masterclass']) {
        final nested = data[key];
        if (nested is Map) {
          return Map<String, dynamic>.from(nested);
        }
      }
      return data;
    }
    if (data is Map) {
      return _extractMap(Map<String, dynamic>.from(data));
    }
    return null;
  }

  Future<void> _toggleModuleComplete(String moduleId) async {
    if (_completedModuleIds.contains(moduleId)) {
      await ApiService.authDelete('api/masterclass/progress/module/$moduleId');
      setState(() => _completedModuleIds.remove(moduleId));
    } else {
      await ApiService.authPost(
        'api/masterclass/progress',
        body: {'masterclass_id': widget.masterclassId, 'module_id': moduleId},
      );
      setState(() => _completedModuleIds.add(moduleId));
    }
  }

  Widget _buildImage(String url) {
    if (url.toLowerCase().endsWith('.svg')) {
      return SvgPicture.network(
        url,
        fit: BoxFit.cover,
        placeholderBuilder: (_) => Container(color: Colors.grey.shade300),
      );
    }

    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      errorWidget: (_, __, ___) => const Icon(Icons.broken_image),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_loading)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_errorMessage != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Master Hub')),
        body: ApiErrorState(
          message: ApiErrorState.defaultMessage,
          onRetry: _load,
        ),
      );
    }
    if (_masterclass == null)
      return const Scaffold(body: ApiErrorState());

    final mc = _masterclass!;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 240,
            pinned: true,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  // if (mc['thumbnail_url'] != null)
                  //   CachedNetworkImage(
                  //     imageUrl: mc['thumbnail_url'],
                  //     fit: BoxFit.cover,
                  //   )
                  if (mc['thumbnail_url'] != null)
                    _buildImage(mc['thumbnail_url'])
                  else
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [AppColors.primary, AppColors.primaryGlow],
                        ),
                      ),
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.6),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 20,
                    left: 20,
                    right: 20,
                    child: Text(
                      mc['title'] ?? '',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Progress
          if (_hasAccess && _progressSummary != null)
            SliverToBoxAdapter(
              child: Container(
                margin: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: AppColors.primaryLight.withOpacity(0.3),
                  ),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 52,
                      height: 52,
                      child: Stack(
                        children: [
                          CircularProgressIndicator(
                            value: (_progressSummary!['percentage'] ?? 0) / 100,
                            backgroundColor: isDark
                                ? AppColors.darkBorder
                                : AppColors.border,
                            valueColor: AlwaysStoppedAnimation(
                              AppColors.primaryLight,
                            ),
                            strokeWidth: 5,
                          ),
                          Center(
                            child: Text(
                              '${_progressSummary!['percentage']}%',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Progress',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          '${_progressSummary!['completed']} of ${_progressSummary!['total']} modules',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

          // Description
          if (mc['description'] != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(
                  mc['description'],
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            ),

          // Module list
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                'Modules',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
          ),

          SliverList(
            delegate: SliverChildBuilderDelegate((_, i) {
              final module = _modules[i];
              final moduleId = module['id']?.toString() ?? '';
              final moduleTitle = module['title']?.toString() ?? 'Module';
              final isCompleted = _completedModuleIds.contains(moduleId);
              final isBonus = module['is_bonus'] == true;
              final isLocked = moduleId.isEmpty || (!_hasAccess && !isBonus);

              return GestureDetector(
                onTap: isLocked
                    ? null
                    : () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ModulePlayerScreen(
                              masterclassId: widget.masterclassId,
                              moduleId: moduleId,
                              fallbackTitle: moduleTitle,
                            ),
                          ),
                        );
                        if (mounted) {
                          await _load();
                        }
                      },
                child: Container(
                  margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkSurfaceElevated
                        : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isCompleted
                          ? AppColors.success.withOpacity(0.4)
                          : (isDark ? AppColors.darkBorder : AppColors.border),
                      width: isCompleted ? 1.5 : 0.5,
                    ),
                  ),
                  child: Row(
                    children: [
                      // Index circle
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isCompleted
                              ? AppColors.success
                              : (isLocked
                                    ? AppColors.textMuted.withOpacity(0.2)
                                    : AppColors.primary.withOpacity(0.1)),
                        ),
                        child: Center(
                          child: isCompleted
                              ? const Icon(
                                  Icons.check,
                                  size: 18,
                                  color: Colors.white,
                                )
                              : isLocked
                              ? const Icon(
                                  Icons.lock_outline,
                                  size: 16,
                                  color: AppColors.textMuted,
                                )
                              : Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primary,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              moduleTitle,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (isBonus)
                              Container(
                                margin: const EdgeInsets.only(top: 4),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.accent.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'Bonus',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: AppColors.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_hasAccess && !isLocked)
                        GestureDetector(
                          onTap: () => _toggleModuleComplete(moduleId),
                          child: Icon(
                            isCompleted
                                ? Icons.check_circle
                                : Icons.circle_outlined,
                            color: isCompleted
                                ? AppColors.success
                                : AppColors.textMuted,
                            size: 24,
                          ),
                        ),
                      if (!isLocked)
                        const Icon(
                          Icons.chevron_right,
                          color: AppColors.textMuted,
                        ),
                    ],
                  ),
                ),
              );
            }, childCount: _modules.length),
          ),

          const SliverToBoxAdapter(child: SizedBox(height: 40)),
        ],
      ),
    );
  }
}
