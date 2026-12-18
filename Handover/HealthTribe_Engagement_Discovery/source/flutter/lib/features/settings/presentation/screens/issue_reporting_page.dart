import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/bug_report_model.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/services/bug_report_service.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:image_picker/image_picker.dart';

class IssueReportingPage extends StatefulWidget {
  final String? initialTitle;
  final String? initialDescription;
  final String? initialDeviceInfo;
  final String? initialApiEndpoint;
  final String? initialErrorMessage;
  final int? initialStatusCode;
  final BugReportCategory initialCategory;
  final BugReportPriority initialPriority;

  const IssueReportingPage({
    super.key,
    this.initialTitle,
    this.initialDescription,
    this.initialDeviceInfo,
    this.initialApiEndpoint,
    this.initialErrorMessage,
    this.initialStatusCode,
    this.initialCategory = BugReportCategory.bug,
    this.initialPriority = BugReportPriority.medium,
  });

  @override
  State<IssueReportingPage> createState() => _IssueReportingPageState();
}

class _IssueReportingPageState extends State<IssueReportingPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _deviceInfoController = TextEditingController();
  final List<XFile> _screenshots = <XFile>[];
  final ImagePicker _picker = ImagePicker();

  late BugReportCategory _selectedCategory;
  late BugReportPriority _selectedPriority;
  bool _isSubmitting = false;
  bool _isLoadingReports = true;
  String? _listError;
  BugReportStatus? _statusFilter;
  List<BugReport> _reports = const [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _selectedCategory = widget.initialCategory;
    _selectedPriority = widget.initialPriority;
    _titleController.text = widget.initialTitle ?? '';
    _descriptionController.text = widget.initialDescription ?? '';
    _deviceInfoController.text =
        widget.initialDeviceInfo ?? _buildDefaultDeviceInfo();
    _loadReports();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _titleController.dispose();
    _descriptionController.dispose();
    _deviceInfoController.dispose();
    super.dispose();
  }

  Future<void> _loadReports() async {
    setState(() {
      _isLoadingReports = true;
      _listError = null;
    });
    try {
      final reports = await BugReportService.getMyReports(
        status: _statusFilter,
      );
      if (!mounted) return;
      setState(() => _reports = reports);
    } catch (error) {
      if (!mounted) return;
      setState(() => _listError = error.toString());
    } finally {
      if (mounted) setState(() => _isLoadingReports = false);
    }
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    final description = _descriptionController.text.trim();
    final deviceInfo = _deviceInfoController.text.trim();
    if (title.isEmpty || description.isEmpty || deviceInfo.isEmpty) {
      _showSnack('Please fill title, description, and device info.');
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      await BugReportService.createReport(
        title: title,
        description: description,
        category: _selectedCategory,
        priority: _selectedPriority,
        deviceInfo: deviceInfo,
        apiEndpoint: widget.initialApiEndpoint,
        errorMessage: widget.initialErrorMessage,
        errorStatusCode: widget.initialStatusCode,
        screenshots: _screenshots.map((item) => File(item.path)).toList(),
      );
      if (!mounted) return;
      _titleController.clear();
      _descriptionController.clear();
      setState(() => _screenshots.clear());
      _showSnack('Issue report submitted.');
      _tabController.animateTo(1);
      await _loadReports();
    } catch (error) {
      if (!mounted) return;
      _showSnack(error.toString());
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  String _buildDefaultDeviceInfo() {
    return [
      'Platform: ${defaultTargetPlatform.name}',
      'App version: unknown',
    ].join('\n');
  }

  Future<void> _addScreenshot() async {
    if (_screenshots.length >= 3) {
      _showSnack('You can attach up to 3 screenshots.');
      return;
    }

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Camera'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    try {
      if (source == ImageSource.gallery) {
        if (!await AppPermissionService.requestGalleryImages()) return;
        final remaining = 3 - _screenshots.length;
        final files = await _picker.pickMultiImage(imageQuality: 88);
        if (files.isEmpty) return;
        setState(() => _screenshots.addAll(files.take(remaining)));
        if (files.length > remaining) {
          _showSnack('Only the first $remaining screenshot(s) were added.');
        }
      } else {
        if (!await AppPermissionService.requestCamera()) return;
        final file = await _picker.pickImage(
          source: ImageSource.camera,
          imageQuality: 88,
        );
        if (file == null) return;
        setState(() => _screenshots.add(file));
      }
    } catch (error) {
      if (!mounted) return;
      _showSnack(error.toString());
    }
  }

  Future<void> _openReport(BugReport report) async {
    try {
      final detail = await BugReportService.getMyReportDetail(report.id);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _ReportDetailSheet(
          report: detail,
          onDelete: detail.canEdit ? () => _deleteReport(detail) : null,
          onEdit: detail.canEdit ? () => _showEditDialog(detail) : null,
        ),
      );
      await _loadReports();
    } catch (error) {
      _showSnack(error.toString());
    }
  }

  Future<void> _deleteReport(BugReport report) async {
    Navigator.of(context).pop();
    try {
      await BugReportService.deleteMyReport(report.id);
      if (!mounted) return;
      _showSnack('Issue report deleted.');
      await _loadReports();
    } catch (error) {
      _showSnack(error.toString());
    }
  }

  Future<void> _showEditDialog(BugReport report) async {
    Navigator.of(context).pop();
    final titleController = TextEditingController(text: report.title);
    final descriptionController = TextEditingController(
      text: report.description,
    );
    final deviceInfoController = TextEditingController(
      text: report.deviceInfo ?? '',
    );
    final screenshots = List<String>.from(report.screenshots);
    BugReportCategory selectedCategory = report.category;

    await showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setLocalState) {
            return AlertDialog(
              title: const Text('Edit Report'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: titleController,
                      decoration: const InputDecoration(labelText: 'Title'),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<BugReportCategory>(
                      initialValue: selectedCategory,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: BugReportCategory.values
                          .map(
                            (item) => DropdownMenuItem(
                              value: item,
                              child: Text(_label(item.apiValue)),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) {
                          setLocalState(() => selectedCategory = value);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descriptionController,
                      minLines: 4,
                      maxLines: 6,
                      decoration: const InputDecoration(
                        labelText: 'Description',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: deviceInfoController,
                      minLines: 2,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Device info',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: screenshots
                          .map(
                            (url) => Chip(
                              label: SizedBox(
                                width: 180,
                                child: Text(
                                  url,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              onDeleted: () =>
                                  setLocalState(() => screenshots.remove(url)),
                            ),
                          )
                          .toList(),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () {
                          _showSnack(
                            'Image upload is available while creating reports.',
                          );
                        },
                        icon: const Icon(Icons.info_outline_rounded),
                        label: const Text(
                          'Screenshots can be edited later via upload support',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    try {
                      await BugReportService.updateMyReport(
                        id: report.id,
                        title: titleController.text,
                        description: descriptionController.text,
                        category: selectedCategory,
                        deviceInfo: deviceInfoController.text,
                        screenshots: screenshots,
                      );
                      if (!context.mounted) return;
                      Navigator.pop(context);
                      _showSnack('Issue report updated.');
                      await _loadReports();
                    } catch (error) {
                      _showSnack(error.toString());
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  InputDecoration _inputDecoration(String labelText) {
    return InputDecoration(
      labelText: labelText,
      labelStyle: const TextStyle(color: Color(0xFF757575), fontSize: 14, fontWeight: FontWeight.w500),
      floatingLabelStyle: const TextStyle(color: Color(0xFF1CB162), fontSize: 12, fontWeight: FontWeight.w600),
      filled: true,
      fillColor: const Color(0xFFF9FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0xFF1CB162), width: 1.5),
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F5F2),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F5F2),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF252525),
            size: 22,
          ),
        ),
        title: const Text(
          'Issue Reporting',
          style: TextStyle(
            color: Color(0xFF242424),
            fontWeight: FontWeight.w700,
            fontSize: 20,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFEFEFEF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: TabBar(
              controller: _tabController,
              labelColor: Colors.white,
              unselectedLabelColor: const Color(0xFF757575),
              labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: const Color(0xFF1CB162),
              ),
              dividerColor: Colors.transparent,
              tabs: const [
                Tab(text: 'Submit'),
                Tab(text: 'My Reports'),
              ],
            ),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        child: Padding(
          padding: const EdgeInsets.only(top: 16),
          child: TabBarView(
            controller: _tabController,
            children: [_buildSubmitTab(), _buildReportsTab()],
          ),
        ),
      ),
    );
  }

  Widget _buildSubmitTab() {
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Report an issue',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF242424)),
              ),
              const SizedBox(height: 6),
              const Text(
                'Share bugs, crashes, UI issues, performance problems, or feature requests.',
                style: TextStyle(color: Color(0xFF757575), fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _titleController,
                decoration: _inputDecoration('Title'),
                style: const TextStyle(fontSize: 15),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<BugReportCategory>(
                initialValue: _selectedCategory,
                decoration: _inputDecoration('Category'),
                icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF757575)),
                borderRadius: BorderRadius.circular(16),
                items: BugReportCategory.values
                    .map(
                      (item) => DropdownMenuItem(
                        value: item,
                        child: Text(_label(item.apiValue), style: const TextStyle(fontSize: 15)),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) setState(() => _selectedCategory = value);
                },
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<BugReportPriority>(
                initialValue: _selectedPriority,
                decoration: _inputDecoration('Priority'),
                icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF757575)),
                borderRadius: BorderRadius.circular(16),
                items: BugReportPriority.values
                    .map(
                      (item) => DropdownMenuItem(
                        value: item,
                        child: Text(_label(item.apiValue), style: const TextStyle(fontSize: 15)),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) setState(() => _selectedPriority = value);
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _descriptionController,
                minLines: 4,
                maxLines: 6,
                decoration: _inputDecoration('Description'),
                style: const TextStyle(fontSize: 15),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _deviceInfoController,
                minLines: 2,
                maxLines: 3,
                decoration: _inputDecoration('Device info').copyWith(
                  helperText: 'Android/iPhone model, OS version, app version...',
                  helperStyle: const TextStyle(color: Color(0xFF9A9A9A), fontSize: 11),
                  helperMaxLines: 2,
                ),
                style: const TextStyle(fontSize: 15),
              ),
              const SizedBox(height: 20),
              InkWell(
                onTap: _addScreenshot,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  height: 52,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1CB162).withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF1CB162).withValues(alpha: 0.2), width: 1),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.add_a_photo_outlined, color: Color(0xFF1CB162), size: 20),
                      const SizedBox(width: 8),
                      Text(
                        _screenshots.isEmpty
                            ? 'Add Screenshot'
                            : 'Add Another Screenshot',
                        style: const TextStyle(
                          color: Color(0xFF1CB162),
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_screenshots.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: List.generate(_screenshots.length, (index) {
                    final item = _screenshots[index];
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.file(
                            File(item.path),
                            width: 88,
                            height: 88,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          top: -6,
                          right: -6,
                          child: InkWell(
                            onTap: () =>
                                setState(() => _screenshots.removeAt(index)),
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: const BoxDecoration(
                                color: Color(0xFFFF3B30),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.close_rounded,
                                color: Colors.white,
                                size: 14,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                ),
              ],
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton.icon(
                  onPressed: _isSubmitting ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1CB162),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shadowColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(27),
                    ),
                  ),
                  icon: _isSubmitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.bug_report_rounded, size: 20),
                  label: Text(
                    _isSubmitting ? 'Submitting...' : 'Submit Report',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReportsTab() {
    if (_isLoadingReports) {
      return const Center(
        child: CircularProgressIndicator(
          color: Color(0xFF1CB162),
        ),
      );
    }

    if (_listError != null) {
      return ApiErrorState(onRetry: _loadReports);
    }

    return RefreshIndicator(
      onRefresh: _loadReports,
      color: const Color(0xFF1CB162),
      child: ListView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: [
                _StatusFilterChip(
                  label: 'All',
                  selected: _statusFilter == null,
                  onTap: () {
                    setState(() => _statusFilter = null);
                    _loadReports();
                  },
                ),
                ...BugReportStatus.values.map(
                  (status) => _StatusFilterChip(
                    label: _label(status.apiValue),
                    selected: _statusFilter == status,
                    onTap: () {
                      setState(() => _statusFilter = status);
                      _loadReports();
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_reports.isEmpty)
            _SectionCard(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.assignment_turned_in_outlined, size: 48, color: Color(0xFFB0B0B0)),
                    SizedBox(height: 12),
                    Text(
                      'No reports found',
                      style: TextStyle(
                        color: Color(0xFF8F8F8F),
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ..._reports.map(
              (report) =>
                  _ReportCard(report: report, onTap: () => _openReport(report)),
            ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final Widget child;

  const _SectionCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFEAEAEA), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _StatusFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _StatusFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: const Color(0xFF1CB162).withValues(alpha: 0.15),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: selected ? const Color(0xFF1CB162) : const Color(0xFFEAEAEA),
            width: selected ? 1.5 : 1,
          ),
        ),
        labelStyle: TextStyle(
          color: selected ? const Color(0xFF1CB162) : const Color(0xFF757575),
          fontWeight: FontWeight.bold,
          fontSize: 13,
        ),
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  final BugReport report;
  final VoidCallback onTap;

  const _ReportCard({required this.report, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0xFFEAEAEA)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.01),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        report.title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF242424),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _StatusBadge(
                      label: _label(report.status?.apiValue ?? 'OPEN'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  report.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFF757575), fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _MetaPill(label: _label(report.category.apiValue)),
                    if (report.priority != null) ...[
                      const SizedBox(width: 8),
                      _MetaPill(label: _label(report.priority!.apiValue)),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  final String label;

  const _MetaPill({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Color(0xFF757575),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String label;

  const _StatusBadge({required this.label});

  @override
  Widget build(BuildContext context) {
    final cleanLabel = label.toUpperCase();
    final color = cleanLabel == 'RESOLVED' || cleanLabel == 'CLOSED'
        ? const Color(0xFF10B981)
        : const Color(0xFFF59E0B);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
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

class _ReportDetailSheet extends StatelessWidget {
  final BugReport report;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _ReportDetailSheet({required this.report, this.onEdit, this.onDelete});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFD1D5DB),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              report.title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Color(0xFF242424)),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _StatusBadge(label: _label(report.status?.apiValue ?? 'OPEN')),
                _MetaPill(label: _label(report.category.apiValue)),
                if (report.priority != null)
                  _MetaPill(label: _label(report.priority!.apiValue)),
              ],
            ),
            const SizedBox(height: 16),
            Text(report.description, style: const TextStyle(height: 1.5, color: Color(0xFF242424), fontSize: 14)),
            if ((report.deviceInfo ?? '').isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text(
                'Device Info',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF242424)),
              ),
              const SizedBox(height: 6),
              Text(
                report.deviceInfo!,
                style: const TextStyle(color: Color(0xFF757575), fontSize: 13),
              ),
            ],
            if (report.screenshots.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text(
                'Screenshots',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF242424)),
              ),
              const SizedBox(height: 6),
              ...report.screenshots.map(
                (url) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: SelectableText(
                    url,
                    style: const TextStyle(color: Color(0xFF2563EB), fontSize: 13),
                  ),
                ),
              ),
            ],
            if ((report.adminNotes ?? '').isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text(
                'Admin Notes',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF242424)),
              ),
              const SizedBox(height: 6),
              Text(
                report.adminNotes!,
                style: const TextStyle(color: Color(0xFF757575), fontSize: 13),
              ),
            ],
            if (onEdit != null || onDelete != null) ...[
              const SizedBox(height: 24),
              Row(
                children: [
                  if (onEdit != null)
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: OutlinedButton(
                          onPressed: onEdit,
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFF1CB162)),
                            foregroundColor: const Color(0xFF1CB162),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                          child: const Text('Edit', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        ),
                      ),
                    ),
                  if (onEdit != null && onDelete != null)
                    const SizedBox(width: 12),
                  if (onDelete != null)
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: ElevatedButton(
                          onPressed: onDelete,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFFF3B30),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shadowColor: Colors.transparent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                          child: const Text('Delete', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _label(String value) {
  return value
      .toLowerCase()
      .split('_')
      .map(
        (part) => part.isEmpty
            ? part
            : '${part[0].toUpperCase()}${part.substring(1)}',
      )
      .join(' ');
}
