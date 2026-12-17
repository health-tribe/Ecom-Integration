import 'dart:io';

import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/community_draft.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/features/community/presentation/screens/community_detail_page.dart';
import 'package:health_tribe_app/features/community/presentation/widgets/communityprofile/tribe_image_editor.dart';
import 'package:image_picker/image_picker.dart';

class CommunityStep6 extends StatefulWidget {
  final CommunityDraft draft;

  const CommunityStep6({super.key, required this.draft});

  @override
  State<CommunityStep6> createState() => _CommunityStep6State();
}

class _CommunityStep6State extends State<CommunityStep6> {
  File? _newCover;
  File? _newAvatar;
  bool _submitting = false;
  String? _validationError;

  bool get _hasSelectedImages => _newCover != null || _newAvatar != null;

  @override
  void initState() {
    super.initState();
    _newCover = _fileFromPath(widget.draft.coverImagePath);
    _newAvatar = _fileFromPath(widget.draft.avatarImagePath);
  }

  File? _fileFromPath(String? path) {
    final normalizedPath = path?.trim();
    if (normalizedPath == null || normalizedPath.isEmpty) {
      return null;
    }

    final file = File(normalizedPath);
    if (!file.existsSync()) {
      return null;
    }
    return file;
  }

  Future<void> _pickImage(bool isCover) async {
    if (_submitting) return;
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
        widget.draft.coverImagePath = file.path;
      } else {
        _newAvatar = file;
        widget.draft.avatarImagePath = file.path;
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

  Future<void> _finish() async {
    final draft = widget.draft;
    final localErrors = draft.validateForCreate();
    if (localErrors.isNotEmpty) {
      setState(() => _validationError = localErrors.join('\n'));
      return;
    }

    setState(() {
      _submitting = true;
      _validationError = null;
    });

    try {
      final nameTaken = await TribeService.isTribeNameTaken(draft.name);
      if (nameTaken) {
        setState(() {
          _validationError =
              'A community with this name already exists. Please choose a different name.';
          _submitting = false;
        });
        return;
      }

      final validation = await TribeService.validateTribe(
        name: draft.name,
        description: draft.description,
      );

      if (!validation.isValid) {
        setState(() {
          _validationError = validation.errors.join('\n');
          _submitting = false;
        });
        return;
      }

      var tribe = await TribeService.createTribe(draft.toCreatePayload());
      final postCreateNotices = <String>[];

      if (_hasSelectedImages) {
        try {
          tribe = await TribeService.saveTribeProfileChanges(
            tribeId: tribe.id,
            name: draft.name,
            description: draft.description,
            coverImageFile: _newCover,
            avatarImageFile: _newAvatar,
          );
        } catch (_) {
          postCreateNotices.add(
            'Cover/profile photo upload failed. You can add images later from Edit Community.',
          );
        }
      }

      final inviteUserIds = draft.validInviteUserIds;

      if (draft.inviteUserIds.isNotEmpty && inviteUserIds.isEmpty) {
        postCreateNotices.add(
          'Invites were skipped because the selected members did not have valid IDs.',
        );
      } else if (inviteUserIds.isNotEmpty) {
        try {
          await TribeService.inviteMembers(tribe.id, inviteUserIds);
          postCreateNotices.add(
            inviteUserIds.length == 1
                ? '1 invite sent.'
                : '${inviteUserIds.length} invites sent.',
          );
        } catch (_) {
          postCreateNotices.add('Invites could not be sent.');
        }
      }

      final completionNotice = postCreateNotices.isEmpty
          ? 'Community created successfully.'
          : 'Community created successfully. ${postCreateNotices.join(' ')}';

      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => CommunityDetailPage(
            tribe: tribe,
            initialNotice: completionNotice,
          ),
        ),
        (route) => route.isFirst,
      );
    } catch (e) {
      if (!mounted) return;
      final message = _friendlyErrorMessage(e);
      setState(() {
        _validationError = message;
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String _friendlyErrorMessage(Object error) {
    final rawMessage = error.toString().replaceFirst(
      RegExp(r'^Exception:\s*'),
      '',
    );
    final normalized = rawMessage.toLowerCase();

    if (normalized.contains('42501')) {
      return 'Community creation was blocked by the backend database policy.\n\nThis usually means the tribe backend is connected to a different Supabase project than the one you are logging into, or the logged-in user does not have a matching profile row in the backend database.';
    }

    if (normalized.contains('401') ||
        normalized.contains('session has expired') ||
        normalized.contains('invalid or expired token') ||
        normalized.contains('invalid token') ||
        normalized.contains('unauthorized')) {
      return 'Community creation could not be completed right now. Please try again.';
    }

    if (normalized.contains('403') ||
        normalized.contains('forbidden') ||
        normalized.contains('permission')) {
      return 'Community creation was denied by the server. Please make sure your account is fully set up and has permission to create communities.';
    }

    if (normalized.contains('409') ||
        normalized.contains('already exists') ||
        normalized.contains('conflict')) {
      return 'A community with this name already exists. Please choose a different name.';
    }

    if (normalized.contains('500') ||
        normalized.contains('server failed to process the request')) {
      return 'Community creation failed because the server returned an internal error. Please try again in a moment. If it keeps happening, the tribe backend needs to be checked.';
    }

    return rawMessage;
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    return Scaffold(
      backgroundColor: const Color(0xFFF6F6F6),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F6F6),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            color: Colors.black,
            size: 20,
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Column(
          children: [
            const Text(
              'Create Community',
              style: TextStyle(
                color: Colors.black,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              'Step 6 of 6',
              style: TextStyle(
                color: Colors.grey.shade500,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 8),
                    _buildStepProgress(6, 6),
                    const SizedBox(height: 16),
                    TribeImageEditor(
                      newCover: _newCover,
                      newAvatar: _newAvatar,
                      currentCoverUrl: null,
                      currentAvatarUrl: null,
                      loading: _submitting,
                      onPickCover: () => _pickImage(true),
                      onPickAvatar: () => _pickImage(false),
                    ),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF4F7F5),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        _hasSelectedImages
                            ? 'Selected images will be uploaded when you finish creating this community.'
                            : 'Optional: add cover and profile photos now or add them later from Edit Community.',
                        style: TextStyle(
                          color: Colors.grey.shade700,
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    _buildPreviewCard(draft),
                    if (_validationError != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFECEC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFFFD6D6)),
                        ),
                        child: Text(
                          _validationError!,
                          style: const TextStyle(
                            color: Color(0xFFB42318),
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: _submitting ? null : _finish,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF34A853),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                    elevation: 0,
                  ),
                  child: _submitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Finish',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreviewCard(CommunityDraft draft) {
    final goals = draft.goals.take(2).map(goalTypeLabel).toList();
    final membersToRender = draft.inviteUserIds.take(3).toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFEAE2FF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.75),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.person_outline_rounded,
                    color: Color(0xFF5C5C5C),
                    size: 18,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        draft.name.trim().isEmpty ? 'New Community' : draft.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1F1F1F),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ...goals.map(
                            (goal) => Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.circle,
                                  size: 5,
                                  color: Color(0xFF6F6F6F),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  goal,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF6F6F6F),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (goals.isEmpty && draft.tags.isNotEmpty)
                            ...draft.tags.take(2).map(
                              (tag) => Text(
                                '#$tag',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF6F6F6F),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF9B6CFF),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    experienceLevelLabel(draft.experience),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text(
                'Description',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF262626),
                ),
              ),
              const Spacer(),
              const Icon(
                Icons.public,
                size: 14,
                color: Color(0xFF2CB24E),
              ),
              const SizedBox(width: 4),
              Text(
                _privacyLabel(draft.privacy),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF2CB24E),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            draft.description.trim().isEmpty
                ? 'No description provided yet.'
                : draft.description.trim(),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12.5,
              color: Color(0xFF6F6F6F),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Guidelines',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF262626),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (draft.guidelines.isEmpty)
                      const Text(
                        'No guidelines selected.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF9A9A9A),
                        ),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: draft.guidelines.take(3).map(_chip).toList(),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              SizedBox(
                width: 108,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Members',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF262626),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (membersToRender.isEmpty)
                      const Text(
                        'No invites',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF9A9A9A),
                        ),
                      )
                    else
                      SizedBox(
                        height: 30,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            for (int i = 0; i < membersToRender.length; i++)
                              Positioned(
                                left: i * 20,
                                child: _buildMemberAvatar(
                                  membersToRender[i],
                                  i,
                                ),
                              ),
                            if (draft.inviteUserIds.length > 3)
                              Positioned(
                                left: membersToRender.length * 20,
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: const Color(0xFFD1C1FA),
                                      width: 1.2,
                                    ),
                                  ),
                                  child: Text(
                                    '+${draft.inviteUserIds.length - 3}',
                                    style: const TextStyle(
                                      color: Color(0xFF8D62E6),
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMemberAvatar(String source, int index) {
    const avatarColors = [
      Color(0xFFFFD5C9),
      Color(0xFFC9E8FF),
      Color(0xFFE6D6FF),
    ];
    final color = avatarColors[index % avatarColors.length];
    final letter = source.isEmpty ? '?' : source[0].toUpperCase();
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 1.2),
      ),
      child: Text(
        letter,
        style: const TextStyle(
          color: Color(0xFF4A4A4A),
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _chip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFECDFFF),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Color(0xFF7D56CC),
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  String _privacyLabel(PrivacyType privacy) {
    switch (privacy) {
      case PrivacyType.private:
        return 'Private';
      case PrivacyType.inviteOnly:
        return 'Invite Only';
      case PrivacyType.public:
        return 'Public';
    }
  }

  Widget _buildStepProgress(int current, int total) {
    return Row(
      children: List.generate(total, (i) {
        return Expanded(
          child: Container(
            height: 7,
            margin: EdgeInsets.only(right: i < total - 1 ? 8 : 0),
            decoration: BoxDecoration(
              color: i < current ? const Color(0xFF1FB35B) : Colors.grey.shade300,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        );
      }),
    );
  }
}
