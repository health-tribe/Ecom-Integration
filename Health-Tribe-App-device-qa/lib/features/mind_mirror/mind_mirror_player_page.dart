import 'mind_mirror_page.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:lottie/lottie.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:video_player/video_player.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'mmcompletescreen.dart';
import 'package:health_tribe_app/core/services/mm_session_service.dart';
import 'package:health_tribe_app/core/services/media_cache_manager.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_coordinator.dart';

class MindMirrorPlayerPage extends StatefulWidget {
  final String sessionId;
  final String title;
  final String author;
  final String? level;
  final String videoUrl;
  final String audioUrl;
  final int durationSeconds;
  final bool videoMute;
  final double? lottieWidth;
  final double? lottieHeight;
  final BoxFit? lottieFit;
  final double lottieOffsetX;
  final double lottieOffsetY;

  const MindMirrorPlayerPage({
    super.key,
    required this.sessionId,
    required this.title,
    required this.author,
    this.level,
    required this.videoUrl,
    required this.audioUrl,
    this.durationSeconds = 0,
    required this.videoMute,
    this.lottieWidth,
    this.lottieHeight,
    this.lottieFit,
    this.lottieOffsetX = 0.0,
    this.lottieOffsetY = 0.0,
  });

  @override
  State<MindMirrorPlayerPage> createState() => _MindMirrorPlayerPageState();
}

