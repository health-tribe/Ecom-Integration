import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/utils/phone_number_formatter.dart';
import 'package:health_tribe_app/features/auth/screens/change_password_otp_page.dart';
import 'package:image_picker/image_picker.dart';

class EditProfilePage extends ConsumerStatefulWidget {
  final String initialEmail;
  final String initialPhone;
  final String initialName;
  final String initialAvatarUrl;
  final String initialBio;

  const EditProfilePage({
    super.key,
    required this.initialEmail,
    required this.initialPhone,
    required this.initialName,
    required this.initialAvatarUrl,
    required this.initialBio,
  });

  @override
  ConsumerState<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends ConsumerState<EditProfilePage> {
  late final TextEditingController _emailController;
  late final TextEditingController _phoneController;
  late final TextEditingController _nameController;
  late final TextEditingController _bioController;
  final ImagePicker _imagePicker = ImagePicker();
  File? _selectedAvatarFile;
  late String _avatarUrl;
  bool _avatarRemoved = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail);
    _phoneController = TextEditingController(text: widget.initialPhone);
    _nameController = TextEditingController(text: widget.initialName);
    _bioController = TextEditingController(text: widget.initialBio);
    _avatarUrl = widget.initialAvatarUrl.trim();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _phoneController.dispose();
    _nameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    TextInput.finishAutofillContext();

    final phone = _phoneController.text.trim();
    final name = _nameController.text.trim();

    if (name.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Name is required.')));
      return;
    }

    setState(() => _saving = true);
    final auth = ref.read(authProvider);
    final profileResponse = await auth.updateProfileDetails(
      mobileNo: phone,
      fullName: name,
      bio: _bioController.text.trim(),
      avatarUrl: _avatarUrl,
      avatarFile: _selectedAvatarFile,
      clearAvatar: _avatarRemoved,
    );

    if (!mounted) return;
    if (!profileResponse.success) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(profileResponse.error ?? 'Failed to update profile.'),
        ),
      );
      return;
    }

    setState(() => _saving = false);

    final responseData = profileResponse.data;
    String successMessage = 'Profile updated successfully.';
    if (responseData is Map) {
      final savedLocally = responseData['saved_locally'] == true;
      if (savedLocally) {
        successMessage = 'Saved locally. Profile API is unavailable right now.';
      }
    }

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(successMessage)));
    Navigator.of(context).pop(true);
  }

  Future<void> _openChangePassword() async {
    if (_saving) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ChangePasswordOtpPage()),
    );
  }

  Future<void> _showAvatarSourceSheet() async {
    if (_saving) return;

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: const Color(0xFFF6F5F2),
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take photo'),
              onTap: () => Navigator.of(context).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.of(context).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );

    if (source == null) return;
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
      setState(() {
        _selectedAvatarFile = File(picked.path);
        _avatarRemoved = false;
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to select image. Please retry.')),
      );
    }
  }

  bool get _hasAvatar => _selectedAvatarFile != null || _avatarUrl.isNotEmpty;

  Future<void> _deleteAvatar() async {
    if (_saving || !_hasAvatar) return;

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Profile Photo'),
        content: const Text('This will remove your current profile photo.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Color(0xFFDD5B52)),
            ),
          ),
        ],
      ),
    );

    if (!mounted || shouldDelete != true) return;
    setState(() {
      _selectedAvatarFile = null;
      _avatarUrl = '';
      _avatarRemoved = true;
    });
  }

  String _avatarInitials() {
    final name = _nameController.text.trim();
    if (name.isEmpty) return 'U';
    final initials = name
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part[0].toUpperCase())
        .join();
    return initials.isEmpty ? 'U' : initials;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F5F2),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F5F2),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF252525),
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
        top: false,
        child: AutofillGroup(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Update your profile details',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF262626),
                ),
              ),
              const SizedBox(height: 18),
              Center(
                child: Column(
                  children: [
                    Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: const Color(0xFFE4E4E4),
                          width: 2,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _selectedAvatarFile != null
                          ? Image.file(_selectedAvatarFile!, fit: BoxFit.cover)
                          : _avatarUrl.isNotEmpty
                          ? AuthenticatedCachedImage(
                              imageUrl: _avatarUrl,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) =>
                                  _AvatarFallback(initials: _avatarInitials()),
                            )
                          : _AvatarFallback(initials: _avatarInitials()),
                    ),
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: _saving ? null : _showAvatarSourceSheet,
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF2D6A4F),
                      ),
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: const Text('Change profile photo'),
                    ),
                    TextButton.icon(
                      onPressed: _saving || !_hasAvatar ? null : _deleteAvatar,
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: Color(0xFFDD5B52),
                      ),
                      label: const Text(
                        'Delete photo',
                        style: TextStyle(color: Color(0xFFDD5B52)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              _EditField(
                controller: _emailController,
                label: 'Email',
                keyboardType: TextInputType.emailAddress,
                readOnly: true,
              ),
              const SizedBox(height: 14),
              _EditField(
                controller: _phoneController,
                label: 'Phone Number',
                keyboardType: TextInputType.phone,
                autofillHints: const [
                  AutofillHints.telephoneNumber,
                  AutofillHints.telephoneNumberNational,
                  AutofillHints.telephoneNumberDevice,
                ],
                inputFormatters: const [IndianPhoneNumberAutofillFormatter()],
              ),
              const SizedBox(height: 14),
              _EditField(controller: _nameController, label: 'Name'),
              const SizedBox(height: 14),
              _EditField(
                controller: _bioController,
                label: 'Bio/Caption',
                maxLines: 4,
                hintText: 'i.e My like to ride .....',
              ),
              const SizedBox(height: 14),
              // OTP-based password change opens its own screen (v4.2 flow:
              // /api/user/changepassword/request-otp → /api/user/changepassword)
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: _saving ? null : _openChangePassword,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        const Icon(Icons.lock_outline, color: Color(0xFF2D6A4F)),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Change Password',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF333333),
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Verify with an OTP sent to your mobile',
                                style: TextStyle(fontSize: 12, color: Color(0xFF6B6B6B)),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right, color: Colors.grey.shade500),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _saving ? null : _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2D6A4F),
                    disabledBackgroundColor: const Color(0xFF95D5B2),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Save Changes',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                ),
              ),
            ],
          ),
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
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Color(0xFF585858),
          ),
        ),
      ),
    );
  }
}

class _EditField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? hintText;
  final int maxLines;
  final TextInputType? keyboardType;
  final bool readOnly;
  final bool obscureText;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final Widget? suffixIcon;

  const _EditField({
    required this.controller,
    required this.label,
    this.hintText,
    this.maxLines = 1,
    this.keyboardType,
    this.readOnly = false,
    this.obscureText = false,
    this.autofillHints,
    this.inputFormatters,
    this.suffixIcon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Color(0xFF444444),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: controller,
            maxLines: maxLines,
            keyboardType: keyboardType,
            readOnly: readOnly,
            obscureText: obscureText,
            autofillHints: autofillHints,
            inputFormatters: inputFormatters,
            decoration: InputDecoration(
              hintText: hintText,
              isDense: true,
              border: InputBorder.none,
              hintStyle: const TextStyle(color: Color(0xFFB0B0B0)),
              suffixIcon: suffixIcon,
            ),
            style: TextStyle(
              fontSize: 15,
              color: readOnly
                  ? const Color(0xFF8F8F8F)
                  : const Color(0xFF232323),
            ),
          ),
        ],
      ),
    );
  }
}

BoxDecoration _cardDecoration() {
  return BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(22),
    border: Border.all(color: const Color(0xFFEAEAEA), width: 1),
  );
}
