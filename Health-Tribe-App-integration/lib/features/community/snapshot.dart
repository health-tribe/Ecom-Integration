import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:health_tribe_app/core/models/snapshot_model.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/services/snapshot_service.dart';
import 'package:health_tribe_app/core/services/perf_logger.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';

class TakePictureScreen extends StatefulWidget {
  const TakePictureScreen({super.key});

  @override
  State<TakePictureScreen> createState() => _TakePictureScreenState();
}

enum _FeedTab { personal, community, tribe }

class _FeedState {
  List<SnapshotItem> items = const [];
  int page = 1;
  bool hasMore = true;
  bool loading = false;
  bool loadingMore = false;
  String? error;

  void reset() {
    items = const [];
    page = 1;
    hasMore = true;
    loading = false;
    loadingMore = false;
    error = null;
  }
}

class _TakePictureScreenState extends State<TakePictureScreen>
    with SingleTickerProviderStateMixin {
  static const _pageSize = 20;

  final _picker = ImagePicker();
  final _personal = _FeedState();
  final _community = _FeedState();
  final _tribe = _FeedState();

  late final TabController _tabController;
  late final ScrollController _personalCtrl;
  late final ScrollController _communityCtrl;
  late final ScrollController _tribeCtrl;

  List<Tribe> _tribes = const [];
  String? _selectedTribeId;
  String? _currentUserId;
  bool _loadingTribes = true;
  int _imageSelectionMs = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _personalCtrl = ScrollController()
      ..addListener(() => _onScroll(_FeedTab.personal, _personalCtrl));
    _communityCtrl = ScrollController()
      ..addListener(() => _onScroll(_FeedTab.community, _communityCtrl));
    _tribeCtrl = ScrollController()
      ..addListener(() => _onScroll(_FeedTab.tribe, _tribeCtrl));
    _loadInitial();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _personalCtrl.dispose();
    _communityCtrl.dispose();
    _tribeCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    _currentUserId = await ApiService.userId;
    await Future.wait([
      _loadTribes(),
      _loadFeed(_FeedTab.personal, refresh: true),
      _loadFeed(_FeedTab.community, refresh: true),
    ]);
  }

  _FeedState _stateFor(_FeedTab tab) {
    switch (tab) {
      case _FeedTab.personal:
        return _personal;
      case _FeedTab.community:
        return _community;
      case _FeedTab.tribe:
        return _tribe;
    }
  }

  Future<void> _loadTribes() async {
    try {
      final tribes = await TribeService.getMyTribes();
      if (!mounted) return;
      setState(() {
        _tribes = tribes.where((item) => item.id.isNotEmpty).toList();
        if (_selectedTribeId == null && _tribes.isNotEmpty) {
          _selectedTribeId = _tribes.first.id;
        }
      });
      if (_selectedTribeId != null) {
        await _loadFeed(_FeedTab.tribe, refresh: true);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _tribes = const [];
      });
    } finally {
      if (mounted) {
        setState(() {
          _loadingTribes = false;
        });
      }
    }
  }

  void _onScroll(_FeedTab tab, ScrollController controller) {
    if (!controller.hasClients || controller.position.extentAfter > 300) return;
    _loadFeed(tab);
  }

  Future<void> _loadFeed(_FeedTab tab, {bool refresh = false}) async {
    final state = _stateFor(tab);
    if (state.loading || state.loadingMore) return;
    if (!refresh && !state.hasMore) return;
    if (tab == _FeedTab.tribe &&
        (_selectedTribeId == null || _selectedTribeId!.isEmpty)) {
      if (!mounted) return;
      setState(() {
        state.items = const [];
        state.error = 'Join or select a tribe to view tribe snapshots.';
        state.hasMore = false;
      });
      return;
    }

    final page = refresh ? 1 : state.page;
    if (!mounted) return;
    setState(() {
      if (refresh) {
        state.loading = true;
        state.error = null;
        state.hasMore = true;
      } else {
        state.loadingMore = true;
      }
    });

    try {
      late final List<SnapshotItem> items;
      switch (tab) {
        case _FeedTab.personal:
          items = await SnapshotService.getPersonalFeed(
            page: page,
            limit: _pageSize,
          );
        case _FeedTab.community:
          items = await SnapshotService.getCommunityFeed(
            page: page,
            limit: _pageSize,
          );
        case _FeedTab.tribe:
          items = await SnapshotService.getTribeFeed(
            _selectedTribeId!,
            page: page,
            limit: _pageSize,
          );
      }

      if (!mounted) return;
      setState(() {
        state.items = refresh ? items : [...state.items, ...items];
        state.page = page + 1;
        state.hasMore = items.length >= _pageSize;
        state.error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        state.error = error.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          state.loading = false;
          state.loadingMore = false;
        });
      }
    }
  }

  Future<void> _showSourceSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? AppColors.darkSurfaceElevated
              : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: AppColors.textMuted.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 20),
                _SourceButton(
                  icon: Icons.camera_alt_rounded,
                  title: 'Take Photo',
                  subtitle: 'Capture from your phone camera',
                  onTap: () async {
                    Navigator.pop(context);
                    await _pickImage(ImageSource.camera);
                  },
                ),
                const SizedBox(height: 12),
                _SourceButton(
                  icon: Icons.photo_library_rounded,
                  title: 'Choose from Gallery',
                  subtitle: 'Pick an existing image',
                  onTap: () async {
                    Navigator.pop(context);
                    await _pickImage(ImageSource.gallery);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    PerfLogger.startSession('Snapshot');
    final selectionSw = Stopwatch()..start();

    final permission = await PerfLogger.track<bool>('Snapshot', 'Permission Check', () async {
      if (source == ImageSource.camera) {
        return await AppPermissionService.requestCamera();
      } else {
        return await AppPermissionService.requestGalleryImages();
      }
    });
    if (!permission) {
      await PerfLogger.endSession(
        'Snapshot',
        status: 'FAILED',
        errorStep: 'Permission Check',
        error: 'Permission denied',
      );
      return;
    }

    final file = await PerfLogger.track<XFile?>('Snapshot', 'Image Pick / Camera Capture', () async {
      return await _picker.pickImage(source: source, imageQuality: 92);
    });
    if (file == null || !mounted) {
      await PerfLogger.endSession(
        'Snapshot',
        status: 'FAILED',
        errorStep: 'Image Pick / Camera Capture',
        error: 'User cancelled or screen unmounted',
      );
      return;
    }

    selectionSw.stop();
    _imageSelectionMs = selectionSw.elapsedMilliseconds;

    // Log step "Composer Sheet Open" and pause session before opening _ComposerSheet bottom sheet.
    PerfLogger.log('Snapshot', 'Composer Sheet Open', 0);
    PerfLogger.pauseSession('Snapshot');

    final created = await showModalBottomSheet<SnapshotItem>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ComposerSheet(
        file: File(file.path),
        tribes: _tribes,
        initialTribeId: _selectedTribeId,
        onSubmit: _submitSnapshot,
      ),
    );

    if (created == null) {
      await PerfLogger.endSession(
        'Snapshot',
        status: 'FAILED',
        errorStep: 'Composer Sheet Open',
        error: 'User cancelled during draft creation',
      );
      return;
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Snapshot posted successfully.')),
      );
    }
  }

  Future<SnapshotItem> _submitSnapshot(
    File file,
    String caption,
    String target,
    String? tribeId,
  ) async {
    // Resume session when user submits.
    PerfLogger.resumeSession('Snapshot');
    final submitSw = Stopwatch()..start();

    try {
      final snapshot = await SnapshotService.captureAndCreate(
        file: file,
        caption: caption,
        target: target,
        targetId: target == 'TRIBE' ? tribeId : null,
      );

      if (!mounted) {
        await PerfLogger.endSession(
          'Snapshot',
          status: 'FAILED',
          errorStep: 'Submit Snapshot',
          error: 'Screen unmounted during submit',
        );
        return snapshot;
      }

      final refreshSw = Stopwatch()..start();
      if (snapshot.isPersonal) {
        _tabController.animateTo(0);
        await _loadFeed(_FeedTab.personal, refresh: true);
      } else if (snapshot.isCommunity) {
        _tabController.animateTo(1);
        await _loadFeed(_FeedTab.community, refresh: true);
      } else {
        if (snapshot.targetId?.isNotEmpty == true) {
          _selectedTribeId = snapshot.targetId;
        }
        _tabController.animateTo(2);
        await _loadFeed(_FeedTab.tribe, refresh: true);
      }

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        refreshSw.stop();
        PerfLogger.log('Snapshot', 'Feed Refresh', refreshSw.elapsedMilliseconds);
        await PerfLogger.endSession('Snapshot', status: 'SUCCESS');
      });

      return snapshot;
    } catch (error) {
      await PerfLogger.endSession(
        'Snapshot',
        status: 'FAILED',
        errorStep: 'Submit Snapshot',
        error: error.toString(),
      );
      rethrow;
    }
  }

  Future<void> _openDetail(SnapshotItem item) async {
    final deletedId = await Navigator.push<String?>(
      context,
      MaterialPageRoute(
        builder: (_) => _SnapshotDetailScreen(
          initialSnapshot: item,
          currentUserId: _currentUserId,
        ),
      ),
    );
    if (deletedId == null || !mounted) return;

    setState(() {
      _personal.items = _personal.items
          .where((snapshot) => snapshot.id != deletedId)
          .toList();
      _community.items = _community.items
          .where((snapshot) => snapshot.id != deletedId)
          .toList();
      _tribe.items = _tribe.items
          .where((snapshot) => snapshot.id != deletedId)
          .toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.surface,
      appBar: AppBar(
        title: const Text('Snapshots'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Personal'),
            Tab(text: 'Community'),
            Tab(text: 'Tribe'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showSourceSheet,
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_a_photo_rounded),
        label: const Text('Post Snapshot'),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildFeed(
            tab: _FeedTab.personal,
            controller: _personalCtrl,
            title: 'Your progress feed',
            subtitle: 'Private updates from your own snapshot timeline.',
          ),
          _buildFeed(
            tab: _FeedTab.community,
            controller: _communityCtrl,
            title: 'Community feed',
            subtitle: 'Explore what others are sharing.',
          ),
          _buildTribeTab(),
        ],
      ),
    );
  }

  Widget _buildTribeTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: _loadingTribes
              ? const LinearProgressIndicator(minHeight: 2)
              : DropdownButtonFormField<String>(
                  value: _tribes.any((tribe) => tribe.id == _selectedTribeId)
                      ? _selectedTribeId
                      : null,
                  decoration: const InputDecoration(labelText: 'Select Tribe'),
                  items: _tribes
                      .map(
                        (tribe) => DropdownMenuItem<String>(
                          value: tribe.id,
                          child: Text(tribe.name),
                        ),
                      )
                      .toList(),
                  onChanged: _tribes.isEmpty
                      ? null
                      : (value) async {
                          if (value == null || value == _selectedTribeId)
                            return;
                          setState(() {
                            _selectedTribeId = value;
                            _tribe.reset();
                          });
                          await _loadFeed(_FeedTab.tribe, refresh: true);
                        },
                ),
        ),
        Expanded(
          child: _tribes.isEmpty && !_loadingTribes
              ? const _MessageState(
                  icon: Icons.groups_rounded,
                  title: 'No tribes yet',
                  message: 'Join a tribe to share and browse tribe snapshots.',
                )
              : _buildFeed(
                  tab: _FeedTab.tribe,
                  controller: _tribeCtrl,
                  title: 'Tribe feed',
                  subtitle: 'Posts shared with the selected tribe.',
                  includeHeader: false,
                ),
        ),
      ],
    );
  }

  Widget _buildFeed({
    required _FeedTab tab,
    required ScrollController controller,
    required String title,
    required String subtitle,
    bool includeHeader = true,
  }) {
    final state = _stateFor(tab);
    if (state.loading && state.items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    return RefreshIndicator(
      onRefresh: () => _loadFeed(tab, refresh: true),
      child: CustomScrollView(
        controller: controller,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (includeHeader)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: _FeedHeader(title: title, subtitle: subtitle),
              ),
            ),
          if (state.error != null && state.items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _RetryState(
                onRetry: () => _loadFeed(tab, refresh: true),
              ),
            )
          else if (state.items.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: _MessageState(
                icon: Icons.photo_library_outlined,
                title: 'No snapshots yet',
                message:
                    'Post your first photo update to get this feed started.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    if (index >= state.items.length) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    final item = state.items[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: _SnapshotCard(
                        item: item,
                        isOwner: item.authorId == _currentUserId,
                        onTap: () => _openDetail(item),
                      ),
                    );
                  },
                  childCount: state.items.length + (state.loadingMore ? 1 : 0),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FeedHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const _FeedHeader({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? AppColors.darkSurfaceElevated
            : Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Theme.of(context).brightness == Brightness.dark
              ? AppColors.darkBorder
              : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _SourceButton extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SourceButton({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark
                ? AppColors.darkSurface
                : AppColors.surface,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              Icon(icon, color: AppColors.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios_rounded, size: 14),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  const _MessageState({
    required this.icon,
    required this.title,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 40, color: AppColors.textMuted),
            const SizedBox(height: 14),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class _RetryState extends StatelessWidget {
  final Future<void> Function() onRetry;

  const _RetryState({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return ApiErrorState(onRetry: onRetry);
  }
}

class _ComposerSheet extends StatefulWidget {
  final File file;
  final List<Tribe> tribes;
  final String? initialTribeId;
  final Future<SnapshotItem> Function(
    File file,
    String caption,
    String target,
    String? tribeId,
  )
  onSubmit;

  const _ComposerSheet({
    required this.file,
    required this.tribes,
    required this.initialTribeId,
    required this.onSubmit,
  });

  @override
  State<_ComposerSheet> createState() => _ComposerSheetState();
}

class _ComposerSheetState extends State<_ComposerSheet> {
  final _captionCtrl = TextEditingController();
  String _target = 'PERSONAL';
  String? _selectedTribeId;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedTribeId = widget.initialTribeId;
  }

  @override
  void dispose() {
    _captionCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final caption = _captionCtrl.text.trim();
    if (caption.length > 500) {
      setState(() => _error = 'Caption must be 500 characters or fewer.');
      return;
    }
    if (_target == 'TRIBE' &&
        (_selectedTribeId == null || _selectedTribeId!.isEmpty)) {
      setState(() => _error = 'Please choose a tribe before posting.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final snapshot = await widget.onSubmit(
        widget.file,
        caption,
        _target,
        _selectedTribeId,
      );
      if (!mounted) return;
      Navigator.pop(context, snapshot);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? AppColors.darkSurfaceElevated
            : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: AppColors.textMuted.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Create Snapshot',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: Image.file(
                  widget.file,
                  height: 240,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _captionCtrl,
                maxLength: 500,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Caption',
                  hintText: 'Share your workout, progress, or moment...',
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                children: [
                  _TargetChip(
                    label: 'Personal',
                    selected: _target == 'PERSONAL',
                    onTap: () => setState(() => _target = 'PERSONAL'),
                  ),
                  _TargetChip(
                    label: 'Community',
                    selected: _target == 'COMMUNITY',
                    onTap: () => setState(() => _target = 'COMMUNITY'),
                  ),
                  _TargetChip(
                    label: 'Tribe',
                    selected: _target == 'TRIBE',
                    onTap: () => setState(() => _target = 'TRIBE'),
                  ),
                ],
              ),
              if (_target == 'TRIBE') ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  value:
                      widget.tribes.any((tribe) => tribe.id == _selectedTribeId)
                      ? _selectedTribeId
                      : null,
                  decoration: const InputDecoration(labelText: 'Choose Tribe'),
                  items: widget.tribes
                      .map(
                        (tribe) => DropdownMenuItem<String>(
                          value: tribe.id,
                          child: Text(tribe.name),
                        ),
                      )
                      .toList(),
                  onChanged: widget.tribes.isEmpty
                      ? null
                      : (value) => setState(() => _selectedTribeId = value),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.error)),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _submitting ? null : _submit,
                  icon: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.cloud_upload_rounded),
                  label: Text(
                    _submitting ? 'Posting snapshot...' : 'Post Snapshot',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TargetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TargetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: AppColors.primary,
      labelStyle: TextStyle(
        color: selected ? Colors.white : AppColors.textSecondary,
      ),
    );
  }
}

class _SnapshotCard extends StatelessWidget {
  final SnapshotItem item;
  final bool isOwner;
  final VoidCallback onTap;

  const _SnapshotCard({
    required this.item,
    required this.isOwner,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                child: CachedNetworkImage(
                  imageUrl: item.imageUrl,
                  width: double.infinity,
                  height: 220,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => Container(
                    height: 220,
                    color: isDark ? AppColors.darkSurface : AppColors.surface,
                    alignment: Alignment.center,
                    child: const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _AvatarBubble(
                          name: item.authorName,
                          avatarUrl: item.authorAvatar,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.authorName ?? 'Snapshot',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _formatSnapshotTime(item.createdAt),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        _TargetBadge(target: item.target),
                      ],
                    ),
                    if (item.caption?.isNotEmpty == true) ...[
                      const SizedBox(height: 14),
                      Text(
                        item.caption!,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                    if (isOwner) ...[
                      const SizedBox(height: 12),
                      Text(
                        'Tap to view details or delete',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SnapshotDetailScreen extends StatefulWidget {
  final SnapshotItem initialSnapshot;
  final String? currentUserId;

  const _SnapshotDetailScreen({
    required this.initialSnapshot,
    required this.currentUserId,
  });

  @override
  State<_SnapshotDetailScreen> createState() => _SnapshotDetailScreenState();
}

class _SnapshotDetailScreenState extends State<_SnapshotDetailScreen> {
  late SnapshotItem _snapshot;
  bool _loading = true;
  bool _deleting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialSnapshot;
    _load();
  }

  Future<void> _load() async {
    try {
      final detail = await SnapshotService.getSnapshot(
        widget.initialSnapshot.id,
      );
      if (!mounted) return;
      setState(() {
        _snapshot = detail;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this snapshot?'),
        content: const Text('This action cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _deleting = true;
    });

    try {
      await SnapshotService.deleteSnapshot(_snapshot.id);
      if (!mounted) return;
      Navigator.pop(context, _snapshot.id);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = _snapshot.authorId == widget.currentUserId;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Snapshot Detail'),
        actions: [
          if (isOwner)
            IconButton(
              onPressed: _deleting ? null : _delete,
              icon: _deleting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: AppColors.error),
                    ),
                  ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: CachedNetworkImage(
                    imageUrl: _snapshot.imageUrl,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => Container(
                      height: 260,
                      color: AppColors.surface,
                      alignment: Alignment.center,
                      child: const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    _AvatarBubble(
                      name: _snapshot.authorName,
                      avatarUrl: _snapshot.authorAvatar,
                      radius: 24,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _snapshot.authorName ?? 'Snapshot',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _formatSnapshotTime(_snapshot.createdAt),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    _TargetBadge(target: _snapshot.target),
                  ],
                ),
                if (_snapshot.caption?.isNotEmpty == true) ...[
                  const SizedBox(height: 18),
                  Text(
                    _snapshot.caption!,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ],
              ],
            ),
    );
  }
}

class _AvatarBubble extends StatelessWidget {
  final String? name;
  final String? avatarUrl;
  final double radius;

  const _AvatarBubble({
    required this.name,
    required this.avatarUrl,
    this.radius = 20,
  });

  @override
  Widget build(BuildContext context) {
    final initial = (name?.trim().isNotEmpty ?? false)
        ? name!.trim().substring(0, 1).toUpperCase()
        : 'U';
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.primary.withValues(alpha: 0.12),
      backgroundImage: avatarUrl?.isNotEmpty == true
          ? CachedNetworkImageProvider(avatarUrl!)
          : null,
      child: avatarUrl?.isNotEmpty == true
          ? null
          : Text(
              initial,
              style: TextStyle(
                color: AppColors.primary,
                fontWeight: FontWeight.w700,
                fontSize: radius * 0.8,
              ),
            ),
    );
  }
}

class _TargetBadge extends StatelessWidget {
  final String target;

  const _TargetBadge({required this.target});

  @override
  Widget build(BuildContext context) {
    final normalized = target.toUpperCase();
    final color = switch (normalized) {
      'COMMUNITY' => AppColors.info,
      'TRIBE' => AppColors.accent,
      _ => AppColors.primary,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        normalized,
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w700,
          fontSize: 11,
        ),
      ),
    );
  }
}

String _formatSnapshotTime(DateTime? value) {
  if (value == null) return 'Just now';
  return DateFormat('dd MMM yyyy, hh:mm a').format(value.toLocal());
}
