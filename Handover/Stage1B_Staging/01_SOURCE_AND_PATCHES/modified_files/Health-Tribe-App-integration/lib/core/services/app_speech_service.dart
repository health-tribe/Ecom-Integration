import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'app_permission_service.dart';

class AppSpeechService {
  static final AppSpeechService instance = AppSpeechService._init();
  final stt.SpeechToText _speechToText = stt.SpeechToText();
  bool _speechReady = false;
  int _activeListenEpoch = 0;

  // Active callbacks for the current screen/session
  void Function(String status)? _onStatusCallback;
  void Function(String errorMsg)? _onErrorCallback;
  void Function(String recognizedWords, bool isFinal)? _onResultCallback;

  AppSpeechService._init();

  /// Check if running inside an iOS simulator where native speech recognition
  /// audio converters are unsupported and will crash with EXC_BAD_INSTRUCTION.
  static bool get isSimulator {
    if (kIsWeb) return false;
    if (Platform.isIOS) {
      return Platform.environment.containsKey('SIMULATOR_DEVICE_NAME') ||
          Platform.environment.containsKey('SIMULATOR_ROOT') ||
          Platform.environment.containsKey('SIMULATOR_UDID');
    }
    return false;
  }

  bool get isListening => !isSimulator && _speechToText.isListening;
  bool get isAvailable => !isSimulator && _speechReady;
  int get activeListenEpoch => _activeListenEpoch;

  Future<bool> initialize({
    required void Function(String status) onStatus,
    required void Function(String errorMsg) onError,
  }) async {
    _onStatusCallback = onStatus;
    _onErrorCallback = onError;

    if (isSimulator) {
      debugPrint('[AppSpeechService] Running on iOS simulator. Native speech recognition is disabled to prevent simulator audio engine crash.');
      return false;
    }

    if (_speechReady) return true;

    final granted = await AppPermissionService.requestMicrophone();
    if (!granted) return false;

    try {
      _speechReady = await _speechToText.initialize(
        onStatus: (status) {
          _onStatusCallback?.call(status);
        },
        onError: (errorNotification) {
          _onErrorCallback?.call(errorNotification.errorMsg);
        },
      );
      return _speechReady;
    } catch (e) {
      debugPrint('Speech initialization error: $e');
      _speechReady = false;
      return false;
    }
  }

  /// Detaches callbacks for the previous screen/session and invalidates any
  /// in-flight partial/final callbacks from an earlier listen epoch.
  void clearActiveCallbacks() {
    _activeListenEpoch++;
    _onStatusCallback = null;
    _onErrorCallback = null;
    _onResultCallback = null;
  }

  Future<void> listen({
    required void Function(String recognizedWords, bool isFinal) onResult,
    String localeId = 'en_US',
  }) async {
    if (isSimulator || !_speechReady) return;
    final listenEpoch = ++_activeListenEpoch;
    _onResultCallback = onResult;

    try {
      await _speechToText.listen(
        listenOptions: stt.SpeechListenOptions(
          localeId: localeId,
          cancelOnError: false,
          partialResults: true,
        ),
        onResult: (result) {
          if (listenEpoch != _activeListenEpoch) return;
          _onResultCallback?.call(result.recognizedWords, result.finalResult);
        },
      );
    } catch (e) {
      debugPrint('[AppSpeechService] listen error: $e');
    }
  }

  Future<void> stop() async {
    _activeListenEpoch++;
    _onResultCallback = null;
    if (isSimulator || !_speechReady) return;
    try {
      await _speechToText.stop();
    } catch (e) {
      debugPrint('[AppSpeechService] stop error: $e');
    }
  }

  Future<void> cancel() async {
    _activeListenEpoch++;
    _onResultCallback = null;
    if (isSimulator || !_speechReady) return;
    try {
      await _speechToText.cancel();
    } catch (e) {
      debugPrint('[AppSpeechService] cancel error: $e');
    }
  }
}

