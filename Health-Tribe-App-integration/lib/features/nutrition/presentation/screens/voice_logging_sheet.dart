import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lottie/lottie.dart';
import 'package:file_picker/file_picker.dart';

import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/services/klik/klik_ai_contracts.dart';
import 'package:health_tribe_app/core/services/klik/klik_chat_router.dart';
import 'package:health_tribe_app/core/services/klik/klik_prompt_optimizer.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/klik/klik_user_preferences_service.dart';
import 'package:health_tribe_app/core/services/klik/meal_pattern_engine.dart';
import 'package:health_tribe_app/core/services/klik/meal_planning_engine.dart';
import 'package:health_tribe_app/core/services/klik/saved_meals_service.dart';
import 'package:health_tribe_app/core/services/ml/shared_ml_hub.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/saved_meal_dialogs.dart';
import 'package:health_tribe_app/core/services/perf_logger.dart';
import 'package:health_tribe_app/core/services/app_speech_service.dart';
import 'package:health_tribe_app/core/database/nutrition_chat_local_store.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutritionpage.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/health_dashboard_screen.dart';

enum CaptureMode { health, nutrition }

class VoiceLoggingSheet extends StatefulWidget {
  final CaptureMode captureMode;
  final VoidCallback? onAddPressed;
  final File? initialMealImage;
  final String? initialMealName;
  final NutritionMealType? defaultMealType;
  final String? initialInferenceId;
  final String? initialPrompt;

  const VoiceLoggingSheet({
    super.key,
    required this.captureMode,
    this.onAddPressed,
    this.initialMealImage,
    this.initialMealName,
    this.defaultMealType,
    this.initialInferenceId,
    this.initialPrompt,
  });

  @override
  State<VoiceLoggingSheet> createState() => _VoiceLoggingSheetState();
}

