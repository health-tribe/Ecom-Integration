import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  runApp(const CareIntelligenceExampleApp());
}

class CareIntelligenceExampleApp extends StatefulWidget {
  const CareIntelligenceExampleApp({super.key});

  @override
  State<CareIntelligenceExampleApp> createState() =>
      _CareIntelligenceExampleAppState();
}

class _CareIntelligenceExampleAppState
    extends State<CareIntelligenceExampleApp> {
  late final CareIntelligenceCoordinator _coordinator;
  late final CareIntelligenceController _controller;
  final TextEditingController _textController = TextEditingController(
    text:
        'Payment cut gaya but order HT10248 confirm nahi hua UTR 435019283746',
  );
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  final stt.SpeechToText _speechToText = stt.SpeechToText();

  bool _speechReady = false;
  bool _isListening = false;
  bool _preferOnDeviceSpeech = false;
  Timer? _restartListenTimer;
  String _dictationBaseText = '';
  String? _selectedLocaleId;
  List<stt.LocaleName> _availableLocales = const [];
  final ValueNotifier<double> _soundLevelNotifier = ValueNotifier<double>(0.0);
  int _analysisCount = 0;
  String? _lastActionFeedback;
  CandidateIntent? _selectedIntent;

  bool get _isIosSimulator =>
      !kIsWeb &&
      Platform.isIOS &&
      (Platform.environment.containsKey('SIMULATOR_DEVICE_NAME') ||
          Platform.environment.containsKey('SIMULATOR_ROOT') ||
          Platform.environment.containsKey('SIMULATOR_UDID'));

  @override
  void initState() {
    super.initState();
    _coordinator = CareIntelligenceCoordinator(
      config: const CareIntelligenceConfig(
        flags: CareIntelligenceFeatureFlags.allEnabled,
      ),
      languageAdapter: MlKitLanguageIdAdapter(),
      ocrAdapter: MlKitTextRecognitionAdapter(),
      barcodeAdapter: MlKitBarcodeScannerAdapter(),
    );
    const demoScope = CareSessionScope(
      accountId: 'example-demo-user',
      sessionEpoch: 1,
      preferredLocale: 'en-IN',
    );
    unawaited(_coordinator.setAuthenticatedSession(demoScope));
    _controller = CareIntelligenceController(
      coordinator: _coordinator,
      initialScope: demoScope,
    );
  }

  @override
  void dispose() {
    _restartListenTimer?.cancel();
    _soundLevelNotifier.dispose();
    _textController.dispose();
    if (_isListening) {
      unawaited(_speechToText.cancel());
    }
    _controller.dispose();
    _coordinator.dispose();
    super.dispose();
  }

  void _showSnackBar(String message) {
    final messenger = _messengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  bool _isFatalSpeechError(String errorMsg) {
    return errorMsg == 'error_speech_recognizer_request_not_authorized' ||
        errorMsg == 'error_speech_recognizer_disabled' ||
        errorMsg == 'error_listen_failed';
  }

  String? _pickDefaultLocale(List<stt.LocaleName> locales) {
    for (final loc in locales) {
      final norm = loc.localeId.toLowerCase().replaceAll('_', '-');
      if (norm == 'en-in') return loc.localeId;
    }
    return locales.isNotEmpty ? locales.first.localeId : null;
  }

  List<stt.LocaleName> _quickLocaleChoices() {
    const preferredOrder = ['en-in', 'hi-in', 'en-us', 'en-gb'];
    final chosen = <stt.LocaleName>[];
    final seen = <String>{};
    for (final code in preferredOrder) {
      for (final loc in _availableLocales) {
        final norm = loc.localeId.toLowerCase().replaceAll('_', '-');
        if (norm == code && seen.add(loc.localeId)) {
          chosen.add(loc);
          break;
        }
      }
    }
    if (_availableLocales.isNotEmpty &&
        chosen.isEmpty &&
        seen.add(_availableLocales.first.localeId)) {
      chosen.add(_availableLocales.first);
    }
    return chosen;
  }

  Future<bool> _ensureSpeechInitialized() async {
    if (_isIosSimulator) {
      _showSnackBar('Microphone dictation is disabled on iOS Simulator.');
      return false;
    }
    if (_speechReady) return true;
    try {
      _speechReady = await _speechToText.initialize(
        onStatus: (status) {
          if (!mounted) return;
          // Apple SFSpeechRecognizer ends individual tasks on long silence or
          // after ~60s; restart cleanly until the user taps Stop.
          if (status == 'done' && _isListening) {
            _dictationBaseText = _textController.text.trim();
            _restartListenTimer?.cancel();
            _restartListenTimer = Timer(
              const Duration(milliseconds: 80),
              () {
                if (mounted && _isListening) {
                  unawaited(_startListeningSession());
                }
              },
            );
          }
        },
        onError: (error) {
          if (!mounted) return;
          if (error.errorMsg == 'error_assets_not_installed' &&
              _preferOnDeviceSpeech &&
              _isListening) {
            setState(() {
              _preferOnDeviceSpeech = false;
              _lastActionFeedback =
                  'On-device speech pack unavailable for locale; switched to standard recognition.';
            });
            _showSnackBar('On-device pack unavailable; using standard speech.');
            _restartListenTimer?.cancel();
            _restartListenTimer = Timer(
              const Duration(milliseconds: 80),
              () {
                if (mounted && _isListening) {
                  unawaited(_startListeningSession());
                }
              },
            );
            return;
          }
          if (!_isFatalSpeechError(error.errorMsg) && _isListening) {
            // Transient silence/no-match errors: keep mic alive via done restart.
            return;
          }
          _restartListenTimer?.cancel();
          setState(() {
            _isListening = false;
            _lastActionFeedback = 'Mic error: ${error.errorMsg}';
          });
          _showSnackBar('Mic error: ${error.errorMsg}');
        },
      );
      if (_speechReady) {
        final locales = await _speechToText.locales();
        if (mounted) {
          setState(() {
            _availableLocales = locales;
            _selectedLocaleId ??= _pickDefaultLocale(locales);
          });
        }
      } else if (mounted) {
        const msg = 'Microphone or speech permission denied/unavailable.';
        setState(() => _lastActionFeedback = msg);
        _showSnackBar(msg);
      }
      return _speechReady;
    } on MissingPluginException {
      if (mounted) {
        const msg = 'Speech recognition plugin is unavailable on this target.';
        setState(() => _lastActionFeedback = msg);
        _showSnackBar(msg);
      }
      return false;
    } catch (e) {
      if (mounted) {
        final msg = 'Mic initialization failed: $e';
        setState(() => _lastActionFeedback = msg);
        _showSnackBar(msg);
      }
      return false;
    }
  }

  Future<void> _startListeningSession() async {
    if (!mounted || !_isListening) return;
    if (_speechToText.isListening) return;

    _dictationBaseText = _textController.text.trim();
    try {
      await _speechToText.listen(
        listenOptions: stt.SpeechListenOptions(
          localeId: _selectedLocaleId,
          listenMode: stt.ListenMode.dictation,
          partialResults: true,
          onDevice: _preferOnDeviceSpeech,
          autoPunctuation: true,
          enableHapticFeedback: false,
          cancelOnError: false,
          listenFor: const Duration(minutes: 1),
          pauseFor: const Duration(seconds: 30),
        ),
        onSoundLevelChange: (level) {
          _soundLevelNotifier.value = level;
        },
        onResult: (result) {
          if (!mounted || !_isListening) return;
          final spoken = result.recognizedWords.trim();
          if (spoken.isEmpty) return;
          final combined = _dictationBaseText.isEmpty
              ? spoken
              : '$_dictationBaseText $spoken';
          if (_textController.text != combined) {
            _textController.value = TextEditingValue(
              text: combined,
              selection: TextSelection.collapsed(offset: combined.length),
            );
          }
          if (result.finalResult) {
            _dictationBaseText = combined.trim();
          }
        },
      );
    } catch (e) {
      if (!mounted) return;
      _restartListenTimer?.cancel();
      setState(() {
        _isListening = false;
        _lastActionFeedback = 'Failed to start listening: $e';
      });
      _showSnackBar('Failed to start listening: $e');
    }
  }

  Future<void> _stopListeningManually() async {
    _restartListenTimer?.cancel();
    if (!_isListening) return;
    setState(() {
      _isListening = false;
      _lastActionFeedback =
          'Mic stopped. Review/edit text and tap "Analyze On-Device" to submit.';
    });
    if (_speechToText.isListening) {
      await _speechToText.stop();
    }
  }

  Future<void> _toggleMicrophone() async {
    if (_isListening) {
      await _stopListeningManually();
      return;
    }

    final ready = await _ensureSpeechInitialized();
    if (!ready || !mounted) return;

    setState(() {
      _isListening = true;
      _lastActionFeedback =
          'Listening... speak freely. Tap Stop when finished, then Analyze On-Device.';
    });
    await _startListeningSession();
  }

  Future<void> _handleAnalyzePressed() async {
    if (_isListening) {
      _restartListenTimer?.cancel();
      setState(() => _isListening = false);
      if (_speechToText.isListening) {
        await _speechToText.stop();
      }
    }
    if (_controller.mlAssistDismissed) {
      _controller.reEnableMlAssistance();
    }
    setState(() {
      _selectedIntent = null;
      _lastActionFeedback = null;
    });
    final res = await _controller.analyzeText(_textController.text);
    if (!mounted) return;
    setState(() {
      _analysisCount++;
      if (res != null) {
        final lang = res.languageResult?.primaryCategory.name ?? 'unknown';
        _lastActionFeedback =
            'Run #$_analysisCount: ${res.status.name} · lang=$lang · '
            '${res.durationMs}ms${res.fromDuplicateCache ? ' (cached)' : ''}';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      scaffoldMessengerKey: _messengerKey,
      title: 'Care Intelligence V1.0 Demo',
      theme: ThemeData(
        colorSchemeSeed: CareIntelligenceUiPalette.primary,
        useMaterial3: true,
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('Health Tribe Care Intelligence')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      minLines: 2,
                      maxLines: 4,
                      decoration: InputDecoration(
                        labelText: 'Customer Care Message (EN / HI / Hinglish)',
                        border: const OutlineInputBorder(),
                        suffixIcon: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _textController,
                          builder: (context, value, _) {
                            if (value.text.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return IconButton(
                              tooltip: 'Clear text',
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                _textController.clear();
                                _dictationBaseText = '';
                              },
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: _isListening
                        ? 'Stop dictation'
                        : 'Dictate with microphone',
                    style: IconButton.styleFrom(
                      backgroundColor: _isListening
                          ? CareIntelligenceUiPalette.safetyBorder
                          : CareIntelligenceUiPalette.primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(48, 48),
                    ),
                    icon: Icon(_isListening ? Icons.stop : Icons.mic),
                    onPressed: _toggleMicrophone,
                  ),
                ],
              ),
              if (_availableLocales.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final loc in _quickLocaleChoices())
                      ChoiceChip(
                        label: Text(loc.localeId),
                        selected: _selectedLocaleId == loc.localeId,
                        onSelected: _isListening
                            ? null
                            : (_) => setState(
                                () => _selectedLocaleId = loc.localeId,
                              ),
                      ),
                    FilterChip(
                      label: const Text('On-Device Speech'),
                      selected: _preferOnDeviceSpeech,
                      onSelected: _isListening
                          ? null
                          : (val) =>
                                setState(() => _preferOnDeviceSpeech = val),
                    ),
                  ],
                ),
              ],
              if (_isListening) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: CareIntelligenceUiPalette.safetyBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: CareIntelligenceUiPalette.safetyBorder,
                    ),
                  ),
                  child: Row(
                    children: [
                      ValueListenableBuilder<double>(
                        valueListenable: _soundLevelNotifier,
                        builder: (context, level, _) {
                          final active = level > -25;
                          return Icon(
                            Icons.graphic_eq,
                            size: active ? 20 : 17,
                            color: CareIntelligenceUiPalette.safetyBorder,
                          );
                        },
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Listening (${_selectedLocaleId ?? 'auto'}${_preferOnDeviceSpeech ? ', on-device' : ''})... Tap Stop Mic when done.',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: CareIntelligenceUiPalette.ink,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _stopListeningManually,
                        child: const Text('Stop Mic'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _handleAnalyzePressed,
                child: const Text('Analyze On-Device'),
              ),
              const SizedBox(height: 12),
              ListenableBuilder(
                listenable: _controller,
                builder: (context, _) {
                  final res = _controller.latestResult;
                  final payload = _controller.buildMinimalBackendCandidatePayload();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_lastActionFeedback != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: CareIntelligenceUiPalette.surface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: CareIntelligenceUiPalette.primary
                                    .withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              _lastActionFeedback!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: CareIntelligenceUiPalette.ink,
                              ),
                            ),
                          ),
                        ),
                      if (_controller.mlAssistDismissed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: CareIntelligenceUiPalette.warningBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: CareIntelligenceUiPalette.warningBorder,
                              ),
                            ),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Smart suggestions dismissed. Tap Analyze On-Device or Re-enable.',
                                    style: TextStyle(fontSize: 12.5),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () {
                                    _controller.reEnableMlAssistance();
                                    setState(() {
                                      _lastActionFeedback =
                                          'Smart suggestions re-enabled.';
                                    });
                                  },
                                  child: const Text('Re-enable'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      CareIntelligenceAssistantCard(
                        controller: _controller,
                        onSafetyEscalationTap: () {
                          const msg = 'Action: Urgent Safety Issue (P0) tapped';
                          setState(() => _lastActionFeedback = msg);
                          _showSnackBar(msg);
                        },
                        onConfirmEntity: (entity) {
                          final msg =
                              'Confirmed ${entity.entityType.wireValue}: ${entity.normalizedValue}';
                          setState(() => _lastActionFeedback = msg);
                          _showSnackBar(msg);
                        },
                        onSelectCategory: (category) {
                          if (_selectedIntent != null) return;
                          final msg =
                              'Selected category: ${category.displayName} (${category.categoryCode})';
                          setState(() => _lastActionFeedback = msg);
                          _showSnackBar(msg);
                        },
                        onSelectIntentCta: (intent) {
                          final msg =
                              'Action: ${intent.effectiveCtaLabel} (${intent.suggestedCategoryCode})';
                          setState(() {
                            _selectedIntent = intent;
                            _lastActionFeedback = msg;
                          });
                          _showSnackBar(msg);
                        },
                        onClarificationSelected: (option) {
                          final msg = 'Clarification selected: $option';
                          setState(() => _lastActionFeedback = msg);
                          _showSnackBar(msg);
                        },
                        onContinueWithoutMl: () {
                          const msg =
                              'Dismissed suggestions (tap Analyze On-Device to run again)';
                          setState(() {
                            _selectedIntent = null;
                            _lastActionFeedback = msg;
                          });
                          _showSnackBar(msg);
                        },
                      ),
                      if (_selectedIntent != null ||
                          (res != null && payload != null))
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: CareIntelligenceUiPalette.ink.withValues(
                                  alpha: 0.14,
                                ),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_selectedIntent != null)
                                  Text(
                                    'Selected Action: ${_selectedIntent!.effectiveCtaLabel} '
                                    '[${_selectedIntent!.intentId}]',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                if (payload != null) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    'Backend Payload:\n${const JsonEncoder.withIndent('  ').convert(payload)}',
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                      color: CareIntelligenceUiPalette.mutedInk,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
