import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:health_tribe_app/shared/widgets/invite_friend_dialog.dart';
import 'package:intl/intl.dart';

class TribePreviewSheet extends StatefulWidget {
  const TribePreviewSheet({required this.initialTribe});

  final Tribe initialTribe;

  @override
  State<TribePreviewSheet> createState() => TribePreviewSheetState();
}

class TribePreviewSheetState extends State<TribePreviewSheet> {
  final DateFormat _headerDateFormat = DateFormat('dd MMM yyyy');

  late Tribe _tribe;
  List<MemberInfo> _members = const [];
  bool _loading = true;
  bool _actionLoading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tribe = widget.initialTribe;
    _loadPreview();
  }

  Future<void> _loadPreview() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final freshTribe = await TribeService.getTribeDetailWithMembership(
        widget.initialTribe.id,
      );
      List<MemberInfo> members = const [];
      try {
        members = await TribeService.getMembers(widget.initialTribe.id);
      } catch (_) {
        members = const [];
      }

      if (!mounted) return;
      setState(() {
        _tribe = freshTribe;
        _members = members;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _joinTribe() async {
    setState(() => _actionLoading = true);
    try {
      final status = await TribeService.joinTribe(_tribe.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            status == MemberStatus.requested
                ? 'Join request sent'
                : 'You joined ${_tribe.name}',
          ),
        ),
      );
      if (status != MemberStatus.requested) {
        InviteFriendDialog.show(context);
      }
      await _loadPreview();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) {
        setState(() => _actionLoading = false);
      }
    }
  }

  Future<void> _leaveTribe() async {
    setState(() => _actionLoading = true);
    try {
      await TribeService.leaveTribe(_tribe.id);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('You left the community')));
      await _loadPreview();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) {
        setState(() => _actionLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(top: 24, bottom: bottomInset),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.84,
        minChildSize: 0.58,
        maxChildSize: 0.94,
        builder: (context, scrollController) {
          return DecoratedBox(
            decoration: const BoxDecoration(
              color: Color(0xFFF8F7F4),
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 54,
                  height: 5,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD6D2CA),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null
                      ? _buildErrorState()
                      : SingleChildScrollView(
                          controller: scrollController,
                          padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildHeroCard(),
                              const SizedBox(height: 18),
                              _buildSectionTitle('About'),
                              const SizedBox(height: 8),
                              Text(
                                _tribe.description.isNotEmpty
                                    ? _tribe.description
                                    : 'No description provided.',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  height: 1.55,
                                  color: Color(0xFF666666),
                                ),
                              ),
                              const SizedBox(height: 20),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: _buildGuidelinesBlock()),
                                  const SizedBox(width: 14),
                                  Expanded(child: _buildGoalsBlock()),
                                ],
                              ),
                              const SizedBox(height: 20),
                              _buildMembersBlock(),
                              const SizedBox(height: 24),
                            ],
                          ),
                        ),
                ),
                if (!_loading && _error == null) _buildBottomAction(),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildErrorState() {
    return ApiErrorState(onRetry: _loadPreview);
  }

  Widget _buildHeroCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(26),
                ),
                child: SizedBox(
                  height: 138,
                  width: double.infinity,
                  child:
                      _tribe.coverImage != null && _tribe.coverImage!.isNotEmpty
                      ? Image.network(
                          _tribe.coverImage!,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => _buildCoverFallback(),
                        )
                      : _buildCoverFallback(),
                ),
              ),
              Positioned(
                top: 14,
                right: 14,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_tribe.experience != null)
                      Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xAA8E61E8),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          experienceLevelLabel(_tribe.experience!),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _tribe.privacy == PrivacyType.public
                                ? Icons.language
                                : Icons.lock_outline_rounded,
                            size: 13,
                            color: const Color(0xFF1FB35B),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _tribe.privacyLabel,
                            style: const TextStyle(
                              color: Color(0xFF1FB35B),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                bottom: -24,
                left: 18,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 4),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x22000000),
                        blurRadius: 12,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: CircleAvatar(
                    radius: 30,
                    backgroundColor: const Color(0xFFF6EAFE),
                    backgroundImage:
                        _tribe.avatarImage != null &&
                            _tribe.avatarImage!.isNotEmpty
                        ? NetworkImage(_tribe.avatarImage!)
                        : null,
                    child:
                        _tribe.avatarImage == null ||
                            _tribe.avatarImage!.isEmpty
                        ? Text(
                            _tribe.name.isNotEmpty
                                ? _tribe.name[0].toUpperCase()
                                : 'T',
                            style: const TextStyle(
                              color: Color(0xFF8B60E7),
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        : null,
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 34, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _tribe.name,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1C1C1C),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  children: [
                    _buildMetaItem(
                      icon: Icons.calendar_today_outlined,
                      label: _headerDateFormat.format(_tribe.createdAt),
                    ),
                    _buildMetaItem(
                      icon: Icons.people_outline_rounded,
                      label: '${_tribe.memberCount} Members',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaItem({required IconData icon, required String label}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: const Color(0xFF787878)),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            color: Color(0xFF787878),
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _buildGuidelinesBlock() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle('Guidelines'),
        const SizedBox(height: 10),
        if (_tribe.guidelines.isEmpty)
          const Text(
            'No guidelines added.',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF9A9A9A)),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _tribe.guidelines
                .map((guideline) => _buildSoftChip(guideline))
                .toList(),
          ),
      ],
    );
  }

  Widget _buildGoalsBlock() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle('Goals'),
        const SizedBox(height: 10),
        if (_tribe.goals.isEmpty)
          const Text(
            'No goals added.',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF9A9A9A)),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _tribe.goals
                .map(
                  (goal) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.check_box_outlined,
                            size: 15,
                            color: Color(0xFF7B5EA7),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            goalTypeLabel(goal),
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF505050),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
      ],
    );
  }

  Widget _buildMembersBlock() {
    final visibleMembers = _members.take(4).toList();
    final extraCount = _members.length - visibleMembers.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle('Members'),
        const SizedBox(height: 10),
        if (visibleMembers.isEmpty)
          const Text(
            'No members to preview yet.',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF9A9A9A)),
          )
        else
          SizedBox(
            height: 38,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (int i = 0; i < visibleMembers.length; i++)
                  Positioned(
                    left: i * 22,
                    child: _buildMemberAvatar(visibleMembers[i], i),
                  ),
                if (extraCount > 0)
                  Positioned(
                    left: visibleMembers.length * 22,
                    child: Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFFD8C8FF),
                          width: 1.4,
                        ),
                      ),
                      child: Text(
                        '+$extraCount',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF8D62E6),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildMemberAvatar(MemberInfo member, int index) {
    const colors = [
      Color(0xFFFFE3D8),
      Color(0xFFDDF0FF),
      Color(0xFFE9DDFF),
      Color(0xFFFFF0C7),
    ];
    final fallbackText = (member.fullName?.trim().isNotEmpty ?? false)
        ? member.fullName!.trim()[0].toUpperCase()
        : '?';

    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: colors[index % colors.length],
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: member.avatarUrl != null && member.avatarUrl!.isNotEmpty
          ? ClipOval(
              child: Image.network(
                member.avatarUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Center(
                  child: Text(
                    fallbackText,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF525252),
                    ),
                  ),
                ),
              ),
            )
          : Center(
              child: Text(
                fallbackText,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF525252),
                ),
              ),
            ),
    );
  }

  Widget _buildSoftChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF1E6FF),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Color(0xFF8B60E7),
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: Color(0xFF1F1F1F),
      ),
    );
  }

  Widget _buildBottomAction() {
    final canJoin = !_tribe.isOwner && !_tribe.isMember && !_tribe.isRequested;
    final canLeave = _tribe.isMember && !_tribe.isOwner;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
        child: SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            onPressed: _actionLoading
                ? null
                : canJoin
                ? _joinTribe
                : canLeave
                ? _leaveTribe
                : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: canLeave
                  ? Colors.white
                  : const Color(0xFF21B35B),
              foregroundColor: canLeave
                  ? const Color(0xFF3B3B3B)
                  : Colors.white,
              disabledBackgroundColor: _tribe.isRequested
                  ? const Color(0xFFE7E7E7)
                  : const Color(0xFFEDEDED),
              disabledForegroundColor: const Color(0xFF737373),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
                side: canLeave
                    ? const BorderSide(color: Color(0xFFDADADA))
                    : BorderSide.none,
              ),
              elevation: 0,
            ),
            child: _actionLoading
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: canLeave ? const Color(0xFF3B3B3B) : Colors.white,
                    ),
                  )
                : Text(
                    _tribe.isOwner
                        ? 'Your Community'
                        : _tribe.isRequested
                        ? 'Request Pending'
                        : canLeave
                        ? 'Leave Community'
                        : 'Join Now',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildCoverFallback() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFFFE7B8), Color(0xFFFFC9B8), Color(0xFFE4D3FF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
    );
  }
}