class _VoiceLoggingSheetState extends State<VoiceLoggingSheet>
    with WidgetsBindingObserver {
  final ImagePicker _imagePicker = ImagePicker();

  String _statusText = 'Listening...';
  String _recognizedText = '';
  bool _isListening = true;
  bool _processing = false;
  bool _speechEnabled = false;
  Timer? _simTimer;
  late final KlikSessionSnapshot _sessionSnapshot;
  int _requestEpoch = 0;

  // Conversational state variables
  bool _showChatView = false;
  final List<Map<String, dynamic>> _messages = [];
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  String? _lastLoggedFoodName;
  String? _nutritionConversationId;
  String? _loggingCategory;
  bool _isDisposed = false;

  // Meal correction mode state
  bool _isMealCorrectionMode = false;
  File? _mealCorrectionImage;
  String? _mealCorrectionOldName;
  String? _currentInferenceId;
  SevenDayMealPlan? _activeMealPlan;
  MealPatternSuggestion? _activePatternSuggestion;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sessionSnapshot = KlikSessionGuard.capture();
    _statusText = 'Tap mic to YAP';
    _isListening = false;
    _focusNode.addListener(_handleFocusChange);

    if (widget.initialMealImage != null) {
      _currentInferenceId = widget.initialInferenceId;
      _isMealCorrectionMode = true;
      _mealCorrectionImage = widget.initialMealImage;
      _mealCorrectionOldName = widget.initialMealName;
      _showChatView = true;

      _messages.add({
        'sender': 'user',
        'text': 'Photo for correction',
        'imagePath': widget.initialMealImage!.path,
      });

      final oldName =
          (widget.initialMealName != null &&
              widget.initialMealName!.trim().isNotEmpty)
          ? widget.initialMealName!.trim()
          : 'this meal';
      _messages.add({
        'sender': 'ai',
        'text':
            'I identified this as **$oldName**, but looks like that wasn\'t quite right! 🍽️\n\nWhat meal is this actually, or what corrections would you like to make?',
      });

      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToBottom();
        _requestTextInputFocus(delay: const Duration(milliseconds: 300));
      });
    } else if (widget.initialPrompt != null &&
        widget.initialPrompt!.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _submitTypedText(overrideText: widget.initialPrompt);
        }
      });
    } else {
      _loadCachedChat();
      unawaited(_loadPatternSuggestion());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _startSpeechListening();
      });
    }
  }

  Future<void> _loadPatternSuggestion() async {
    final acc = _sessionSnapshot.accountId;
    if (widget.captureMode != CaptureMode.nutrition ||
        acc == null ||
        acc.isEmpty) {
      return;
    }
    if (acc != null && acc.isNotEmpty) {
      unawaited(_restoreActivePlan(acc));
    }
    try {
      final list = await MealPatternEngine.detectSuggestions(accountId: acc);
      if (mounted &&
          KlikSessionGuard.isStillValid(_sessionSnapshot) &&
          list.isNotEmpty) {
        setState(() => _activePatternSuggestion = list.first);
      }
    } catch (_) {}
  }

  Future<void> _restoreActivePlan(String acc) async {
    try {
      final restored = await MealPlanningEngine.loadActivePlan(acc);
      if (restored != null &&
          mounted &&
          KlikSessionGuard.isStillValid(_sessionSnapshot)) {
        setState(() => _activeMealPlan = restored);
      }
    } catch (_) {}
  }

  bool _isSessionAndRequestActive(int requestEpoch) {
    return !_isDisposed &&
        mounted &&
        requestEpoch == _requestEpoch &&
        KlikSessionGuard.isStillValid(_sessionSnapshot);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      // Stop speech recognition immediately on focus loss / backgrounding.
      _simTimer?.cancel();
      if (_isListening) {
        unawaited(SharedMlHub.cancelActiveSpeech());
        if (mounted) {
          setState(() {
            _isListening = false;
            _statusText = _textController.text.isNotEmpty
                ? 'Speech recognized!'
                : 'Tap mic to talk';
          });
        }
      }
    }
  }

  Future<void> _loadCachedChat() async {
    if (widget.captureMode != CaptureMode.nutrition) return;
    final requestEpoch = _requestEpoch;
    try {
      final cached = await NutritionChatLocalStore.getActiveConversation(
        accountId: _sessionSnapshot.accountId,
      );
      if (cached != null && _isSessionAndRequestActive(requestEpoch)) {
        final cachedMsgs = cached['messages'] as List<Map<String, dynamic>>?;
        if (cachedMsgs != null && cachedMsgs.isNotEmpty) {
          setState(() {
            _nutritionConversationId = cached['conversation_id'];
            _messages.clear();
            _messages.addAll(cachedMsgs);
            _showChatView = true;
          });
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _scrollToBottom(),
          );
        }
      }
    } catch (_) {}
  }

  void _persistChat() {
    if (widget.captureMode == CaptureMode.nutrition &&
        !_isMealCorrectionMode &&
        KlikSessionGuard.isStillValid(_sessionSnapshot)) {
      NutritionChatLocalStore.saveActiveConversation(
        conversationId: _nutritionConversationId,
        messages: _messages,
        accountId: _sessionSnapshot.accountId,
      );
    }
  }

  void _onNewTopic() async {
    _requestEpoch++;
    unawaited(SharedMlHub.cancelActiveSpeech());
    setState(() {
      _messages.clear();
      _nutritionConversationId = null;
      _showChatView = false;
      _isMealCorrectionMode = false;
      _mealCorrectionImage = null;
      _isListening = false;
    });
    await NutritionChatLocalStore.clearActiveConversation(
      accountId: _sessionSnapshot.accountId,
    );
  }

  Future<void> _openConversationHistory() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141921),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return FutureBuilder<List<Map<String, dynamic>>>(
          future: NutritionService.getChatHistory(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const SizedBox(
                height: 250,
                child: Center(
                  child: CircularProgressIndicator(color: Color(0xFF1CB162)),
                ),
              );
            }
            final list = snapshot.data ?? [];
            if (list.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(
                  child: Text(
                    'No past conversations yet.',
                    style: TextStyle(color: Colors.white70, fontSize: 16),
                  ),
                ),
              );
            }
            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.history_rounded,
                          color: Color(0xFF1CB162),
                          size: 22,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Chat History',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white54,
                            size: 20,
                          ),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  const Divider(color: Colors.white12, height: 1),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(context).size.height * 0.45,
                    ),
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 16,
                      ),
                      itemCount: list.length,
                      separatorBuilder: (_, __) =>
                          const Divider(color: Colors.white10),
                      itemBuilder: (_, i) {
                        final item = list[i];
                        final convId =
                            item['conversation_id']?.toString() ??
                            item['id']?.toString() ??
                            '';
                        final title =
                            item['title']?.toString() ??
                            item['preview']?.toString() ??
                            'Conversation ${i + 1}';
                        final date = item['created_at']?.toString() ?? '';
                        return ListTile(
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.chat_bubble_outline,
                              color: Color(0xFF1CB162),
                              size: 18,
                            ),
                          ),
                          title: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: date.isNotEmpty
                              ? Text(
                                  date.length > 10
                                      ? date.substring(0, 10)
                                      : date,
                                  style: const TextStyle(
                                    color: Colors.white38,
                                    fontSize: 12,
                                  ),
                                )
                              : null,
                          trailing: const Icon(
                            Icons.chevron_right,
                            color: Colors.white38,
                            size: 18,
                          ),
                          onTap: () async {
                            Navigator.pop(ctx);
                            if (convId.isNotEmpty) {
                              _loadPastConversation(convId);
                            }
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _loadPastConversation(String conversationId) async {
    final requestEpoch = ++_requestEpoch;
    setState(() {
      _messages.clear();
      _messages.add({
        'sender': 'ai',
        'text': 'Loading conversation...',
        'isLoading': true,
      });
      _showChatView = true;
    });

    try {
      final res = await NutritionService.getConversationMessages(
        conversationId,
      );
      if (!_isSessionAndRequestActive(requestEpoch)) return;
      final rawMsgs = res['messages'];
      final List<Map<String, dynamic>> loaded = [];
      if (rawMsgs is List) {
        for (final m in rawMsgs) {
          if (m is Map) {
            final role = m['role']?.toString() ?? 'ai';
            final content = m['content']?.toString() ?? '';
            loaded.add({
              'sender': role == 'user' ? 'user' : 'ai',
              'text': content,
              'isLoading': false,
            });
          }
        }
      }
      if (_isSessionAndRequestActive(requestEpoch)) {
        setState(() {
          _nutritionConversationId = conversationId;
          _messages.clear();
          _messages.addAll(loaded);
        });
        _persistChat();
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
      }
    } catch (e) {
      if (_isSessionAndRequestActive(requestEpoch)) {
        setState(() {
          _messages.clear();
          _messages.add({
            'sender': 'ai',
            'text': 'Could not load conversation: $e',
            'isLoading': false,
          });
        });
      }
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _requestEpoch++;
    WidgetsBinding.instance.removeObserver(this);
    _simTimer?.cancel();
    _simTimer = null;
    if (!AppSpeechService.isSimulator) {
      try {
        SharedMlHub.cancelActiveSpeech();
      } catch (_) {}
    }
    _focusNode.removeListener(_handleFocusChange);
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    _textController.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _safeClose() {
    FocusScope.of(context).unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    Navigator.of(context).pop();
  }

  void _handleFocusChange() {
    if (_isDisposed || !mounted) return;
    if (_focusNode.hasFocus && _isListening) {
      _stopSpeechListening();
    }
    if (!_isDisposed && mounted) {
      setState(() {});
    }
  }

  void _enableSpeechFallback() {
    if (!mounted) return;
    setState(() {
      _speechEnabled = false;
      _isListening = false;
      _statusText = 'Type your meal or tap mic to retry';
    });
  }

  void _requestTextInputFocus({Duration delay = Duration.zero}) {
    if (_isListening) {
      _stopSpeechListening();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        Future<void>.delayed(delay, () {
          if (!mounted) return;
          FocusScope.of(context).requestFocus(_focusNode);
        }),
      );
    });
  }

  Future<void> _initSpeech() async {
    if (AppSpeechService.isSimulator) {
      setState(() {
        _speechEnabled = true;
      });
      return;
    }

    try {
      bool isAvailable = await AppSpeechService.instance.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'listening') {
            setState(() {
              _isListening = true;
              _statusText = 'Listening...';
            });
          } else if (status == 'notListening' || status == 'done') {
            final hasText = _textController.text.isNotEmpty;
            setState(() {
              _isListening = false;
              if (!hasText) {
                _statusText = 'Tap mic to YAP';
              } else {
                _statusText = 'Speech recognized!';
              }
            });
          }
        },
        onError: (errorMsg) {
          if (!mounted) return;
          debugPrint('Speech recognition error: $errorMsg');
          if (errorMsg != 'error_speech_timeout' &&
              errorMsg != 'error_no_match') {
            _enableSpeechFallback();
          }
        },
      );

      if (!mounted) return;

      if (isAvailable) {
        setState(() {
          _speechEnabled = true;
        });
      } else {
        _enableSpeechFallback();
      }
    } catch (e) {
      debugPrint('Speech initialization exception: $e');
      _enableSpeechFallback();
    }
  }

  void _startSpeechListening() async {
    if (AppSpeechService.isSimulator) {
      _startSimulatedSpeech();
      return;
    }

    if (!_speechEnabled) {
      await _initSpeech();
      if (!_speechEnabled) {
        setState(() {
          _isListening = false;
          _statusText = 'Speech unavailable. Tap mic to retry or type below';
        });
        return;
      }
    }

    _focusNode.unfocus();

    setState(() {
      _isListening = true;
      _statusText = 'Listening...';
      _recognizedText = '';
      _textController.clear();
    });

    try {
      await AppSpeechService.instance.listen(
        onResult: (recognizedWords, isFinal) {
          if (!mounted) return;
          setState(() {
            _recognizedText = recognizedWords;
            _textController.text = recognizedWords;
            _textController.selection = TextSelection.fromPosition(
              TextPosition(offset: _textController.text.length),
            );
            if (isFinal) {
              _isListening = false;
              _statusText = 'Speech recognized!';
            }
          });
        },
      );
    } catch (e) {
      debugPrint('Speech listen exception: $e');
      _enableSpeechFallback();
    }
  }

  void _stopSpeechListening() async {
    _simTimer?.cancel();
    if (!AppSpeechService.isSimulator) {
      try {
        await AppSpeechService.instance.stop();
      } catch (_) {}
    }
    setState(() {
      _isListening = false;
      _statusText = _textController.text.isNotEmpty
          ? 'Speech recognized!'
          : 'Tap mic to talk';
    });
  }

  void _startSimulatedSpeech() {
    _simTimer?.cancel();
    setState(() {
      _isListening = true;
      _recognizedText = '';
      _textController.clear();
      _statusText = 'Listening...';
    });

    final phrases = widget.captureMode == CaptureMode.nutrition
        ? [
            'add ',
            'the ',
            'breakfeast ',
            'to ',
            'the ',
            'luch ',
            'and ',
            'add ',
            'roti ',
            'daal ',
            'and ',
            'sabji ',
            'bendi ',
            'ke ',
            'and ',
            'the ',
            'daall ',
            'ruice ',
            'and ',
            'the ',
            'everything ',
            'on ',
            'the ',
            ',menu ',
            'and ',
            'do',
          ]
        : [
            'My ',
            'systolic ',
            'blood ',
            'pressure ',
            'is ',
            '120 ',
            'and ',
            'diastolic ',
            'is ',
            '80 ',
            'with ',
            '72 ',
            'bpm.',
          ];

    int index = 0;
    _simTimer = Timer.periodic(const Duration(milliseconds: 250), (timer) {
      if (_isDisposed || !mounted) {
        timer.cancel();
        return;
      }
      if (index >= phrases.length) {
        timer.cancel();
        if (!_isDisposed && mounted) {
          setState(() {
            _isListening = false;
            _statusText = 'Speech recognized!';
          });
        }
        return;
      }
      if (!_isDisposed && mounted) {
        setState(() {
          _recognizedText += phrases[index];
          _textController.text = _recognizedText;
          _textController.selection = TextSelection.fromPosition(
            TextPosition(offset: _textController.text.length),
          );
          index++;
        });
      }
    });
  }

  void _submitTypedText({String? overrideText}) {
    final text = (overrideText ?? _textController.text).trim();
    if (text.isEmpty) {
      FocusScope.of(context).unfocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      return;
    }

    FocusScope.of(context).unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');

    setState(() {
      _showChatView = true;
      _messages.add({'sender': 'user', 'text': text});
      _textController.clear();
      _recognizedText = '';
    });
    _persistChat();

    _addAiResponse(text);
  }

  void _submitInitialText() {
    _submitTypedText();
  }

  bool _isConversationalSentence(String text) {
    final lower = text.toLowerCase().trim();
    return lower.contains('identified') ||
        lower.contains('correctly') ||
        lower.contains('log it') ||
        lower.contains('add it') ||
        lower.contains('keep it') ||
        lower.contains('actually') ||
        lower.contains('instead') ||
        lower.contains('not this') ||
        lower.contains('wrong meal') ||
        lower.contains('thank you') ||
        lower.contains('can you') ||
        lower.contains('what is') ||
        lower.contains('how much');
  }

  Future<void> _logMealCategory(
    String category,
    Map<String, dynamic> msg,
  ) async {
    if (msg['isActionCompleted'] == true || _loggingCategory != null) return;
    final scanResult = msg['scanResult'] as NutritionScanResult?;
    if (scanResult == null) return;
    final requestEpoch = _requestEpoch;

    setState(() {
      _loggingCategory = category;
      msg['isActionCompleted'] = true;
      msg['isLoading'] = true;
    });
    _scrollToBottom();

    try {
      final NutritionMealType mealType = switch (category) {
        'breakfast' => NutritionMealType.breakfast,
        'lunch' => NutritionMealType.lunch,
        'dinner' => NutritionMealType.dinner,
        _ => NutritionMealType.snacks,
      };

      for (final foodItem in scanResult.items) {
        if (!_isSessionAndRequestActive(requestEpoch)) return;
        final sanitizedItem = _isConversationalSentence(foodItem.name)
            ? foodItem.copyWith(
                name: (_mealCorrectionOldName?.isNotEmpty == true)
                    ? _mealCorrectionOldName!
                    : (widget.initialMealName ?? 'Meal'),
              )
            : foodItem;

        // 1. Optimistic instant local write (0ms UI latency)
        await NutritionLocalStore.addDiaryEntry(
          date: DateTime.now(),
          mealType: mealType,
          foodItem: sanitizedItem,
          source: 'ai_scan',
        );

        // 2. Background sync to remote backend if session is still active
        if (_isSessionAndRequestActive(requestEpoch)) {
          NutritionService.addDiaryEntry(
            date: DateTime.now(),
            mealType: mealType,
            foodItem: sanitizedItem,
            source: 'ai_scan',
          ).ignore();
        }
      }

      _lastLoggedFoodName = scanResult.items.first.name;

      if (!_isSessionAndRequestActive(requestEpoch)) return;
      final String mealName = category[0].toUpperCase() + category.substring(1);
      final buffer = StringBuffer("Logged to **$mealName** 🍽️\n\n");
      for (final foodItem in scanResult.items) {
        if (foodItem.servingDescription?.isNotEmpty == true) {
          buffer.write("• ${foodItem.name} (${foodItem.servingDescription})\n");
        } else {
          buffer.write("• ${foodItem.name}\n");
        }
      }
      final total = scanResult.total;
      if (total != null && total.calories > 0) {
        buffer.write(
          "\n• Total: ${total.calories.round()} kcal | ${total.protein.round()}g P | ${total.carbs.round()}g C | ${total.fat.round()}g F",
        );
      }

      if (!mounted) return;
      setState(() {
        _loggingCategory = null;
        msg['isLoading'] = false;
        msg['isLogged'] = true;
        msg['loggedItems'] = scanResult.items
            .map((e) => e.toApiJson())
            .toList();
        msg['loggedMealType'] = mealType.apiValue;
        msg['text'] = buffer.toString();
        msg['type'] = null; // clear confirmation type so buttons go away
      });
      _persistChat();
      _scrollToBottom();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loggingCategory = null;
        msg['isLoading'] = false;
        msg['isError'] = true;
        msg['text'] = 'Failed to log meal: ${_cleanError(error)}';
      });
      _persistChat();
      _scrollToBottom();
    }
  }

  Future<void> _processPickedImage(File file, String name) async {
    final requestEpoch = ++_requestEpoch;
    setState(() {
      _showChatView = true;
      _messages.add({'sender': 'user', 'text': name, 'imagePath': file.path});
      _messages.add({'sender': 'ai', 'text': '', 'isLoading': true});
    });
    _scrollToBottom();

    try {
      // Single-pass bounded preprocessing via SharedMlHub (24MP header guard + 800px q70)
      final imageFile = await SharedMlHub.prepareFoodImageForInference(
        file,
        cropFoodRegion: false,
      );
      if (!_isSessionAndRequestActive(requestEpoch)) return;
      final scanResult = await NutritionService.scanFood(imageFile);
      if (!_isSessionAndRequestActive(requestEpoch)) return;

      String reply = '';
      bool isFoodDetected = false;
      if (!scanResult.isFood || scanResult.items.isEmpty) {
        reply =
            scanResult.message ??
            'No food items identified in the image. Please try a clearer photo.';
      } else {
        isFoodDetected = true;
        final buffer = StringBuffer("Food Detected 🍽️\n\n");
        for (final item in scanResult.items) {
          if (item.servingDescription?.isNotEmpty == true) {
            buffer.write("${item.name} (${item.servingDescription})\n");
          } else {
            buffer.write("${item.name}\n");
          }
        }
        buffer.write("\nEstimated Nutrition\n");
        final total = scanResult.total;
        if (total != null) {
          buffer.write("• Calories: ~${total.calories.round()} kcal\n");
          buffer.write("• Protein: ~${total.protein.round()} g\n");
          buffer.write("• Carbs: ~${total.carbs.round()} g\n");
          buffer.write("• Fat: ~${total.fat.round()} g\n");
        }
        buffer.write(
          "\nNote: These are roughly estimated values and may vary depending on portion size and preparation method.\n\n",
        );
        buffer.write("Where would you like to add this meal?");
        reply = buffer.toString();
      }

      if (!_isSessionAndRequestActive(requestEpoch)) return;
      setState(() {
        final index = _messages.lastIndexWhere(
          (m) => m['sender'] == 'ai' && m['isLoading'] == true,
        );
        if (index != -1) {
          _messages[index] = {
            'sender': 'ai',
            'text': reply,
            'isLoading': false,
            if (isFoodDetected) 'type': 'mealConfirmation',
            if (isFoodDetected) 'scanResult': scanResult,
            if (isFoodDetected) 'isActionCompleted': false,
          };
        }
      });
      _scrollToBottom();
    } catch (error) {
      if (!_isSessionAndRequestActive(requestEpoch)) return;
      setState(() {
        final index = _messages.lastIndexWhere(
          (m) => m['sender'] == 'ai' && m['isLoading'] == true,
        );
        if (index != -1) {
          _messages[index] = {
            'sender': 'ai',
            'text': 'Food image analysis failed: ${_cleanError(error)}',
            'isLoading': false,
            'isError': true,
          };
        }
      });
      _scrollToBottom();
    }
  }

  Future<void> _handleAddPressed(BuildContext buttonContext) async {
    // Immediately stop mic listening if active
    if (_isListening) {
      _stopSpeechListening();
    }

    if (widget.captureMode != CaptureMode.nutrition) {
      widget.onAddPressed?.call();
      return;
    }

    final RenderBox? button = buttonContext.findRenderObject() as RenderBox?;
    final Offset buttonOffset =
        button?.localToGlobal(Offset.zero) ?? Offset.zero;
    final Size screenSize = MediaQuery.of(context).size;

    const double popoverWidth = 240.0;
    // Position popover cleanly 10px above the input pill
    final double bottomOffset = screenSize.height - buttonOffset.dy + 10.0;
    final double leftOffset = (buttonOffset.dx).clamp(
      16.0,
      screenSize.width - popoverWidth - 16.0,
    );

    final String? selected = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'AttachmentPopover',
      barrierColor: Colors.black.withValues(alpha: 0.35),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Stack(
          children: [
            Positioned(
              left: leftOffset,
              bottom: bottomOffset,
              width: popoverWidth,
              child: Material(
                color: Colors.transparent,
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E2430),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.12),
                      width: 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildPopoverItem(
                          dialogContext,
                          icon: Icons.camera_alt,
                          title: 'Camera',
                          value: 'camera',
                        ),
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                        _buildPopoverItem(
                          dialogContext,
                          icon: Icons.photo_library,
                          title: 'Photos',
                          value: 'photos',
                        ),
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                        _buildPopoverItem(
                          dialogContext,
                          icon: Icons.insert_drive_file,
                          title: 'Files',
                          value: 'files',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
            alignment: Alignment.bottomLeft,
            child: child,
          ),
        );
      },
    );

    if (selected == null || !mounted) return;

    if (selected == 'camera') {
      if (!await AppPermissionService.requestCamera()) return;
      final picked = await _imagePicker.pickImage(
        source: ImageSource.camera,
        imageQuality: 90,
      );
      if (picked != null && mounted) {
        _processPickedImage(File(picked.path), picked.name);
      }
    } else if (selected == 'photos') {
      if (!await AppPermissionService.requestGalleryImages()) return;
      final picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 90,
      );
      if (picked != null && mounted) {
        _processPickedImage(File(picked.path), picked.name);
      }
    } else if (selected == 'files') {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf'],
      );
      if (result != null && result.files.single.path != null && mounted) {
        final path = result.files.single.path!;
        final name = result.files.single.name;
        if (name.toLowerCase().endsWith('.pdf')) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'PDF files are not supported for food scanning. Please select an image.',
              ),
            ),
          );
        } else {
          _processPickedImage(File(path), name);
        }
      }
    }
  }

  Widget _buildPopoverItem(
    BuildContext dialogContext, {
    required IconData icon,
    required String title,
    required String value,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => Navigator.pop(dialogContext, value),
        splashColor: Colors.white.withValues(alpha: 0.08),
        highlightColor: Colors.white.withValues(alpha: 0.04),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(width: 16),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _addAiResponse(String userText) {
    final requestEpoch = ++_requestEpoch;
    setState(() {
      _messages.add({'sender': 'ai', 'text': '', 'isLoading': true});
    });

    _scrollToBottom();

    final sessionName = widget.captureMode == CaptureMode.health
        ? 'Health'
        : 'Nutrition';
    PerfLogger.startSession(sessionName);

    // Process AI response immediately with 0ms artificial delay
    () async {
      if (!_isSessionAndRequestActive(requestEpoch)) {
        await PerfLogger.endSession(
          sessionName,
          status: 'FAILED',
          errorStep: 'Voice Logging',
          error: 'Widget unmounted or session invalidated',
        );
        return;
      }

      Map<String, dynamic> aiMessageUpdate = {
        'sender': 'ai',
        'isLoading': false,
      };

      try {
        final trimmed = userText.trim();
        final trimmedLower = trimmed.toLowerCase();

        // Check if there is an uncompleted meal confirmation awaiting a category or confirmation
        Map<String, dynamic>? pendingConfirmationMsg;
        for (final m in _messages.reversed) {
          if (m['type'] == 'mealConfirmation' &&
              m['isActionCompleted'] != true &&
              m['scanResult'] != null) {
            pendingConfirmationMsg = m;
            break;
          }
        }

        final bool isConfirmationOrCategory =
            pendingConfirmationMsg != null &&
            (trimmedLower.contains('breakfast') ||
                trimmedLower.contains('lunch') ||
                trimmedLower.contains('dinner') ||
                trimmedLower.contains('snack') ||
                trimmedLower.contains('correct') ||
                trimmedLower.contains('identified') ||
                trimmedLower.contains('log it') ||
                trimmedLower.contains('yes') ||
                trimmedLower.contains('right') ||
                trimmedLower.contains('add it') ||
                trimmedLower.contains('keep it') ||
                trimmedLower.contains('save'));

        if (pendingConfirmationMsg != null && isConfirmationOrCategory) {
          final NutritionMealType mealType;
          final String categoryName;
          if (trimmedLower.contains('breakfast')) {
            mealType = NutritionMealType.breakfast;
            categoryName = 'Breakfast';
          } else if (trimmedLower.contains('dinner')) {
            mealType = NutritionMealType.dinner;
            categoryName = 'Dinner';
          } else if (trimmedLower.contains('snack')) {
            mealType = NutritionMealType.snacks;
            categoryName = 'Snacks';
          } else if (trimmedLower.contains('lunch')) {
            mealType = NutritionMealType.lunch;
            categoryName = 'Lunch';
          } else if (widget.defaultMealType != null) {
            mealType = widget.defaultMealType!;
            categoryName = widget.defaultMealType!.label;
          } else {
            mealType = NutritionMealType.lunch;
            categoryName = 'Lunch';
          }

          final scanResult =
              pendingConfirmationMsg['scanResult'] as NutritionScanResult;
          for (final foodItem in scanResult.items) {
            final sanitizedItem = _isConversationalSentence(foodItem.name)
                ? foodItem.copyWith(
                    name: (_mealCorrectionOldName?.isNotEmpty == true)
                        ? _mealCorrectionOldName!
                        : (widget.initialMealName ?? 'Meal'),
                  )
                : foodItem;
            await NutritionService.addDiaryEntry(
              date: DateTime.now(),
              mealType: mealType,
              foodItem: sanitizedItem,
              source: 'ai_scan',
              inferenceId: _currentInferenceId,
            );
          }

          _lastLoggedFoodName = scanResult.items.first.name;
          pendingConfirmationMsg['isActionCompleted'] = true;
          pendingConfirmationMsg['isLogged'] = true;

          final buffer = StringBuffer("Logged to **$categoryName** 🍽️\n\n");
          for (final foodItem in scanResult.items) {
            final name = _isConversationalSentence(foodItem.name)
                ? (_mealCorrectionOldName ?? widget.initialMealName ?? 'Meal')
                : foodItem.name;
            if (foodItem.servingDescription?.isNotEmpty == true) {
              buffer.write("• $name (${foodItem.servingDescription})\n");
            } else {
              buffer.write("• $name\n");
            }
          }
          final total = scanResult.total;
          if (total != null && total.calories > 0) {
            buffer.write(
              "\n• Total: ${total.calories.round()} kcal | ${total.protein.round()}g P | ${total.carbs.round()}g C | ${total.fat.round()}g F",
            );
          }
          aiMessageUpdate['text'] = buffer.toString();
          aiMessageUpdate['isLogged'] = true;
          aiMessageUpdate['loggedItems'] = scanResult.items
              .map((e) => e.toApiJson())
              .toList();
          aiMessageUpdate['loggedMealType'] = mealType.apiValue;
          await PerfLogger.endSession(sessionName, status: 'SUCCESS');
        } else if (_isMealCorrectionMode && _mealCorrectionImage != null) {
          // Try deterministic local portion scaling before calling image rerun
          final lastScanMsg = _messages.reversed.firstWhere(
            (m) => m['scanResult'] is NutritionScanResult,
            orElse: () => const <String, dynamic>{},
          );
          final prevScan = lastScanMsg['scanResult'] as NutritionScanResult?;
          final localScaled = prevScan != null
              ? KlikPromptOptimizer.tryLocalRefinement(
                  currentItems: prevScan.items,
                  correctionText: trimmed,
                )
              : null;
          if (localScaled != null && localScaled.isNotEmpty) {
            final scaledTotal = NutritionTotalCalculator.sumItems(localScaled);
            final scaledScan = NutritionScanResult(
              items: localScaled,
              total: scaledTotal,
            );
            aiMessageUpdate['text'] =
                'Updated portion to **${localScaled.first.name}** (~${scaledTotal.calories.round()} kcal).';
            aiMessageUpdate['type'] = 'mealConfirmation';
            aiMessageUpdate['scanResult'] = scaledScan;
            aiMessageUpdate['isActionCompleted'] = false;
            await PerfLogger.endSession(sessionName, status: 'SUCCESS');
          } else {
            final oldName =
                _mealCorrectionOldName ?? 'the previously scanned food';

          final isConfirmation =
              trimmedLower.contains('correct') ||
              trimmedLower.contains('identified') ||
              trimmedLower.contains('log it') ||
              trimmedLower.contains('yes') ||
              trimmedLower.contains('right') ||
              trimmedLower.contains('add it') ||
              trimmedLower.contains('keep it') ||
              trimmedLower.contains('accurate');

          final inferenceId = _currentInferenceId;

          if (inferenceId == null || inferenceId.isEmpty) {
            throw Exception(
              'Missing inference ID. Please rescan the meal before correcting it.',
            );
          }

          final correctionText = isConfirmation
              ? 'The previously identified meal "$oldName" is correct.'
              : trimmed;

          final corrected = await PerfLogger.track<NutritionCorrectionResult>(
            sessionName,
            'Nutrition Inference Correction',
            () => NutritionService.correctInference(
              inferenceId: inferenceId,
              correctionText: correctionText,
            ),
          );
          if (!_isSessionAndRequestActive(requestEpoch)) return;

          final scanResult = corrected.result;

          _currentInferenceId =
              corrected.metadata.inferenceId ?? _currentInferenceId;

          if (scanResult.items.isEmpty) {
            throw Exception(
              'The corrected meal could not be identified. Please try describing the correction again.',
            );
          }

          final sanitizedItems = scanResult.items.map((item) {
            if (_isConversationalSentence(item.name)) {
              return item.copyWith(
                name: (_mealCorrectionOldName?.isNotEmpty == true)
                    ? _mealCorrectionOldName!
                    : (widget.initialMealName ?? 'Meal'),
              );
            }

            return item;
          }).toList();

          final cleanScanResult = NutritionScanResult(
            items: sanitizedItems,
            total:
                scanResult.total != null &&
                    _isConversationalSentence(scanResult.total!.name)
                ? scanResult.total!.copyWith(
                    name: (_mealCorrectionOldName?.isNotEmpty == true)
                        ? _mealCorrectionOldName!
                        : (widget.initialMealName ?? 'Meal'),
                  )
                : scanResult.total,
          );

          final mainItem = cleanScanResult.items.isNotEmpty
              ? cleanScanResult.items.first
              : NutritionFoodItem(
                  name: isConfirmation ? oldName : trimmed,
                  calories: 0,
                  protein: 0,
                  carbs: 0,
                  fat: 0,
                  fiber: 0,
                );

          final buffer = StringBuffer();

          if (isConfirmation) {
            buffer.write('Confirmed: **${mainItem.name}** 🍽️\n\n');
          } else {
            buffer.write('Updated to **${mainItem.name}** 🍽️\n\n');
          }

          if (cleanScanResult.items.length > 1) {
            for (final item in cleanScanResult.items) {
              if (item.servingDescription?.isNotEmpty == true) {
                buffer.write('• ${item.name} (${item.servingDescription})\n');
              } else {
                buffer.write('• ${item.name}\n');
              }
            }

            buffer.write('\n');
          }

          final total = cleanScanResult.total ?? mainItem;

          if (total.calories > 0) {
            buffer.write('• Calories: ~${total.calories.round()} kcal\n');

            buffer.write(
              '• Protein: ~${total.protein.round()} g  |  '
              'Carbs: ~${total.carbs.round()} g  |  '
              'Fat: ~${total.fat.round()} g\n',
            );
          }

          aiMessageUpdate['text'] = buffer.toString();
          aiMessageUpdate['type'] = 'mealConfirmation';
          aiMessageUpdate['scanResult'] = cleanScanResult;
          aiMessageUpdate['correctionResult'] = corrected;

          if (cleanScanResult.items.isNotEmpty) {
            _mealCorrectionOldName = cleanScanResult.items.first.name;
          }
          aiMessageUpdate['isActionCompleted'] = false;

            _isMealCorrectionMode = true;

            await PerfLogger.endSession(sessionName, status: 'SUCCESS');
          }
        } else if (widget.captureMode == CaptureMode.nutrition) {
          final localContextual = await KlikChatRouter.tryHandleLocalIntent(
            message: trimmed,
            accountId: _sessionSnapshot.accountId,
            activePlan: _activeMealPlan,
          );
          if (!_isSessionAndRequestActive(requestEpoch)) return;
          if (localContextual != null) {
            if (localContextual.generatedPlan != null) {
              _activeMealPlan = localContextual.generatedPlan;
            }
            aiMessageUpdate['text'] = localContextual.replyText;
            if (localContextual.intent == KlikChatIntent.groceryList) {
              aiMessageUpdate['type'] = 'groceryList';
            }
            if (localContextual.ctas.isNotEmpty) {
              aiMessageUpdate['ctas'] = localContextual.ctas;
            }
            if (localContextual.generatedPlan != null) {
              aiMessageUpdate['mealPlan'] =
                  localContextual.generatedPlan!.toJson();
            }
            await PerfLogger.endSession(sessionName, status: 'SUCCESS');
          } else {
            final isQuestionOrCoaching =
                trimmedLower.contains('?') ||
                trimmedLower.startsWith('what') ||
                trimmedLower.startsWith('how') ||
                trimmedLower.startsWith('why') ||
                trimmedLower.startsWith('can i') ||
                trimmedLower.startsWith('is ') ||
                trimmedLower.startsWith('suggest') ||
                trimmedLower.startsWith('recommend') ||
                trimmedLower.startsWith('tips') ||
                trimmedLower.startsWith('tell me') ||
                trimmedLower.startsWith('explain') ||
                trimmedLower.startsWith('plan') ||
                trimmedLower.startsWith('which');

            if (isQuestionOrCoaching) {
            // Conversational nutrition AI chat
            final chatRes = await PerfLogger.track<Map<String, dynamic>>(
              sessionName,
              'Nutrition Chat API',
              () => NutritionService.sendChatMessage(
                message: trimmed,
                conversationId: _nutritionConversationId,
              ),
            );
            if (!_isSessionAndRequestActive(requestEpoch)) return;

            if (chatRes['conversation_id'] != null) {
              _nutritionConversationId = chatRes['conversation_id']?.toString();
            }

            final reply =
                chatRes['message']?.toString() ??
                "I'm here to help with your nutrition and healthy eating questions!";
            aiMessageUpdate['text'] = reply;
            await PerfLogger.endSession(sessionName, status: 'SUCCESS');
          } else {
            // Food logging parse attempt
            final parseResult = await PerfLogger.track<NutritionScanResult>(
              sessionName,
              'Voice Text Parse',
              () => NutritionService.parseVoiceText(userText),
            );
            if (!_isSessionAndRequestActive(requestEpoch)) return;

            if (parseResult.errorCode != null ||
                parseResult.items.isEmpty ||
                parseResult.items.any(
                  (i) => _isConversationalSentence(i.name),
                )) {
              // Graceful fallback to conversational chat if not recognized as a direct food log
              try {
                final chatRes = await PerfLogger.track<Map<String, dynamic>>(
                  sessionName,
                  'Nutrition Chat Fallback',
                  () => NutritionService.sendChatMessage(
                    message: trimmed,
                    conversationId: _nutritionConversationId,
                  ),
                );

                if (chatRes['conversation_id'] != null) {
                  _nutritionConversationId = chatRes['conversation_id']
                      ?.toString();
                }

                final reply = chatRes['message']?.toString();
                if (reply != null && reply.trim().isNotEmpty) {
                  aiMessageUpdate['text'] = reply;
                  await PerfLogger.endSession(sessionName, status: 'SUCCESS');
                } else {
                  aiMessageUpdate['text'] =
                      parseResult.message ??
                      "I couldn't identify any food items in your message. Please try describing your meal again or ask a nutrition question.";
                  await PerfLogger.endSession(sessionName, status: 'FAILED');
                }
              } catch (_) {
                aiMessageUpdate['text'] =
                    parseResult.message ??
                    "I couldn't identify any food items in your message. Please try describing your meal again or ask a nutrition question.";
                await PerfLogger.endSession(sessionName, status: 'FAILED');
              }
            } else {
              // Parse explicit category
              NutritionMealType? mealType;
              if (trimmedLower.contains('breakfast')) {
                mealType = NutritionMealType.breakfast;
              } else if (trimmedLower.contains('lunch')) {
                mealType = NutritionMealType.lunch;
              } else if (trimmedLower.contains('dinner')) {
                mealType = NutritionMealType.dinner;
              } else if (trimmedLower.contains('snack')) {
                mealType = NutritionMealType.snacks;
              }

              if (mealType != null) {
                // Log all parsed items to the diary
                await PerfLogger.track<void>(
                  sessionName,
                  'Add Diary Entries',
                  () async {
                    for (final foodItem in parseResult.items) {
                      await NutritionService.addDiaryEntry(
                        date: DateTime.now(),
                        mealType: mealType!,
                        foodItem: foodItem,
                        source: 'voice',
                      );
                    }
                  },
                );

                _lastLoggedFoodName = parseResult.items.first.name;

                final String mealName = switch (mealType) {
                  NutritionMealType.breakfast => 'Breakfast',
                  NutritionMealType.lunch => 'Lunch',
                  NutritionMealType.dinner => 'Dinner',
                  NutritionMealType.snacks => 'Snacks',
                };

                // Build dynamic summary text
                final buffer = StringBuffer("Logged to $mealName:\n");
                for (int i = 0; i < parseResult.items.length; i++) {
                  final item = parseResult.items[i];
                  buffer.write(
                    "${item.name} (${item.servingDescription ?? '1 serving'})",
                  );
                  if (i < parseResult.items.length - 1) {
                    buffer.write(", ");
                  }
                }

                final total = parseResult.total;
                if (total != null) {
                  buffer.write(
                    "\nTotal: ${total.calories.round()} kcal | ${total.protein.round()}g P | ${total.carbs.round()}g C | ${total.fat.round()}g F",
                  );
                }
                aiMessageUpdate['text'] = buffer.toString();
                aiMessageUpdate['loggedItems'] = parseResult.items
                    .map((e) => e.toApiJson())
                    .toList();
                aiMessageUpdate['loggedMealType'] = mealType.apiValue;
                aiMessageUpdate['isLogged'] = true;
                await PerfLogger.endSession(sessionName, status: 'SUCCESS');
              } else {
                // No explicit category specified, present options cleanly
                final mainItem = parseResult.items.first;
                final buffer = StringBuffer(
                  "Detected **${mainItem.name}** 🍽️\n\n",
                );
                if (parseResult.items.length > 1) {
                  for (final item in parseResult.items) {
                    if (item.servingDescription?.isNotEmpty == true) {
                      buffer.write(
                        "• ${item.name} (${item.servingDescription})\n",
                      );
                    } else {
                      buffer.write("• ${item.name}\n");
                    }
                  }
                  buffer.write("\n");
                }
                final total = parseResult.total ?? mainItem;
                if (total.calories > 0) {
                  buffer.write("• Calories: ~${total.calories.round()} kcal\n");
                  buffer.write(
                    "• Protein: ~${total.protein.round()} g  |  Carbs: ~${total.carbs.round()} g  |  Fat: ~${total.fat.round()} g\n",
                  );
                }

                aiMessageUpdate['text'] = buffer.toString();
                aiMessageUpdate['type'] = 'mealConfirmation';
                aiMessageUpdate['scanResult'] = parseResult;
                aiMessageUpdate['isActionCompleted'] = false;
                await PerfLogger.endSession(sessionName, status: 'SUCCESS');
              }
            }
          }
          }
        } else {
          await PerfLogger.track<void>(sessionName, 'Log Vitals', () async {
            await Future.delayed(const Duration(milliseconds: 200));
          });
          aiMessageUpdate['text'] =
              "Surely! I'll log your vitals to your dashboard: \"$userText\"";
          await PerfLogger.endSession(sessionName, status: 'SUCCESS');
        }
      } catch (e) {
        aiMessageUpdate['text'] = "Failed to process request: $e";
        await PerfLogger.endSession(
          sessionName,
          status: 'FAILED',
          errorStep: 'Voice Logging',
          error: e.toString(),
        );
      }

      if (!_isSessionAndRequestActive(requestEpoch)) return;
      setState(() {
        final index = _messages.lastIndexWhere(
          (m) => m['sender'] == 'ai' && m['isLoading'] == true,
        );
        if (index != -1) {
          _messages[index] = aiMessageUpdate;
        }
      });
      _persistChat();
      _scrollToBottom();
    }();
  }

  String _cleanError(Object error) {
    String str = error.toString().replaceFirst('Exception: ', '').trim();
    try {
      if (str.startsWith('{') && str.endsWith('}')) {
        final decoded = jsonDecode(str);
        if (decoded is Map) {
          if (decoded['error'] is Map && decoded['error']['message'] != null) {
            return decoded['error']['message'].toString();
          }
          if (decoded['error'] is String &&
              (decoded['error'] as String).isNotEmpty) {
            return decoded['error'].toString();
          }
          if (decoded['message'] is String &&
              (decoded['message'] as String).isNotEmpty) {
            return decoded['message'].toString();
          }
        }
      }
    } catch (_) {}
    return str;
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isDisposed && mounted && _scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_showChatView) {
      return _buildChatView(context);
    }
    return _buildInitialView(context);
  }

  Widget _buildInitialView(BuildContext context) {
    final titleText = widget.captureMode == CaptureMode.nutrition
        ? 'What did you eat today?'
        : 'What are your vitals today?';

    final isKeyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    final Color accentColor = const Color(0xFF1CB162);

    return GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      },
      behavior: HitTestBehavior.translucent,
      child: Scaffold(
        backgroundColor: const Color(0xFF1E1E1E),
        resizeToAvoidBottomInset: true,
        body: Stack(
          children: [
            // 1. Main Content Layer
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top Nav bar with Close Button
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white70,
                            size: 28,
                          ),
                          onPressed: _safeClose,
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1CB162).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: const Color(0xFF1CB162).withValues(alpha: 0.4),
                            ),
                          ),
                          child: const Text(
                            'YAP',
                            style: TextStyle(
                              color: Color(0xFF1CB162),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Flexible(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              'KliK it. YAP it. Track it.',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Center area with spacers, title, and animated mic
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (!isKeyboardOpen) ...[
                                // Title Question with clean typography & subtle shadow
                                Text(
                                  titleText,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 24,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.2,
                                    shadows: [
                                      Shadow(
                                        color: Colors.black26,
                                        offset: Offset(0, 4),
                                        blurRadius: 8,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 32),
                              ],

                              // Glowing / animated circular mic area
                              _buildMicArea(accentColor),
                              const SizedBox(height: 24),

                              // Status subtext
                              Text(
                                _statusText,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.6),
                                  fontSize: 16,
                                  fontWeight: FontWeight.w400,
                                  letterSpacing: 0.1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  _buildPatternSuggestionBanner(),

                  // Bottom Input Section
                  _buildTextInputField(isKeyboardOpen, accentColor),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPatternSuggestionBanner() {
    final suggestion = _activePatternSuggestion;
    if (suggestion == null || widget.captureMode != CaptureMode.nutrition) {
      return const SizedBox.shrink();
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(24, 0, 24, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E2430),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF1CB162).withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            suggestion.displayPrompt,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ActionChip(
                backgroundColor: const Color(0xFF1CB162),
                label: Text(
                  'Track ${suggestion.foodName}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: () async {
                  final savedMeal = SavedMeal(
                    id: suggestion.savedMealId ?? suggestion.suggestionId,
                    accountId: suggestion.accountId,
                    name: suggestion.foodName,
                    items: suggestion.items,
                    defaultMealType: suggestion.mealType,
                    valueSource: NutritionValueSource.userConfirmed,
                    createdAt: DateTime.now().toUtc(),
                    updatedAt: DateTime.now().toUtc(),
                  );
                  final tracked =
                      await SavedMealDialogs.showTrackSavedMealSheet(
                        context,
                        meal: savedMeal,
                      );
                  if (tracked && mounted) {
                    setState(() => _activePatternSuggestion = null);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Tracked ${suggestion.foodName}')),
                    );
                  }
                },
              ),
              TextButton(
                onPressed: () async {
                  await MealPatternEngine.dismissForToday(
                    accountId: suggestion.accountId,
                    deduplicationKey: suggestion.deduplicationKey,
                  );
                  if (mounted) {
                    setState(() => _activePatternSuggestion = null);
                  }
                },
                child: const Text(
                  'Not today',
                  style: TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ),
              TextButton(
                onPressed: () async {
                  await MealPatternEngine.suppressForever(
                    accountId: suggestion.accountId,
                    deduplicationKey: suggestion.deduplicationKey,
                  );
                  if (mounted) {
                    setState(() => _activePatternSuggestion = null);
                  }
                },
                child: const Text(
                  "Don't suggest again",
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMicArea(Color accentColor) {
    return GestureDetector(
      onTap: () {
        if (_isListening) {
          _stopSpeechListening();
        } else {
          _startSpeechListening();
        }
      },
      child: _isListening
          ? Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accentColor.withValues(alpha: 0.15),
              ),
              child: Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF1E1E1E),
                  border: Border.all(
                    color: accentColor.withValues(alpha: 0.6),
                    width: 2.0,
                  ),
                ),
                child: Center(
                  child: SizedBox(
                    width: 136,
                    height: 136,
                    child: Lottie.asset(
                      'assets/animations/Voice Assistant1.json',
                      fit: BoxFit.contain,
                      animate: true,
                    ),
                  ),
                ),
              ),
            )
          : SvgPicture.asset(
              'assets/images/voice_logging_mic.svg',
              width: 136,
              height: 136,
            ),
    );
  }

  Widget _buildTextInputField(bool isKeyboardOpen, Color accentColor) {
    return Container(
      margin: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 8,
        bottom: isKeyboardOpen ? 12 : 24,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF1E222B).withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: _focusNode.hasFocus
              ? Colors.white.withValues(alpha: 0.3)
              : Colors.white.withValues(alpha: 0.1),
          width: 1.2,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Builder(
            builder: (buttonContext) => GestureDetector(
              onTap: () => _handleAddPressed(buttonContext),
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.05),
                ),
                child: Icon(
                  Icons.add,
                  color: Colors.white.withValues(alpha: 0.7),
                  size: 20,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _textController,
              focusNode: _focusNode,
              autofocus: false,
              keyboardType: TextInputType.text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
              cursorColor: accentColor,
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: widget.captureMode == CaptureMode.nutrition
                    ? 'YAP to log a meal'
                    : 'YAP to log your vitals',
                hintStyle: const TextStyle(color: Colors.white38, fontSize: 15),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
              textInputAction: TextInputAction.send,
              maxLines: 4,
              minLines: 1,
              onTap: _requestTextInputFocus,
              onChanged: (val) {
                setState(() {});
              },
              onSubmitted: (_) {
                _submitInitialText();
              },
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: _submitInitialText,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: _textController.text.trim().isNotEmpty
                    ? accentColor
                    : Colors.white.withValues(alpha: 0.05),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.arrow_upward,
                color: _textController.text.trim().isNotEmpty
                    ? Colors.white
                    : Colors.white38,
                size: 20,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatView(BuildContext context) {
    final isKeyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    return GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      },
      behavior: HitTestBehavior.translucent,
      child: Scaffold(
        backgroundColor: const Color(0xFF1E1E1E),
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: Column(
            children: [
              // Top Nav bar with Close and New Topic Buttons
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white70,
                        size: 28,
                      ),
                      onPressed: _safeClose,
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1CB162).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: const Color(0xFF1CB162).withValues(alpha: 0.4),
                        ),
                      ),
                      child: const Text(
                        'YAP',
                        style: TextStyle(
                          color: Color(0xFF1CB162),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    const Spacer(),
                    if (widget.captureMode == CaptureMode.nutrition) ...[
                      IconButton(
                        onPressed: _openConversationHistory,
                        icon: const Icon(
                          Icons.history_rounded,
                          color: Colors.white70,
                          size: 24,
                        ),
                        tooltip: 'History',
                      ),
                      const SizedBox(width: 4),
                    ],
                    TextButton.icon(
                      onPressed: _onNewTopic,
                      icon: const Icon(
                        Icons.refresh_rounded,
                        color: Color(0xFF1CB162),
                        size: 18,
                      ),
                      label: const Text(
                        'New Topic',
                        style: TextStyle(
                          color: Color(0xFF1CB162),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        backgroundColor: Colors.white.withValues(alpha: 0.06),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Conversation Scrollable Area
              Expanded(
                child: ListView.builder(
                  controller: _scrollController,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) {
                    final msg = _messages[index];
                    final isUser = msg['sender'] == 'user';
                    final imagePath = msg['imagePath']?.toString();

                    if (isUser) {
                      if (imagePath?.isNotEmpty == true) {
                        return Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 16, left: 40),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Image.file(
                                File(imagePath!),
                                width: 220,
                                height: 180,
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                        );
                      } else {
                        return Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 16, left: 40),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF262A34),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              msg['text'] ?? '',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                height: 1.4,
                              ),
                            ),
                          ),
                        );
                      }
                    } else {
                      final isLoading = msg['isLoading'] == true;
                      if (isLoading) {
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(
                              bottom: 16,
                              right: 40,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: Lottie.asset(
                                    'assets/animations/food-and-beverage.json',
                                    fit: BoxFit.contain,
                                    animate: true,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      Color(0xFF1CB162),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }

                      if (msg['type'] == 'mealConfirmation' &&
                          msg['isActionCompleted'] != true) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.only(
                                  bottom: 12,
                                  right: 40,
                                ),
                                child: _buildFormattedAiText(msg['text'] ?? ''),
                              ),
                            ),
                            Container(
                              margin: const EdgeInsets.only(bottom: 16),
                              child: _buildMealSelectionCard(msg),
                            ),
                          ],
                        );
                      }

                      final isError = msg['isError'] == true;
                      final isMealLogged =
                          msg['isLogged'] == true ||
                          (msg['text']?.toString().contains('Logged to ') ??
                              false);
                      final rawCtas = msg['ctas'];
                      final ctas = rawCtas is List
                          ? rawCtas.map((e) => e.toString()).toList()
                          : const <String>[];
                      final rawLoggedItems = msg['loggedItems'];
                      final canOfferSaveMeal =
                          isMealLogged &&
                          widget.captureMode == CaptureMode.nutrition &&
                          msg['savedAsMeal'] != true &&
                          msg['dismissedSaveMeal'] != true &&
                          rawLoggedItems is List &&
                          rawLoggedItems.isNotEmpty;

                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 16, right: 40),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildFormattedAiText(
                                msg['text'] ?? '',
                                isError: isError,
                              ),
                              if (msg['mealPlan'] is Map &&
                                  msg['type'] != 'groceryList') ...[
                                const SizedBox(height: 12),
                                _buildInteractiveMealPlanCard(
                                  SevenDayMealPlan.fromJson(
                                    Map<String, dynamic>.from(
                                      msg['mealPlan'] as Map,
                                    ),
                                  ),
                                ),
                              ],
                              if (ctas.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: ctas.map((cta) {
                                    return ActionChip(
                                      backgroundColor: const Color(0xFF1E2430),
                                      side: const BorderSide(
                                        color: Color(0xFF1CB162),
                                      ),
                                      label: Text(
                                        cta,
                                        style: const TextStyle(
                                          color: Color(0xFF1CB162),
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      onPressed: () {
                                        if (cta == 'Confirm meal plan' &&
                                            _activeMealPlan != null) {
                                          unawaited(
                                            _confirmActiveMealPlan(
                                              _activeMealPlan!,
                                            ),
                                          );
                                        } else {
                                          _submitTypedText(overrideText: cta);
                                        }
                                      },
                                    );
                                  }).toList(),
                                ),
                              ],
                              if (canOfferSaveMeal) ...[
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    ActionChip(
                                      backgroundColor: const Color(0xFF1CB162)
                                          .withValues(alpha: 0.16),
                                      side: const BorderSide(
                                        color: Color(0xFF1CB162),
                                      ),
                                      label: const Text(
                                        'Save as meal',
                                        style: TextStyle(
                                          color: Color(0xFF1CB162),
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12,
                                        ),
                                      ),
                                      onPressed: () async {
                                        final items = rawLoggedItems
                                            .whereType<Map>()
                                            .map(
                                              (e) => NutritionFoodItem.fromJson(
                                                Map<String, dynamic>.from(e),
                                              ),
                                            )
                                            .toList();
                                        final mt = nutritionMealTypeFromValue(
                                          msg['loggedMealType']?.toString(),
                                        );
                                        final saved =
                                            await SavedMealDialogs.showSaveAsMealDialog(
                                              context,
                                              items: items,
                                              defaultMealType: mt,
                                              accountId:
                                                  _sessionSnapshot.accountId,
                                            );
                                        if (saved != null && mounted) {
                                          setState(
                                            () => msg['savedAsMeal'] = true,
                                          );
                                          _persistChat();
                                        }
                                      },
                                    ),
                                    TextButton(
                                      onPressed: () {
                                        setState(
                                          () =>
                                              msg['dismissedSaveMeal'] = true,
                                        );
                                        _persistChat();
                                      },
                                      child: const Text(
                                        'Not now',
                                        style: TextStyle(
                                          color: Colors.white54,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              if (isMealLogged) ...[
                                const SizedBox(height: 12),
                                GestureDetector(
                                  onTap: () {
                                    if (widget.captureMode ==
                                        CaptureMode.nutrition) {
                                      Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              NutritionScannerScreen(
                                                initialView: AppView.diary,
                                                highlightFoodName:
                                                    _lastLoggedFoodName
                                                            ?.isNotEmpty ==
                                                        true
                                                    ? _lastLoggedFoodName
                                                    : null,
                                              ),
                                        ),
                                      );
                                    } else {
                                      Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const HealthDashboardScreen(),
                                        ),
                                      );
                                    }
                                  },
                                  child: const Text(
                                    'View Food Diary',
                                    style: TextStyle(
                                      color: Color(0xFF1CB162),
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      decoration: TextDecoration.underline,
                                      decorationColor: Color(0xFF1CB162),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),

              // Bottom Input Section
              Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  8,
                  20,
                  isKeyboardOpen ? 6 : 24,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF20232B),
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(color: Colors.white12, width: 1.0),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Builder(
                              builder: (buttonContext) => GestureDetector(
                                onTap: () => _handleAddPressed(buttonContext),
                                behavior: HitTestBehavior.opaque,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  child: const Icon(
                                    Icons.add,
                                    color: Colors.white54,
                                    size: 20,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _textController,
                                focusNode: _focusNode,
                                autofocus: false,
                                keyboardType: TextInputType.text,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                ),
                                cursorColor: const Color(0xFF1CB162),
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  hintText:
                                      widget.captureMode ==
                                          CaptureMode.nutrition
                                      ? 'Type food here or speak...'
                                      : 'Type your vitals here or speak...',
                                  hintStyle: const TextStyle(
                                    color: Colors.white30,
                                  ),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                ),
                                textInputAction: TextInputAction.send,
                                maxLines: 4,
                                minLines: 1,
                                onChanged: (val) {
                                  setState(() {});
                                },
                                onSubmitted: (_) {
                                  final text = _textController.text.trim();
                                  if (text.isEmpty) {
                                    FocusScope.of(context).unfocus();
                                    SystemChannels.textInput.invokeMethod<void>(
                                      'TextInput.hide',
                                    );
                                    return;
                                  }
                                  FocusScope.of(context).unfocus();
                                  SystemChannels.textInput.invokeMethod<void>(
                                    'TextInput.hide',
                                  );
                                  setState(() {
                                    _messages.add({
                                      'sender': 'user',
                                      'text': text,
                                    });
                                    _textController.clear();
                                  });
                                  _addAiResponse(text);
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (_isListening)
                              GestureDetector(
                                onTap: _stopSpeechListening,
                                child: Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.white.withValues(alpha: 0.1),
                                  ),
                                  child: Center(
                                    child: Container(
                                      width: 12,
                                      height: 12,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            else if (_textController.text.isNotEmpty)
                              GestureDetector(
                                onTap: () {
                                  _submitTypedText(
                                    overrideText: _textController.text,
                                  );
                                },
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF1CB162),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.arrow_upward,
                                    color: Colors.white,
                                    size: 16,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    GestureDetector(
                      onTap: () {
                        if (_isListening) {
                          _stopSpeechListening();
                        } else {
                          _startSpeechListening();
                        }
                      },
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFF20232B),
                          border: Border.all(color: Colors.white24, width: 1.5),
                        ),
                        child: Center(
                          child: SvgPicture.asset(
                            'assets/images/mic.svg',
                            width: 20,
                            height: 20,
                            colorFilter: ColorFilter.mode(
                              _isListening ? Colors.white : Colors.white70,
                              BlendMode.srcIn,
                            ),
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
      ),
    );
  }

  Future<void> _confirmActiveMealPlan(SevenDayMealPlan plan) async {
    final requestEpoch = _requestEpoch;
    try {
      final saved = await MealPlanningEngine.confirmAndSavePlan(
        plan,
        expectedAccountId: _sessionSnapshot.accountId,
        expectedVersion: plan.version,
      );
      if (!_isSessionAndRequestActive(requestEpoch)) return;
      setState(() {
        _activeMealPlan = saved;
        for (final m in _messages) {
          if (m['mealPlan'] is Map &&
              (m['mealPlan'] as Map)['plan_id'] == saved.planId) {
            m['mealPlan'] = saved.toJson();
          }
        }
      });
      _persistChat();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '7-day meal plan confirmed (v${saved.version}; diary untouched).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFB91C1C),
          content: Text('Could not confirm plan: ${_cleanError(e)}'),
        ),
      );
    }
  }

  Future<void> _replacePlanSlot(
    SevenDayMealPlan plan,
    int dayNumber,
    NutritionMealType mealType,
  ) async {
    final requestEpoch = _requestEpoch;
    final prefs = await KlikUserPreferencesService.loadForAccount(
      accountId: _sessionSnapshot.accountId,
    );
    if (!_isSessionAndRequestActive(requestEpoch)) return;

    final updated = MealPlanningEngine.replaceSingleMeal(
      plan: plan,
      dayNumber: dayNumber,
      mealType: mealType,
      preferences: prefs,
    );
    final updatedGrocery = MealPlanningEngine.buildGroceryList(
      updated,
      preferences: prefs,
    );
    final groceryReply = KlikChatRouter.formatGroceryReply(updatedGrocery);

    if ((_sessionSnapshot.accountId ?? '').isNotEmpty) {
      try {
        await MealPlanningEngine.saveDraftEdits(updated);
      } catch (_) {}
    }
    if (!_isSessionAndRequestActive(requestEpoch)) return;

    setState(() {
      _activeMealPlan = updated;
      for (final m in _messages) {
        if (m['mealPlan'] is Map &&
            (m['mealPlan'] as Map)['plan_id'] == updated.planId) {
          m['mealPlan'] = updated.toJson();
          if (m['type'] == 'groceryList') {
            m['text'] = groceryReply;
          }
        }
      }
    });
    _persistChat();
  }

  Future<void> _cancelActiveMealPlan(SevenDayMealPlan plan) async {
    final account = _sessionSnapshot.accountId;
    if (account != null && account.isNotEmpty) {
      await MealPlanningEngine.cancelPlan(
        accountId: account,
        planId: plan.planId,
      );
    }
    if (!mounted) return;
    setState(() {
      if (_activeMealPlan?.planId == plan.planId) {
        _activeMealPlan = null;
      }
      for (final m in _messages) {
        if (m['mealPlan'] is Map &&
            (m['mealPlan'] as Map)['plan_id'] == plan.planId) {
          m['mealPlan'] = plan
              .copyWith(isCancelled: true, isConfirmed: false)
              .toJson();
        }
      }
    });
    _persistChat();
  }

  Widget _buildInteractiveMealPlanCard(SevenDayMealPlan plan) {
    if (plan.isCancelled) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF1A2029),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white12),
        ),
        child: const Text(
          'Meal plan cancelled.',
          style: TextStyle(color: Colors.white60, fontSize: 13),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A2029),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1CB162).withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '7-Day Plan (${plan.days.length} days · v${plan.version})',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: plan.isConfirmed
                      ? const Color(0xFF1CB162).withValues(alpha: 0.2)
                      : Colors.white10,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  plan.isConfirmed ? 'Confirmed' : 'Draft',
                  style: TextStyle(
                    color: plan.isConfirmed
                        ? const Color(0xFF1CB162)
                        : Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (plan.constraintNotice != null) ...[
            const SizedBox(height: 6),
            Text(
              plan.constraintNotice!,
              style: const TextStyle(color: Colors.amberAccent, fontSize: 11.5),
            ),
          ],
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final day in plan.days) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 2),
                      child: Text(
                        'Day ${day.dayNumber}',
                        style: const TextStyle(
                          color: Color(0xFF1CB162),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    for (final entry in day.meals.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${entry.key.label}: ${entry.value.title} (~${entry.value.estimatedCalories} kcal)',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            TextButton(
                              key: Key(
                                'swap_day_${day.dayNumber}_${entry.key.apiValue}',
                              ),
                              style: TextButton.styleFrom(
                                minimumSize: Size.zero,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                              ),
                              onPressed: () =>
                                  _replacePlanSlot(plan, day.dayNumber, entry.key),
                              child: const Text(
                                'Swap',
                                style: TextStyle(
                                  color: Color(0xFF1CB162),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (!plan.isConfirmed)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF1CB162),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                  onPressed: () => _confirmActiveMealPlan(plan),
                  child: const Text(
                    'Confirm plan',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  side: const BorderSide(color: Colors.white24),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                onPressed: () => _cancelActiveMealPlan(plan),
                child: const Text(
                  'Cancel plan',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFormattedAiText(String text, {bool isError = false}) {
    if (isError) {
      return Text(
        text,
        style: const TextStyle(
          color: Color(0xFFFF7D7D),
          fontSize: 15,
          fontWeight: FontWeight.w500,
          height: 1.4,
        ),
      );
    }

    final rawLines = text.split('\n');
    final List<Widget> lineWidgets = [];

    for (final rawLine in rawLines) {
      String trimmed = rawLine.trim();
      if (trimmed.isEmpty) {
        lineWidgets.add(const SizedBox(height: 6));
        continue;
      }

      // 1. Strip horizontal markdown dividers (---, ***, ___)
      if (trimmed == '---' || trimmed == '***' || trimmed == '___') {
        continue;
      }

      // 2. Strip disclaimer lines
      final lower = trimmed.toLowerCase();
      if (lower.startsWith('*disclaimer') ||
          lower.startsWith('disclaimer:') ||
          lower.startsWith('*(disclaimer') ||
          lower.contains('nutritional values are estimates') ||
          lower.contains('these values are estimates')) {
        continue;
      }

      // 3. Strip raw markdown headers (#, ##, ###)
      trimmed = trimmed.replaceFirst(RegExp(r'^#+\s*'), '');

      // 4. Check if it's a bullet point
      final isBullet =
          trimmed.startsWith('•') ||
          trimmed.startsWith('- ') ||
          trimmed.startsWith('* ');
      String content = isBullet
          ? trimmed.replaceFirst(RegExp(r'^[•\-\*]\s*'), '')
          : trimmed;

      // 5. Clean single asterisk italics (e.g. *(Estimated portion)* -> (Estimated portion))
      content = content.replaceAllMapped(
        RegExp(r'(?<!\*)\*([^*]+)\*(?!\*)'),
        (match) => match.group(1) ?? '',
      );

      final spans = <TextSpan>[];
      final parts = content.split('**');
      for (int i = 0; i < parts.length; i++) {
        if (parts[i].isEmpty) continue;
        final isBold = i % 2 == 1;
        spans.add(
          TextSpan(
            text: parts[i],
            style: TextStyle(
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
              color: isBold
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.9),
              fontSize: 15,
              height: 1.45,
            ),
          ),
        );
      }

      if (isBullet) {
        lineWidgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 6, left: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '• ',
                  style: TextStyle(
                    color: Color(0xFF1CB162),
                    fontSize: 16,
                    height: 1.4,
                  ),
                ),
                Expanded(
                  child: RichText(text: TextSpan(children: spans)),
                ),
              ],
            ),
          ),
        );
      } else {
        lineWidgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: RichText(text: TextSpan(children: spans)),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: lineWidgets,
    );
  }

  Widget _buildMealSelectionCard(Map<String, dynamic> msg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E222B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text(
            'Where do you want to add?',
            style: TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          Row(
            children: [
              Expanded(
                child: _buildMealButton(
                  title: 'BREAKFAST',
                  category: 'breakfast',
                  onTap: () => _logMealCategory('breakfast', msg),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMealButton(
                  title: 'LUNCH',
                  category: 'lunch',
                  onTap: () => _logMealCategory('lunch', msg),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: _buildMealButton(
                  title: 'DINNER',
                  category: 'dinner',
                  onTap: () => _logMealCategory('dinner', msg),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMealButton(
                  title: 'SNACKS',
                  category: 'snacks',
                  onTap: () => _logMealCategory('snacks', msg),
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                setState(() {
                  _isMealCorrectionMode = true;
                });
                _requestTextInputFocus(
                  delay: const Duration(milliseconds: 100),
                );
              },
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Edit again'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMealButton({
    required String title,
    required String category,
    required VoidCallback onTap,
  }) {
    final bool isSelected = _loggingCategory == category;
    final bool isSuggested =
        !isSelected &&
        _loggingCategory == null &&
        widget.defaultMealType?.apiValue == category;
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: isSelected ? Colors.black : Colors.white,
        backgroundColor: isSelected
            ? const Color(0xFFF4F9F5)
            : (isSuggested
                  ? const Color(0xFF1CB162).withValues(alpha: 0.15)
                  : Colors.transparent),
        side: BorderSide(
          color: isSelected
              ? const Color(0xFFF4F9F5)
              : (isSuggested ? const Color(0xFF1CB162) : Colors.white24),
          width: isSuggested ? 1.5 : 1.0,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: isSelected ? Colors.black : Colors.white,
        ),
      ),
    );
  }
}