class _MindMirrorPlayerPageState extends State<MindMirrorPlayerPage>
    with SingleTickerProviderStateMixin {
  static const Duration _skipInterval = Duration(seconds: 15);
  static const Duration _progressSyncInterval = Duration(seconds: 15);
  static const Duration _initialBufferTarget = Duration(seconds: 2);
  static const Duration _initialBufferTimeout = Duration(seconds: 4);
  static const Duration _initialBufferPollInterval = Duration(
    milliseconds: 250,
  );

  VideoPlayerController? _controller;
  final AudioPlayer _audioPlayer = AudioPlayer();
  late final AnimationController _lottieController;
  late String _resolvedVideoUrl;
  late String _resolvedAudioUrl;
  bool _isPlaying = false;
  bool _isTransitioning = false;
  bool _isInitialized = false;
  bool _hasVideo = false;
  bool _hasAudio = false;
  bool _hasLottieVideo = false;
  bool _isLottieReady = false;
  bool _playLottieWhenReady = false;
  bool _userPausedPlayback = false;
  final bool _isLoopEnabled = true;
  String? _errorMessage;
  String? _videoLoadMessage;
  double? _dragSliderValue;
  int _lastSyncedSecond = -1;
  bool _hasReportedCompletion = false;
  bool _hasOpenedCompleteScreen = false;
  Duration _lastVideoPosition = Duration.zero;
  Duration _lottieDuration = Duration.zero;
  double _lastLottieValue = 0;
  LottieComposition? _lottieComposition;
  StreamSubscription<Duration>? _audioPositionSubscription;
  StreamSubscription<PlayerState>? _audioStateSubscription;
  Timer? _mediaSyncTimer;
  Timer? _progressSyncTimer;
  Timer? _uiRefreshTimer;

  Color _capturedColor = const Color(0xFF16204E);
  bool _showControls = true;
  Timer? _hideControlsTimer;

  @override
  void initState() {
    super.initState();
    _lottieController = AnimationController(vsync: this)
      ..addListener(_handleLottieTick)
      ..addStatusListener(_handleLottieStatus);
    _resolvedVideoUrl = _normalizeMediaUrl(widget.videoUrl);
    _resolvedAudioUrl = _normalizeMediaUrl(widget.audioUrl);
    _initPlayer();
  }

  @override
  void dispose() {
    final shouldReportCompletion =
        !_hasReportedCompletion &&
        _totalDuration > Duration.zero &&
        _currentPosition >= _completionThreshold(_totalDuration);
    unawaited(
      _syncPlaybackProgress(
        force: true,
        completed: shouldReportCompletion,
        showCompleteScreen: false,
      ),
    );

    _audioPositionSubscription?.cancel();
    _audioStateSubscription?.cancel();
    _mediaSyncTimer?.cancel();
    _progressSyncTimer?.cancel();
    _uiRefreshTimer?.cancel();
    _hideControlsTimer?.cancel();
    _controller?.removeListener(_handleVideoTick);
    _controller?.dispose();
    _lottieController.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(MindMirrorPlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sessionId != oldWidget.sessionId) {
      _resolveMediaSources();
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    _resolveMediaSources();
  }

  Future<void> _extractDominantColor(String imageUrl) async {
    if (imageUrl.isEmpty) return;
    try {
      final normalizedUrl = _normalizeMediaUrl(imageUrl);
      final lower = normalizedUrl.toLowerCase();
      // SVG files are vector XML and cannot be decoded by bitmap image providers/PaletteGenerator
      if (lower.endsWith('.svg') ||
          lower.contains('.svg?') ||
          lower.contains('.svg#')) {
        return;
      }

      ImageProvider imageProvider;
      if (normalizedUrl.startsWith('assets/')) {
        imageProvider = AssetImage(normalizedUrl);
      } else if (_isLocalFilePath(normalizedUrl)) {
        imageProvider = FileImage(File(_toSystemPath(normalizedUrl)));
      } else {
        imageProvider = NetworkImage(normalizedUrl);
      }

      final paletteGenerator = await PaletteGenerator.fromImageProvider(
        imageProvider,
        maximumColorCount: 16,
      );

      if (paletteGenerator.dominantColor != null) {
        if (mounted) {
          setState(() {
            _capturedColor = paletteGenerator.dominantColor!.color;
          });
        }
      }
    } catch (e) {
      debugPrint('Error extracting dominant color: $e');
    }
  }

  void _startHideControlsTimer() {
    debugPrint(
      'MindMirrorPlayerPage: _startHideControlsTimer called. Cancelling old timer...',
    );
    _hideControlsTimer?.cancel();
    // Only auto-hide controls if the video/audio is currently playing!
    if (!_currentPlayingState) {
      debugPrint(
        'MindMirrorPlayerPage: Not playing. Keeping controls visible.',
      );
      return;
    }
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      debugPrint(
        'MindMirrorPlayerPage: Hide controls timer fired! _showControls is $_showControls',
      );
      if (mounted && _showControls) {
        debugPrint('MindMirrorPlayerPage: Setting _showControls to false.');
        setState(() {
          _showControls = false;
        });
      }
    });
  }

  void _onVideoTap() {
    setState(() {
      _showControls = !_showControls;
    });
    if (_showControls) {
      _startHideControlsTimer();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  Future<void> _initPlayer() async {
    try {
      await _resolveMediaSources();
      _hasVideo = _resolvedVideoUrl.isNotEmpty;
      _hasAudio = _resolvedAudioUrl.isNotEmpty;
      if (mounted) {
        setState(() {});
      }

      if (!_hasVideo && !_hasAudio) {
        if (!mounted) return;
        setState(
          () => _errorMessage = 'No media is available for this session.',
        );
        return;
      }

      if (_hasAudio) {
        await _configureAudioSession();
      }

      await Future.wait([
        if (_hasVideo) _initializeVideoSafely(),
        if (_hasAudio) _initializeAudioSafely(),
      ]);

      if (!_hasVideo && !_hasAudio) {
        if (!mounted) return;
        setState(
          () =>
              _errorMessage = 'Unable to load playable media for this session.',
        );
        return;
      }

      if (_hasVideo && _controller != null) {
        await _controller!.setLooping(_isLoopEnabled);
        await _controller!.setVolume(widget.videoMute ? 0.0 : 1.0);
      }
      if (_hasAudio) {
        await _audioPlayer.setLoopMode(LoopMode.off);
      }

      await _waitForInitialBuffer();
      await _resumePlayback();
      _startMediaSyncTimer();
      _startProgressSyncTimer();
      _startUiRefreshTimer();

      if (!mounted) return;
      setState(() {
        _isInitialized = true;
        _isPlaying = _currentPlayingState;
      });
      _startHideControlsTimer();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to load this session right now.';
      });
      debugPrint('MindMirrorPlayerPage: Failed to initialize media: $e');
    }
  }

  Future<void> _resolveMediaSources() async {
    final sessionId = widget.sessionId.trim();
    if (sessionId.isEmpty) return;

    try {
      final detail = await SessionService.getSessionDetail(sessionId);
      if (detail.imageUrl.isNotEmpty) {
        unawaited(_extractDominantColor(detail.imageUrl));
      }

      if (_resolvedVideoUrl.isEmpty && detail.videoUrl.trim().isNotEmpty) {
        _resolvedVideoUrl = _normalizeMediaUrl(detail.videoUrl);
      }
      if (_resolvedAudioUrl.isEmpty && detail.audioUrl.trim().isNotEmpty) {
        _resolvedAudioUrl = _normalizeMediaUrl(detail.audioUrl);
      }
    } catch (error) {
      debugPrint('MindMirrorPlayerPage: Source resolve failed: $error');
    }
  }

  Future<void> _configureAudioSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    await session.setActive(true);
  }

  Future<void> _initializeVideo() async {
    if (_isLottieUrl(_resolvedVideoUrl)) {
      _hasLottieVideo = true;
      _isLottieReady = false;
      _playLottieWhenReady = false;
      _lottieComposition = await _loadLottieComposition(_resolvedVideoUrl);
      _lastVideoPosition = Duration.zero;
      _handleLottieLoaded(_lottieComposition!);
      return;
    }

    if (_resolvedVideoUrl.startsWith('assets/')) {
      _controller = VideoPlayerController.asset(_resolvedVideoUrl);
    } else {
      _controller = VideoPlayerController.networkUrl(
        Uri.parse(_resolvedVideoUrl),
      );
    }

    await _controller!.initialize();
    _lastVideoPosition = Duration.zero;
    _controller!.addListener(_handleVideoTick);
  }

  String _normalizeMediaUrl(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('assets/') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('file://')) {
      return trimmed;
    }
    if (_isLocalFilePath(trimmed)) {
      return trimmed;
    }

    final normalizedPath = trimmed.replaceFirst(RegExp(r'^/+'), '');
    if (normalizedPath.startsWith('storage/v1/object/public/')) {
      return '${ApiConstants.legacyStorageOrigin}/$normalizedPath';
    }
    if (normalizedPath.startsWith('${ApiConstants.mediaBucket}/') ||
        normalizedPath.startsWith('admin-uploads/')) {
      return ApiConstants.buildLegacyStoragePublicUrl(normalizedPath);
    }
    if (normalizedPath.startsWith('sessions/')) {
      return ApiConstants.buildLegacyStoragePublicUrl(
        'admin-uploads/$normalizedPath',
      );
    }
    return '${ApiConstants.apiBaseUrl}/$normalizedPath';
  }

  Future<void> _initializeVideoSafely() async {
    try {
      await _initializeVideo();
      if (mounted) {
        setState(() {});
      }
    } catch (error) {
      debugPrint('MindMirrorPlayerPage: Video init failed: $error');
      final failedLottie = _isLottieUrl(_resolvedVideoUrl);
      _hasVideo = false;
      _hasLottieVideo = false;
      _isLottieReady = false;
      _lottieComposition = null;
      _videoLoadMessage = failedLottie
          ? 'Lottie animation could not be loaded.'
          : 'Video could not be loaded.';
      _resolvedVideoUrl = '';
      await _controller?.dispose();
      _controller = null;
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<LottieComposition> _loadLottieComposition(String source) async {
    final bytes = await _loadLottieBytes(source);
    try {
      return await _decodeLottieComposition(bytes, source);
    } catch (error) {
      debugPrint(
        'MindMirrorPlayerPage: Lottie parse failed for $source: $error',
      );
      rethrow;
    }
  }

  Future<Uint8List> _loadLottieBytes(String source) async {
    if (source.startsWith('assets/')) {
      final data = await rootBundle.load(source);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }

    // Handle local file paths (Windows, Android, iOS)
    if (_isLocalFilePath(source)) {
      final file = File(_toSystemPath(source));
      if (!await file.exists()) {
        throw StateError('Lottie file not found: $source');
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw StateError('Lottie file is empty: $source');
      }
      return bytes;
    }

    // Handle HTTP/HTTPS URLs
    final uri = Uri.tryParse(source);
    if (uri == null || !uri.hasScheme) {
      throw StateError('Invalid Lottie URL: $source');
    }

    final response = await http.get(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'Lottie URL returned HTTP ${response.statusCode}: $source',
      );
    }
    if (response.bodyBytes.isEmpty) {
      throw StateError('Lottie URL returned an empty file: $source');
    }

    return response.bodyBytes;
  }

  Future<LottieComposition> _decodeLottieComposition(
    List<int> bytes,
    String source,
  ) async {
    if (bytes.length < 2) {
      throw StateError('Lottie file is too small: $source');
    }

    if (_isZipBytes(bytes)) {
      final composition = await _decodeDotLottie(bytes);
      if (composition != null) {
        return composition;
      }
      throw StateError('dotLottie archive does not contain animation JSON');
    }

    return LottieComposition.parseJsonBytes(bytes);
  }

  Future<void> _initializeAudio() async {
    if (_resolvedAudioUrl.startsWith('assets/')) {
      await _audioPlayer.setAsset(_resolvedAudioUrl);
    } else {
      await _audioPlayer.setUrl(_resolvedAudioUrl);
    }
    await _audioPlayer.setVolume(1.0);

    _audioPositionSubscription = _audioPlayer.positionStream.listen((_) {
      if (!mounted) return;
      _maybeCompleteFromPosition();
      setState(() {});
    });
    _audioStateSubscription = _audioPlayer.playerStateStream.listen((state) {
      if (!mounted) return;
      if (state.processingState == ProcessingState.completed) {
        unawaited(_handlePlaybackCompleted());
      }
      if (_userPausedPlayback) {
        if (state.playing) {
          unawaited(_audioPlayer.pause());
        }
        _pauseVisualMediaIfNeeded();
        return;
      }
      if (_isTransitioning) return;
      final audioIsPlaying = state.playing;
      if (audioIsPlaying) {
        if (_hasVideo &&
            !_hasLottieVideo &&
            _controller != null &&
            !_controller!.value.isPlaying) {
          _controller!.play();
        }
        if (_hasReadyLottie && !_lottieController.isAnimating) {
          _playLottie();
        }
      } else {
        if (_userPausedPlayback ||
            state.processingState == ProcessingState.idle) {
          if (_hasVideo &&
              !_hasLottieVideo &&
              _controller != null &&
              _controller!.value.isPlaying) {
            _controller!.pause();
          }
          if (_hasReadyLottie && _lottieController.isAnimating) {
            _lottieController.stop();
          }
        }
      }
      final nextPlaying = _currentPlayingState;
      if (_isPlaying != nextPlaying) {
        setState(() => _isPlaying = nextPlaying);
        if (nextPlaying) {
          _startHideControlsTimer();
        }
      } else {
        setState(() {});
      }
    });
  }

  void _handleVideoTick() {
    if (!mounted || _controller == null) return;
    if (_userPausedPlayback && _controller!.value.isPlaying) {
      unawaited(_controller!.pause());
      return;
    }
    if (_isTransitioning) return;

    final value = _controller!.value;
    final duration = value.duration;
    final position = value.position;
    final threshold = _completionThreshold(duration);

    if (!_hasAudio && duration > Duration.zero) {
      final crossedLoopBoundary =
          _isLoopEnabled &&
          _lastVideoPosition >= threshold &&
          position < const Duration(milliseconds: 250);
      final reachedEndWithoutLoop =
          !_isLoopEnabled && position >= threshold && !value.isPlaying;

      final targetDuration = _totalDuration;
      final sessionFinished =
          targetDuration <= Duration.zero ||
          _currentPosition >= _completionThreshold(targetDuration) ||
          reachedEndWithoutLoop;

      if ((crossedLoopBoundary && sessionFinished) || reachedEndWithoutLoop) {
        unawaited(_handlePlaybackCompleted());
      }
    }

    _lastVideoPosition = position;

    final nextPlaying = _currentPlayingState;
    if (_isPlaying != nextPlaying) {
      setState(() => _isPlaying = nextPlaying);
      if (nextPlaying) {
        _startHideControlsTimer();
      }
    } else {
      setState(() {});
    }
  }

  void _handleLottieStatus(AnimationStatus status) {
    if (!_hasLottieVideo || _isLoopEnabled || _hasAudio) {
      return;
    }

    if (status == AnimationStatus.completed) {
      unawaited(_handlePlaybackCompleted());
    }
  }

  void _handleLottieTick() {
    if (_userPausedPlayback && _lottieController.isAnimating) {
      _lottieController.stop(canceled: false);
      return;
    }
    if (!mounted || !_hasReadyLottie || _hasAudio) {
      return;
    }

    final value = _lottieController.value;
    final reachedEndWithoutLoop =
        !_isLoopEnabled && value >= 0.995 && !_lottieController.isAnimating;

    final target = _totalDuration;
    final reachedSessionEnd =
        target > Duration.zero &&
        _currentPosition >= _completionThreshold(target);

    if (reachedEndWithoutLoop || reachedSessionEnd) {
      unawaited(_handlePlaybackCompleted());
    }

    _lastLottieValue = value;
  }

  void _startProgressSyncTimer() {
    _progressSyncTimer?.cancel();
    if (widget.sessionId.trim().isEmpty) return;

    _progressSyncTimer = Timer.periodic(_progressSyncInterval, (_) {
      if (!_isInitialized || !_currentPlayingState) {
        return;
      }
      unawaited(_syncPlaybackProgress());
    });
  }

  Future<void> _waitForInitialBuffer() async {
    final deadline = DateTime.now().add(_initialBufferTimeout);

    while (mounted && DateTime.now().isBefore(deadline)) {
      if (_hasBufferedInitialChunk) {
        return;
      }
      await Future.delayed(_initialBufferPollInterval);
    }
  }

  bool get _hasBufferedInitialChunk {
    final target = _bufferTarget;

    final audioReady =
        !_hasAudio ||
        _resolvedAudioUrl.startsWith('assets/') ||
        _audioPlayer.bufferedPosition >= target;
    final videoReady =
        !_hasVideo ||
        _hasLottieVideo ||
        _resolvedVideoUrl.startsWith('assets/') ||
        _controller?.value.isInitialized == true &&
            (_videoBufferedPosition >= target ||
                _videoBufferedPosition == Duration.zero);

    return audioReady && videoReady;
  }

  Duration get _bufferTarget {
    final total = _totalDuration;
    if (total <= Duration.zero || total < _initialBufferTarget) {
      return total <= Duration.zero ? _initialBufferTarget : total;
    }
    return _initialBufferTarget;
  }

  Duration get _videoBufferedPosition {
    final ranges = _controller?.value.buffered;
    if (ranges == null || ranges.isEmpty) {
      return Duration.zero;
    }
    return ranges.last.end;
  }

  Duration _completionThreshold(Duration duration) {
    final milliseconds = duration.inMilliseconds - 800;
    return Duration(milliseconds: milliseconds > 0 ? milliseconds : 0);
  }

  void _maybeCompleteFromPosition() {
    if (_hasOpenedCompleteScreen || _hasReportedCompletion) return;

    final total = _totalDuration;
    if (total <= Duration.zero) return;

    if (_currentPosition >= _completionThreshold(total)) {
      unawaited(_handlePlaybackCompleted());
    }
  }

  String _formatDuration(Duration duration) {
    if (duration.isNegative) {
      duration = Duration.zero;
    }
    final totalSeconds = duration.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;

    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    }

    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Duration get _currentPosition {
    final audioDuration = _audioPlayer.duration ?? Duration.zero;
    final videoReady = _hasVideo && _controller?.value.isInitialized == true;

    if (_hasAudio &&
        (audioDuration > Duration.zero ||
            _audioPlayer.position > Duration.zero ||
            !videoReady)) {
      return _audioPlayer.position;
    }
    if (videoReady) {
      return _controller!.value.position;
    }
    if (_hasReadyLottie) {
      final duration = _lottiePlaybackDuration;
      return Duration(
        milliseconds: (duration.inMilliseconds * _lottieController.value)
            .round(),
      );
    }
    return Duration.zero;
  }

  Duration get _totalDuration {
    final audioDuration = _audioPlayer.duration ?? Duration.zero;
    if (_hasAudio && audioDuration > Duration.zero) {
      return audioDuration;
    }
    if (_hasVideo && _controller?.value.isInitialized == true) {
      return _controller!.value.duration;
    }
    if (_hasLottieVideo) {
      return _lottiePlaybackDuration;
    }
    if (widget.durationSeconds > 0) {
      return Duration(seconds: widget.durationSeconds);
    }
    return Duration.zero;
  }

  double get _sliderValue {
    if (!_hasReadyMedia) return 0;

    final totalMilliseconds = _totalDuration.inMilliseconds;
    if (totalMilliseconds <= 0) return 0;

    final progress = _currentPosition.inMilliseconds / totalMilliseconds;
    if (!progress.isFinite || progress.isNaN) {
      return 0;
    }

    return progress.clamp(0.0, 1.0).toDouble();
  }

  double get _videoAspectRatio {
    final ratio = _controller?.value.aspectRatio ?? (16 / 9);
    if (!ratio.isFinite || ratio <= 0) {
      return 16 / 9;
    }
    return ratio;
  }

  Duration get _lottiePlaybackDuration {
    if (widget.durationSeconds > 0) {
      return Duration(seconds: widget.durationSeconds);
    }
    if (_lottieDuration > Duration.zero) {
      return _lottieDuration;
    }
    return Duration.zero;
  }

  bool get _currentPlayingState {
    if (_userPausedPlayback) {
      return false;
    }
    if (_hasAudio) {
      return _audioPlayer.playing;
    }
    return _hasLottieVideo
        ? _lottieController.isAnimating
        : _hasVideo && (_controller?.value.isPlaying ?? false);
  }

  bool get _hasReadyLottie => _hasLottieVideo && _isLottieReady;

  bool get _hasReadyVideo =>
      _hasReadyLottie ||
      (_hasVideo &&
          !_hasLottieVideo &&
          _controller?.value.isInitialized == true);

  bool get _hasReadyAudio =>
      _hasAudio &&
      (_audioPlayer.duration != null ||
          _audioPlayer.processingState == ProcessingState.ready);

  bool get _hasReadyMedia => _hasReadyVideo || _hasReadyAudio;

  Duration get _syncAnchorPosition {
    if (_hasAudio) {
      return _audioPlayer.position;
    }
    if (_hasReadyLottie) {
      return _currentPosition;
    }
    if (_hasVideo && _controller != null) {
      return _controller!.value.position;
    }
    return Duration.zero;
  }

  void _startMediaSyncTimer() {
    _mediaSyncTimer?.cancel();
    if (!(_hasVideo && !_hasLottieVideo && _hasAudio)) return;

    _mediaSyncTimer = Timer.periodic(const Duration(milliseconds: 500), (
      _,
    ) async {
      if (!_isInitialized || !mounted || _controller == null) {
        return;
      }
      if (_userPausedPlayback || _isTransitioning) {
        return;
      }

      final videoIsPlaying = _controller!.value.isPlaying;
      if (videoIsPlaying && !_audioPlayer.playing) {
        await _tryStartAudio();
      }
      if (!_audioPlayer.playing) return;

      final audioPosition = _audioPlayer.position;
      final videoPosition = _controller!.value.position;
      final videoDuration = _controller!.value.duration;
      final audioDuration = _audioPlayer.duration ?? Duration.zero;

      // Only force sync if media tracks have approximately matching length.
      // If video is a short looping background visual, let it loop freely.
      final isMatchingLength =
          videoDuration > Duration.zero &&
          audioDuration > Duration.zero &&
          (videoDuration - audioDuration).inSeconds.abs() <= 3;
      if (!isMatchingLength) {
        return;
      }

      final driftMs = (audioPosition - videoPosition).inMilliseconds.abs();

      if (driftMs > 350) {
        await _controller!.seekTo(audioPosition);
        if (!_controller!.value.isPlaying && _audioPlayer.playing) {
          await _controller!.play();
        }
      }
    });
  }

  Future<void> _tryStartAudio({bool force = false}) async {
    if (!_hasAudio) return;
    if (!force && (_userPausedPlayback || _isTransitioning)) return;
    // just_audio's play() Future completes when playback stops or completes.
    // Do not await it: waiting keeps _isTransitioning true and blocks Pause.
    unawaited(
      _audioPlayer.play().catchError((Object error) {
        debugPrint('MindMirrorPlayerPage: Audio play failed: $error');
      }),
    );
  }

  Future<void> _resumePlayback() async {
    if (!mounted) return;
    final anchor = _syncAnchorPosition;
    final total = _totalDuration;
    final restartFromBeginning =
        total > Duration.zero && anchor >= _completionThreshold(total);

    if (restartFromBeginning) {
      await Future.wait([
        if (_hasVideo && !_hasLottieVideo && _controller != null)
          _controller!.seekTo(Duration.zero),
        if (_hasAudio) _audioPlayer.seek(Duration.zero),
      ]);
      if (!mounted) return;
      _seekLottieToPosition(Duration.zero);
    }
    _userPausedPlayback = false;

    await Future.wait([
      if (_hasVideo && !_hasLottieVideo && _controller != null)
        _controller!.play(),
      if (_hasAudio) _tryStartAudio(force: true),
    ]);
    if (!mounted) return;
    _playLottie();

    _hasReportedCompletion = false;
    _startMediaSyncTimer();
    _startHideControlsTimer();
  }

  Future<void> _togglePlayback() async {
    if (_isTransitioning) return;

    // User intent is authoritative; just_audio state notifications can lag.
    final shouldPause = !_userPausedPlayback;
    setState(() {
      _isTransitioning = true;
      _isPlaying = !shouldPause;
    });

    try {
      if (shouldPause) {
        await _pausePlayback();
        if (!mounted) return;
        // Progress reporting must never block the next Play/Pause tap.
        unawaited(_syncPlaybackProgress(force: true));
      } else {
        await _resumePlayback();
      }
    } catch (e) {
      debugPrint('MindMirrorPlayerPage: Error during playback toggle: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isTransitioning = false;
          _isPlaying = _currentPlayingState;
        });
      }
    }
  }

  Future<void> _seekTo(double sliderValue) async {
    if (!_hasReadyMedia) return;

    final totalMilliseconds = _totalDuration.inMilliseconds;
    if (totalMilliseconds <= 0) return;

    final destination = Duration(
      milliseconds: (sliderValue.clamp(0.0, 1.0) * totalMilliseconds).toInt(),
    );

    await _seekToPosition(destination);
  }

  Future<void> _pausePlayback() async {
    if (!mounted) return;
    _userPausedPlayback = true;
    // Freeze visuals synchronously, before awaiting the platform audio pause.
    _playLottieWhenReady = false;
    if (_hasLottieVideo) _lottieController.stop(canceled: false);
    _mediaSyncTimer?.cancel();
    _mediaSyncTimer = null;
    _hideControlsTimer?.cancel();

    await Future.wait([
      if (_hasAudio) _audioPlayer.pause(),
      if (_hasVideo && !_hasLottieVideo && _controller != null)
        _controller!.pause(),
    ]);
    if (!mounted) return;

    if (_hasLottieVideo) {
      _playLottieWhenReady = false;
      _lottieController.stop();
    }

    await _ensurePausedMediaState();
  }

  Future<void> _ensurePausedMediaState() async {
    if (_hasVideo &&
        !_hasLottieVideo &&
        _controller != null &&
        _controller!.value.isPlaying) {
      await _controller!.pause();
    }
    if (_hasAudio && _audioPlayer.playing) {
      await _audioPlayer.pause();
    }
  }

  void _pauseVisualMediaIfNeeded() {
    if (_hasVideo &&
        !_hasLottieVideo &&
        _controller != null &&
        _controller!.value.isPlaying) {
      unawaited(_controller!.pause());
    }
    if (_hasReadyLottie && _lottieController.isAnimating) {
      _lottieController.stop();
    }
  }

  Future<void> _seekToPosition(Duration destination) async {
    if (!_hasReadyMedia) return;

    final total = _totalDuration;
    final clampedDestination = total > Duration.zero && destination > total
        ? total
        : (destination < Duration.zero ? Duration.zero : destination);

    if (_hasVideo && !_hasLottieVideo) {
      await _controller?.seekTo(clampedDestination);
    }
    _seekLottieToPosition(clampedDestination);
    if (_hasAudio) {
      await _audioPlayer.seek(clampedDestination);
    }

    await _syncPlaybackProgress(force: true);
  }

  void _handleLottieLoaded(LottieComposition composition) {
    var duration = composition.duration;
    if (duration <= Duration.zero) {
      duration = widget.durationSeconds > 0
          ? Duration(seconds: widget.durationSeconds)
          : const Duration(seconds: 10);
    }
    if (_lottieController.duration != duration) {
      _lottieController.duration = duration;
    }

    final wasReady = _isLottieReady;
    _lottieDuration = duration;
    _isLottieReady = true;

    if (!_userPausedPlayback &&
        (_playLottieWhenReady || _currentPlayingState)) {
      _playLottie();
    }

    if (mounted && !wasReady) {
      setState(() {});
    }
  }

  void _playLottie() {
    if (!mounted || _userPausedPlayback) return;
    if (!_hasLottieVideo) return;
    if (!_isLottieReady || _lottieController.duration == null) {
      _playLottieWhenReady = true;
      return;
    }

    _playLottieWhenReady = false;
    if (_isLoopEnabled) {
      _lottieController.repeat();
      return;
    }

    if (_lottieController.value >= 1.0) {
      _lottieController.value = 0.0;
    }
    _lottieController.forward();
  }

  void _seekLottieToPosition(Duration destination) {
    if (!mounted) return;
    if (!_hasReadyLottie) return;

    final animDuration = _lottieDuration > Duration.zero
        ? _lottieDuration
        : (_lottieController.duration ?? Duration.zero);
    if (animDuration <= Duration.zero) return;

    final animDurationMs = animDuration.inMilliseconds;
    final positionMs = destination.inMilliseconds;
    final visualPositionMs = _isLoopEnabled && animDurationMs > 0
        ? (positionMs % animDurationMs)
        : positionMs.clamp(0, animDurationMs);

    _lottieController.value = (visualPositionMs / animDurationMs)
        .clamp(0.0, 1.0)
        .toDouble();
    _lastLottieValue = _lottieController.value;
  }

  Future<void> _seekBy(Duration offset) async {
    await _seekToPosition(_currentPosition + offset);
  }

  Future<void> _syncPlaybackProgress({
    bool force = false,
    bool completed = false,
    bool showCompleteScreen = true,
  }) async {
    final sessionId = widget.sessionId.trim();
    if (sessionId.isEmpty || !_isInitialized) return;

    final total = _totalDuration;
    final current = completed && total > Duration.zero
        ? total
        : _currentPosition;
    final positionSeconds = current.inSeconds;
    final durationSeconds = total.inSeconds;

    if (completed && _hasReportedCompletion) {
      return;
    }

    if (!completed) {
      if (!force && positionSeconds <= 0) {
        return;
      }
      if (!force && positionSeconds == _lastSyncedSecond) {
        return;
      }
    }

    final didSync = await SessionService.recordPlaybackProgress(
      sessionId,
      positionSeconds: positionSeconds,
      durationSeconds: durationSeconds,
      completed: completed,
    );

    if (!didSync) return;

    _lastSyncedSecond = positionSeconds;
    if (completed) {
      _hasReportedCompletion = true;
      if (showCompleteScreen) {
        await _openCompleteScreen();
      }
    }
  }

  void _startUiRefreshTimer() {
    _uiRefreshTimer?.cancel();
    _uiRefreshTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || !_hasReadyMedia) {
        return;
      }
      setState(() {});
    });
  }

  Future<void> _initializeAudioSafely() async {
    try {
      await _initializeAudio();
      if (mounted) {
        setState(() {});
      }
    } catch (error) {
      debugPrint('MindMirrorPlayerPage: Audio init failed: $error');
      _hasAudio = false;
      _resolvedAudioUrl = '';
      await _audioPositionSubscription?.cancel();
      await _audioStateSubscription?.cancel();
      _audioPositionSubscription = null;
      _audioStateSubscription = null;
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _handlePlaybackCompleted() async {
    if (_hasOpenedCompleteScreen || _hasReportedCompletion) return;

    _hasOpenedCompleteScreen = true;
    await _pausePlayback();
    await _syncPlaybackProgress(
      force: true,
      completed: true,
      showCompleteScreen: false,
    );
    await TribeRewardsCoordinator.claimReward(
      context: context,
      activityType: 'mindscore',
      activityId: widget.sessionId,
      points: 20,
      title: 'Mindscore: ${widget.title}',
    );
    if (!mounted) return;
    await _openCompleteScreen();
  }

  Future<void> _openCompleteScreen() async {
    if (!mounted) return;

    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => MindMirrorCompleteScreen(
          onComplete: () {
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute(builder: (_) => const MindMirrorPage()),
              (route) => route.isFirst,
            );
          },
        ),
      ),
    );
  }

  Alignment get _lottieAlignment {
    if (widget.lottieOffsetX != 0.0 || widget.lottieOffsetY != 0.0) {
      return Alignment(widget.lottieOffsetX, widget.lottieOffsetY);
    }

    final searchString = '${widget.title} ${widget.videoUrl}'.toLowerCase();
    if (searchString.contains('boat') || searchString.contains('day')) {
      return const Alignment(-0.65, -0.55);
    } else if (searchString.contains('mountain')) {
      return const Alignment(0.0, -0.1);
    } else if (searchString.contains('forest')) {
      return const Alignment(0.2, 0.0);
    }

    return Alignment.center;
  }

  Color get _dynamicBottomColor {
    final searchString =
        '${widget.title} ${widget.videoUrl} ${widget.audioUrl} ${widget.level}'
            .toLowerCase();
    if (searchString.contains('snow')) {
      return const Color(0xFF26336F);
    } else if (searchString.contains('boat') || searchString.contains('day')) {
      return const Color(0xFF2FB18B);
    } else if (searchString.contains('night') ||
        searchString.contains('sleep')) {
      return const Color(0xFF1D2872);
    } else if (searchString.contains('calm') ||
        searchString.contains('forest') ||
        searchString.contains('green')) {
      return const Color(0xFF0F3A20);
    }

    final levelLower = (widget.level ?? '').trim().toLowerCase();
    if (levelLower == 'classical') {
      return const Color(0xFF0D321A);
    } else if (levelLower == 'sleep') {
      return const Color(0xFF101740);
    } else if (levelLower == 'calm') {
      return const Color(0xFF0F2646);
    }

    return _capturedColor;
  }

  Widget _buildMedia({required bool fill, bool showLoader = false}) {
    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            _errorMessage!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 16),
          ),
        ),
      );
    }

    if (_hasLottieVideo) {
      return _buildLottieVisual(fill: fill, showLoader: showLoader);
    }

    if (_hasReadyVideo) {
      final videoSize = _controller!.value.size;
      final videoWidth = videoSize.width > 0 ? videoSize.width : 16.0;
      final videoHeight = videoSize.height > 0 ? videoSize.height : 9.0;
      return SizedBox.expand(
        child: FittedBox(
          fit: fill ? BoxFit.cover : BoxFit.contain,
          alignment: Alignment.center,
          child: SizedBox(
            width: videoWidth,
            height: videoHeight,
            child: VideoPlayer(_controller!),
          ),
        ),
      );
    }

    if (!_hasReadyMedia) {
      return Stack(
        fit: StackFit.expand,
        children: [
          _buildPlayerBackdrop(),
          if (showLoader)
            Container(
              color: Colors.black.withValues(alpha: 0.18),
              child: const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            ),
        ],
      );
    }

    if (!_hasVideo || _controller == null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          _buildPlayerBackdrop(),
          Container(color: Colors.black.withValues(alpha: 0.30)),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.videocam_off_rounded,
                    size: 70,
                    color: Colors.white70,
                  ),
                  if (_videoLoadMessage != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      _videoLoadMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    }

    return showLoader
        ? const Center(child: CircularProgressIndicator(color: Colors.white))
        : const SizedBox.shrink();
  }

  Widget _buildLottieVisual({required bool fill, bool showLoader = false}) {
    final fit = widget.lottieFit ?? (fill ? BoxFit.cover : BoxFit.contain);
    final composition = _lottieComposition;
    final mediaQuery = MediaQuery.of(context);

    debugPrint('MindMirrorPlayerPage: _buildLottieVisual:');
    debugPrint('  - title: "${widget.title}"');
    debugPrint('  - videoUrl: "${widget.videoUrl}"');
    debugPrint('  - widget.lottieOffsetX: ${widget.lottieOffsetX}');
    debugPrint('  - widget.lottieOffsetY: ${widget.lottieOffsetY}');
    debugPrint('  - resolved _lottieAlignment: $_lottieAlignment');
    debugPrint('  - fit: $fit');

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildPlayerBackdrop(showIcon: false),
        Container(color: Colors.black.withValues(alpha: 0.10)),
        if (composition != null)
          Align(
            alignment: _lottieAlignment,
            child: Lottie(
              composition: composition,
              controller: _lottieController,
              width: widget.lottieWidth ?? mediaQuery.size.width,
              height: widget.lottieHeight ?? mediaQuery.size.height,
              fit: fit,
              alignment: _lottieAlignment,
              repeat: false,
            ),
          ),
        if (showLoader && !_isLottieReady)
          Container(
            color: Colors.black.withValues(alpha: 0.18),
            child: const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          ),
      ],
    );
  }

  Widget _buildPlayerBackdrop({bool showIcon = true}) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF8E95A7), Color(0xFF434A5B)],
        ),
      ),
      child: showIcon
          ? const Center(
              child: Icon(
                Icons.play_circle_outline_rounded,
                size: 58,
                color: Colors.white70,
              ),
            )
          : null,
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Row(
      children: [
        IconButton(
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.white,
            size: 22,
          ),
        ),
      ],
    );
  }

  Widget _buildSkipButton({
    required bool forward,
    required VoidCallback? onPressed,
  }) {
    final assetPath = forward
        ? 'assets/images/mind_mirror_redo_15.svg'
        : 'assets/images/mind_mirror_undo_15.svg';
    return SizedBox(
      width: 74,
      height: 74,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(37),
          onTap: onPressed,
          child: Center(
            child: Opacity(
              opacity: onPressed == null ? 0.28 : 1,
              child: SvgPicture.asset(
                assetPath,
                width: 32,
                height: 32,
                colorFilter: const ColorFilter.mode(
                  Colors.white,
                  BlendMode.srcIn,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPrimaryPlayButton() {
    final enabled = _hasReadyMedia;
    final isPlaying = _isPlaying;
    return Center(
      child: Container(
        width: 68,
        height: 68,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.transparent,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.15),
            width: 8,
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Colors.white.withValues(alpha: 0.15),
                blurRadius: 12,
                spreadRadius: 2,
              ),
            ],
          ),
          child: Material(
            color: enabled
                ? Colors.white
                : Colors.white.withValues(alpha: 0.35),
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled ? _togglePlayback : null,
              child: SizedBox(
                width: 52,
                height: 52,
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: (!isPlaying && enabled) ? 3.0 : 0.0,
                    ),
                    child: Icon(
                      isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.black,
                      size: 28,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlaybackControls(BuildContext context, double cardHeight) {
    final screenWidth = MediaQuery.of(context).size.width;
    final sliderDisplayValue = (_dragSliderValue ?? _sliderValue).clamp(
      0.0,
      1.0,
    );
    final canControl = _hasReadyMedia;
    final trackAccent = const Color(0xFF22D160);
    final elapsedLabel = _hasReadyMedia
        ? _formatDuration(
            _dragSliderValue == null
                ? _currentPosition
                : Duration(
                    milliseconds:
                        (_dragSliderValue! * _totalDuration.inMilliseconds)
                            .toInt(),
                  ),
          )
        : '0:00';

    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final double computedBottomPadding = bottomPadding > 0
        ? bottomPadding + 10
        : 28.0;

    return GestureDetector(
      onTap: _showControls ? () {} : _onVideoTap,
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: ClipRRect(
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(38),
            topRight: Radius.circular(38),
          ),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: screenWidth,
              height: cardHeight,
              decoration: BoxDecoration(
                color: _dynamicBottomColor.withValues(alpha: 0.78),
              ),
              padding: EdgeInsets.fromLTRB(24, 18, 24, computedBottomPadding),
              child: Column(
                mainAxisSize: MainAxisSize.max,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.70),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        elapsedLabel,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.92),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 12,
                            ),
                            activeTrackColor: trackAccent,
                            inactiveTrackColor: Colors.white.withValues(
                              alpha: 0.24,
                            ),
                            thumbColor: trackAccent,
                            overlayColor: trackAccent.withValues(alpha: 0.14),
                          ),
                          child: Slider(
                            value: sliderDisplayValue,
                            onChangeStart: canControl
                                ? (value) {
                                    _startHideControlsTimer();
                                    setState(() => _dragSliderValue = value);
                                  }
                                : null,
                            onChanged: canControl
                                ? (value) {
                                    _startHideControlsTimer();
                                    setState(() => _dragSliderValue = value);
                                  }
                                : null,
                            onChangeEnd: canControl
                                ? (value) async {
                                    _startHideControlsTimer();
                                    await _seekTo(value);
                                    if (mounted) {
                                      setState(() => _dragSliderValue = null);
                                    }
                                  }
                                : null,
                          ),
                        ),
                      ),
                      Text(
                        _hasReadyMedia
                            ? _formatDuration(_totalDuration)
                            : '0:00',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.92),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _buildSkipButton(
                        forward: false,
                        onPressed: canControl
                            ? () {
                                _startHideControlsTimer();
                                _seekBy(-_skipInterval);
                              }
                            : null,
                      ),
                      _buildPrimaryPlayButton(),
                      _buildSkipButton(
                        forward: true,
                        onPressed: canControl
                            ? () {
                                _startHideControlsTimer();
                                _seekBy(_skipInterval);
                              }
                            : null,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    debugPrint(
      'MindMirrorPlayerPage: build() called. _showControls = $_showControls',
    );
    final screenHeight = MediaQuery.of(context).size.height;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final cardHeight =
        (screenHeight * 0.28).clamp(265.0, 310.0) +
        (bottomInset > 0 ? bottomInset : 0.0);

    return Scaffold(
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        color: _dynamicBottomColor,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onVideoTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(child: _buildMedia(fill: true, showLoader: true)),
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _onVideoTap,
                  child: const SizedBox.shrink(),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !_showControls,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 300),
                    opacity: _showControls ? 1.0 : 0.0,
                    child: AnimatedSlide(
                      offset: _showControls
                          ? Offset.zero
                          : const Offset(0, -1.0),
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeInOut,
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          child: _buildHeader(context),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !_showControls,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 300),
                    opacity: _showControls ? 1.0 : 0.0,
                    child: AnimatedSlide(
                      offset: _showControls
                          ? Offset.zero
                          : const Offset(0, 1.0),
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeInOut,
                      child: _buildPlaybackControls(context, cardHeight),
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

String _normalizedMediaPath(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  return (uri?.path ?? trimmed).toLowerCase();
}

bool _isLocalFilePath(String url) {
  final trimmed = url.trim();
  // Windows paths: C:\, D:\, etc. or file:// URLs
  if (trimmed.startsWith('file://')) return true;
  if (trimmed.length > 2 && trimmed[1] == ':') {
    return true; // Windows drive letter
  }
  // Unix/Linux paths
  if (trimmed.startsWith('/') && !trimmed.startsWith('//')) {
    final normalized = trimmed.toLowerCase();
    if (normalized.startsWith('/storage/v1/') ||
        normalized.startsWith('/admin-uploads/') ||
        normalized.startsWith('/sessions/') ||
        normalized.startsWith('/media/')) {
      return false;
    }
    return true;
  }
  return false;
}

String _toSystemPath(String url) {
  final trimmed = url.trim();
  if (trimmed.startsWith('file://')) {
    // Convert file:// URL to system path
    return Uri.parse(trimmed).toFilePath();
  }
  return trimmed;
}

bool _isLottieUrl(String url) {
  final path = _normalizedMediaPath(url);
  return path.endsWith('.json') ||
      path.endsWith('.lottie') ||
      path.endsWith('.dotlottie');
}

bool _isZipBytes(List<int> bytes) {
  return bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B;
}

Future<LottieComposition?> _decodeDotLottie(List<int> bytes) async {
  return LottieComposition.decodeZip(
    bytes,
    filePicker: (files) {
      dynamic animationJson;
      dynamic fallbackJson;

      for (final file in files) {
        final fileName = file.name.toString().toLowerCase();
        if (!fileName.endsWith('.json')) {
          continue;
        }

        // Ignore macOS resource fork files and hidden metadata files
        if (fileName.contains('__macosx') ||
            fileName.startsWith('.') ||
            fileName.contains('/.')) {
          continue;
        }

        final isManifest = fileName.endsWith('manifest.json');
        final isAnimationPath =
            fileName.contains('/animations/') ||
            fileName.startsWith('animations/') ||
            fileName.contains('/a/') ||
            fileName.startsWith('a/');

        if (isManifest) {
          continue;
        }

        fallbackJson ??= file;
        if (isAnimationPath) {
          animationJson = file;
          break;
        }
      }

      return animationJson ?? fallbackJson;
    },
  );
}
