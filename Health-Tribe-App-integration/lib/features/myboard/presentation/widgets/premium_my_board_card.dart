import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/orchestration/board_api_orchestrator.dart';
import 'package:health_tribe_app/core/models/board_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:image_picker/image_picker.dart';
import 'package:health_tribe_app/core/services/board_service.dart';

class PremiumMyBoardCard extends StatefulWidget {
  final String? avatarUrl;
  final String? avatarSeed;
  final String? displayName;

  const PremiumMyBoardCard({
    super.key,
    this.avatarUrl,
    this.avatarSeed,
    this.displayName,
  });

  @override
  State<PremiumMyBoardCard> createState() => _PremiumMyBoardCardState();
}

class _PremiumMyBoardCardState extends State<PremiumMyBoardCard>
    with TickerProviderStateMixin {
  static const double _collapsedBoardHeight = 230;
  static const double _expandedBoardHeight = 720;

  bool isEditing = false;
  bool isBoardExpanded = false;
  String activePreset = 'ocean';
  String theme = 'blue';
  String profileName = 'Tima Bouzid';
  String nameFont = 'sans';
  String nameEffect = 'none';
  String cardShape = 'waves';
  String profileShape = 'circle';
  String floatingEffect = 'none';
  String interactiveFx = 'none';
  String activeBadge = 'none';
  String achievementBadge = 'runner';
  int boardYear = 0;
  int boardProgress = 0;
  int currentSlide = 0;
  bool _isLoadingBoard = true;
  bool _isSavingBoard = false;
  bool _hasAnimatedCardEntrance = false;
  String? _backgroundImageUrl;
  String? _profileAvatarUrl;
  String? _boardUserId;
  String? _boardError;
  Color? _effectColorOverride;
  double _rotateX = 0;
  double _rotateY = 0;

  late AnimationController _starController;
  late AnimationController _waveSlowController;
  late AnimationController _waveFastController;
  late AnimationController _cardEntranceController;
  late AnimationController _expandController;
  late AnimationController _editPanelController;
  late Animation<Offset> _cardSlideAnim;
  late Animation<double> _cardFadeAnim;
  late Animation<double> _starAnim;
  late Animation<double> _expandAnim;
  late Animation<double> _editPanelAnim;

  final PageController _pageController = PageController();
  final ImagePicker _picker = ImagePicker();
  final BoardApiOrchestrator _boardApiOrchestrator = BoardApiOrchestrator();
  Timer? _carouselTimer;

  _PremiumTheme get currentTheme => _PremiumTheme.themes[theme]!;
  Color get boardEffectColor => _effectColorOverride ?? currentTheme.accent;
  String? get _resolvedAvatarUrl =>
      _firstNonEmpty([_profileAvatarUrl, widget.avatarUrl]);
  List<_PremiumPostData> _posts = [];
  /*
  String get _personalityLabel => switch (_activeCharacter) {
    'star' => 'Dreamer',
    'hexagon' => 'Snoorlax',
    'leaf' => 'Naturist',
    'crown' => 'Chiller',
    _ => 'Flooty',
  };
  */

  static const Set<String> _themeOptions = {
    'blue',
    'purple',
    'rose',
    'green',
    'orange',
    'dark',
  };

  static const List<_BoardThemePreset> _themePresets = [
    _BoardThemePreset(
      id: 'ocean',
      name: 'Ocean Blue',
      icon: '🌊',
      theme: 'blue',
      shape: 'waves',
    ),
    _BoardThemePreset(
      id: 'nature',
      name: 'Eco Green',
      icon: '🍃',
      theme: 'green',
      shape: 'sharp',
    ),
    _BoardThemePreset(
      id: 'sunset',
      name: 'Sunset Orange',
      icon: '🌇',
      theme: 'orange',
      shape: 'fluid',
    ),
    _BoardThemePreset(
      id: 'blush',
      name: 'Blush Rose',
      icon: '🌸',
      theme: 'rose',
      shape: 'rounded',
    ),
    _BoardThemePreset(
      id: 'cyber',
      name: 'Cyber Purple',
      icon: '🤖',
      theme: 'purple',
      shape: 'hexagon',
    ),
    _BoardThemePreset(
      id: 'midnight',
      name: 'After Dark',
      icon: '🌙',
      theme: 'dark',
      shape: 'sharp',
    ),
  ];

  static const List<String> _bannerLibraryImages = [
    'https://images.unsplash.com/photo-1557672172-298e090bd0f1?q=80&w=1200&auto=format&fit=crop',
    'https://images.unsplash.com/photo-1538370965046-79c0d6907d47?q=80&w=1200&auto=format&fit=crop',
    'https://images.unsplash.com/photo-1604871000636-074fa5117945?q=80&w=1200&auto=format&fit=crop',
    'https://images.unsplash.com/photo-1550684376-efcbd6e3f031?q=80&w=1200&auto=format&fit=crop',
    'https://images.unsplash.com/photo-1507608616759-54f48f0af0ee?q=80&w=1200&auto=format&fit=crop',
  ];

  static const Set<String> _nameFontOptions = {
    'sans',
    'serif',
    'mono',
    'display',
    'handwriting',
  };

  static const Set<String> _nameEffectOptions = {
    'none',
    'glow',
    'shadow',
    'neon',
    'gradient',
    'sparkle',
    'float',
    'pulse',
    'bounce',
  };

  static const Set<String> _cardShapeOptions = {
    'waves',
    'fluid',
    'rounded',
    'sharp',
    'circle',
    'hexagon',
  };

  static const Set<String> _profileShapeOptions = {
    'waves',
    'fluid',
    'circle',
    'rounded',
    'hexagon',
    'sharp',
  };

  static const Set<String> _floatingEffectOptions = {
    'none',
    'glow',
    'shadow',
    'neon',
    'gradient',
    'sparkle',
    'float',
    'pulse',
    'bounce',
  };

  static const Set<String> _interactiveFxOptions = {
    'none',
    'glow',
    'shadow',
    'neon',
    'gradient',
    'confetti',
    'sparkle',
    'float',
    'pulse',
    'bounce',
  };

  static const Set<String> _activeBadgeOptions = {
    'none',
    'star',
    'fire',
    'trophy',
    'crown',
    'streak_7',
  };

  @override
  void initState() {
    super.initState();
    final seedName = widget.displayName?.trim();
    if (seedName != null && seedName.isNotEmpty) {
      profileName = seedName;
    }
    _starController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat(reverse: true);
    _waveSlowController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    )..repeat();
    _waveFastController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat();
    _cardEntranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..value = 0.0;
    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..value = 0.0;
    _editPanelController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    )..value = 0.0;
    _starAnim = Tween<double>(begin: 0, end: 8).animate(
      CurvedAnimation(parent: _starController, curve: Curves.easeInOut),
    );
    final cardEntranceCurve = CurvedAnimation(
      parent: _cardEntranceController,
      curve: Curves.easeOutCubic,
    );
    _cardSlideAnim = Tween<Offset>(
      begin: const Offset(0, 0.12),
      end: Offset.zero,
    ).animate(cardEntranceCurve);
    _cardFadeAnim = Tween<double>(begin: 0, end: 1).animate(cardEntranceCurve);
    _expandAnim = CurvedAnimation(
      parent: _expandController,
      curve: Curves.easeOutBack,
      reverseCurve: Curves.easeInOutCubic,
    );
    _editPanelAnim = CurvedAnimation(
      parent: _editPanelController,
      curve: Curves.easeOut,
    );
    _loadBoard();
    _startCarouselTimer();
  }

  void _startCarouselTimer() {
    _carouselTimer?.cancel();
    if (!isEditing && isBoardExpanded && _posts.length > 1) {
      _carouselTimer = Timer.periodic(const Duration(milliseconds: 4000), (_) {
        if (!mounted) return;
        final next = (currentSlide + 1) % _posts.length;
        setState(() => currentSlide = next);
        _pageController.animateToPage(
          next,
          duration: const Duration(milliseconds: 1200),
          curve: Curves.easeInOutCubic,
        );
      });
    }
  }

  Future<void> _loadBoard() async {
    final cachedBoard = await BoardService.getCachedMyBoard();
    if (cachedBoard != null && mounted) {
      setState(() {
        _applyBoardData(cachedBoard);
        _isLoadingBoard = false;
      });
      _startCarouselTimer();
      if (!_hasAnimatedCardEntrance) {
        _hasAnimatedCardEntrance = true;
        _cardEntranceController.forward(from: 0);
      }
    }

    if (!await _hasAuthToken()) {
      if (mounted && cachedBoard == null) {
        setState(() => _isLoadingBoard = false);
        if (!_hasAnimatedCardEntrance) {
          _hasAnimatedCardEntrance = true;
          _cardEntranceController.forward(from: 0);
        }
      }
      return;
    }

    try {
      final board = await BoardService.getMyBoard();
      if (!mounted) return;
      setState(() {
        _applyBoardData(board);
        _isLoadingBoard = false;
      });
      _startCarouselTimer();
    } catch (error) {
      if (!mounted) return;
      if (cachedBoard == null) {
        setState(() {
          _boardError = error.toString();
        });
      }
    } finally {
      if (mounted && cachedBoard == null) {
        setState(() {
          _isLoadingBoard = false;
        });
        if (!_hasAnimatedCardEntrance) {
          _hasAnimatedCardEntrance = true;
          _cardEntranceController.forward(from: 0);
        }
      }
    }
  }

  Future<bool> _hasAuthToken() async {
    final token = await ApiService.accessToken;
    return token != null && token.trim().isNotEmpty;
  }

  bool _isLocalImagePath(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    return !normalized.startsWith('http://') &&
        !normalized.startsWith('https://') &&
        !normalized.startsWith('assets/');
  }

  Widget _buildBoardImage(
    String imageUrl, {
    BoxFit fit = BoxFit.cover,
    Widget? placeholder,
    Widget? errorWidget,
  }) {
    if (_isLocalImagePath(imageUrl)) {
      return Image.file(
        File(imageUrl),
        fit: fit,
        errorBuilder: (_, __, ___) => errorWidget ?? const SizedBox.shrink(),
      );
    }

    return AuthenticatedCachedImage(
      imageUrl: imageUrl,
      fit: fit,
      placeholder: placeholder == null ? null : (_, __) => placeholder,
      errorWidget: errorWidget == null ? null : (_, __, ___) => errorWidget,
    );
  }

  Future<void> _saveBoard() async {
    setState(() => _isSavingBoard = true);
    try {
      if (!await _hasAuthToken()) {
        await _cacheCurrentBoardState();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Board updated.')));
        return;
      }

      await _boardApiOrchestrator.runWrite(
        mutation: BoardApiMutation.saveBoard,
        permissionResolver: _allowBoardApiWrite,
        action: () => Future.wait([
          BoardService.updateProfile(
            name: profileName,
            year: boardYear,
            progress: boardProgress,
            achievementBadge: achievementBadge,
          ),
          BoardService.updateConfig(
            theme: theme,
            headerBgImageUrl: _backgroundImageUrl,
            cardShape: cardShape,
            profileShape: profileShape,
            nameFont: nameFont,
            floatingEffect: floatingEffect,
            nameEffect: nameEffect,
            interactiveFx: interactiveFx,
            activeBadge: activeBadge,
            effectColor: _colorToHex(boardEffectColor),
          ),
        ]),
      );
      if (!mounted) return;
      await _cacheCurrentBoardState();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Board updated.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) {
        setState(() => _isSavingBoard = false);
      }
    }
  }

  Future<bool> _allowBoardApiWrite(BoardApiMutation _) async => true;

  void _applyBoardData(BoardData board) {
    _boardUserId = board.profile.userId.trim();
    _profileAvatarUrl = board.profile.avatarUrl?.trim();
    final preferredDisplayName = widget.displayName?.trim();
    profileName =
        preferredDisplayName != null && preferredDisplayName.isNotEmpty
        ? preferredDisplayName
        : board.profile.name;
    boardYear = board.profile.year;
    boardProgress = board.profile.progress.clamp(0, 100).toInt();
    achievementBadge = board.profile.achievementBadge;
    theme = _normalizeTheme(board.config.theme);
    nameFont = _normalizeNameFont(board.config.nameFont);
    cardShape = _normalizeCardShape(board.config.cardShape);
    profileShape = _normalizeProfileShape(board.config.profileShape);
    floatingEffect = _normalizeFloatingEffect(board.config.floatingEffect);
    nameEffect = _normalizeNameEffect(board.config.nameEffect);
    interactiveFx = _normalizeInteractiveFx(board.config.interactiveFx);
    activeBadge = _normalizeActiveBadge(board.config.activeBadge);
    _effectColorOverride = _colorFromHex(board.config.effectColor);
    _backgroundImageUrl =
        board.config.headerBgImageUrl ?? board.config.backgroundImageUrl;
    activePreset = _backgroundImageUrl?.isNotEmpty == true
        ? 'custom'
        : _presetIdForTheme(theme);
    _posts = board.posts
        .map<_PremiumPostData>(
          (post) => _PremiumPostData(
            id: post.id,
            imageUrl: post.imageUrl,
            title: post.title,
            caption: post.caption,
            likesCount: post.likesCount,
            commentsCount: post.commentsCount,
            order: post.order,
            time: _formatBoardTime(post.createdAt),
            createdAt: post.createdAt,
          ),
        )
        .toList();
    currentSlide = 0;
    _boardError = null;
  }

  Future<void> _cacheCurrentBoardState() {
    return BoardService.cacheMyBoard(
      BoardData(
        profile: BoardProfile(
          userId: _boardUserId ?? '',
          name: profileName,
          year: boardYear,
          progress: boardProgress,
          achievementBadge: achievementBadge,
          avatarUrl: _resolvedAvatarUrl,
        ),
        config: BoardConfig(
          userId: '',
          theme: theme,
          headerBgImageUrl: _backgroundImageUrl,
          cardShape: cardShape,
          profileShape: profileShape,
          nameFont: nameFont,
          floatingEffect: floatingEffect,
          nameEffect: nameEffect,
          effectColor: _colorToHex(boardEffectColor),
          interactiveFx: interactiveFx,
          activeBadge: activeBadge,
          backgroundImageUrl: _backgroundImageUrl,
        ),
        posts: _posts
            .map<BoardPost>(
              (post) => BoardPost(
                id: post.id,
                userId: '',
                imageUrl: post.imageUrl,
                title: post.title,
                caption: post.caption,
                order: post.order,
                likesCount: post.likesCount,
                commentsCount: post.commentsCount,
                createdAt: post.createdAt,
              ),
            )
            .toList(),
      ),
    );
  }

  /*
  void _toggleEditing() {
    HapticFeedback.lightImpact();
    final closing = isEditing;
    setState(() => isEditing = !isEditing);
    if (isEditing) {
      _editPanelController.forward(from: 0);
    } else {
      _editPanelController.reverse();
    }
    _startCarouselTimer();
    if (closing) {
      unawaited(_saveBoard());
    }
  }
  */

  void _toggleBoard() {
    HapticFeedback.selectionClick();
    setState(() => isBoardExpanded = !isBoardExpanded);
    if (isBoardExpanded) {
      _expandController.forward();
      _startCarouselTimer();
    } else {
      _expandController.reverse();
      _carouselTimer?.cancel();
    }
  }

  String? _firstNonEmpty(List<String?> values) {
    for (final value in values) {
      final trimmed = value?.trim();
      if (trimmed != null && trimmed.isNotEmpty) {
        return trimmed;
      }
    }
    return null;
  }

  String _normalizeTheme(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'emerald') return 'green';
    if (normalized == 'amber') return 'orange';
    return _themeOptions.contains(normalized) ? normalized : 'blue';
  }

  String _presetIdForTheme(String value) {
    switch (value) {
      case 'green':
        return 'nature';
      case 'orange':
        return 'sunset';
      case 'rose':
        return 'blush';
      case 'purple':
        return 'cyber';
      case 'dark':
        return 'midnight';
      default:
        return 'ocean';
    }
  }

  String _normalizeNameFont(String value) {
    final normalized = value.trim().toLowerCase();
    return _nameFontOptions.contains(normalized) ? normalized : 'sans';
  }

  String _normalizeNameEffect(String value) {
    final normalized = value.trim().toLowerCase();
    final aliases = <String, String>{
      'hologram': 'gradient',
      'liquid': 'float',
      'gold': 'glow',
      'cyber': 'sparkle',
    };
    final resolved = aliases[normalized] ?? normalized;
    return _nameEffectOptions.contains(resolved) ? resolved : 'none';
  }

  String _normalizeCardShape(String value) {
    final normalized = value.trim().toLowerCase();
    final aliases = <String, String>{
      'curve': 'rounded',
      'steps': 'sharp',
      'straight': 'sharp',
    };
    final resolved = aliases[normalized] ?? normalized;
    return _cardShapeOptions.contains(resolved) ? resolved : 'waves';
  }

  String _normalizeProfileShape(String value) {
    final normalized = value.trim().toLowerCase();
    final aliases = <String, String>{'diamond': 'sharp', 'round': 'circle'};
    final resolved = aliases[normalized] ?? normalized;
    return _profileShapeOptions.contains(resolved) ? resolved : 'circle';
  }

  String _normalizeFloatingEffect(String value) {
    final normalized = value.trim().toLowerCase();
    final aliases = <String, String>{'orbs': 'float', 'shapes': 'pulse'};
    final resolved = aliases[normalized] ?? normalized;
    return _floatingEffectOptions.contains(resolved) ? resolved : 'none';
  }

  String _normalizeInteractiveFx(String value) {
    final normalized = value.trim().toLowerCase();
    final aliases = <String, String>{'fireworks': 'confetti'};
    final resolved = aliases[normalized] ?? normalized;
    return _interactiveFxOptions.contains(resolved) ? resolved : 'none';
  }

  String _normalizeActiveBadge(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized.startsWith('streak_')) return normalized;
    return _activeBadgeOptions.contains(normalized) ? normalized : 'none';
  }

  Color? _colorFromHex(String? value) {
    final cleaned = value?.trim() ?? '';
    if (cleaned.isEmpty) return null;

    final hex = cleaned.replaceFirst('#', '');
    if (hex.length != 6 && hex.length != 8) return null;
    final normalized = hex.length == 6 ? 'FF$hex' : hex;
    final parsed = int.tryParse(normalized, radix: 16);
    return parsed == null ? null : Color(parsed);
  }

  String _colorToHex(Color color) {
    final value = color.value.toRadixString(16).padLeft(8, '0').toUpperCase();
    return '#${value.substring(2)}';
  }

  Future<void> _editProfile() async {
    final nameCtrl = TextEditingController(text: profileName);
    final yearCtrl = TextEditingController(text: '$boardYear');
    double progress = boardProgress.toDouble();

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) => AlertDialog(
            title: const Text('Edit Board Profile'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Name'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: yearCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Year'),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Progress'),
                      Text('${progress.round()}%'),
                    ],
                  ),
                  Slider(
                    value: progress,
                    min: 0,
                    max: 100,
                    onChanged: (value) => setModalState(() => progress = value),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save'),
              ),
            ],
          ),
        );
      },
    );

    if (saved != true) return;
    setState(() {
      profileName = nameCtrl.text.trim().isEmpty
          ? profileName
          : nameCtrl.text.trim();
      boardYear = int.tryParse(yearCtrl.text.trim()) ?? boardYear;
      boardProgress = progress.round();
    });
    await _saveBoard();
  }

  Future<ImageSource?> _pickImageSource({
    required String title,
    required String cameraLabel,
    required String galleryLabel,
  }) {
    return showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 16),
              _sourceActionTile(
                icon: Icons.photo_camera_outlined,
                label: cameraLabel,
                onTap: () => Navigator.pop(context, ImageSource.camera),
              ),
              const SizedBox(height: 10),
              _sourceActionTile(
                icon: Icons.photo_library_outlined,
                label: galleryLabel,
                onTap: () => Navigator.pop(context, ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _uploadBackgroundImage() async {
    final source = await _pickImageSource(
      title: 'Choose a background image',
      cameraLabel: 'Take photo',
      galleryLabel: 'Pick from gallery',
    );
    if (source == null) return;
    if (source == ImageSource.camera &&
        !await AppPermissionService.requestCamera()) {
      return;
    }
    if (source == ImageSource.gallery &&
        !await AppPermissionService.requestGalleryImages()) {
      return;
    }

    final picked = await _picker.pickImage(source: source, imageQuality: 90);
    if (picked == null) return;

    try {
      if (!await _hasAuthToken()) {
        if (!mounted) return;
        setState(() {
          _backgroundImageUrl = picked.path;
        });
        await _cacheCurrentBoardState();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Background updated.')));
        return;
      }

      final url = await _boardApiOrchestrator.runWrite(
        mutation: BoardApiMutation.uploadBackground,
        permissionResolver: _allowBoardApiWrite,
        action: () => BoardService.uploadBackground(File(picked.path)),
      );
      if (!mounted) return;
      setState(() {
        _backgroundImageUrl = url;
      });
      await _cacheCurrentBoardState();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Background updated.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _addBoardMemory() async {
    final source = await _pickImageSource(
      title: 'Add a new memory',
      cameraLabel: 'Capture memory',
      galleryLabel: 'Choose from gallery',
    );
    if (source == null) return;
    if (source == ImageSource.camera &&
        !await AppPermissionService.requestCamera()) {
      return;
    }
    if (source == ImageSource.gallery &&
        !await AppPermissionService.requestGalleryImages()) {
      return;
    }

    final picked = await _picker.pickImage(source: source, imageQuality: 92);
    if (picked == null) return;

    final draft = await _showMemoryDetailsDialog(
      title: 'Add Memory',
      submitLabel: 'Upload',
    );
    if (draft == null) return;

    try {
      if (!await _hasAuthToken()) {
        final now = DateTime.now();
        setState(() {
          _posts = [
            ..._posts,
            _PremiumPostData(
              id: 'local_${now.microsecondsSinceEpoch}',
              imageUrl: picked.path,
              title: draft.title,
              caption: draft.caption,
              likesCount: 0,
              commentsCount: 0,
              order: _posts.length,
              time: _formatBoardTime(now),
              createdAt: now,
            ),
          ];
          currentSlide = _posts.length - 1;
        });
        await _cacheCurrentBoardState();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Memory added to your board.')),
        );
        return;
      }

      await _boardApiOrchestrator.runWrite(
        mutation: BoardApiMutation.createMemory,
        permissionResolver: _allowBoardApiWrite,
        action: () => BoardService.uploadPost(
          file: File(picked.path),
          title: draft.title,
          caption: draft.caption,
        ),
      );
      await _loadBoard();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Memory added to your board.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<_MemoryDraft?> _showMemoryDetailsDialog({
    required String title,
    required String submitLabel,
    String initialTitle = '',
    String initialCaption = '',
  }) async {
    final titleCtrl = TextEditingController(text: initialTitle);
    final captionCtrl = TextEditingController(text: initialCaption);

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Title'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: captionCtrl,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Caption'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(submitLabel),
          ),
        ],
      ),
    );

    if (saved != true) return null;
    final cleanedTitle = titleCtrl.text.trim();
    return _MemoryDraft(
      title: cleanedTitle.isEmpty ? 'Memory' : cleanedTitle,
      caption: captionCtrl.text.trim(),
    );
  }

  _PremiumPostData? get _currentPostOrNull {
    if (_posts.isEmpty) return null;
    final safeIndex = currentSlide.clamp(0, _posts.length - 1).toInt();
    return _posts[safeIndex];
  }

  Future<void> _editCurrentPost() async {
    final post = _currentPostOrNull;
    if (post == null || post.id.isEmpty) return;

    final draft = await _showMemoryDetailsDialog(
      title: 'Edit Memory',
      submitLabel: 'Save',
      initialTitle: post.title,
      initialCaption: post.caption,
    );
    if (draft == null) return;

    try {
      if (!await _hasAuthToken()) {
        setState(() {
          _posts = _posts
              .map(
                (item) => item.id == post.id
                    ? item.copyWith(title: draft.title, caption: draft.caption)
                    : item,
              )
              .toList();
        });
        await _cacheCurrentBoardState();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Memory updated.')));
        return;
      }

      await _boardApiOrchestrator.runWrite(
        mutation: BoardApiMutation.editMemory,
        permissionResolver: _allowBoardApiWrite,
        action: () => BoardService.updatePost(
          post.id,
          title: draft.title,
          caption: draft.caption,
        ),
      );
      await _loadBoard();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Memory updated.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _moveCurrentPost(int direction) async {
    if (_posts.length < 2) return;

    final currentIndex = currentSlide.clamp(0, _posts.length - 1).toInt();
    final newIndex = currentIndex + direction;
    if (newIndex < 0 || newIndex >= _posts.length) return;

    final originalPosts = List<_PremiumPostData>.from(_posts);
    final reordered = List<_PremiumPostData>.from(_posts);
    final movingPost = reordered.removeAt(currentIndex);
    reordered.insert(newIndex, movingPost);

    setState(() {
      _posts = reordered
          .asMap()
          .entries
          .map((entry) => entry.value.copyWith(order: entry.key))
          .toList();
      currentSlide = newIndex;
    });

    if (_pageController.hasClients) {
      unawaited(
        _pageController.animateToPage(
          newIndex,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        ),
      );
    }

    try {
      if (!await _hasAuthToken()) {
        await _cacheCurrentBoardState();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Memory order updated.')));
        return;
      }

      await _boardApiOrchestrator.runWrite(
        mutation: BoardApiMutation.reorderMemories,
        permissionResolver: _allowBoardApiWrite,
        action: () => BoardService.reorderPosts(
          _posts.map((post) => post.id).where((id) => id.isNotEmpty).toList(),
        ),
      );
      await _cacheCurrentBoardState();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Memory order updated.')));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _posts = originalPosts;
        currentSlide = currentIndex;
      });
      if (_pageController.hasClients) {
        _pageController.jumpToPage(currentIndex);
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  /*
  Future<void> _openCurrentPostActions() async {
    final post = _currentPostOrNull;
    if (post == null || post.id.isEmpty) return;

    final canMoveBack = currentSlide > 0;
    final canMoveForward = currentSlide < _posts.length - 1;

    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _postActionTile(
                icon: Icons.edit_outlined,
                label: 'Edit memory',
                onTap: () => Navigator.pop(context, 'edit'),
              ),
              if (canMoveBack)
                _postActionTile(
                  icon: Icons.arrow_back_rounded,
                  label: 'Move earlier',
                  onTap: () => Navigator.pop(context, 'backward'),
                ),
              if (canMoveForward)
                _postActionTile(
                  icon: Icons.arrow_forward_rounded,
                  label: 'Move later',
                  onTap: () => Navigator.pop(context, 'forward'),
                ),
              _postActionTile(
                icon: Icons.delete_outline_rounded,
                label: 'Delete memory',
                foreground: const Color(0xFFB91C1C),
                onTap: () => Navigator.pop(context, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );

    if (action == 'edit') {
      await _editCurrentPost();
    } else if (action == 'backward') {
      await _moveCurrentPost(-1);
    } else if (action == 'forward') {
      await _moveCurrentPost(1);
    } else if (action == 'delete') {
      await _deleteCurrentPost();
    }
  }
  */

  String _formatBoardTime(DateTime? createdAt) {
    if (createdAt == null) return 'JUST NOW';

    final now = DateTime.now().toUtc();
    final time = createdAt.toUtc();
    final diff = now.difference(time);

    if (diff.inMinutes < 1) return 'JUST NOW';
    if (diff.inMinutes < 60) return '${diff.inMinutes} MINS AGO';
    if (diff.inHours < 24) return '${diff.inHours} HOURS AGO';
    if (diff.inDays < 7) return '${diff.inDays} DAYS AGO';

    final month = _monthLabel(time.month);
    return '$month ${time.day}, ${time.year}'.toUpperCase();
  }

  String _monthLabel(int month) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final index = (month - 1).clamp(0, months.length - 1).toInt();
    return months[index];
  }

  Future<void> _deleteCurrentPost() async {
    if (_posts.isEmpty || _posts[currentSlide].id.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete memory?'),
        content: const Text('This memory will be removed from your board.'),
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

    try {
      if (!await _hasAuthToken()) {
        final deletingPostId = _posts[currentSlide].id;
        setState(() {
          _posts = _posts.where((post) => post.id != deletingPostId).toList();
          if (_posts.isEmpty) {
            currentSlide = 0;
          } else {
            currentSlide = currentSlide.clamp(0, _posts.length - 1).toInt();
          }
        });
        await _cacheCurrentBoardState();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Memory deleted.')));
        return;
      }

      await _boardApiOrchestrator.runWrite(
        mutation: BoardApiMutation.deleteMemory,
        permissionResolver: _allowBoardApiWrite,
        action: () => BoardService.deletePost(_posts[currentSlide].id),
      );
      await _loadBoard();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Memory deleted.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  @override
  void dispose() {
    _starController.dispose();
    _waveSlowController.dispose();
    _waveFastController.dispose();
    _cardEntranceController.dispose();
    _expandController.dispose();
    _editPanelController.dispose();
    _pageController.dispose();
    _carouselTimer?.cancel();
    _boardApiOrchestrator.lockWrites();
    super.dispose();
  }

  void _handleBoardPointerMove(PointerEvent event, Size size) {
    if (isEditing || !isBoardExpanded || size.width <= 0 || size.height <= 0) {
      return;
    }

    final localX = event.localPosition.dx.clamp(0.0, size.width);
    final localY = event.localPosition.dy.clamp(0.0, size.height);
    final centerX = size.width / 2;
    final centerY = size.height / 2;

    setState(() {
      _rotateX = (((localY - centerY) / centerY) * -0.08).clamp(-0.08, 0.08);
      _rotateY = (((localX - centerX) / centerX) * 0.08).clamp(-0.08, 0.08);
    });
  }

  void _resetBoardTilt([PointerEvent? _]) {
    if (_rotateX == 0 && _rotateY == 0) return;
    setState(() {
      _rotateX = 0;
      _rotateY = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasPosts = _posts.isNotEmpty;
    final safeIndex = hasPosts
        ? currentSlide.clamp(0, _posts.length - 1).toInt()
        : 0;
    final post = hasPosts
        ? _posts[safeIndex]
        : _PremiumPostData(
            id: '',
            imageUrl: '',
            title: 'Start your board story',
            caption: 'Upload your first memory to make this board yours.',
            likesCount: 0,
            commentsCount: 0,
            order: 0,
            time: 'JUST NOW',
            createdAt: null,
          );

    if (_isLoadingBoard) {
      return Container(
        height: _collapsedBoardHeight,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(32),
        ),
        child: const CircularProgressIndicator(),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SlideTransition(
          position: _cardSlideAnim,
          child: FadeTransition(
            opacity: _cardFadeAnim,
            child: AnimatedBuilder(
              animation: _expandController,
              builder: (context, child) {
                final cardHeight = lerpDouble(
                  _collapsedBoardHeight,
                  _expandedBoardHeight,
                  _expandAnim.value,
                )!;

                return LayoutBuilder(
                  builder: (context, constraints) {
                    final boardSize = Size(constraints.maxWidth, cardHeight);

                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        GestureDetector(
                          onTap: isBoardExpanded ? null : _toggleBoard,
                          child: Listener(
                            onPointerHover: (event) =>
                                _handleBoardPointerMove(event, boardSize),
                            onPointerMove: (event) =>
                                _handleBoardPointerMove(event, boardSize),
                            onPointerUp: _resetBoardTilt,
                            onPointerCancel: _resetBoardTilt,
                            child: Container(
                              height: cardHeight,
                              transform: Matrix4.identity()
                                ..setEntry(3, 2, 0.001)
                                ..rotateX(_rotateX)
                                ..rotateY(_rotateY),
                              transformAlignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isBoardExpanded
                                    ? const Color(0xFFF5F6F8)
                                    : null,
                                gradient: isBoardExpanded
                                    ? null
                                    : LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: currentTheme.gradient,
                                      ),
                                borderRadius: BorderRadius.circular(36),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.16),
                                    blurRadius: 30,
                                    offset: const Offset(0, 15),
                                  ),
                                ],
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: child,
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: -19.5,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: GestureDetector(
                              onTap: _toggleBoard,
                              child: Container(
                                width: 39,
                                height: 39,
                                decoration: const BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black12,
                                      blurRadius: 4,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: AnimatedRotation(
                                  turns: isBoardExpanded ? 0.5 : 0.0,
                                  duration: const Duration(milliseconds: 700),
                                  curve: Curves.easeInOutCubic,
                                  child: const Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    color: Colors.black87,
                                    size: 24,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 230,
                    child: ClipPath(
                      clipper: WaveClipper(clipDownward: true),
                      child: Stack(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: currentTheme.gradient,
                              ),
                            ),
                          ),
                          if (_backgroundImageUrl?.isNotEmpty == true)
                            Positioned.fill(
                              child: _buildBoardImage(
                                _backgroundImageUrl!,
                                fit: BoxFit.cover,
                                errorWidget: const SizedBox.shrink(),
                              ),
                            ),
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Colors.black.withOpacity(0.18),
                                    Colors.transparent,
                                    Colors.black.withOpacity(0.18),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  AnimatedBuilder(
                    animation: _starAnim,
                    builder: (_, __) =>
                        Stack(children: _buildFloatingEffects()),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16 + MediaQuery.paddingOf(context).top,
                      16,
                      0,
                    ),
                    child: SingleChildScrollView(
                      physics: isBoardExpanded
                          ? const BouncingScrollPhysics()
                          : const NeverScrollableScrollPhysics(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 1),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.maybePop(context),
                            child: const Padding(
                              padding: EdgeInsets.all(12),
                              child: Icon(
                                Icons.arrow_back_ios_new_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (_boardError != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(
                                _boardError!,
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.92),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _toggleBoard,
                            child: AnimatedCrossFade(
                              firstChild: _buildCollapsedProfileHeader(),
                              secondChild: _buildProfileHeader(),
                              crossFadeState: isBoardExpanded
                                  ? CrossFadeState.showSecond
                                  : CrossFadeState.showFirst,
                              duration: const Duration(milliseconds: 400),
                              firstCurve: Curves.easeInOut,
                              secondCurve: Curves.easeInOut,
                            ),
                          ),
                          SizeTransition(
                            sizeFactor: _expandAnim,
                            axisAlignment: -1.0,
                            child: FadeTransition(
                              opacity: _expandAnim,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0.0, 0.08),
                                  end: Offset.zero,
                                ).animate(
                                  CurvedAnimation(
                                    parent: _expandController,
                                    curve: const Interval(0.4, 1.0, curve: Curves.easeOutCubic),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 24),
                                    if (_posts.isEmpty) ...[
                                      Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const SizedBox(height: 12),
                                            SizedBox(
                                              width: 170,
                                              height: 170,
                                              child: CustomPaint(
                                                painter: MascotPainter(isWinking: false),
                                              ),
                                            ),
                                            const SizedBox(height: 16),
                                            Text(
                                              "Share your first post",
                                              style: GoogleFonts.dmSans(
                                                fontSize: 20,
                                                fontWeight: FontWeight.w600,
                                                color: const Color(0xFF8A8A8A),
                                              ),
                                            ),
                                            const SizedBox(height: 24),
                                            ElevatedButton(
                                              onPressed: _addBoardMemory,
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: const Color(0xFF0066FF),
                                                foregroundColor: Colors.white,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius: BorderRadius.circular(24),
                                                ),
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 48,
                                                  vertical: 14,
                                                ),
                                              ),
                                              child: Text(
                                                "Share",
                                                style: GoogleFonts.dmSans(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ] else ...[
                                      _buildProgressBar(compact: false),
                                      const SizedBox(height: 24),
                                      SizedBox(
                                        height: 350,
                                        child: Padding(
                                          padding: const EdgeInsets.only(bottom: 64),
                                          child: _buildGlassPostContainer(post),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: FadeTransition(
                        opacity: _expandAnim,
                        child: _buildBoardBottomLayer(),
                      ),
                    ),
                  ),
                  // The expand/collapse button was moved to the outer Stack to prevent clipping and allow bottom offset position.
                ],
              ),
            ),
          ),
        ),
        if (isEditing) const SizedBox(height: 24),
        SizeTransition(
          sizeFactor: _editPanelAnim,
          axisAlignment: -1,
          child: FadeTransition(
            opacity: _editPanelAnim,
            child: _buildEditPanel(),
          ),
        ),
      ],
    );
  }

  Widget _buildBoardBottomLayer() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double availableWidth = constraints.maxWidth > 0
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width.clamp(0.0, 400.0).toDouble();
        final double waveWidth = availableWidth * 2;

        return SizedBox(
          height: 92,
          child: ClipRect(
            child: Stack(
              children: [
                AnimatedBuilder(
                  animation: _waveSlowController,
                  builder: (context, child) {
                    return Transform.translate(
                      offset: Offset(
                        -availableWidth * _waveSlowController.value,
                        0,
                      ),
                      child: child,
                    );
                  },
                  child: OverflowBox(
                    minWidth: waveWidth,
                    maxWidth: waveWidth,
                    alignment: Alignment.bottomLeft,
                    child: Row(
                      children: [
                        _buildBottomWaveSlice(
                          width: availableWidth,
                          color: const Color(0xFFEBF2FF),
                        ),
                        _buildBottomWaveSlice(
                          width: availableWidth,
                          color: const Color(0xFFEBF2FF),
                        ),
                      ],
                    ),
                  ),
                ),
                AnimatedBuilder(
                  animation: _waveFastController,
                  builder: (context, child) {
                    return Transform.translate(
                      offset: Offset(
                        -availableWidth * _waveFastController.value,
                        0,
                      ),
                      child: child,
                    );
                  },
                  child: OverflowBox(
                    minWidth: waveWidth,
                    maxWidth: waveWidth,
                    alignment: Alignment.bottomLeft,
                    child: Row(
                      children: [
                        _buildBottomWaveSlice(
                          width: availableWidth,
                          color: const Color(0xFF0066FF).withOpacity(0.24),
                        ),
                        _buildBottomWaveSlice(
                          width: availableWidth,
                          color: const Color(0xFF0066FF).withOpacity(0.24),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  bottom: 0,
                  left: (availableWidth / 2) - 0.5,
                  child: Container(
                    width: 1,
                    height: 42,
                    color: boardEffectColor.withOpacity(0.14),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBottomWaveSlice({required double width, required Color color}) {
    return SizedBox(
      width: width,
      child: ClipPath(
        clipper: WaveClipper(clipDownward: false),
        child: Container(color: color),
      ),
    );
  }

  /*
  Widget _buildBoardStatusRow() => Row(
    children: [
      _buildTopPill(icon: Icons.lock_outline_rounded, label: 'PRIVATE BOARD'),
      const Spacer(),
      _buildTopPill(
        icon: Icons.auto_awesome_rounded,
        label: boardYear > 0 ? 'YEAR $boardYear' : 'MY JOURNEY',
      ),
      const SizedBox(width: 8),
      GestureDetector(
        onTap: _toggleBoard,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.16),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withOpacity(0.20)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isBoardExpanded ? 'Collapse' : 'Expand',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 6),
              AnimatedRotation(
                turns: isBoardExpanded ? 0 : -0.25,
                duration: const Duration(milliseconds: 400),
                child: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );
  */

  /*
  Widget _buildTopPill({required IconData icon, required String label}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.14),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withOpacity(0.18)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
      );
  */

  /*
  Widget _buildBoardMetrics() => Row(
    children: [
      Expanded(
        child: _buildMetricTile(
          label: 'Year',
          value: boardYear > 0 ? '$boardYear' : '--',
          icon: Icons.calendar_today_rounded,
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: _buildMetricTile(
          label: 'Memories',
          value: '${_posts.length}',
          icon: Icons.photo_library_outlined,
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: _buildMetricTile(
          label: 'Progress',
          value: '$boardProgress%',
          icon: Icons.trending_up_rounded,
        ),
      ),
    ],
  );
  */

  /*
  Widget _buildMetricTile({
    required String label,
    required String value,
    required IconData icon,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    decoration: BoxDecoration(
      color: Colors.white.withOpacity(0.12),
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: Colors.white.withOpacity(0.16)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: Colors.white.withOpacity(0.92)),
        const SizedBox(height: 14),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label.toUpperCase(),
          style: TextStyle(
            color: Colors.white.withOpacity(0.72),
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
      ],
    ),
  );
  */

  /*
  Widget _buildCollapsedStoryPreview(_PremiumPostData post) {
    final isEmptyState = post.id.isEmpty;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isEmptyState ? _addBoardMemory : _toggleBoard,
        borderRadius: BorderRadius.circular(30),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.12),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: Colors.white.withOpacity(0.18)),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: SizedBox(
                  width: 80,
                  height: 92,
                  child: isEmptyState
                      ? Container(
                          color: Colors.white.withOpacity(0.10),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.add_photo_alternate_outlined,
                            color: Colors.white70,
                            size: 34,
                          ),
                        )
                      : _buildBoardImage(
                          post.imageUrl,
                          fit: BoxFit.cover,
                          placeholder: Container(
                            color: Colors.black.withOpacity(0.12),
                          ),
                          errorWidget: Container(
                            color: Colors.white.withOpacity(0.10),
                            alignment: Alignment.center,
                            child: const Icon(
                              Icons.image_outlined,
                              color: Colors.white70,
                              size: 30,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxHeight < 92;
                    final ultraCompact = constraints.maxHeight < 70;

                    if (ultraCompact) {
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          post.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            height: 1.1,
                          ),
                        ),
                      );
                    }

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: compact
                          ? MainAxisAlignment.spaceBetween
                          : MainAxisAlignment.start,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: compact ? 8 : 10,
                            vertical: compact ? 4 : 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Text(
                            isEmptyState ? 'ADD YOUR FIRST MEMORY' : post.time,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.92),
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ),
                        if (!compact) const SizedBox(height: 8),
                        Text(
                          post.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: compact ? 15 : 16,
                            fontWeight: FontWeight.w900,
                            height: 1.1,
                          ),
                        ),
                        if (!compact) ...[
                          const SizedBox(height: 6),
                          Text(
                            isEmptyState
                                ? 'Start building your board with one meaningful photo or moment.'
                                : post.caption.isEmpty
                                ? 'Tap to open the full card view for this memory.'
                                : post.caption,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.82),
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        Row(
                          children: [
                            Icon(
                              isEmptyState
                                  ? Icons.add_circle_outline_rounded
                                  : Icons.open_in_full_rounded,
                              size: 16,
                              color: Colors.white.withOpacity(0.92),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                isEmptyState ? 'Add memory' : 'Open board',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.95),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
  */

  List<Widget> _buildFloatingEffects() {
    switch (floatingEffect) {
      case 'glow':
        return [
          Positioned(
            top: 104,
            left: 18,
            child: Container(
              width: 88 + _starAnim.value,
              height: 88 + _starAnim.value,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: boardEffectColor.withOpacity(0.26),
                    blurRadius: 32,
                    spreadRadius: 10,
                  ),
                ],
              ),
            ),
          ),
        ];
      case 'shadow':
        return [
          Positioned(
            top: 148,
            right: 20,
            child: Transform.rotate(
              angle: 0.22,
              child: Container(
                width: 110,
                height: 46,
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
            ),
          ),
        ];
      case 'neon':
        return [
          Positioned(
            top: 98,
            right: 18,
            child: Icon(
              Icons.bolt_rounded,
              color: boardEffectColor.withOpacity(0.68),
              size: 26,
            ),
          ),
          Positioned(
            top: 138,
            left: 28,
            child: Icon(
              Icons.bolt_rounded,
              color: Colors.white.withOpacity(0.74),
              size: 18,
            ),
          ),
        ];
      case 'gradient':
        return [
          Positioned(
            top: 120,
            left: -16,
            child: Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    boardEffectColor.withOpacity(0.28),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ];
      case 'float':
        return [
          Positioned(
            top: 110 - (_starAnim.value * 0.8),
            left: 12,
            child: _floatingOrb(72, Colors.white.withOpacity(0.09)),
          ),
          Positioned(
            top: 190 + (_starAnim.value * 0.5),
            right: 18,
            child: _floatingOrb(42, boardEffectColor.withOpacity(0.16)),
          ),
        ];
      case 'sparkle':
        return [
          Positioned(
            top: 92 - _starAnim.value,
            left: 22,
            child: Icon(
              Icons.auto_awesome_rounded,
              color: Colors.white.withOpacity(0.38),
              size: 18,
            ),
          ),
          Positioned(
            top: 150 + (_starAnim.value * 0.4),
            right: 76,
            child: Icon(
              Icons.star_rounded,
              color: Colors.amber.shade200.withOpacity(0.42),
              size: 16,
            ),
          ),
        ];
      case 'pulse':
        return [
          Positioned(
            top: 126,
            right: 24,
            child: Container(
              width: 58 + _starAnim.value,
              height: 58 + _starAnim.value,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: boardEffectColor.withOpacity(0.18),
                  width: 2,
                ),
              ),
            ),
          ),
        ];
      case 'bounce':
        return [
          Positioned(
            bottom: 138 + _starAnim.value,
            left: 38,
            child: Icon(
              Icons.circle,
              size: 12,
              color: Colors.white.withOpacity(0.28),
            ),
          ),
          Positioned(
            bottom: 168 - _starAnim.value,
            right: 34,
            child: Icon(
              Icons.circle,
              size: 16,
              color: boardEffectColor.withOpacity(0.28),
            ),
          ),
        ];
      default:
        return const [];
    }
  }

  Widget _floatingOrb(double size, Color color) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        boxShadow: [
          BoxShadow(
            color: color.withOpacity(0.6),
            blurRadius: 24,
            spreadRadius: 3,
          ),
        ],
      ),
    );
  }

  Widget _buildProfileHeader() => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      _buildAvatar(),
      const SizedBox(width: 16),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [Expanded(child: _buildNameText())]),
            if (activeBadge != 'none' || achievementBadge != 'none') ...[
              const SizedBox(height: 10),
              _buildBadgeCluster(),
            ],
          ],
        ),
      ),
    ],
  );

  // int get _boardLevel => max(1, min(99, _posts.length));

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) {
      return 'Good Morning,';
    } else if (hour < 17) {
      return 'Good Afternoon,';
    } else {
      return 'Good Evening,';
    }
  }

  Widget _buildMomentumScoreGauge() {
    final int displayProgress = _posts.isEmpty ? 0 : boardProgress;
    final double progressFraction = displayProgress.clamp(0, 100) / 100;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 80,
          height: 40,
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              CustomPaint(
                size: const Size(80, 40),
                painter: _MomentumGaugePainter(
                  progress: progressFraction,
                  activeColor: boardEffectColor,
                ),
              ),
              Positioned(
                bottom: 2,
                child: Text(
                  '$displayProgress%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Momentum Score',
          style: TextStyle(
            color: Colors.white.withOpacity(0.85),
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
      ],
    );
  }

  Widget _buildCollapsedProfileHeader() => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      _buildAvatar(),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _getGreeting(),
              style: TextStyle(
                color: Colors.white.withOpacity(0.8),
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: _buildNameText()),
                if (!profileName.contains('👋') &&
                    !profileName.contains('🖐')) ...[
                  const SizedBox(width: 4),
                  const Text('👋', style: TextStyle(fontSize: 16)),
                ],
              ],
            ),
          ],
        ),
      ),
      const SizedBox(width: 14),
      _buildMomentumScoreGauge(),
    ],
  );

  /*
  Widget _buildPersonalityPill() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: Colors.white.withOpacity(0.18),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white.withOpacity(0.24)),
    ),
    child: Text(
      _personalityLabel.toUpperCase(),
      style: const TextStyle(
        color: Colors.white,
        fontSize: 10,
        fontWeight: FontWeight.w800,
        letterSpacing: 1,
      ),
    ),
  );
  */

  Widget _buildAvatar() {
    final avatar = _avatarImage();

    if (activeBadge == 'none') return avatar;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        avatar,
        Positioned(right: -4, bottom: -4, child: _buildActiveBadgePill()),
      ],
    );
  }

  Widget _avatarImage() {
    final profileAvatarUrl = _resolvedAvatarUrl;

    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withOpacity(0.32), width: 2),
      ),
      child: ClipOval(
        child: profileAvatarUrl != null && profileAvatarUrl.isNotEmpty
            ? AuthenticatedCachedImage(
                imageUrl: profileAvatarUrl,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => Container(
                  color: Colors.white.withOpacity(0.2),
                  child: const Icon(
                    Icons.person_rounded,
                    color: Colors.white,
                    size: 38,
                  ),
                ),
              )
            : Container(
                color: Colors.white.withOpacity(0.2),
                child: const Icon(
                  Icons.person_rounded,
                  color: Colors.white,
                  size: 38,
                ),
              ),
      ),
    );
  }

  Widget _buildNameText() {
    final base = _baseNameStyle();
    Widget nameWidget = const SizedBox.shrink();
    switch (nameEffect) {
      case 'gradient':
        nameWidget = ShaderMask(
          shaderCallback: (bounds) => LinearGradient(
            colors: [
              Colors.white,
              boardEffectColor.withOpacity(0.95),
              Colors.white,
            ],
          ).createShader(bounds),
          child: Text(profileName, style: base.copyWith(color: Colors.white)),
        );
        break;
      case 'glow':
        nameWidget = Text(
          profileName,
          style: base.copyWith(
            color: Colors.white,
            shadows: [
              Shadow(color: boardEffectColor.withOpacity(0.9), blurRadius: 18),
              Shadow(color: Colors.white.withOpacity(0.7), blurRadius: 10),
            ],
          ),
        );
        break;
      case 'shadow':
        nameWidget = Text(
          profileName,
          style: base.copyWith(
            color: Colors.white,
            shadows: const [
              Shadow(
                color: Colors.black54,
                offset: Offset(0, 3),
                blurRadius: 10,
              ),
            ],
          ),
        );
        break;
      case 'neon':
        nameWidget = Text(
          profileName,
          style: base.copyWith(
            color: Colors.white,
            shadows: [
              Shadow(color: Colors.white.withOpacity(0.9), blurRadius: 10),
              Shadow(color: boardEffectColor.withOpacity(0.7), blurRadius: 24),
            ],
          ),
        );
        break;
      case 'sparkle':
        nameWidget = Text(
          profileName,
          style: base.copyWith(
            color: Colors.white,
            letterSpacing: 1.2,
            shadows: const [
              Shadow(color: Color(0xFFFFF59D), blurRadius: 12),
              Shadow(
                color: Color(0xFF80DEEA),
                offset: Offset(1, 1),
                blurRadius: 8,
              ),
            ],
          ),
        );
        break;
      case 'float':
        nameWidget = Transform.translate(
          offset: const Offset(0, -1.5),
          child: Text(
            profileName,
            style: base.copyWith(
              color: Colors.white,
              shadows: const [
                Shadow(
                  color: Colors.black26,
                  offset: Offset(0, 5),
                  blurRadius: 8,
                ),
              ],
            ),
          ),
        );
        break;
      case 'pulse':
        nameWidget = Text(
          profileName,
          style: base.copyWith(
            color: Colors.white,
            shadows: [
              Shadow(color: boardEffectColor.withOpacity(0.55), blurRadius: 14),
            ],
          ),
        );
        break;
      case 'bounce':
        nameWidget = Transform.translate(
          offset: const Offset(0, -2),
          child: Text(
            profileName,
            style: base.copyWith(
              color: Colors.white,
              shadows: const [Shadow(color: Colors.black38, blurRadius: 6)],
            ),
          ),
        );
        break;
      default:
        nameWidget = Text(
          profileName,
          style: base.copyWith(
            color: Colors.white,
            shadows: const [Shadow(color: Colors.black26, blurRadius: 4)],
          ),
        );
        break;
    }

    return GestureDetector(
      onTap: isEditing ? null : _toggleBoard,
      behavior: HitTestBehavior.opaque,
      child: nameWidget,
    );
  }

  TextStyle _baseNameStyle() {
    final base = TextStyle(
      fontSize: 22,
      fontWeight: FontWeight.w900,
      overflow: TextOverflow.ellipsis,
    );
    switch (nameFont) {
      case 'serif':
        return GoogleFonts.lora(textStyle: base);
      case 'mono':
        return GoogleFonts.robotoMono(textStyle: base);
      case 'display':
        return GoogleFonts.oswald(textStyle: base.copyWith(letterSpacing: 0.8));
      case 'handwriting':
        return GoogleFonts.pacifico(textStyle: base.copyWith(fontSize: 19));
      default:
        return GoogleFonts.inter(textStyle: base);
    }
  }

  Widget _buildAchievementBadge() {
    switch (achievementBadge) {
      case 'none':
        return const SizedBox.shrink();
      case 'challenger':
        return const _Badge(
          icon: Icons.bolt,
          text: 'THE CHALLENGER',
          foreground: Color(0xFF22D3EE),
          background: Color(0xCC0F172A),
        );
      case 'discipliner':
        return const _Badge(
          icon: Icons.emoji_events,
          text: 'DISCIPLINER',
          foreground: Color(0xFF78350F),
          background: Color(0xFFFFD600),
        );
      case 'legend':
        return const _Badge(
          icon: Icons.military_tech,
          text: 'MYTHIC LEGEND',
          foreground: Colors.white,
          background: Color(0xFF7C3AED),
        );
      case 'gold':
        return const _Badge(
          icon: Icons.workspace_premium_rounded,
          text: 'GOLD',
          foreground: Color(0xFF78350F),
          background: Color(0xFFFDE68A),
        );
      default:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.local_fire_department,
              size: 12,
              color: Colors.white,
            ),
            const SizedBox(width: 4),
            Text(
              '100 DAYS RUNNER',
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w900,
                color: Colors.white.withOpacity(0.95),
                letterSpacing: 1.2,
              ),
            ),
          ],
        );
    }
  }

  Widget _buildBadgeCluster() {
    final badges = <Widget>[
      if (achievementBadge != 'none') _buildAchievementBadge(),
      if (activeBadge != 'none') _buildActiveBadgeTag(),
    ];
    if (badges.isEmpty) return const SizedBox.shrink();

    return Wrap(spacing: 8, runSpacing: 8, children: badges);
  }

  Widget _buildActiveBadgeTag() {
    final data = _activeBadgeMeta(activeBadge);
    return _Badge(
      icon: data.icon,
      text: data.label,
      foreground: data.foreground,
      background: data.background,
    );
  }

  Widget _buildActiveBadgePill() {
    final data = _activeBadgeMeta(activeBadge);
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: data.background,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: Icon(data.icon, size: 12, color: data.foreground),
    );
  }

  _ActiveBadgeMeta _activeBadgeMeta(String badge) {
    switch (badge) {
      case 'star':
        return const _ActiveBadgeMeta(
          icon: Icons.star_rounded,
          label: 'STAR',
          foreground: Color(0xFF7C2D12),
          background: Color(0xFFFDE68A),
        );
      case 'fire':
        return const _ActiveBadgeMeta(
          icon: Icons.local_fire_department_rounded,
          label: 'FIRE',
          foreground: Colors.white,
          background: Color(0xFFEA580C),
        );
      case 'trophy':
        return const _ActiveBadgeMeta(
          icon: Icons.emoji_events_rounded,
          label: 'TROPHY',
          foreground: Color(0xFF1E293B),
          background: Color(0xFFFACC15),
        );
      case 'crown':
        return const _ActiveBadgeMeta(
          icon: Icons.workspace_premium_rounded,
          label: 'CROWN',
          foreground: Colors.white,
          background: Color(0xFF7C3AED),
        );
      case 'streak_7':
        return const _ActiveBadgeMeta(
          icon: Icons.local_fire_department_rounded,
          label: 'STREAK 7',
          foreground: Colors.white,
          background: Color(0xFFDC2626),
        );
      default:
        if (badge.startsWith('streak_')) {
          final count = badge.substring('streak_'.length);
          return _ActiveBadgeMeta(
            icon: Icons.local_fire_department_rounded,
            label: 'STREAK $count',
            foreground: Colors.white,
            background: const Color(0xFFDC2626),
          );
        }
        return const _ActiveBadgeMeta(
          icon: Icons.star_rounded,
          label: 'BADGE',
          foreground: Color(0xFF1E293B),
          background: Colors.white,
        );
    }
  }

  Widget _buildProgressBar({bool compact = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text(
            'HEALTH KARMA',
            style: TextStyle(
              fontSize: compact ? 11 : 10,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF1A1A1A),
              letterSpacing: compact ? 2.4 : 1.8,
            ),
          ),
          const Spacer(),
          Text(
            '$boardProgress%',
            style: TextStyle(
              fontSize: compact ? 20 : 14,
              fontWeight: FontWeight.w900,
              color: const Color(0xFF0066FF),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (_, c) {
          final progressFraction = boardProgress.clamp(0, 100) / 100;
          final targetWidth = c.maxWidth * progressFraction;
          final minVisibleWidth = compact ? 12.0 : 10.0;
          final barWidth = boardProgress <= 0
              ? 0.0
              : max(targetWidth, minVisibleWidth);

          return Container(
            height: compact ? 8 : 8,
            decoration: BoxDecoration(
              color: const Color(0xFFE2E8F0),
              borderRadius: BorderRadius.circular(999),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: Align(
                alignment: Alignment.centerLeft,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 1200),
                  curve: Curves.easeOutCubic,
                  width: barWidth,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0066FF),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ],
  );

  Widget _buildGlassPostContainer(_PremiumPostData post) {
    final isEmptyState = post.id.isEmpty;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isEmptyState ? _addBoardMemory : null,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.75),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withOpacity(0.5)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.05),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxHeight < 260;
                  final compactPadding = compact ? 14.0 : 16.0;
                  final contentMaxHeight =
                      constraints.maxHeight - (compactPadding * 2);

                  return Padding(
                    padding: EdgeInsets.all(compactPadding),
                    child: compact
                        ? _buildCompactGlassPostContent(
                            post: post,
                            isEmptyState: isEmptyState,
                            maxHeight: contentMaxHeight,
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildPostTopRow(
                                isEmptyState: isEmptyState,
                                post: post,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                post.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF1A1A1A),
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.4,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Expanded(
                                child: _buildImageCarousel(
                                  isEmptyState: isEmptyState,
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (isEmptyState)
                                Text(
                                  'Tap this card to add a new memory.',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF1A1A1A).withOpacity(0.88),
                                  ),
                                )
                              else
                                _buildInteractionBar(post),
                              const SizedBox(height: 12),
                              Text.rich(
                                TextSpan(
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF1A1A1A),
                                    height: 1.4,
                                  ),
                                  children: [
                                    TextSpan(
                                      text: '$profileName  ',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF1A1A1A),
                                      ),
                                    ),
                                    TextSpan(
                                      text: post.caption.isEmpty
                                          ? 'Share a little context about this memory.'
                                          : post.caption,
                                    ),
                                  ],
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactGlassPostContent({
    required _PremiumPostData post,
    required bool isEmptyState,
    required double maxHeight,
  }) {
    if (maxHeight <= 18) {
      return const SizedBox.shrink();
    }

    final nanoCompact = maxHeight < 76;
    final microCompact = maxHeight < 90;
    final ultraCompact = maxHeight < 120;

    if (nanoCompact) {
      return Align(
        alignment: Alignment.topLeft,
        child: Text(
          post.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFF1A1A1A),
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            height: 1.05,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: microCompact
          ? MainAxisAlignment.start
          : MainAxisAlignment.spaceBetween,
      children: [
        _buildPostTopRow(isEmptyState: isEmptyState, post: post),
        SizedBox(height: microCompact ? 4 : (!ultraCompact ? 10 : 6)),
        Text(
          post.title,
          maxLines: maxHeight < 82
              ? 1
              : (microCompact ? 2 : (ultraCompact ? 1 : 2)),
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: const Color(0xFF1A1A1A),
            fontSize: microCompact ? 14 : (ultraCompact ? 15 : 17),
            fontWeight: FontWeight.w900,
            letterSpacing: -0.3,
            height: microCompact ? 1.05 : null,
          ),
        ),
        if (!microCompact && !ultraCompact) ...[
          const SizedBox(height: 8),
          Text(
            isEmptyState
                ? 'Tap to add your first memory.'
                : post.caption.isEmpty
                ? 'Tap to open this memory.'
                : post.caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xFF1A1A1A).withOpacity(0.84),
              fontSize: 12,
              height: 1.3,
            ),
          ),
        ],
        if (!microCompact) ...[
          if (!ultraCompact) const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                isEmptyState
                    ? Icons.add_circle_outline_rounded
                    : Icons.open_in_full_rounded,
                size: 16,
                color: const Color(0xFF1A1A1A).withOpacity(0.92),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isEmptyState ? 'Add memory' : 'Open board',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: const Color(0xFF1A1A1A),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildPostTopRow({
    required bool isEmptyState,
    required _PremiumPostData post,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF0066FF).withOpacity(0.08),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.access_time_rounded,
                  color: Color(0xFF0066FF),
                  size: 12,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    post.time,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0066FF),
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        _buildPostMenuButton(isEmptyState: isEmptyState),
      ],
    );
  }

  Widget _buildPostMenuButton({required bool isEmptyState}) {
    return PopupMenuButton<String>(
      enabled: !isEmptyState,
      padding: EdgeInsets.zero,
      color: Colors.white.withOpacity(0.98),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.all(4),
        child: Icon(
          isEmptyState
              ? Icons.add_circle_outline_rounded
              : Icons.more_horiz_rounded,
          size: 20,
          color: const Color(0xFF1A1A1A).withOpacity(isEmptyState ? 0.45 : 0.75),
        ),
      ),
      onSelected: (value) async {
        if (value == 'edit') {
          await _editCurrentPost();
        } else if (value == 'delete') {
          await _deleteCurrentPost();
        } else if (value == 'backward') {
          await _moveCurrentPost(-1);
        } else if (value == 'forward') {
          await _moveCurrentPost(1);
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem<String>(
          value: 'edit',
          child: Row(
            children: [
              Icon(Icons.edit_outlined, size: 16, color: Colors.black87),
              SizedBox(width: 8),
              Text(
                'Edit Post',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        if (currentSlide > 0)
          const PopupMenuItem<String>(
            value: 'backward',
            child: Row(
              children: [
                Icon(Icons.arrow_back_rounded, size: 16, color: Colors.black87),
                SizedBox(width: 8),
                Text(
                  'Move Earlier',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        if (currentSlide < _posts.length - 1)
          const PopupMenuItem<String>(
            value: 'forward',
            child: Row(
              children: [
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 16,
                  color: Colors.black87,
                ),
                SizedBox(width: 8),
                Text(
                  'Move Later',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        const PopupMenuItem<String>(
          value: 'delete',
          child: Row(
            children: [
              Icon(
                Icons.delete_outline_rounded,
                size: 16,
                color: Colors.redAccent,
              ),
              SizedBox(width: 8),
              Text(
                'Delete Post',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: Colors.redAccent,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildImageCarousel({required bool isEmptyState}) => Stack(
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: _posts.isEmpty
            ? Container(
                color: Colors.black.withOpacity(0.18),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.add_photo_alternate_outlined,
                  color: Colors.white70,
                  size: 44,
                ),
              )
            : PageView.builder(
                controller: _pageController,
                itemCount: _posts.length,
                onPageChanged: (i) => setState(() => currentSlide = i),
                itemBuilder: (_, i) => _buildBoardImage(
                  _posts[i].imageUrl,
                  fit: BoxFit.cover,
                  placeholder: Container(color: Colors.black.withOpacity(0.12)),
                  errorWidget: Container(
                    color: Colors.grey.shade900,
                    child: const Icon(
                      Icons.image,
                      color: Colors.white38,
                      size: 48,
                    ),
                  ),
                ),
              ),
      ),
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Colors.black.withOpacity(0.48), Colors.transparent],
            ),
          ),
        ),
      ),
      if (isEditing && !isEmptyState)
        Positioned.fill(
          child: Material(
            color: Colors.black54,
            child: InkWell(
              onTap: _editCurrentPost,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.edit_outlined,
                      size: 28,
                      color: Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'UPDATE GALLERY',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                      letterSpacing: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      if (_posts.length > 1)
        Positioned(
          bottom: 12,
          left: 0,
          right: 0,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(_posts.length, (i) {
              final active = currentSlide == i;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                height: 6,
                width: active ? 22 : 6,
                decoration: BoxDecoration(
                  color: active ? const Color(0xFF0066FF) : Colors.white.withOpacity(0.54),
                  borderRadius: BorderRadius.circular(3),
                  boxShadow: active
                      ? [const BoxShadow(color: Color(0xFF0066FF), blurRadius: 6)]
                      : null,
                ),
              );
            }),
          ),
        ),
    ],
  );

  Widget _buildInteractionBar(_PremiumPostData post) {
    final bar = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            const Icon(
              Icons.favorite_border_rounded,
              size: 22,
              color: Color(0xFF1A1A1A),
            ),
            const SizedBox(width: 6),
            Text(
              _formatCompactCount(post.likesCount),
              style: const TextStyle(
                color: Color(0xFF1A1A1A),
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 20),
            const Icon(
              Icons.mode_comment_outlined,
              size: 21,
              color: Color(0xFF1A1A1A),
            ),
            const SizedBox(width: 6),
            Text(
              _formatCompactCount(post.commentsCount),
              style: const TextStyle(
                color: Color(0xFF1A1A1A),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const Icon(
          Icons.share_outlined,
          size: 22,
          color: Color(0xFF1A1A1A),
        ),
      ],
    );

    return _buildInteractiveFxWrapper(bar);
  }

  Widget _buildInteractiveFxWrapper(Widget child) {
    switch (interactiveFx) {
      case 'glow':
        return DecoratedBox(
          decoration: BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: boardEffectColor.withOpacity(0.25),
                blurRadius: 18,
              ),
            ],
          ),
          child: child,
        );
      case 'shadow':
        return DecoratedBox(
          decoration: BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.18),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: child,
        );
      case 'neon':
        return IconTheme(
          data: IconThemeData(color: boardEffectColor),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              color: Colors.white,
              shadows: [
                Shadow(
                  color: boardEffectColor.withOpacity(0.8),
                  blurRadius: 14,
                ),
              ],
            ),
            child: child,
          ),
        );
      case 'gradient':
        return ShaderMask(
          shaderCallback: (bounds) => LinearGradient(
            colors: [Colors.white, boardEffectColor, Colors.white],
          ).createShader(bounds),
          child: child,
        );
      case 'confetti':
        return Row(
          children: [
            Icon(Icons.celebration_rounded, size: 16, color: boardEffectColor),
            const SizedBox(width: 8),
            Expanded(child: child),
          ],
        );
      case 'sparkle':
        return Row(
          children: [
            Icon(
              Icons.auto_awesome_rounded,
              size: 16,
              color: Colors.white.withOpacity(0.9),
            ),
            const SizedBox(width: 8),
            Expanded(child: child),
          ],
        );
      case 'float':
        return Transform.translate(offset: const Offset(0, -2), child: child);
      case 'pulse':
        return AnimatedBuilder(
          animation: _starAnim,
          builder: (_, __) => Transform.scale(
            scale: 1 + (_starAnim.value / 160),
            alignment: Alignment.centerLeft,
            child: child,
          ),
        );
      case 'bounce':
        return AnimatedBuilder(
          animation: _starAnim,
          builder: (_, __) => Transform.translate(
            offset: Offset(0, -(_starAnim.value / 3)),
            child: child,
          ),
        );
      default:
        return child;
    }
  }

  String _formatCompactCount(int value) {
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(value % 1000000 == 0 ? 0 : 1)}m';
    }
    if (value >= 1000) {
      return '${(value / 1000).toStringAsFixed(value % 1000 == 0 ? 0 : 1)}k';
    }
    return '$value';
  }

  Widget _buildEditPanel() => Container(
    decoration: BoxDecoration(
      color: Colors.white.withOpacity(0.92),
      borderRadius: BorderRadius.circular(32),
      border: Border.all(color: Colors.white),
    ),
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _panelLabel('Theme Presets'),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _themePresets.map((preset) {
              final isActive =
                  activePreset == preset.id &&
                  preset.theme == theme &&
                  preset.shape == cardShape &&
                  _backgroundImageUrl == null;
              return GestureDetector(
                onTap: () {
                  setState(() {
                    activePreset = preset.id;
                    theme = preset.theme;
                    cardShape = preset.shape;
                    floatingEffect = 'float';
                    interactiveFx = 'none';
                    nameEffect = 'none';
                    _backgroundImageUrl = null;
                    _effectColorOverride = null;
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  margin: const EdgeInsets.only(right: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: isActive ? Colors.white : Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isActive
                          ? const Color(0xFF111827)
                          : Colors.transparent,
                      width: 2,
                    ),
                    boxShadow: isActive
                        ? const [
                            BoxShadow(color: Colors.black12, blurRadius: 10),
                          ]
                        : null,
                  ),
                  child: Column(
                    children: [
                      Text(preset.icon, style: const TextStyle(fontSize: 28)),
                      const SizedBox(height: 8),
                      Text(
                        preset.name,
                        style: TextStyle(
                          color: isActive
                              ? const Color(0xFF111827)
                              : const Color(0xFF6B7280),
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        _divider(),
        _panelLabel('Board Background Art'),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              GestureDetector(
                onTap: _isSavingBoard ? null : _uploadBackgroundImage,
                child: Container(
                  width: 48,
                  height: 48,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: const Icon(
                    Icons.upload_file_rounded,
                    color: Colors.black54,
                    size: 20,
                  ),
                ),
              ),
              Container(
                width: 1,
                height: 30,
                color: Colors.grey.shade300,
                margin: const EdgeInsets.only(right: 12),
              ),
              ..._PremiumTheme.themes.entries.map((entry) {
                final isActive =
                    theme == entry.key && _backgroundImageUrl == null;
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      theme = entry.key;
                      cardShape = switch (entry.key) {
                        'green' => 'sharp',
                        'orange' => 'fluid',
                        'rose' => 'rounded',
                        'purple' => 'hexagon',
                        'dark' => 'sharp',
                        _ => 'waves',
                      };
                      activePreset = _presetIdForTheme(entry.key);
                      _backgroundImageUrl = null;
                      _effectColorOverride = null;
                    });
                  },
                  child: Container(
                    width: 48,
                    height: 48,
                    margin: const EdgeInsets.only(right: 12),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: entry.value.gradient),
                      borderRadius: BorderRadius.circular(14),
                      border: isActive
                          ? Border.all(color: const Color(0xFF111827), width: 2)
                          : null,
                      boxShadow: isActive
                          ? const [
                              BoxShadow(
                                color: Colors.black26,
                                blurRadius: 8,
                                offset: Offset(0, 4),
                              ),
                            ]
                          : null,
                    ),
                  ),
                );
              }),
              Container(
                width: 1,
                height: 30,
                color: Colors.grey.shade300,
                margin: const EdgeInsets.only(right: 12),
              ),
              ..._bannerLibraryImages.map((imageUrl) {
                final isActive = _backgroundImageUrl == imageUrl;
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      _backgroundImageUrl = imageUrl;
                      activePreset = 'custom';
                    });
                  },
                  child: Container(
                    width: 60,
                    height: 48,
                    margin: const EdgeInsets.only(right: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: isActive
                          ? Border.all(color: const Color(0xFF111827), width: 2)
                          : null,
                      image: DecorationImage(
                        image: CachedNetworkImageProvider(imageUrl),
                        fit: BoxFit.cover,
                      ),
                      boxShadow: isActive
                          ? const [
                              BoxShadow(
                                color: Colors.black26,
                                blurRadius: 8,
                                offset: Offset(0, 4),
                              ),
                            ]
                          : null,
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
        _divider(),
        _panelLabel('Quick Actions'),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _actionButton(
                icon: Icons.person_outline_rounded,
                label: 'Profile',
                onTap: _isSavingBoard ? null : _editProfile,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _actionButton(
                icon: Icons.add_photo_alternate_outlined,
                label: 'Memory',
                onTap: _isSavingBoard ? null : _addBoardMemory,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _actionButton(
                icon: Icons.wallpaper_outlined,
                label: 'Upload',
                onTap: _isSavingBoard ? null : _uploadBackgroundImage,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              if (_isSavingBoard)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                const Icon(
                  Icons.check_circle_outline_rounded,
                  size: 16,
                  color: Color(0xFF64748B),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _isSavingBoard
                      ? 'Saving your board changes...'
                      : 'Visual changes save when you close the editor.',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _actionButton({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: onTap == null ? 0.5 : 1,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            children: [
              Icon(icon, size: 20, color: const Color(0xFF334155)),
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF334155),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sourceActionTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon, color: const Color(0xFF334155)),
              const SizedBox(width: 12),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /*
  Widget _postActionTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color foreground = const Color(0xFF0F172A),
  }) {
    return Material(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon, color: foreground),
              const SizedBox(width: 12),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
  */

  Widget _panelLabel(String text) => Text(
    text.toUpperCase(),
    style: const TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      color: Color(0xFF94A3B8),
      letterSpacing: 1.6,
    ),
  );

  Widget _divider() => const Padding(
    padding: EdgeInsets.symmetric(vertical: 14),
    child: Divider(height: 1, color: Color(0xFFF1F5F9)),
  );

  /*
  Widget _chipRow(
    List<String> options,
    String selected,
    ValueChanged<String> onSelect,
  ) => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: options.map((o) {
      final active = o == selected;
      return GestureDetector(
        onTap: () => onSelect(o),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: active ? currentTheme.accent : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            o,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: active ? Colors.white : const Color(0xFF64748B),
            ),
          ),
        ),
      );
    }).toList(),
  );
  */
}

class _PremiumTheme {
  final List<Color> gradient;
  final Color accent;

  const _PremiumTheme({required this.gradient, required this.accent});

  static const Map<String, _PremiumTheme> themes = {
    'purple': _PremiumTheme(
      gradient: [Color(0xFFC084FC), Color(0xFFA855F7), Color(0xFF9333EA)],
      accent: Color(0xFFA855F7),
    ),
    'rose': _PremiumTheme(
      gradient: [Color(0xFFFF8FB1), Color(0xFFFF5F8A), Color(0xFFE63B67)],
      accent: Color(0xFFF43F5E),
    ),
    'green': _PremiumTheme(
      gradient: [Color(0xFF2BD577), Color(0xFF14AE5C), Color(0xFF0E7A40)],
      accent: Color(0xFF14AE5C),
    ),
    'blue': _PremiumTheme(
      gradient: [Color(0xFF3382FF), Color(0xFF0063FF), Color(0xFF004CB3)],
      accent: Color(0xFF0063FF),
    ),
    'orange': _PremiumTheme(
      gradient: [Color(0xFFFFA540), Color(0xFFFF8608), Color(0xFFCC6B06)],
      accent: Color(0xFFFF8608),
    ),
    'dark': _PremiumTheme(
      gradient: [Color(0xFF334155), Color(0xFF0F172A), Color(0xFF020617)],
      accent: Color(0xFF94A3B8),
    ),
  };
}

class _BoardThemePreset {
  final String id;
  final String name;
  final String icon;
  final String theme;
  final String shape;

  const _BoardThemePreset({
    required this.id,
    required this.name,
    required this.icon,
    required this.theme,
    required this.shape,
  });
}

class _PremiumPostData {
  final String id;
  final String imageUrl;
  final String title;
  final String caption;
  final int likesCount;
  final int commentsCount;
  final int order;
  final String time;
  final DateTime? createdAt;

  _PremiumPostData({
    required this.id,
    required this.imageUrl,
    required this.title,
    required this.caption,
    required this.likesCount,
    required this.commentsCount,
    required this.order,
    required this.time,
    required this.createdAt,
  });

  _PremiumPostData copyWith({
    String? id,
    String? imageUrl,
    String? title,
    String? caption,
    int? likesCount,
    int? commentsCount,
    int? order,
    String? time,
    DateTime? createdAt,
  }) {
    return _PremiumPostData(
      id: id ?? this.id,
      imageUrl: imageUrl ?? this.imageUrl,
      title: title ?? this.title,
      caption: caption ?? this.caption,
      likesCount: likesCount ?? this.likesCount,
      commentsCount: commentsCount ?? this.commentsCount,
      order: order ?? this.order,
      time: time ?? this.time,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

class _MemoryDraft {
  final String title;
  final String caption;

  const _MemoryDraft({required this.title, required this.caption});
}

class _ActiveBadgeMeta {
  final IconData icon;
  final String label;
  final Color foreground;
  final Color background;

  const _ActiveBadgeMeta({
    required this.icon,
    required this.label,
    required this.foreground,
    required this.background,
  });
}

class _Badge extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color foreground;
  final Color background;

  const _Badge({
    required this.icon,
    required this.text,
    required this.foreground,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 10, color: foreground),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: foreground,
              letterSpacing: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/*
class _BoardCharacterPainter extends CustomPainter {
  final String shapeType;
  final Color color;

  const _BoardCharacterPainter({required this.shapeType, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final shadowPaint = Paint()
      ..color = color.withOpacity(0.6)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 15);

    final path = Path();
    final w = size.width;
    final h = size.height;

    switch (shapeType) {
      case 'star':
        final cx = w / 2;
        final cy = h / 2;
        final outerRadius = w / 2;
        final innerRadius = w / 4;
        var angle = pi / 2 * 3;
        const step = pi / 5;
        path.moveTo(cx, cy - outerRadius);
        for (var i = 0; i < 5; i++) {
          path.lineTo(
            cx + cos(angle) * outerRadius,
            cy + sin(angle) * outerRadius,
          );
          angle += step;
          path.lineTo(
            cx + cos(angle) * innerRadius,
            cy + sin(angle) * innerRadius,
          );
          angle += step;
        }
        path.close();
        break;
      case 'hexagon':
        final cx = w / 2;
        final cy = h / 2;
        final radius = w / 2;
        for (var i = 0; i < 6; i++) {
          final angle = (pi / 3) * i - (pi / 6);
          final px = cx + radius * cos(angle);
          final py = cy + radius * sin(angle);
          if (i == 0) {
            path.moveTo(px, py);
          } else {
            path.lineTo(px, py);
          }
        }
        path.close();
        break;
      case 'leaf':
        path.moveTo(w * 0.1, h * 0.9);
        path.cubicTo(w * 0.1, h * 0.4, w * 0.4, h * 0.1, w * 0.9, h * 0.1);
        path.cubicTo(w * 0.9, h * 0.6, w * 0.6, h * 0.9, w * 0.1, h * 0.9);
        break;
      case 'crown':
        path.moveTo(w * 0.1, h * 0.8);
        path.lineTo(w * 0.9, h * 0.8);
        path.lineTo(w * 0.9, h * 0.3);
        path.lineTo(w * 0.7, h * 0.5);
        path.lineTo(w * 0.5, h * 0.1);
        path.lineTo(w * 0.3, h * 0.5);
        path.lineTo(w * 0.1, h * 0.3);
        path.close();
        break;
      default:
        path.moveTo(w * 0.72, h * 0.12);
        path.cubicTo(
          w * 0.94,
          h * 0.25,
          w * 1.05,
          h * 0.55,
          w * 0.95,
          h * 0.75,
        );
        path.cubicTo(
          w * 0.85,
          h * 0.95,
          w * 0.55,
          h * 1.05,
          w * 0.35,
          h * 0.95,
        );
        path.cubicTo(
          w * 0.15,
          h * 0.85,
          w * -0.05,
          h * 0.65,
          w * 0.02,
          h * 0.45,
        );
        path.cubicTo(
          w * 0.09,
          h * 0.25,
          w * 0.35,
          h * 0.05,
          w * 0.55,
          h * 0.02,
        );
        path.cubicTo(
          w * 0.62,
          h * 0.01,
          w * 0.67,
          h * 0.06,
          w * 0.72,
          h * 0.12,
        );
        break;
    }

    canvas.drawPath(path, shadowPaint);
    canvas.drawPath(path, paint);

    final facePaint = Paint()
      ..color = Colors.black.withOpacity(0.4)
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = Colors.black.withOpacity(0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    final faceCx = w / 2;
    var faceCy = h / 2 + (shapeType == 'star' ? 10 : 5);
    if (shapeType == 'crown') {
      faceCy += 10;
    }

    canvas.drawCircle(Offset(faceCx - 12, faceCy), 5, facePaint);
    canvas.drawCircle(Offset(faceCx + 12, faceCy), 5, facePaint);

    final smile = Path()
      ..moveTo(faceCx - 6, faceCy + 10)
      ..quadraticBezierTo(faceCx, faceCy + 16, faceCx + 6, faceCy + 10);
    canvas.drawPath(smile, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _BoardCharacterPainter oldDelegate) {
    return oldDelegate.shapeType != shapeType || oldDelegate.color != color;
  }
}
*/

/*
class _PremiumWavePainter extends CustomPainter {
  final String shape;

  const _PremiumWavePainter({required this.shape});

  @override
  void paint(Canvas canvas, Size size) {
    final path = switch (shape) {
      'fluid' =>
        Path()
          ..moveTo(0, size.height * 0.54)
          ..cubicTo(
            size.width * 0.18,
            size.height * 0.18,
            size.width * 0.34,
            size.height * 0.86,
            size.width * 0.52,
            size.height * 0.58,
          )
          ..cubicTo(
            size.width * 0.72,
            size.height * 0.2,
            size.width * 0.86,
            size.height * 0.7,
            size.width,
            size.height * 0.4,
          )
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
      'rounded' =>
        Path()
          ..moveTo(0, size.height * 0.66)
          ..quadraticBezierTo(
            size.width * 0.5,
            size.height + 8,
            size.width,
            size.height * 0.66,
          )
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
      'sharp' =>
        Path()
          ..moveTo(0, size.height * 0.62)
          ..lineTo(size.width * 0.3, size.height * 0.42)
          ..lineTo(size.width * 0.55, size.height * 0.6)
          ..lineTo(size.width * 0.8, size.height * 0.28)
          ..lineTo(size.width, size.height * 0.36)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
      'circle' =>
        Path()
          ..moveTo(0, size.height * 0.78)
          ..quadraticBezierTo(
            size.width * 0.25,
            size.height * 0.08,
            size.width * 0.5,
            size.height * 0.14,
          )
          ..quadraticBezierTo(
            size.width * 0.75,
            size.height * 0.08,
            size.width,
            size.height * 0.78,
          )
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
      'hexagon' =>
        Path()
          ..moveTo(0, size.height * 0.58)
          ..lineTo(size.width * 0.18, size.height * 0.28)
          ..lineTo(size.width * 0.5, size.height * 0.14)
          ..lineTo(size.width * 0.82, size.height * 0.28)
          ..lineTo(size.width, size.height * 0.58)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
      _ =>
        Path()
          ..moveTo(0, size.height * 0.55)
          ..quadraticBezierTo(
            size.width * 0.5,
            0,
            size.width,
            size.height * 0.42,
          )
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
    };
    canvas.drawPath(path, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_PremiumWavePainter oldDelegate) =>
      oldDelegate.shape != shape;
}
*/

/*
class _PremiumBoardFooterPainter extends CustomPainter {
  final String shape;
  final Color accent;

  const _PremiumBoardFooterPainter({required this.shape, required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final baseTop = size.height * 0.62;
    final footerRect = Rect.fromLTWH(
      0,
      baseTop,
      size.width,
      size.height - baseTop,
    );

    canvas.drawRect(
      footerRect,
      Paint()..color = const Color(0xFFF5F3FF).withOpacity(0.96),
    );

    final backWave = _buildWavePath(
      size,
      startY: size.height * 0.48,
      crestY: size.height * 0.28,
      dipY: size.height * 0.56,
      endY: size.height * 0.44,
      startShift: 0.18,
      endShift: 0.72,
    );
    final midWave = _buildWavePath(
      size,
      startY: size.height * 0.54,
      crestY: size.height * 0.38,
      dipY: size.height * 0.6,
      endY: size.height * 0.5,
      startShift: 0.24,
      endShift: 0.78,
    );
    final frontWave = _buildWavePath(
      size,
      startY: size.height * 0.58,
      crestY: size.height * 0.46,
      dipY: size.height * 0.63,
      endY: size.height * 0.54,
      startShift: 0.3,
      endShift: 0.84,
    );

    canvas.drawPath(
      backWave.shift(const Offset(0, 5)),
      Paint()..color = Colors.black.withOpacity(0.04),
    );
    canvas.drawPath(backWave, Paint()..color = Colors.white.withOpacity(0.46));
    canvas.drawPath(
      midWave,
      Paint()..color = const Color(0xFFDDE5F7).withOpacity(0.82),
    );
    canvas.drawPath(
      frontWave,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent.withOpacity(0.24), accent.withOpacity(0.1)],
        ).createShader(footerRect),
    );

    canvas.drawLine(
      Offset(0, baseTop),
      Offset(size.width, baseTop),
      Paint()
        ..color = accent.withOpacity(0.18)
        ..strokeWidth = 1,
    );

    canvas.drawLine(
      Offset(size.width / 2, baseTop + 6),
      Offset(size.width / 2, size.height),
      Paint()
        ..color = accent.withOpacity(0.12)
        ..strokeWidth = 1,
    );

    canvas.drawPath(
      frontWave,
      Paint()
        ..color = Colors.white.withOpacity(0.24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  Path _buildWavePath(
    Size size, {
    required double startY,
    required double crestY,
    required double dipY,
    required double endY,
    required double startShift,
    required double endShift,
  }) {
    switch (shape) {
      case 'sharp':
        return Path()
          ..moveTo(0, startY)
          ..lineTo(size.width * 0.26, crestY)
          ..lineTo(size.width * 0.5, dipY)
          ..lineTo(size.width * 0.76, crestY + 6)
          ..lineTo(size.width, endY)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
      case 'hexagon':
        return Path()
          ..moveTo(0, startY)
          ..lineTo(size.width * 0.18, crestY)
          ..lineTo(size.width * 0.44, dipY - 6)
          ..lineTo(size.width * 0.7, crestY + 4)
          ..lineTo(size.width, endY)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
      default:
        return Path()
          ..moveTo(0, startY)
          ..cubicTo(
            size.width * startShift,
            crestY,
            size.width * 0.38,
            dipY,
            size.width * 0.56,
            startY + 4,
          )
          ..cubicTo(
            size.width * endShift,
            dipY - 10,
            size.width * 0.88,
            endY,
            size.width,
            endY,
          )
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
    }
  }

  @override
  bool shouldRepaint(covariant _PremiumBoardFooterPainter oldDelegate) {
    return oldDelegate.shape != shape || oldDelegate.accent != accent;
  }
}
*/

/*
class _HexagonClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(size.width * 0.25, 0)
      ..lineTo(size.width * 0.75, 0)
      ..lineTo(size.width, size.height * 0.5)
      ..lineTo(size.width * 0.75, size.height)
      ..lineTo(size.width * 0.25, size.height)
      ..lineTo(0, size.height * 0.5)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}
*/



class WaveClipper extends CustomClipper<Path> {
  final bool clipDownward;

  WaveClipper({required this.clipDownward});

  @override
  Path getClip(Size size) {
    final path = Path();
    if (clipDownward) {
      path.moveTo(0, size.height - 40);
      path.cubicTo(
        size.width * 0.22,
        size.height,
        size.width * 0.28,
        size.height - 80,
        size.width * 0.5,
        size.height - 40,
      );
      path.cubicTo(
        size.width * 0.72,
        size.height,
        size.width * 0.78,
        size.height - 80,
        size.width,
        size.height - 40,
      );
      path.lineTo(size.width, 0);
      path.lineTo(0, 0);
    } else {
      path.moveTo(0, size.height * 0.5);
      path.cubicTo(
        size.width * 0.22,
        size.height * 0.8,
        size.width * 0.28,
        size.height * 0.2,
        size.width * 0.5,
        size.height * 0.5,
      );
      path.cubicTo(
        size.width * 0.72,
        size.height * 0.8,
        size.width * 0.78,
        size.height * 0.2,
        size.width,
        size.height * 0.5,
      );
      path.lineTo(size.width, size.height);
      path.lineTo(0, size.height);
    }
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => true;
}

/*
class _WaveAvatarClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(size.width * 0.1, 0)
      ..quadraticBezierTo(0, size.height * 0.2, 0, size.height * 0.45)
      ..quadraticBezierTo(
        size.width * 0.05,
        size.height * 0.8,
        size.width * 0.2,
        size.height,
      )
      ..lineTo(size.width * 0.85, size.height)
      ..quadraticBezierTo(
        size.width,
        size.height * 0.8,
        size.width,
        size.height * 0.45,
      )
      ..quadraticBezierTo(size.width, size.height * 0.18, size.width * 0.88, 0)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}
*/

/*
class _FluidAvatarClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(size.width * 0.18, 0)
      ..cubicTo(
        size.width * 0.02,
        size.height * 0.04,
        0,
        size.height * 0.28,
        size.width * 0.06,
        size.height * 0.52,
      )
      ..cubicTo(
        size.width * 0.1,
        size.height * 0.82,
        size.width * 0.28,
        size.height,
        size.width * 0.54,
        size.height,
      )
      ..cubicTo(
        size.width * 0.82,
        size.height,
        size.width,
        size.height * 0.8,
        size.width,
        size.height * 0.48,
      )
      ..cubicTo(
        size.width,
        size.height * 0.18,
        size.width * 0.82,
        size.height * 0.01,
        size.width * 0.52,
        size.height * 0.03,
      )
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}
*/

class _MomentumGaugePainter extends CustomPainter {
  final double progress; // 0.0 to 1.0
  final Color activeColor;

  _MomentumGaugePainter({required this.progress, required this.activeColor});

  @override
  void paint(Canvas canvas, Size size) {
    const double strokeWidth = 6.0;
    final double radius = (size.width - strokeWidth) / 2;
    final Offset center = Offset(size.width / 2, size.height - strokeWidth / 2);

    final Paint trackPaint = Paint()
      ..color = Colors.white.withOpacity(0.25)
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final Rect rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawArc(rect, pi, pi, false, trackPaint);

    if (progress > 0) {
      final Paint progressPaint = Paint()
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;

      progressPaint.shader = SweepGradient(
        center: Alignment.bottomCenter,
        colors: const [
          Colors.orange,
          Colors.amber,
          Colors.lightGreenAccent,
          Colors.green,
        ],
        stops: const [0.0, 0.3, 0.7, 1.0],
        startAngle: pi,
        endAngle: 2 * pi,
      ).createShader(rect);

      canvas.drawArc(rect, pi, pi * progress, false, progressPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MomentumGaugePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.activeColor != activeColor;
  }
}

class MascotPainter extends CustomPainter {
  final bool isWinking;

  MascotPainter({required this.isWinking});

  @override
  void paint(Canvas canvas, Size size) {
    final bodyPaint = Paint()
      ..color = const Color(0xFF90B9FF)
      ..style = PaintingStyle.fill;

    final darkPaint = Paint()
      ..color = const Color(0xFF1E293B)
      ..style = PaintingStyle.fill;

    final whitePaint = Paint()..color = Colors.white;

    final mouthPaint = Paint()
      ..color = const Color(0xFFE24C4C)
      ..style = PaintingStyle.fill;

    final strokePaint = Paint()
      ..color = const Color(0xFF1E293B)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final cx = size.width / 2;
    final cy = size.height / 2;

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 54), width: 100, height: 12),
      Paint()..color = Colors.black.withOpacity(0.06),
    );

    final bodyPath = Path()
      ..moveTo(cx - 50, cy + 50)
      ..cubicTo(cx - 56, cy - 12, cx - 44, cy - 65, cx, cy - 65)
      ..cubicTo(cx + 44, cy - 65, cx + 56, cy - 12, cx + 50, cy + 50)
      ..quadraticBezierTo(cx, cy + 54, cx - 50, cy + 50)
      ..close();

    canvas.drawPath(bodyPath, bodyPaint);

    final leftEyeCenter = Offset(cx - 16, cy - 10);
    final rightEyeCenter = Offset(cx + 16, cy - 10);

    if (isWinking) {
      canvas.drawOval(
        Rect.fromCenter(center: leftEyeCenter, width: 16, height: 20),
        whitePaint,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx - 14, cy - 10), width: 8, height: 10),
        darkPaint,
      );

      final winkPath = Path()
        ..moveTo(cx + 8, cy - 12)
        ..quadraticBezierTo(cx + 16, cy - 6, cx + 24, cy - 12);
      canvas.drawPath(winkPath, strokePaint);
    } else {
      canvas.drawOval(
        Rect.fromCenter(center: leftEyeCenter, width: 16, height: 20),
        whitePaint,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx - 14, cy - 10), width: 8, height: 10),
        darkPaint,
      );

      canvas.drawOval(
        Rect.fromCenter(center: rightEyeCenter, width: 16, height: 20),
        whitePaint,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx + 14, cy - 10), width: 8, height: 10),
        darkPaint,
      );
    }

    final mouthRect = Rect.fromCenter(
      center: Offset(cx, cy + 8),
      width: isWinking ? 14 : 18,
      height: isWinking ? 8 : 12,
    );
    canvas.drawArc(mouthRect, 0, pi, false, mouthPaint);

    if (isWinking) {
      final camWidth = 52.0;
      final camHeight = 36.0;
      final camRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx, cy + 28),
          width: camWidth,
          height: camHeight,
        ),
        const Radius.circular(8),
      );
      canvas.drawRRect(camRect, darkPaint);
      canvas.drawRRect(camRect, strokePaint);

      final lensCenter = Offset(cx, cy + 28);
      canvas.drawCircle(lensCenter, 11, whitePaint);
      canvas.drawCircle(lensCenter, 11, strokePaint);
      canvas.drawCircle(lensCenter, 6, darkPaint);

      final flashRect = Rect.fromLTWH(cx - 14, cy + 6, 8, 4);
      canvas.drawRect(flashRect, darkPaint);

      final leftHandRect = Rect.fromCenter(
        center: Offset(cx - 24, cy + 28),
        width: 12,
        height: 16,
      );
      canvas.drawOval(leftHandRect, bodyPaint);
      canvas.drawOval(leftHandRect, strokePaint);

      final rightHandRect = Rect.fromCenter(
        center: Offset(cx + 24, cy + 28),
        width: 12,
        height: 16,
      );
      canvas.drawOval(rightHandRect, bodyPaint);
      canvas.drawOval(rightHandRect, strokePaint);
    } else {
      final phoneWidth = 34.0;
      final phoneHeight = 60.0;
      final phoneCenter = Offset(cx + 36, cy + 18);

      canvas.save();
      canvas.translate(phoneCenter.dx, phoneCenter.dy);
      canvas.rotate(0.08);

      final phoneRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: phoneWidth,
          height: phoneHeight,
        ),
        const Radius.circular(8),
      );
      canvas.drawRRect(phoneRect, darkPaint);

      final screenRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: phoneWidth - 4,
          height: phoneHeight - 4,
        ),
        const Radius.circular(6),
      );
      canvas.drawRRect(screenRect, whitePaint);

      final clipScreen = Path()..addRRect(screenRect);
      canvas.clipPath(clipScreen);

      canvas.drawRect(
        Rect.fromLTWH(
          -phoneWidth / 2,
          -phoneHeight / 2,
          phoneWidth,
          phoneHeight * 0.6,
        ),
        Paint()..color = const Color(0xFFE0F4FF),
      );
      canvas.drawCircle(
        Offset(phoneWidth * 0.1, -phoneHeight * 0.15),
        5,
        Paint()..color = const Color(0xFFFFD15C),
      );
      final hillPath = Path()
        ..moveTo(-phoneWidth / 2, phoneHeight / 2)
        ..lineTo(-phoneWidth / 2, 2)
        ..quadraticBezierTo(-phoneWidth * 0.1, -8, phoneWidth * 0.2, 5)
        ..quadraticBezierTo(phoneWidth * 0.4, 0, phoneWidth / 2, 10)
        ..lineTo(phoneWidth / 2, phoneHeight / 2)
        ..close();
      canvas.drawPath(hillPath, Paint()..color = const Color(0xFF4AC2A6));

      canvas.restore();

      final handRect = Rect.fromCenter(
        center: Offset(cx + 20, cy + 24),
        width: 14,
        height: 12,
      );
      canvas.drawOval(handRect, bodyPaint);

      final leftArmRect = Rect.fromCenter(
        center: Offset(cx - 48, cy + 18),
        width: 12,
        height: 16,
      );
      canvas.drawOval(leftArmRect, bodyPaint);
    }
  }

  @override
  bool shouldRepaint(covariant MascotPainter oldDelegate) {
    return oldDelegate.isWinking != isWinking;
  }
}
