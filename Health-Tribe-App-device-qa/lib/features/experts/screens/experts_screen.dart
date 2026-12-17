import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/expert_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import '../../../shared/widgets/api_error_state.dart';
import '../../../shared/widgets/hub_gif_loader.dart';
import 'expert_detail_screen.dart';

enum _ExpertsTab { browse, appointments }

class ExpertsScreen extends ConsumerStatefulWidget {
  const ExpertsScreen({super.key});

  @override
  ConsumerState<ExpertsScreen> createState() => _ExpertsScreenState();
}

class _ExpertsScreenState extends ConsumerState<ExpertsScreen> {
  final Set<String> _cancellingAppointmentIds = <String>{};

  List<ExpertCategory> _categories = <ExpertCategory>[];
  List<ExpertSummary> _experts = <ExpertSummary>[];
  List<ExpertSummary> _myExperts = <ExpertSummary>[];
  List<ExpertAppointment> _appointments = <ExpertAppointment>[];

  String _selectedCategory = 'all';
  String _searchQuery = '';
  String _appointmentStatus = 'all';

  _ExpertsTab _activeTab = _ExpertsTab.browse;

  bool _loadingExplore = true;
  bool _loadingAppointments = false;
  bool _loadingMyExperts = false;
  bool _updatingExperts = false;

  String? _exploreError;
  String? _appointmentsError;

  bool _isLoggedIn = false;
  bool _didLoadAppointments = false;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _isLoggedIn = ref.read(authProvider).isLoggedIn;
    _loadExplore(forceCategoryRefresh: true);
    if (_isLoggedIn) {
      unawaited(_loadAppointments(showLoader: true));
      unawaited(_loadMyExperts());
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }

