import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import '../../widgets/communityprofile/tribe_image_editor.dart';

enum EditCommunityScreenResult { deleted }

class EditCommunityScreen extends StatefulWidget {
  final Tribe tribe;
  const EditCommunityScreen({super.key, required this.tribe});

  @override
  State<EditCommunityScreen> createState() => _EditCommunityScreenState();
}

class _EditCommunityScreenState extends State<EditCommunityScreen> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  File? _newCover;
  File? _newAvatar;

  bool _saving = false;
  bool _deleting = false;

  bool get _isBusy => _saving || _deleting;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.tribe.name);
    _descCtrl = TextEditingController(text: widget.tribe.description);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage(bool isCover) async {
    if (_isBusy) return;
    final source = await _chooseImageSource();
    if (source == null || !mounted) return;

    final file = await TribeService.pickImage(
      isCover: isCover,
      source: source,
    );
    if (file == null || !mounted) return;

    setState(() {
      if (isCover) {
        _newCover = file;
      } else {
        _newAvatar = file;
      }
    });
  }

  Future<ImageSource?> _chooseImageSource() {
    return showModalBottomSheet<ImageSource>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined),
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
        );
      },
    );
  }

  Future<void> _save() async {
    if (_isBusy) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tribe name is required')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final normalizedInputName = _normalizeName(name);
      final normalizedCurrentName = _normalizeName(widget.tribe.name);

      if (normalizedInputName != normalizedCurrentName) {
        final nameTaken = await TribeService.isTribeNameTaken(
          name,
          excludeTribeId: widget.tribe.id,
        );

        if (nameTaken) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'A community with this name already exists. Please choose a different name.',
                ),
              ),
            );
          }
          return;
        }
      }

      final updated = await TribeService.saveTribeProfileChanges(
        tribeId: widget.tribe.id,
        name: name,
        description: _descCtrl.text.trim(),
        coverImageFile: _newCover,
        avatarImageFile: _newAvatar,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Community updated!')),
        );
        Navigator.pop(context, updated);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_friendlyErrorMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDeleteTribe() async {
    if (_isBusy) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Delete Tribe'),
        content: const Text(
          'Are you sure you want to delete this tribe? This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    try {
      await TribeService.deleteTribe(widget.tribe.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Community deleted')),
      );
      Navigator.pop(context, EditCommunityScreenResult.deleted);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to delete community: $e')),
      );
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  String _friendlyErrorMessage(Object error) {
    final rawMessage = error.toString().replaceFirst(
      RegExp(r'^Exception:\s*'),
      '',
    );
    final normalized = rawMessage.toLowerCase();

    if (normalized.contains('409') ||
        normalized.contains('already exists') ||
        normalized.contains('conflict')) {
      return 'A community with this name already exists. Please choose a different name.';
    }

    return 'Failed to update community: $rawMessage';
  }

  String _normalizeName(String value) {
    return value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);

    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: const Text('Edit Community'),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0,
      ),
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.only(
            bottom: mediaQuery.viewInsets.bottom + 24,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TribeImageEditor(
                newCover: _newCover,
                newAvatar: _newAvatar,
                currentCoverUrl: widget.tribe.coverImage,
                currentAvatarUrl: widget.tribe.avatarImage,
                loading: _isBusy,
                onPickCover: () => _pickImage(true),
                onPickAvatar: () => _pickImage(false),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF4F7F5),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        _newCover != null || _newAvatar != null
                            ? 'New tribe images will be uploaded when you save your changes.'
                            : 'Tap the cover or avatar to choose new tribe images.',
                        style: TextStyle(
                          color: Colors.grey.shade700,
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    _label('Tribe Name'),
                    _field(_nameCtrl, 'Enter tribe name'),
                    const SizedBox(height: 16),
                    _label('About'),
                    TextField(
                      controller: _descCtrl,
                      maxLines: 5,
                      decoration: _inputDecoration('Describe your community...'),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _isBusy ? null : _confirmDeleteTribe,
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Colors.red),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        icon: _deleting
                            ? const SizedBox(
                                height: 16,
                                width: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.red,
                                ),
                              )
                            : const Icon(Icons.delete_outline, color: Colors.red),
                        label: Text(
                          _deleting ? 'Deleting...' : 'Delete Tribe',
                          style: const TextStyle(
                            color: Colors.red,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: mediaQuery.viewInsets.bottom),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _isBusy ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF34A853),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: _saving
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'Save Changes',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      );

  Widget _field(TextEditingController ctrl, String hint) => TextField(
        controller: ctrl,
        decoration: _inputDecoration(hint),
      );

  InputDecoration _inputDecoration(String hint) => InputDecoration(
        hintText: hint,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF34A853)),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      );
}
