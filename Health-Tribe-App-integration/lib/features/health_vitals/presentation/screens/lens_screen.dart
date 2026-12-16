import 'dart:io';

import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lottie/lottie.dart';

import 'package:health_tribe_app/core/services/health_document_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';

class LensScreen extends StatefulWidget {
  const LensScreen({super.key});

  @override
  State<LensScreen> createState() => _LensScreenState();
}

class _LensScreenState extends State<LensScreen>
    with SingleTickerProviderStateMixin {
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _titleCtrl = TextEditingController();

  File? _pickedFile;
  String? _pickedFileName;
  String? _manualFileUrl;
  String _fileType = 'lab_report';
  bool _uploading = false;
  _UploadStep _step = _UploadStep.idle;
  String? _errorMsg;
  String? _successDocId;

  late final AnimationController _pulseCtrl;
  late final Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(
      begin: 0.95,
      end: 1.05,
    ).animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _titleCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCamera() async {
    if (!await AppPermissionService.requestCamera()) return;

    final file = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 90,
    );
    if (file != null) {
      _setFile(file);
    }
  }

  Future<void> _pickGallery() async {
    if (!await AppPermissionService.requestGalleryImages()) return;

    final file = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
    );
    if (file != null) {
      _setFile(file);
    }
  }

  Future<void> _pickAny() async {
    _showManualUrlDialog();
  }

  void _setFile(XFile file) {
    setState(() {
      _pickedFile = File(file.path);
      _pickedFileName = file.name;
      _manualFileUrl = null;
      _fileType = _inferFileType(file.name);
      _step = _UploadStep.idle;
      _errorMsg = null;
      _successDocId = null;
    });
  }

  String _inferFileType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.pdf')) return 'pdf';
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp')) {
      return 'image';
    }
    return 'lab_report';
  }

  Future<void> _upload() async {
    final hasFile = _pickedFile != null;
    final hasUrl = (_manualFileUrl ?? '').trim().isNotEmpty;
    if (!hasFile && !hasUrl) {
      setState(() => _errorMsg = 'Choose a file or enter a document URL first.');
      return;
    }

    setState(() {
      _uploading = true;
      _errorMsg = null;
      _successDocId = null;
      _step = hasFile ? _UploadStep.uploading : _UploadStep.saving;
    });

    try {
      final title = _titleCtrl.text.trim().isNotEmpty
          ? _titleCtrl.text.trim()
          : (_pickedFileName ?? 'Scanned Document');

      final result = hasFile
          ? await HealthDocumentService.uploadDocumentFile(
              file: _pickedFile!,
              title: title,
              fileType: _fileType,
            )
          : await HealthDocumentService.createDocumentRecord(
              fileUrl: _manualFileUrl!,
              title: title,
              fileType: _fileType,
            );

      if (!mounted) return;
      setState(() {
        _step = _UploadStep.done;
        _uploading = false;
        _successDocId = result.documentId;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _step = _UploadStep.idle;
        _errorMsg = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _reset() {
    setState(() {
      _pickedFile = null;
      _pickedFileName = null;
      _manualFileUrl = null;
      _titleCtrl.clear();
      _fileType = 'lab_report';
      _step = _UploadStep.idle;
      _errorMsg = null;
      _successDocId = null;
    });
  }

  void _showManualUrlDialog() {
    showDialog(
      context: context,
      builder: (_) {
        final ctrl = TextEditingController(text: _manualFileUrl ?? '');
        return AlertDialog(
          title: const Text('Enter File URL'),
          content: TextField(
            controller: ctrl,
            decoration: const InputDecoration(hintText: 'https://...'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final value = ctrl.text.trim();
                if (value.isEmpty) return;
                setState(() {
                  _manualFileUrl = value;
                  _pickedFile = null;
                  _pickedFileName = value.split('/').last;
                  _fileType = _inferFileType(_pickedFileName ?? '');
                  _step = _UploadStep.idle;
                  _errorMsg = null;
                  _successDocId = null;
                });
                Navigator.pop(context);
              },
              child: const Text('Use URL'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? AppColors.darkSurface : AppColors.surface;

    return Scaffold(
      extendBody: true,
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        title: Text(
          'Lens',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : Colors.black87,
          ),
        ),
        centerTitle: true,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
        actions: [
          if (_pickedFile != null ||
              (_manualFileUrl ?? '').isNotEmpty ||
              _step == _UploadStep.done)
            IconButton(
              onPressed: _reset,
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Start over',
            ),
        ],
      ),
      bottomNavigationBar: const Bottomnavigation(activeIndex: 1),
      body: BottomNavSwipeContainer(
        activeIndex: 1,
        child: BottomNavSafeBody(
          top: false,
          child: Stack(
            children: [
              _step == _UploadStep.done
                  ? _buildSuccessView(isDark)
                  : (_pickedFile == null && (_manualFileUrl ?? '').isEmpty)
                  ? _buildPickerView(isDark)
                  : _buildPreviewView(isDark),
              if (_uploading)
                Container(
                  color: Colors.black.withValues(alpha: 0.08),
                  child: Center(
                    child: Lottie.asset(
                      'shutter-lens.json',
                      width: 180,
                      height: 180,
                      repeat: true,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPickerView(bool isDark) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          Center(
            child: ScaleTransition(
              scale: _pulseAnim,
              child: Container(
                width: 160,
                height: 160,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      AppColors.primary.withValues(alpha: 0.15),
                      AppColors.primary.withValues(alpha: 0.03),
                    ],
                  ),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.camera_enhance_rounded,
                  size: 72,
                  color: AppColors.primary,
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Health Lens',
            style: Theme.of(context).textTheme.headlineLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'Scan or upload lab reports, prescriptions, and medical documents. '
            'The report will be stored in your health records and parsed automatically.',
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 40),
          _PickerCard(
            icon: Icons.camera_alt_rounded,
            label: 'Scan Document',
            subtitle: 'Take a photo of your lab report',
            color: AppColors.primary,
            onTap: _pickCamera,
          ),
          const SizedBox(height: 14),
          _PickerCard(
            icon: Icons.photo_library_rounded,
            label: 'Choose from Gallery',
            subtitle: 'Select an image from your phone',
            color: AppColors.info,
            onTap: _pickGallery,
          ),
          const SizedBox(height: 14),
          _PickerCard(
            icon: Icons.link_rounded,
            label: 'Enter Document URL',
            subtitle: 'Paste a URL to a PDF or image',
            color: AppColors.accent,
            onTap: _pickAny,
          ),
          if (_errorMsg != null) ...[
            const SizedBox(height: 20),
            _ErrorBanner(message: _errorMsg!),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewView(bool isDark) {
    final hasFile = _pickedFile != null;
    final previewName = _pickedFileName ?? 'document';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasFile)
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.file(
                _pickedFile!,
                height: 240,
                fit: BoxFit.cover,
              ),
            )
          else
            Container(
              height: 220,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isDark ? AppColors.darkBorder : AppColors.border,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.link_rounded, size: 48, color: AppColors.primary),
                  const SizedBox(height: 12),
                  Text(
                    previewName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _manualFileUrl ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? AppColors.darkBorder : AppColors.border,
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.insert_drive_file_outlined, color: AppColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    previewName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(
              labelText: 'Document Title',
              hintText: 'e.g. Blood Test - March 2026',
            ),
          ),
          const SizedBox(height: 16),
          Text('Document Type', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _TypeChip(
                label: 'Lab Report',
                selected: _fileType == 'lab_report',
                onTap: () => setState(() => _fileType = 'lab_report'),
              ),
              _TypeChip(
                label: 'PDF',
                selected: _fileType == 'pdf',
                onTap: () => setState(() => _fileType = 'pdf'),
              ),
              _TypeChip(
                label: 'Image',
                selected: _fileType == 'image',
                onTap: () => setState(() => _fileType = 'image'),
              ),
            ],
          ),
          const SizedBox(height: 24),
          if (_uploading) ...[
            _StepIndicator(step: _step),
            const SizedBox(height: 20),
          ],
          if (_errorMsg != null) ...[
            _ErrorBanner(message: _errorMsg!),
            const SizedBox(height: 16),
          ],
          ElevatedButton.icon(
            onPressed: _uploading ? null : _upload,
            icon: _uploading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.cloud_upload_rounded),
            label: Text(
              _uploading ? _step.label : 'Upload & Analyze',
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: _reset,
            child: const Text('Choose different file'),
          ),
        ],
      ),
    );
  }

  Widget _buildSuccessView(bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 600),
              curve: Curves.elasticOut,
              builder: (_, value, child) =>
                  Transform.scale(scale: value, child: child),
              child: Container(
                width: 110,
                height: 110,
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.check_circle_rounded,
                  size: 64,
                  color: AppColors.success,
                ),
              ),
            ),
            const SizedBox(height: 28),
            Text(
              'Document Uploaded!',
              style: Theme.of(context).textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              'Your document has been saved to Health Records and parsing has started.',
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            if ((_successDocId ?? '').isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Record ID: $_successDocId',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            const SizedBox(height: 40),
            ElevatedButton.icon(
              icon: const Icon(Icons.camera_alt_rounded),
              label: const Text('Scan Another Document'),
              onPressed: _reset,
            ),
          ],
        ),
      ),
    );
  }
}

enum _UploadStep {
  idle('Idle'),
  uploading('Uploading file...'),
  saving('Saving document...'),
  done('Done');

  final String label;
  const _UploadStep(this.label);
}

class _StepIndicator extends StatelessWidget {
  final _UploadStep step;

  const _StepIndicator({required this.step});

  @override
  Widget build(BuildContext context) {
    final progress = switch (step) {
      _UploadStep.uploading => 0.5,
      _UploadStep.saving => 0.8,
      _UploadStep.done => 1.0,
      _UploadStep.idle => 0.2,
    };

    return Column(
      children: [
        LinearProgressIndicator(
          value: progress,
          backgroundColor: AppColors.border,
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(4),
          minHeight: 6,
        ),
        const SizedBox(height: 8),
        Text(
          step.label,
          style: TextStyle(
            fontSize: 13,
            color: AppColors.primary,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _PickerCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  const _PickerCard({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.border,
              width: 0.8,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TypeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? AppColors.primary
                : AppColors.textMuted.withValues(alpha: 0.3),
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

class _ErrorBanner extends StatelessWidget {
  final String message;

  const _ErrorBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: TextStyle(color: AppColors.error, fontSize: 13),
      ),
    );
  }
}