  Future<void> _loadExplore({
    bool forceCategoryRefresh = false,
    bool showLoader = true,
  }) async {
    if (showLoader) {
      setState(() {
        _loadingExplore = true;
        _exploreError = null;
      });
    } else {
      setState(() => _updatingExperts = true);
    }

    try {
      final categoriesFuture = (forceCategoryRefresh || _categories.isEmpty)
          ? ExpertService.getCategories()
          : Future.value(_categories);
      final expertsFuture = ExpertService.getExperts(
        categoryId: _selectedCategory,
        search: _searchQuery,
      );

      final results = await Future.wait([
        categoriesFuture,
        expertsFuture,
      ]);
      if (!mounted) return;

      setState(() {
        _categories = List<ExpertCategory>.from(results[0] as List);
        _experts = List<ExpertSummary>.from(results[1] as List);
        _loadingExplore = false;
        _updatingExperts = false;
        _exploreError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingExplore = false;
        _updatingExperts = false;
        if (showLoader || _experts.isEmpty) {
          _exploreError = _formatError(error);
        }
      });

      if (!showLoader && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_formatError(error))),
        );
      }
    }
  }

  Future<void> _loadAppointments({bool showLoader = false}) async {
    if (!_isLoggedIn) return;

    if (showLoader) {
      setState(() {
        _loadingAppointments = true;
        _appointmentsError = null;
      });
    }

    try {
      final appointments = await ExpertService.getAppointments(
        status: _appointmentStatus,
      );
      if (!mounted) return;

      setState(() {
        _appointments = appointments;
        _didLoadAppointments = true;
        _loadingAppointments = false;
        _appointmentsError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingAppointments = false;
        _appointmentsError = _formatError(error);
      });
    }
  }

  Future<void> _loadMyExperts() async {
    if (!_isLoggedIn) return;
    setState(() => _loadingMyExperts = true);
    try {
      final experts = await ExpertService.getMyExperts();
      if (!mounted) return;
      setState(() {
        _myExperts = experts;
        _loadingMyExperts = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMyExperts = false);
    }
  }

  Future<void> _onExpertTap(ExpertSummary expert) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ExpertDetailScreen(expertId: expert.id),
      ),
    );

    if (_isLoggedIn && mounted) {
      unawaited(_loadAppointments());
      unawaited(_loadMyExperts());
    }
  }

  void _onSearchChanged(String value) {
    setState(() => _searchQuery = value.trim());
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      _loadExplore(showLoader: false);
    });
  }

  void _onCategoryChanged(String categoryId) {
    if (_selectedCategory == categoryId) return;
    setState(() => _selectedCategory = categoryId);
    _loadExplore(showLoader: false);
  }

  void _onStatusChanged(String status) {
    if (_appointmentStatus == status) return;
    setState(() => _appointmentStatus = status);
    _loadAppointments(showLoader: true);
  }

  Future<void> _cancelAppointment(ExpertAppointment appointment) async {
    if (!appointment.canCancel) return;
    if (appointment.id.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid appointment ID.')),
      );
      return;
    }
    if (_cancellingAppointmentIds.contains(appointment.id)) return;

    setState(() => _cancellingAppointmentIds.add(appointment.id));
    try {
      await ExpertService.cancelAppointment(appointment.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Appointment cancelled successfully.')),
      );
      await _loadAppointments();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_formatError(error))),
      );
    } finally {
      if (!mounted) return;
      setState(() => _cancellingAppointmentIds.remove(appointment.id));
    }
  }

  Future<void> _refreshCurrentTab() async {
    if (_activeTab == _ExpertsTab.browse) {
      await _loadExplore(forceCategoryRefresh: true, showLoader: true);
      return;
    }
    await _loadAppointments(showLoader: true);
    await _loadMyExperts();
  }

  String _formatError(Object error) {
    final message = error.toString().trim();
    const prefix = 'Exception:';
    if (message.startsWith(prefix)) {
      return message.substring(prefix.length).trim();
    }
    return message.isEmpty ? 'Something went wrong. Please try again.' : message;
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final loggedInNow = auth.isLoggedIn;

    if (_isLoggedIn != loggedInNow) {
      _isLoggedIn = loggedInNow;

      if (!_isLoggedIn && _activeTab == _ExpertsTab.appointments) {
        _activeTab = _ExpertsTab.browse;
      }

      if (_isLoggedIn && !_didLoadAppointments) {
        unawaited(_loadAppointments(showLoader: true));
        unawaited(_loadMyExperts());
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Expert Hub'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _refreshCurrentTab,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_isLoggedIn) _buildTabs(),
          Expanded(
            child: _activeTab == _ExpertsTab.browse
                ? _buildBrowseTab()
                : _buildAppointmentsTab(),
          ),
        ],
      ),
    );
  }

  Widget _buildTabs() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.primary.withOpacity(0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          _TabButton(
            label: 'Browse Experts',
            selected: _activeTab == _ExpertsTab.browse,
            onTap: () => setState(() => _activeTab = _ExpertsTab.browse),
          ),
          _TabButton(
            label: 'My Appointments',
            selected: _activeTab == _ExpertsTab.appointments,
            onTap: () {
              setState(() => _activeTab = _ExpertsTab.appointments);
              if (!_didLoadAppointments) {
                _loadAppointments(showLoader: true);
                _loadMyExperts();
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBrowseTab() {
    if (_loadingExplore) {
      return const HubGifLoader(message: 'Loading experts...');
    }

    if (_exploreError != null) {
      return _ErrorState(
        actionLabel: 'Retry',
        onAction: () => _loadExplore(forceCategoryRefresh: true),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: TextField(
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              hintText: 'Search experts...',
              prefixIcon: const Icon(Icons.search, size: 20),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            children: [
              _CategoryChip(
                label: 'All',
                selected: _selectedCategory == 'all',
                onTap: () => _onCategoryChanged('all'),
              ),
              ..._categories.map(
                (category) => _CategoryChip(
                  label: category.name.isNotEmpty ? category.name : 'Category',
                  selected: _selectedCategory == category.id,
                  onTap: () => _onCategoryChanged(category.id),
                ),
              ),
            ],
          ),
        ),
        if (_updatingExperts)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        const SizedBox(height: 16),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _loadExplore(forceCategoryRefresh: true),
            child: _experts.isEmpty
                ? const Center(child: Text('No experts found'))
                : ListView.builder(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: _experts.length,
                    itemBuilder: (_, i) => _ExpertCard(
                      expert: _experts[i],
                      onTap: () => _onExpertTap(_experts[i]),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildAppointmentsTab() {
    if (!_isLoggedIn) {
      return _ErrorState(
        actionLabel: 'Browse Experts',
        onAction: () => setState(() => _activeTab = _ExpertsTab.browse),
      );
    }

    if (_loadingAppointments) {
      return const HubGifLoader(message: 'Loading appointments...');
    }

    if (_appointmentsError != null) {
      return _ErrorState(
        actionLabel: 'Retry',
        onAction: () => _loadAppointments(showLoader: true),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Row(
            children: [
              Expanded(
                child: _StatusChips(
                  selected: _appointmentStatus,
                  onChanged: _onStatusChanged,
                ),
              ),
            ],
          ),
        ),
        if (_loadingMyExperts)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (_myExperts.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            child: _MyExpertsSummary(
              experts: _myExperts,
            ),
          ),
        ],
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              await _loadAppointments(showLoader: true);
              await _loadMyExperts();
            },
            child: _appointments.isEmpty
                ? const Center(child: Text('No appointments found'))
                : ListView.builder(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    itemCount: _appointments.length,
                    itemBuilder: (_, i) {
                      final appointment = _appointments[i];
                      return _AppointmentCard(
                        appointment: appointment,
                        cancelling: _cancellingAppointmentIds.contains(
                          appointment.id,
                        ),
                        onCancel: () => _cancelAppointment(appointment),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class _TabButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? AppColors.primary
                : AppColors.textMuted.withOpacity(0.3),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _ExpertCard extends StatelessWidget {
  final ExpertSummary expert;
  final VoidCallback onTap;

  const _ExpertCard({required this.expert, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.border,
            width: 0.5,
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 30,
              backgroundImage: expert.avatarUrl.isNotEmpty
                  ? CachedNetworkImageProvider(expert.avatarUrl)
                  : null,
              backgroundColor: AppColors.primaryLight.withOpacity(0.2),
              child: expert.avatarUrl.isEmpty
                  ? Text(
                      _initial(expert.fullName),
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    expert.fullName.isNotEmpty ? expert.fullName : 'Expert',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (expert.categoryName.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      expert.categoryName,
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.primaryLight,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                  if (expert.specializations.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: expert.specializations
                          .take(3)
                          .map(
                            (specialization) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.primary.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                specialization,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  String _initial(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'E';
    return trimmed.substring(0, 1).toUpperCase();
  }
}

class _StatusChips extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onChanged;

  const _StatusChips({
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    const statuses = <String>[
      'all',
      'pending',
      'confirmed',
      'completed',
      'cancelled',
    ];

    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: statuses.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, index) {
          final status = statuses[index];
          final isSelected = selected == status;
          return ChoiceChip(
            selected: isSelected,
            label: Text(status[0].toUpperCase() + status.substring(1)),
            onSelected: (_) => onChanged(status),
            selectedColor: AppColors.primary,
            labelStyle: TextStyle(
              color: isSelected ? Colors.white : AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          );
        },
      ),
    );
  }
}

class _MyExpertsSummary extends StatelessWidget {
  final List<ExpertSummary> experts;

  const _MyExpertsSummary({required this.experts});

  @override
  Widget build(BuildContext context) {
    final preview = experts.take(5).toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.primary.withOpacity(0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.primary.withOpacity(0.25)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your experts',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${experts.length} connected',
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Row(
            children: preview.map((expert) {
              return Container(
                margin: const EdgeInsets.only(left: 6),
                child: CircleAvatar(
                  radius: 14,
                  backgroundImage: expert.avatarUrl.isNotEmpty
                      ? CachedNetworkImageProvider(expert.avatarUrl)
                      : null,
                  backgroundColor: AppColors.primary.withOpacity(0.2),
                  child: expert.avatarUrl.isEmpty
                      ? Text(
                          _initial(expert.fullName),
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        )
                      : null,
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  String _initial(String value) {
    final text = value.trim();
    if (text.isEmpty) return 'E';
    return text.substring(0, 1).toUpperCase();
  }
}

class _AppointmentCard extends StatelessWidget {
  final ExpertAppointment appointment;
  final bool cancelling;
  final VoidCallback onCancel;

  const _AppointmentCard({
    required this.appointment,
    required this.cancelling,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final when = appointment.scheduledAt == null
        ? 'Schedule pending'
        : DateFormat('EEE, d MMM • hh:mm a').format(
            appointment.scheduledAt!.toLocal(),
          );

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.border,
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundImage: appointment.expertAvatar.isNotEmpty
                    ? CachedNetworkImageProvider(appointment.expertAvatar)
                    : null,
                backgroundColor: AppColors.primary.withOpacity(0.15),
                child: appointment.expertAvatar.isEmpty
                    ? Text(
                        _initial(appointment.expertName),
                        style: const TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      appointment.expertName.isNotEmpty
                          ? appointment.expertName
                          : 'Expert',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      when,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              _StatusPill(status: appointment.status),
            ],
          ),
          if (appointment.durationMinutes > 0) ...[
            const SizedBox(height: 10),
            Text(
              'Duration: ${appointment.durationMinutes} mins',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          if (appointment.notes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              appointment.notes,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          if (appointment.meetingLink.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              appointment.meetingLink,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.primary,
                decoration: TextDecoration.underline,
              ),
            ),
          ],
          if (appointment.canCancel) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: cancelling ? null : onCancel,
                child: cancelling
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Cancel Appointment'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _initial(String name) {
    final text = name.trim();
    if (text.isEmpty) return 'E';
    return text.substring(0, 1).toUpperCase();
  }
}

class _StatusPill extends StatelessWidget {
  final String status;

  const _StatusPill({required this.status});

  @override
  Widget build(BuildContext context) {
    final normalized = status.trim().toLowerCase();
    final color = switch (normalized) {
      'confirmed' => Colors.green,
      'completed' => Colors.blue,
      'cancelled' => Colors.redAccent,
      'pending' => Colors.orange,
      _ => AppColors.textMuted,
    };

    final label = normalized.isEmpty
        ? 'Unknown'
        : normalized[0].toUpperCase() + normalized.substring(1);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String actionLabel;
  final VoidCallback onAction;

  const _ErrorState({
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return ApiErrorState(actionLabel: actionLabel, onRetry: onAction);
  }
}
