import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:camera/camera.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import 'package:health_tribe_app/core/services/camera_service.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_editor_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_drafts_page.dart';

class CreateStoryPage extends ConsumerStatefulWidget {
  final String? initialChallengeTitle;
  final String? initialChallengeId;

  const CreateStoryPage({
    super.key,
    this.initialChallengeTitle,
    this.initialChallengeId,
  });

  @override
  ConsumerState<CreateStoryPage> createState() => _CreateStoryPageState();
}

class _CreateStoryPageState extends ConsumerState<CreateStoryPage>
    with WidgetsBindingObserver {
  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  int _selectedCameraIndex = 0;
  bool _isCameraInitializing = false;
  bool _isCameraReady = false;
  String? _cameraErrorMessage;

  // Video recording state
  bool _isRecordingVideo = false;
  Timer? _recordingTimer;
  bool _startingRecording = false;
  bool _stopAfterStart = false;
  bool _stoppingRecording = false;
  int _recordingDurationSeconds = 0;
  static const int _maxRecordingSeconds = 60;

  // Upload popup menu state (Image 2)
  bool _showUploadMenu = false;

  bool _isFlashOn = false;

  final ImagePicker _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamerasAndController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        ref.read(storyProvider.notifier).loadDrafts();
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopRecordingTimer();
    _disposeCameraController();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final CameraController? cameraController = _cameraController;

    // App state changed before we got the chance to initialize.
    if (cameraController == null || !cameraController.value.isInitialized) {
      return;
    }

    if (state == AppLifecycleState.inactive) {
      _disposeCameraController();
    } else if (state == AppLifecycleState.resumed) {
      _initCameraController();
    }
  }

  Future<void> _initCamerasAndController() async {
    setState(() {
      _isCameraInitializing = true;
      _cameraErrorMessage = null;
    });

    try {
      final hasPermission = await CameraService.requestCameraPermission();
      if (!hasPermission) {
        if (mounted) {
          setState(() {
            _isCameraInitializing = false;
            _cameraErrorMessage = 'Camera permission not granted';
          });
        }
        return;
      }

      _cameras = await CameraService.getAvailableCameras();
      if (_cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _isCameraInitializing = false;
            _cameraErrorMessage = 'No cameras found on device';
          });
        }
        return;
      }

      // Default to back camera if available
      final backIdx = _cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      _selectedCameraIndex = backIdx != -1 ? backIdx : 0;

      await _initCameraController();
    } catch (e) {
      debugPrint('Error loading cameras: $e');
      if (mounted) {
        setState(() {
          _isCameraInitializing = false;
          _cameraErrorMessage = 'Failed to initialize camera: $e';
        });
      }
    }
  }

  Future<void> _initCameraController() async {
    if (_cameras.isEmpty) return;

    final camera = _cameras[_selectedCameraIndex];
    final controller = CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: true,
      imageFormatGroup: (!kIsWeb && !Platform.isAndroid)
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.jpeg,
    );

    _cameraController = controller;

    try {
      await controller.initialize();
      if (_isFlashOn && !kIsWeb) {
        try {
          await controller.setFlashMode(FlashMode.torch);
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _isCameraReady = true;
          _isCameraInitializing = false;
        });
      }
    } catch (e) {
      debugPrint('CameraController init error: $e');
      if (mounted) {
        setState(() {
          _isCameraReady = false;
          _isCameraInitializing = false;
          _cameraErrorMessage = 'Could not start camera feed';
        });
      }
    }
  }

  Future<void> _disposeCameraController() async {
    final controller = _cameraController;
    _cameraController = null;
    if (controller != null) {
      try {
        await controller.dispose();
      } catch (e) {
        debugPrint('Error disposing camera: $e');
      }
    }
  }

  Future<void> _toggleFlash() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized) return;
    try {
      HapticFeedback.selectionClick();
      final newMode = _isFlashOn ? FlashMode.off : FlashMode.torch;
      await _cameraController!.setFlashMode(newMode);
      setState(() {
        _isFlashOn = !_isFlashOn;
      });
    } catch (e) {
      debugPrint('Error setting flash mode: $e');
    }
  }

  Future<void> _flipCamera() async {
    if (_cameras.length < 2 || _isRecordingVideo) return;

    HapticFeedback.lightImpact();
    setState(() {
      _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
      _isCameraReady = false;
      _isCameraInitializing = true;
    });

    await _disposeCameraController();
    await _initCameraController();
  }

  // --- Photo Capture ---
  Future<void> _takePhoto() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return;
    }
    if (_isRecordingVideo) return;

    try {
      HapticFeedback.mediumImpact();
      final XFile photoFile = await _cameraController!.takePicture();
      if (mounted) {
        _navigateToEditor(files: [File(photoFile.path)], isVideo: false);
      }
    } catch (e) {
      debugPrint('Error taking photo: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to capture photo: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  // --- Video Recording ---
  Future<void> _startVideoRecording() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return;
    }
    if (_startingRecording || _stoppingRecording ||
        _isRecordingVideo || _cameraController!.value.isRecordingVideo) return;

    _startingRecording = true;
    _stopAfterStart = false;
    final camera = _cameraController!;
    try {
      HapticFeedback.heavyImpact();
      await camera.startVideoRecording();
      if (!mounted || !identical(camera, _cameraController)) return;
      setState(() {
        _isRecordingVideo = true;
        _recordingDurationSeconds = 0;
      });
      if (_stopAfterStart) {
        await _stopVideoRecording();
      } else {
        _startRecordingTimer();
      }
    } catch (e) {
      debugPrint('Error starting video recording: $e');
    } finally {
      _startingRecording = false;
    }
  }

  Future<void> _stopVideoRecording() async {
    if (_cameraController == null || _stoppingRecording) return;
    _stopRecordingTimer();

    if (!_cameraController!.value.isRecordingVideo) {
      setState(() {
        _isRecordingVideo = false;
      });
      return;
    }

    _stoppingRecording = true;
    try {
      HapticFeedback.mediumImpact();
      final XFile videoFile = await _cameraController!.stopVideoRecording();
      if (!mounted) return;
      setState(() {
        _isRecordingVideo = false;
      });

      if (mounted) {
        _navigateToEditor(files: [File(videoFile.path)], isVideo: true);
      }
    } catch (e) {
      debugPrint('Error stopping video recording: $e');
      if (mounted) setState(() => _isRecordingVideo = false);
    } finally {
      _stoppingRecording = false;
    }
  }

  void _releaseRecording() {
    if (_isRecordingVideo) {
      _stopVideoRecording();
    } else if (_startingRecording) {
      _stopAfterStart = true;
    }
  }

  void _startRecordingTimer() {
    _recordingTimer?.cancel();
    _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        _recordingDurationSeconds++;
      });
      if (_recordingDurationSeconds >= _maxRecordingSeconds) {
        _stopVideoRecording();
      }
    });
  }

  void _stopRecordingTimer() {
    _recordingTimer?.cancel();
    _recordingTimer = null;
  }

  Future<void> _pickPhotosFromGallery() async {
    setState(() {
      _showUploadMenu = false;
    });

    try {
      // First try pickMultipleMedia (supports both photos & videos simultaneously)
      List<XFile> picked = await _imagePicker.pickMultipleMedia();
      if (picked.isEmpty) {
        picked = await _imagePicker.pickMultiImage();
      }

      if (picked.isNotEmpty && mounted) {
        if (picked.length > 5) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Maximum 5 media items allowed per post. Showing first 5.'),
              backgroundColor: Color(0xFF14AE5C),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        final files = picked.take(5).map((x) => File(x.path)).toList();
        final hasVideo = files.any((f) => _checkIsVideo(f.path));
        _navigateToEditor(files: files, isVideo: hasVideo);
      } else {
        final XFile? single = await _imagePicker.pickImage(
          source: ImageSource.gallery,
        );
        if (single != null && mounted) {
          _navigateToEditor(files: [File(single.path)], isVideo: false);
        }
      }
    } catch (e) {
      debugPrint('pickPhotos error: $e');
      try {
        final XFile? single = await _imagePicker.pickImage(
          source: ImageSource.gallery,
        );
        if (single != null && mounted) {
          _navigateToEditor(files: [File(single.path)], isVideo: false);
        }
      } catch (e2) {
        debugPrint('Fallback pickImage error: $e2');
      }
    }
  }

  Future<void> _pickVideoFromGallery() async {
    setState(() {
      _showUploadMenu = false;
    });

    try {
      final XFile? pickedVideo = await _imagePicker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 10),
      );

      if (pickedVideo != null && mounted) {
        _navigateToEditor(files: [File(pickedVideo.path)], isVideo: true);
      }
    } catch (e) {
      debugPrint('Video picker error: $e');
      // Fallback with file picker if image_picker video fails
      try {
        final result = await FilePicker.platform.pickFiles(
          allowMultiple: false,
          type: FileType.video,
        );
        if (result != null && result.paths.isNotEmpty && mounted) {
          final validPath = result.paths.first;
          if (validPath != null) {
            _navigateToEditor(files: [File(validPath)], isVideo: true);
          }
        }
      } catch (e2) {
        debugPrint('File picker fallback error: $e2');
      }
    }
  }

  bool _checkIsVideo(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.3gp');
  }

  void _navigateToEditor({required List<File> files, required bool isVideo}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoryEditorPage(
          mediaFiles: files,
          isVideo: isVideo,
          initialChallengeTitle: widget.initialChallengeTitle,
          initialChallengeId: widget.initialChallengeId,
        ),
      ),
    );
  }

  String _formatDuration(int totalSeconds) {
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF121212),
      body: GestureDetector(
        onTap: () {
          if (_showUploadMenu) {
            setState(() {
              _showUploadMenu = false;
            });
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Camera Viewfinder / Preview
            _buildCameraView(size),

            // 2. Top Header (Close Button & "Record" Title - Image 1)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.only(top: 8, bottom: 20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withOpacity(0.8),
                      Colors.black.withOpacity(0.3),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Centered "Record" Title
                        Text(
                          _isRecordingVideo
                              ? _formatDuration(_recordingDurationSeconds)
                              : 'Record',
                          style: TextStyle(
                            color: _isRecordingVideo ? const Color(0xFFFF3B30) : Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),

                        // Close (X) Button on top-left (Image 1)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: GestureDetector(
                            onTap: () => Navigator.pop(context),
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.transparent,
                              ),
                              child: const Icon(
                                Icons.close_rounded,
                                color: Colors.white,
                                size: 26,
                              ),
                            ),
                          ),
                        ),

                        // Flash / Torch Button on top-right
                        Align(
                          alignment: Alignment.centerRight,
                          child: GestureDetector(
                            onTap: _toggleFlash,
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _isFlashOn ? const Color(0xFFFFEB3B) : Colors.black38,
                              ),
                              child: Icon(
                                _isFlashOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
                                color: _isFlashOn ? Colors.black : Colors.white,
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // 3. Upload Popup Menu (Image 2 - Photos & Files)
            if (_showUploadMenu)
              Positioned(
                left: 20,
                bottom: MediaQuery.of(context).padding.bottom + 125,
                child: _buildUploadPopupMenu(),
              ),

            // 4. Bottom Controls Bar (Image 1: [Upload] [Red Record Button] [Flip])
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(28, 16, 28, 36),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withOpacity(0.85),
                      Colors.black.withOpacity(0.4),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // --- Left: Upload Button ---
                      _buildUploadButton(),

                      // --- Center: Red Record / Capture Button ---
                      _buildRecordCaptureButton(),

                      // --- Right: Flip Button ---
                      _buildFlipButton(),
                    ],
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

  Widget _buildCameraView(Size size) {
    if (_isCameraReady && _cameraController != null && _cameraController!.value.isInitialized) {
      final scale = 1 / (_cameraController!.value.aspectRatio * size.aspectRatio);
      return ClipRect(
        child: Transform.scale(
          scale: scale < 1 ? 1 / scale : scale,
          child: Center(
            child: CameraPreview(_cameraController!),
          ),
        ),
      );
    }

    // Modern placeholder if camera initializing or restricted
    return Container(
      color: const Color(0xFF1C1C1E),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_isCameraInitializing)
                const CircularProgressIndicator(
                  color: Color(0xFF14AE5C),
                  strokeWidth: 2.5,
                )
              else
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.08),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.videocam_outlined,
                    color: Colors.white60,
                    size: 36,
                  ),
                ),
              const SizedBox(height: 16),
              Text(
                _isCameraInitializing
                    ? 'Starting camera...'
                    : (_cameraErrorMessage ?? 'Camera preview unavailable'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (!_isCameraInitializing && _cameraErrorMessage != null) ...[
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: _initCamerasAndController,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Retry Camera'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF14AE5C),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUploadButton() {
    final drafts = ref.watch(storyProvider).drafts;

    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        setState(() {
          _showUploadMenu = !_showUploadMenu;
        });
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                child: const Icon(
                  Icons.file_upload_outlined,
                  color: Colors.white,
                  size: 28,
                ),
              ),
              if (drafts.isNotEmpty)
                Positioned(
                  top: 2,
                  right: 2,
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: const BoxDecoration(
                      color: Color(0xFF14AE5C),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Upload',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordCaptureButton() {
    return GestureDetector(
      onTap: () {
        if (_isRecordingVideo) {
          _stopVideoRecording();
        } else {
          _takePhoto();
        }
      },
      onLongPressStart: (_) {
        if (!_isRecordingVideo) {
          _startVideoRecording();
        }
      },
      onLongPressEnd: (_) => _releaseRecording(),
      onLongPressCancel: _releaseRecording,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 76,
        height: 76,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: _isRecordingVideo ? const Color(0xFFFF3B30) : Colors.white,
            width: 4,
          ),
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: _isRecordingVideo ? 26 : 60,
          height: _isRecordingVideo ? 26 : 60,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_isRecordingVideo ? 5 : 30),
            color: const Color(0xFFFF1E27),
          ),
        ),
      ),
    );
  }

  Widget _buildFlipButton() {
    return GestureDetector(
      onTap: _flipCamera,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            child: const Icon(
              Icons.sync_rounded,
              color: Colors.white,
              size: 28,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Flip',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.2,
            ),
          ),
        ],
      ),
    );
  }

  // --- Upload Popup (Image 2: Photos / Video / Drafts) ---
  Widget _buildUploadPopupMenu() {
    final drafts = ref.watch(storyProvider).drafts;

    return Material(
      color: Colors.transparent,
      child: Container(
        width: 164,
        height: drafts.isNotEmpty ? 144 : 96,
        decoration: BoxDecoration(
          color: const Color(0xFF202022).withOpacity(0.96),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withOpacity(0.1), width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.5),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Column(
            children: [
              // Photos Option
              Expanded(
                child: InkWell(
                  onTap: _pickPhotosFromGallery,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: const [
                        Icon(
                          Icons.photo_library_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                        SizedBox(width: 12),
                        Text(
                          'Photos',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              Divider(
                color: Colors.white.withOpacity(0.08),
                height: 1,
                thickness: 1,
              ),

              // Video Option
              Expanded(
                child: InkWell(
                  onTap: _pickVideoFromGallery,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: const [
                        Icon(
                          Icons.videocam_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                        SizedBox(width: 12),
                        Text(
                          'Video',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              if (drafts.isNotEmpty) ...[
                Divider(
                  color: Colors.white.withOpacity(0.08),
                  height: 1,
                  thickness: 1,
                ),
                // Drafts Option
                Expanded(
                  child: InkWell(
                    onTap: () {
                      setState(() => _showUploadMenu = false);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const StoryDraftsPage(),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.drafts_rounded,
                            color: Color(0xFF14AE5C),
                            size: 22,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            'Drafts (${drafts.length})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
