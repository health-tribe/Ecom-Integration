import 'dart:io';
import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/network/authenticated_media.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:image_picker/image_picker.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/profile_avatar_preview_page.dart';

class ProfileEditPage extends ConsumerStatefulWidget {
  final String initialName;
  final String initialAvatarUrl;
  final String initialBio;
  final bool avatarQuickEdit;

  const ProfileEditPage({
    super.key,
    required this.initialName,
    required this.initialAvatarUrl,
    required this.initialBio,
    this.avatarQuickEdit = false,
  });

  @override
  ConsumerState<ProfileEditPage> createState() => _ProfileEditPageState();
}

class _ProfileEditPageState extends ConsumerState<ProfileEditPage> {
  late final TextEditingController _usernameController;
  late final TextEditingController _bioController;
  final ImagePicker _imagePicker = ImagePicker();
  File? _selectedAvatarFile;
  late String _avatarUrl;
  bool _avatarRemoved = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _usernameController = TextEditingController(text: widget.initialName);
    _bioController = TextEditingController(text: widget.initialBio);
    _avatarUrl = widget.initialAvatarUrl;
    if (widget.avatarQuickEdit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showAvatarSourceSheet();
      });
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  bool get _hasChanges {
    final nameChanged = _usernameController.text.trim() != widget.initialName;
    final bioChanged = _bioController.text.trim() != widget.initialBio;
    final avatarChanged = _selectedAvatarFile != null || _avatarRemoved;
    return nameChanged || bioChanged || avatarChanged;
  }

  Future<void> _showAvatarSourceSheet() async {
    if (_saving) return;

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: const Color(0xFFF9F9F9),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(
                Icons.photo_camera_outlined,
                color: Color(0xFF242424),
              ),
              title: const Text(
                'Take photo',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              onTap: () => Navigator.of(context).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(
                Icons.photo_library_outlined,
                color: Color(0xFF242424),
              ),
              title: const Text(
                'Choose from gallery',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              onTap: () => Navigator.of(context).pop(ImageSource.gallery),
            ),
            if (!widget.avatarQuickEdit &&
                (_avatarUrl.isNotEmpty || _selectedAvatarFile != null))
              ListTile(
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  'Delete photo',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  _deleteAvatar();
                },
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );

    if (source == null) {
      if (widget.avatarQuickEdit && mounted) Navigator.of(context).pop(false);
      return;
    }
    await _pickAvatar(source);
  }

  Future<void> _pickAvatar(ImageSource source) async {
    try {
      if (source == ImageSource.camera &&
          !await AppPermissionService.requestCamera()) {
        return;
      }

      if (source == ImageSource.gallery &&
          !await AppPermissionService.requestGalleryImages()) {
        return;
      }

      final picked = await _imagePicker.pickImage(
        source: source,
        imageQuality: 92,
        maxWidth: 1800,
      );
      if (picked == null || !mounted) return;

      final File? croppedFile = await Navigator.of(context).push<File>(
        MaterialPageRoute(
          builder: (_) => ProfileAvatarPreviewPage(imagePath: picked.path),
        ),
      );

      if (!mounted) return;
      if (croppedFile == null) {
        if (widget.avatarQuickEdit) Navigator.of(context).pop(false);
        return;
      }

      setState(() {
        _selectedAvatarFile = croppedFile;
        _avatarRemoved = false;
      });
      if (widget.avatarQuickEdit) await _save();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to select image. Please retry.')),
      );
    }
  }

  void _deleteAvatar() {
    setState(() {
      _selectedAvatarFile = null;
      _avatarUrl = '';
      _avatarRemoved = true;
    });
  }

  Future<void> _save() async {
    if (!_hasChanges || _saving) return;

    FocusScope.of(context).unfocus();
    final name = _usernameController.text.trim();
    final bio = _bioController.text.trim();

    if (name.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Username is required.')));
      return;
    }

    setState(() => _saving = true);
    final auth = ref.read(authProvider);
    final response = await auth.updateProfileDetails(
      fullName: name,
      bio: bio,
      avatarUrl: _avatarUrl,
      avatarFile: _selectedAvatarFile,
      clearAvatar: _avatarRemoved,
    );

    if (!mounted) return;
    setState(() => _saving = false);

    if (!response.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(response.error ?? 'Failed to update profile.')),
      );
      return;
    }

    clearAuthenticatedMediaCache();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Profile updated successfully.')),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final initials = widget.initialName.isEmpty
        ? 'U'
        : widget.initialName
              .trim()
              .split(RegExp(r'\s+'))
              .where((part) => part.isNotEmpty)
              .take(2)
              .map((part) => part[0].toUpperCase())
              .join();

    final hasChanges = _hasChanges;

    return Scaffold(
      backgroundColor: const Color(0xFFF9F9F9),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF9F9F9),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF242424),
            size: 22,
          ),
        ),
        title: const Text(
          'Edit Profile',
          style: TextStyle(
            color: Color(0xFF242424),
            fontWeight: FontWeight.w700,
            fontSize: 20,
          ),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Avatar edit section
              Center(
                child: Stack(
                  children: [
                    Container(
                      width: 104,
                      height: 104,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF2F2F2),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white, width: 4),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.04),
                            blurRadius: 6,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _selectedAvatarFile != null
                          ? Image.file(_selectedAvatarFile!, fit: BoxFit.cover)
                          : _avatarUrl.isNotEmpty
                          ? AuthenticatedCachedImage(
                              imageUrl: _avatarUrl,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) =>
                                  _AvatarFallback(initials: initials),
                            )
                          : _AvatarFallback(initials: initials),
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: GestureDetector(
                        onTap: _saving ? null : _showAvatarSourceSheet,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.1),
                                blurRadius: 4,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.edit,
                            size: 16,
                            color: Color(0xFF242424),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 32),

              // Username input
              const Text(
                'Username',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF6E6E6E),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E2E2), width: 1),
                ),
                child: TextField(
                  controller: _usernameController,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    border: InputBorder.none,
                    isDense: true,
                  ),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF242424),
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // Bio/Caption input
              const Text(
                'Bio/Caption',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF6E6E6E),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                height: 120,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E2E2), width: 1),
                ),
                child: TextField(
                  controller: _bioController,
                  maxLines: null,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: 'i.e My like to ride .....',
                    hintStyle: TextStyle(
                      color: Color(0xFFB0B0B0),
                      fontSize: 14,
                    ),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    border: InputBorder.none,
                  ),
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF242424),
                  ),
                ),
              ),
              const SizedBox(height: 48),

              // Save Button
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: (hasChanges && !_saving) ? _save : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF14AE5C),
                    disabledBackgroundColor: const Color(0xFFD1D1D6),
                    foregroundColor: Colors.white,
                    disabledForegroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(26),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Save',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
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
}

class _AvatarFallback extends StatelessWidget {
  final String initials;

  const _AvatarFallback({required this.initials});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFE9E6E0), Color(0xFFDCD7CC)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Text(
          initials,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: Color(0xFF585858),
          ),
        ),
      ),
    );
  }
}
