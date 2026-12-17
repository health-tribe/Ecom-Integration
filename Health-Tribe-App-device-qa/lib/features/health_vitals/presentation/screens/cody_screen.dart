import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:flutter/services.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:http/http.dart' as http;
import 'package:lottie/lottie.dart';
import 'package:image_picker/image_picker.dart';
import 'package:health_tribe_app/core/services/app_speech_service.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutritionpage.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Cody — AI Health Chatbot Screen
// API: POST /api/health/chat  (SSE streaming, section 5.10 of API guide)
// ─────────────────────────────────────────────────────────────────────────────

class CodyScreen extends StatefulWidget {
  final bool startVoice;
  const CodyScreen({super.key, this.startVoice = false});

  @override
  State<CodyScreen> createState() => _CodyScreenState();
}

class _CodyScreenState extends State<CodyScreen> with TickerProviderStateMixin {
  void _addMessage(_ChatMsg msg) {
    setState(() => _uiMessages.add(msg));
    _ChatDatabaseHelper.instance.insert(msg);
  }

  Future<void> _updateMessage(int index, _ChatMsg newMsg) async {
    final oldMsg = _uiMessages[index];
    int retries = 0;
    while (oldMsg.id == null && retries < 100) {
      await Future.delayed(const Duration(milliseconds: 10));
      retries++;
    }
    newMsg.id = oldMsg.id;
    if (mounted) {
      setState(() => _uiMessages[index] = newMsg);
    }
    if (newMsg.id != null) {
      _ChatDatabaseHelper.instance.update(newMsg);
    }
  }

  Future<void> _loadMessages() async {
    await _ChatDatabaseHelper.instance.deleteOldMessages();
    final messages = await _ChatDatabaseHelper.instance.readAllMessages();
    if (mounted) {
      setState(() {
        _uiMessages.addAll(messages);
        if (_uiMessages.isNotEmpty) {
          _showGreeting = false;
          Future.delayed(const Duration(milliseconds: 300), _scrollToBottom);
        }
      });
    }
  }

  final _scrollCtrl = ScrollController();
  final _inputCtrl = TextEditingController();
  final _focusNode = FocusNode();

  // Conversation history sent to API
  final List<Map<String, String>> _messages = [];
  // UI messages (includes streaming partial)
  final List<_ChatMsg> _uiMessages = [];

  bool _isStreaming = false;
  StreamSubscription? _streamSub;
  bool _isListening = false;
  String? _nutritionConversationId;

  // Greeting shown on first open
  bool _showGreeting = true;

  // Quick prompts
  static const _quickPrompts = [
    '📋 Summarise my recent health data',
    '🍎 What foods should I eat for my conditions?',
    '💊 Explain my lab report values',
    '❤️ What does my blood pressure reading mean?',
    '😴 How can I improve my sleep quality?',
    '⚠️ What are my top health risk factors?',
  ];

  final _picker = ImagePicker();
  File? _selectedImage;
  String? _selectedImageName;

  @override
  void initState() {
    super.initState();
    _loadMessages();
    _focusNode.addListener(() {
      if (_focusNode.hasFocus && mounted) {
        Future.delayed(const Duration(milliseconds: 300), _scrollToBottom);
      }
    });

    // Request focus automatically when entering chat
    // Removed to prevent keyboard glitches on Android when entering the screen
    // Future.delayed(const Duration(milliseconds: 500), () {
    //   if (mounted) {
    //     _focusNode.requestFocus();
    //   }
    // });

    if (widget.startVoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _toggleVoiceCodyInput();
      });
    }
  }

  @override
  void dispose() {
    _streamSub?.cancel();
    if (!AppSpeechService.isSimulator) {
      try {
        AppSpeechService.instance.cancel();
      } catch (_) {}
    }
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ── Show Attachment Menu ─────────────────────────────────────
  void _showAttachmentOptions(bool isDark) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.camera_alt_rounded, color: AppColors.primary),
              title: const Text('Scan Food Photo'),
              onTap: () {
                Navigator.pop(context);
                _pickNutritionImage(ImageSource.camera);
              },
            ),
            ListTile(
              leading: Icon(Icons.photo_library_rounded, color: AppColors.info),
              title: const Text('Choose Food from Gallery'),
              onTap: () {
                Navigator.pop(context);
                _pickNutritionImage(ImageSource.gallery);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickNutritionImage(ImageSource source) async {
    if (source == ImageSource.camera &&
        !await AppPermissionService.requestCamera()) {
      return;
    }

    if (source == ImageSource.gallery &&
        !await AppPermissionService.requestGalleryImages()) {
      return;
    }

    final file = await _picker.pickImage(source: source, imageQuality: 90);
    if (file != null) {
      setState(() {
        _selectedImage = File(file.path);
        _selectedImageName = file.name;
      });
    }
  }

  Future<void> _sendNutritionImageMessage(
    File file,
    String name,
    String text,
  ) async {
    if (_isStreaming) return;

    final prompt = text.trim().isNotEmpty
        ? text.trim()
        : 'Identify this food. Just name it briefly and ask if I want to add it to my meal. Do NOT include nutrition stats. Keep it to one short sentence.';
    final aiIdx = _uiMessages.length;
    setState(() {
      _showGreeting = false;
      _inputCtrl.clear();
      _isStreaming = true;
    });
    _addMessage(_ChatMsg.ai(''));
    _scrollToBottom();

    final token = await _getToken();
    if (token == null) {
      if (!mounted) return;
      _updateMessage(
        aiIdx,
        _ChatMsg.error('Please log in to analyze food.'),
      ).then((_) {
        if (mounted) setState(() => _isStreaming = false);
      });
      return;
    }

    try {
      final baseUrl = ApiConstants.baseUrl;
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$baseUrl/api/nutrition/chat/image'),
      );

      request.headers['Authorization'] = 'Bearer $token';
      request.headers['Accept'] = 'application/json';
      request.fields['content'] = prompt;
      final conversationId = _nutritionConversationId;
      if (conversationId != null && conversationId.isNotEmpty) {
        request.fields['conversation_id'] = conversationId;
      }
      request.files.add(
        await http.MultipartFile.fromPath('image', file.path, filename: name),
      );

      final response = await request.send();
      final body = await response.stream.bytesToString();

      dynamic decoded;
      try {
        decoded = jsonDecode(body);
      } catch (_) {}

      if (!mounted) return;

      if (response.statusCode < 200 || response.statusCode >= 300) {
        _updateMessage(
          aiIdx,
          _ChatMsg.error(
            _extractApiError(decoded) ??
                'Food image analysis failed (${response.statusCode}).',
          ),
        ).then((_) {
          if (mounted) setState(() => _isStreaming = false);
        });
        return;
      }

      if (decoded is Map<String, dynamic>) {
        _nutritionConversationId =
            decoded['conversation_id']?.toString() ?? _nutritionConversationId;
      }

      final reply = _extractAiReply(decoded);

      final imgMsg = _ChatMsg.image(text.trim(), file.path);
      setState(() => _uiMessages.insert(aiIdx, imgMsg));
      _ChatDatabaseHelper.instance.insert(imgMsg);

      final detectedFoodName = (decoded is Map<String, dynamic>)
          ? (decoded['food_name'] ?? decoded['name'] ?? '')
          : '';
      final String fallbackMessage;
      if (detectedFoodName.isNotEmpty) {
        fallbackMessage =
            'It Looks Like $detectedFoodName.\nDo you want me to add to your meal??';
      } else {
        fallbackMessage = 'Do you want me to add this to your meal??';
      }

      _updateMessage(
        aiIdx + 1,
        _ChatMsg.mealConfirmation(
          reply.isEmpty ? fallbackMessage : reply,
          decoded is Map<String, dynamic> ? decoded : null,
        ),
      ).then((_) {
        if (mounted)
          setState(() {
            _isStreaming = false;
            _selectedImage = null;
            _selectedImageName = null;
          });
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      _updateMessage(
        aiIdx,
        _ChatMsg.error('Could not analyze food image: $e'),
      ).then((_) {
        if (mounted) setState(() => _isStreaming = false);
      });
    }
  }

  Future<void> _toggleVoiceCodyInput() async {
    if (_isStreaming) return;

    _focusNode.unfocus();

    if (AppSpeechService.isSimulator) {
      _inputCtrl.text = "Summarise my recent health data";
      _showGreeting = false;
      setState(() {});
      await _sendMessage(_inputCtrl.text);
      return;
    }

    if (_isListening) {
      await AppSpeechService.instance.stop();
      if (!mounted) return;
      setState(() => _isListening = false);
      final text = _inputCtrl.text.trim();
      if (text.isNotEmpty) {
        await _sendMessage(text);
      }
      return;
    }

    final speechReady = await AppSpeechService.instance.initialize(
      onStatus: (status) {
        if (!mounted) return;
        if (status == 'notListening' || status == 'done') {
          setState(() => _isListening = false);
        }
      },
      onError: (errorMsg) {
        if (!mounted) return;
        setState(() => _isListening = false);
        _appendError('Voice search failed: $errorMsg');
      },
    );

    if (!speechReady) {
      _appendError('Voice input is not available or permission denied.');
      return;
    }

    _inputCtrl.clear();
    setState(() {
      _showGreeting = false;
      _isListening = true;
    });

    await AppSpeechService.instance.listen(
      onResult: (recognizedWords, isFinal) {
        if (!mounted) return;
        _inputCtrl.text = recognizedWords;
        _inputCtrl.selection = TextSelection.fromPosition(
          TextPosition(offset: _inputCtrl.text.length),
        );
        setState(() {});
        if (isFinal) {
          setState(() => _isListening = false);
          final text = recognizedWords.trim();
          if (text.isNotEmpty) {
            unawaited(_sendMessage(text));
          }
        }
      },
    );
  }

  String _extractAiReply(dynamic decoded) {
    if (decoded is! Map) return '';
    return decoded['message']?.toString() ??
        decoded['reply']?.toString() ??
        decoded['content']?.toString() ??
        decoded['answer']?.toString() ??
        '';
  }

  String? _extractApiError(dynamic decoded) {
    if (decoded is! Map) return null;
    final detail = decoded['detail'];
    if (detail is String && detail.isNotEmpty) return detail;
    final error = decoded['error'];
    if (error is String && error.isNotEmpty) return error;
    final message = decoded['message'];
    if (message is String && message.isNotEmpty) return message;
    return null;
  }

  // ── Get auth token ───────────────────────────────────────────
  Future<String?> _getToken() async {
    try {
      final tokens = await TokenVault.instance.read();
      return tokens?.accessToken;
    } catch (_) {
      return null;
    }
  }

  // ── Send message + stream response (SSE) ────────────────────
  Future<void> _sendMessage(String text) async {
    if (text.trim().isEmpty || _isStreaming) return;

    _inputCtrl.clear();
    setState(() {
      _showGreeting = false;
      _messages.add({'role': 'user', 'content': text.trim()});
      _isStreaming = true;
    });
    _addMessage(_ChatMsg.user(text.trim()));
    _scrollToBottom();

    final token = await _getToken();
    if (token == null) {
      _appendError('Please log in to chat with Cody.');
      return;
    }

    try {
      // Add placeholder for AI response
      final aiIdx = _uiMessages.length;
      _addMessage(_ChatMsg.ai(''));

      final baseUrl = ApiConstants.baseUrl;
      String? userId;
      try {
        final tokens = await TokenVault.instance.read();
        userId = tokens?.userId;
      } catch (_) {}

      final request = http.Request(
        'POST',
        Uri.parse('$baseUrl/api/health/chat'),
      );

      final headers = <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
        'Accept': 'text/event-stream',
      };
      if (userId != null) {
        headers['x-user-id'] = userId;
      }

      request.headers.addAll(headers);
      request.body = jsonEncode({
        'messages': _messages,
        'question': text.trim(), // Support alternative backend API formats
      });

      final client = http.Client();
      final response = await client.send(request);

      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString();
        dynamic decoded;
        try {
          decoded = jsonDecode(body);
        } catch (_) {}
        if (mounted) {
          _updateMessage(
            aiIdx,
            _ChatMsg.error(
              decoded?['error'] ??
                  'Cody is unavailable right now (${response.statusCode}).',
            ),
          ).then((_) {
            if (mounted) setState(() => _isStreaming = false);
          });
        }
        client.close();
        return;
      }

      // Stream SSE chunks
      String buffer = '';
      String aiResponse = '';

      final sub = response.stream
          .transform(utf8.decoder)
          .listen(
            (chunk) {
              buffer += chunk;
              final lines = buffer.split('\n');
              buffer = lines.removeLast(); // keep incomplete line

              for (final line in lines) {
                if (!line.startsWith('data: ')) continue;
                final payload = line.substring(6).trim();
                if (payload == '[DONE]') continue;
                if (payload.isEmpty) continue;

                try {
                  final json = jsonDecode(payload);
                  // Support standard OpenAI API stream
                  String content = '';
                  if (json.containsKey('choices') &&
                      json['choices'] is List &&
                      json['choices'].isNotEmpty) {
                    content = json['choices'][0]['delta']?['content'] ?? '';
                  }
                  // Support generic JSON objects streaming their entire payload
                  if (content.isEmpty) {
                    content =
                        json['answer'] ??
                        json['reply'] ??
                        json['message'] ??
                        json['content'] ??
                        '';
                    // If the whole backend answer is sent at once in a data chunk
                    if (content.isNotEmpty && aiResponse.isEmpty) {
                      aiResponse = content;
                      content = ''; // handled
                    }
                  }

                  if (content.isNotEmpty) {
                    aiResponse += content;
                  }

                  if (mounted && aiResponse.isNotEmpty) {
                    _updateMessage(aiIdx, _ChatMsg.ai(aiResponse));
                    _scrollToBottom();
                  }
                } catch (_) {
                  // ignore malformed chunks
                }
              }
            },
            onDone: () {
              client.close();
              if (mounted) {
                _messages.add({'role': 'assistant', 'content': aiResponse});
                setState(() => _isStreaming = false);
                _scrollToBottom();
              }
            },
            onError: (e) {
              client.close();
              if (mounted) {
                _updateMessage(
                  aiIdx,
                  _ChatMsg.error('Connection error: $e'),
                ).then((_) {
                  if (mounted) setState(() => _isStreaming = false);
                });
              }
            },
          );

      _streamSub = sub;
    } catch (e) {
      _appendError('Could not connect to Cody: $e');
    }
  }

  void _appendError(String msg) {
    if (mounted) {
      _addMessage(_ChatMsg.error(msg));
      setState(() => _isStreaming = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _saveMealLog(String category, _ChatMsg msg) async {
    setState(() {
      msg.isActionCompleted = true;
      _uiMessages.add(
        _ChatMsg.ai('Adding to your ${category.toUpperCase()} log...'),
      );
    });
    _scrollToBottom();

    try {
      if (msg.data != null && msg.data is Map) {
        final decoded = msg.data as Map;
        final foodName = decoded['food_name'] ?? decoded['name'] ?? 'Meal';
        final calories = (decoded['calories'] as num?)?.toDouble() ?? 0.0;
        final protein = (decoded['protein'] as num?)?.toDouble() ?? 0.0;
        final carbs = (decoded['carbs'] as num?)?.toDouble() ?? 0.0;
        final fat = (decoded['fat'] as num?)?.toDouble() ?? 0.0;
        final fiber = (decoded['fiber'] as num?)?.toDouble() ?? 0.0;

        NutritionMealType mealType;
        switch (category.toLowerCase()) {
          case 'breakfast':
            mealType = NutritionMealType.breakfast;
            break;
          case 'lunch':
            mealType = NutritionMealType.lunch;
            break;
          case 'dinner':
            mealType = NutritionMealType.dinner;
            break;
          default:
            mealType = NutritionMealType.snacks;
            break;
        }

        final foodItem = NutritionFoodItem(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          name: foodName.toString(),
          calories: calories,
          protein: protein,
          carbs: carbs,
          fat: fat,
          fiber: fiber,
        );

        await NutritionService.addDiaryEntry(
          date: DateTime.now(),
          mealType: mealType,
          foodItem: foodItem,
          source: 'cody',
          imageUrl: msg.imagePath.isNotEmpty ? msg.imagePath : null,
        );

        if (mounted) {
          final String mealName =
              category[0].toUpperCase() + category.substring(1);
          final buffer = StringBuffer("Logged to $mealName:\n");
          buffer.write(
            "${foodItem.name} (${foodItem.servingDescription ?? '1 serving'})\n",
          );
          buffer.write(
            "Total: ${foodItem.calories.round()} kcal | ${foodItem.protein.round()}g P | ${foodItem.carbs.round()}g C | ${foodItem.fat.round()}g F",
          );
          buffer.write("\n\nView Logs");

          setState(() {
            _uiMessages.removeLast(); // remove the adding message
            _uiMessages.add(_ChatMsg.ai(buffer.toString()));
          });
          _scrollToBottom();
        }
      } else {
        throw Exception('No nutrition data found from Cody.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _uiMessages.removeLast();
          _uiMessages.add(_ChatMsg.error('Failed to log meal: $e'));
        });
        _scrollToBottom();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: isDark ? AppColors.darkSurface : const Color(0xFFF3F7F4),
      appBar: _buildAppBar(isDark),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _uiMessages.isEmpty
                  ? _buildGreeting(isDark)
                  : _buildMessageList(isDark),
            ),
            _buildInputBar(isDark),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(bool isDark) {
    return AppBar(
      backgroundColor: (isDark ? AppColors.darkSurfaceElevated : Colors.white)
          .withValues(alpha: 0.8),
      elevation: 0,
      flexibleSpace: ClipRect(
        child: BackdropFilter(
          filter: ColorFilter.mode(
            (isDark ? Colors.black : Colors.white).withValues(alpha: 0.1),
            BlendMode.srcIn,
          ),
          child: Container(color: Colors.transparent),
        ),
      ),
      leading: BackButton(color: AppColors.primary),
      title: Row(
        children: [
          Container(
            clipBehavior: Clip.antiAlias,
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [AppColors.primary, AppColors.primaryLight],
              ),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Lottie.asset(
                'cody-bot.json',
                width: 38,
                height: 38,
                fit: BoxFit.contain,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Cody',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              Text(
                _isStreaming ? 'Typing...' : 'AI Health Assistant',
                style: TextStyle(
                  fontSize: 12,
                  color: _isStreaming ? AppColors.primary : AppColors.textMuted,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        if (_uiMessages.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.delete_sweep_outlined),
            color: AppColors.textMuted,
            onPressed: () async {
              await _ChatDatabaseHelper.instance.clearAll();
              if (mounted) {
                setState(() {
                  _messages.clear();
                  _uiMessages.clear();
                  _showGreeting = true;
                });
              }
            },
          ),
      ],
    );
  }

  // ── Greeting / empty state ────────────────────────────────────
  Widget _buildGreeting(bool isDark) {
    return ListView(
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 16),

        // Avatar
        Center(
          child: Hero(
            tag: 'cody_avatar',
            child: Container(
              clipBehavior: Clip.antiAlias,
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.15),
                    blurRadius: 30,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Lottie.asset(
                'cody-bot.json',
                width: 90,
                height: 90,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),

        Text(
          'Hi, I\'m Cody! 👋',
          style: Theme.of(context).textTheme.headlineMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          'Your personal AI Fitness and Health assistant. I can analyse your health data, ',
          style: Theme.of(context).textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),

        const SizedBox(height: 32),
        Text('Quick questions', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        ..._quickPrompts.map(
          (p) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _QuickPromptChip(label: p, onTap: () => _sendMessage(p)),
          ),
        ),
      ],
    );
  }

  // ── Message list ──────────────────────────────────────────────
  Widget _buildMessageList(bool isDark) {
    return ListView.builder(
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16), // Adjusted padding
      itemCount: _uiMessages.length,
      itemBuilder: (_, i) {
        final msg = _uiMessages[i];
        return _MessageBubble(msg: msg, isDark: isDark);
      },
    );
  }

  // ── Input bar ─────────────────────────────────────────────────
  Widget _buildInputBar(bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.darkSurface.withValues(alpha: 0.8)
            : const Color(0xFFF3F7F4).withValues(alpha: 0.8),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
          borderRadius: BorderRadius.circular(30),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 15,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_selectedImage != null)
              Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 8, top: 8, bottom: 8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        _selectedImage!,
                        width: 80,
                        height: 80,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _selectedImage = null;
                        _selectedImageName = null;
                      }),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.5),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  onPressed: () => _showAttachmentOptions(isDark),
                  icon: Lottie.asset(
                    'shutter-lens.json',
                    width: 32,
                    height: 32,
                    fit: BoxFit.contain,
                  ),
                  splashRadius: 22,
                ),
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    focusNode: _focusNode,
                    maxLines: 5,
                    minLines: 1,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    decoration: const InputDecoration(
                      hintText: 'Ask Cody anything...',
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: _isStreaming
                      ? () {
                          _streamSub?.cancel();
                          setState(() => _isStreaming = false);
                        }
                      : (_inputCtrl.text.trim().isEmpty &&
                            _selectedImage == null)
                      ? _toggleVoiceCodyInput
                      : () {
                          if (_selectedImage != null) {
                            _sendNutritionImageMessage(
                              _selectedImage!,
                              _selectedImageName!,
                              _inputCtrl.text,
                            );
                          } else {
                            _sendMessage(_inputCtrl.text);
                          }
                        },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 36,
                    height: 36,
                    margin: const EdgeInsets.only(bottom: 4, right: 4),
                    decoration: BoxDecoration(
                      gradient:
                          _isStreaming || _inputCtrl.text.trim().isNotEmpty
                          ? LinearGradient(
                              colors: _isStreaming
                                  ? [AppColors.error, AppColors.error]
                                  : [AppColors.primary, AppColors.primaryLight],
                            )
                          : _isListening
                          ? LinearGradient(
                              colors: [
                                AppColors.primary,
                                AppColors.primaryLight,
                              ],
                            )
                          : LinearGradient(
                              colors: [AppColors.border, AppColors.border],
                            ),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      _isStreaming
                          ? Icons.stop_rounded
                          : (_inputCtrl.text.trim().isEmpty &&
                                _selectedImage == null)
                          ? (_isListening ? Icons.mic_rounded : Icons.mic_none)
                          : Icons.arrow_upward_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Data model
// ─────────────────────────────────────────────────────────────────────────────
enum _MsgType { user, ai, error, document, image, mealConfirmation }

class _ChatMsg {
  int? id;
  final _MsgType type;
  final String content;
  final String docId;
  final String imagePath;
  final Map<String, dynamic>? data;
  bool isActionCompleted;
  final DateTime timestamp;

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'type': type.index,
      'content': content,
      'docId': docId,
      'imagePath': imagePath,
      'data': data != null ? jsonEncode(data) : null,
      'isActionCompleted': isActionCompleted ? 1 : 0,
      'timestamp': timestamp.toIso8601String(),
    };
  }

  factory _ChatMsg.fromMap(Map<String, dynamic> map) {
    final msg = _ChatMsg._internal(
      type: _MsgType.values[map['type'] as int],
      content: map['content'] as String,
      docId: map['docId'] as String,
      imagePath: map['imagePath'] as String,
      data: map['data'] != null ? jsonDecode(map['data'] as String) : null,
      isActionCompleted: (map['isActionCompleted'] as int) == 1,
      timestamp: map['timestamp'] != null
          ? DateTime.tryParse(map['timestamp'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
    msg.id = map['id'] as int?;
    return msg;
  }

  _ChatMsg._internal({
    required this.type,
    required this.content,
    required this.docId,
    required this.imagePath,
    required this.data,
    required this.isActionCompleted,
    required this.timestamp,
  });

  _ChatMsg.user(this.content)
    : type = _MsgType.user,
      docId = '',
      imagePath = '',
      data = null,
      isActionCompleted = false,
      timestamp = DateTime.now();

  _ChatMsg.ai(this.content)
    : type = _MsgType.ai,
      docId = '',
      imagePath = '',
      data = null,
      isActionCompleted = false,
      timestamp = DateTime.now();

  _ChatMsg.error(this.content)
    : type = _MsgType.error,
      docId = '',
      imagePath = '',
      data = null,
      isActionCompleted = false,
      timestamp = DateTime.now();

  _ChatMsg.document(this.content, this.docId)
    : type = _MsgType.document,
      imagePath = '',
      data = null,
      isActionCompleted = false,
      timestamp = DateTime.now();

  _ChatMsg.image(this.content, this.imagePath)
    : type = _MsgType.image,
      docId = '',
      data = null,
      isActionCompleted = false,
      timestamp = DateTime.now();

  _ChatMsg.mealConfirmation(this.content, this.data)
    : type = _MsgType.mealConfirmation,
      docId = '',
      imagePath = '',
      isActionCompleted = false,
      timestamp = DateTime.now();
}

// ─────────────────────────────────────────────────────────────────────────────
// Message Bubble
// ─────────────────────────────────────────────────────────────────────────────
class _MessageBubble extends StatelessWidget {
  final _ChatMsg msg;
  final bool isDark;

  const _MessageBubble({required this.msg, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final isImage = msg.type == _MsgType.image;
    final isUser = msg.type == _MsgType.user || isImage;
    final isError = msg.type == _MsgType.error;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisAlignment: isUser
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: [
          // Cody avatar
          if (!isUser && msg.type != _MsgType.document) ...[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isError
                      ? [AppColors.error, AppColors.error]
                      : [AppColors.primary, AppColors.primaryLight],
                ),
                shape: BoxShape.circle,
              ),
              child: Icon(
                isError ? Icons.error_outline : Icons.psychology_rounded,
                color: Colors.white,
                size: 18,
              ),
            ),
            const SizedBox(width: 8),
          ],

          // Bubble
          Flexible(
            child: GestureDetector(
              onLongPress: () {
                Clipboard.setData(ClipboardData(text: msg.content));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Copied to clipboard'),
                    duration: Duration(seconds: 1),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.78,
                ),
                decoration: BoxDecoration(
                  gradient: isUser && !isImage
                      ? LinearGradient(
                          colors: [
                            AppColors.primary.withValues(alpha: 0.9),
                            AppColors.primaryLight,
                          ],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        )
                      : null,
                  color: isUser
                      ? isImage
                            ? isDark
                                  ? AppColors.darkSurfaceElevated
                                  : Colors.white
                            : null
                      : isError
                      ? AppColors.error.withValues(alpha: 0.08)
                      : isDark
                      ? AppColors.darkSurfaceElevated
                      : Colors.white,
                  borderRadius: BorderRadius.circular(22).copyWith(
                    bottomLeft: isUser
                        ? const Radius.circular(22)
                        : const Radius.circular(4),
                    bottomRight: isUser
                        ? const Radius.circular(4)
                        : const Radius.circular(22),
                  ),
                  border: isUser && !isImage
                      ? null
                      : Border.all(
                          color: isError
                              ? AppColors.error.withValues(alpha: 0.3)
                              : isDark
                              ? AppColors.darkBorder
                              : AppColors.border,
                          width: 0.8,
                        ),
                  boxShadow: [
                    BoxShadow(
                      color:
                          (isUser && !isImage
                                  ? AppColors.primary
                                  : Colors.black)
                              .withValues(alpha: isUser ? 0.2 : 0.04),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: msg.content.isEmpty
                    ? _TypingIndicator()
                    : msg.type == _MsgType.document
                    ? _DocAttachmentBubble(msg: msg, isDark: isDark)
                    : isImage
                    ? _ImageAttachmentBubble(msg: msg, isDark: isDark)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            msg.content.replaceAll('\n\nView Logs', ''),
                            style: TextStyle(
                              fontSize: 14.5,
                              height: 1.55,
                              color: isUser
                                  ? Colors.white
                                  : isError
                                  ? AppColors.error
                                  : isDark
                                  ? AppColors.darkTextPrimary
                                  : AppColors.textPrimary,
                            ),
                          ),
                          if (!isUser && msg.content.contains('View Logs')) ...[
                            const SizedBox(height: 8),
                            GestureDetector(
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        const NutritionScannerScreen(
                                          initialView: AppView.diary,
                                        ),
                                  ),
                                );
                              },
                              child: Text(
                                'View Logs',
                                style: TextStyle(
                                  color: AppColors.primary,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.bold,
                                  decoration: TextDecoration.underline,
                                  decorationColor: AppColors.primary,
                                ),
                              ),
                            ),
                          ],
                          if (msg.type == _MsgType.mealConfirmation &&
                              !msg.isActionCompleted)
                            _MealSelectionCard(
                              msg: msg,
                              isDark: isDark,
                              onSelect: (category) {
                                final state = context
                                    .findAncestorStateOfType<
                                      _CodyScreenState
                                    >();
                                state?._saveMealLog(category, msg);
                              },
                            ),
                        ],
                      ),
              ),
            ),
          ),

          // User avatar placeholder
          if (isUser) ...[
            const SizedBox(width: 8),
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.person, color: AppColors.accent, size: 18),
            ),
          ],
        ],
      ),
    );
  }
}

class _DocAttachmentBubble extends StatelessWidget {
  final _ChatMsg msg;
  final bool isDark;

  const _DocAttachmentBubble({required this.msg, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.description_rounded,
                color: AppColors.primary,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    msg.content,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'Document sharing...',
                    style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isDark ? Colors.black26 : Colors.grey[100],
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(
            child: Text(
              'Shared to Records',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.primary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Image attachment bubble
// ─────────────────────────────────────────────────────────────────────────────
class _ImageAttachmentBubble extends StatelessWidget {
  final _ChatMsg msg;
  final bool isDark;

  const _ImageAttachmentBubble({required this.msg, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Image.file(
            File(msg.imagePath),
            width: double.infinity,
            height: 180,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) {
              return Container(
                height: 120,
                width: double.infinity,
                color: isDark ? Colors.black26 : Colors.grey[100],
                child: Icon(
                  Icons.image_not_supported_outlined,
                  color: AppColors.textMuted,
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Icon(
              Icons.restaurant_menu_rounded,
              size: 16,
              color: AppColors.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Food photo selected',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark
                      ? AppColors.darkTextPrimary
                      : AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        if (msg.content.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            msg.content,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Typing dots indicator (shown while streaming starts)
// ─────────────────────────────────────────────────────────────────────────────
class _TypingIndicator extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 20,
      child: Lottie.asset('loading-dots.json', fit: BoxFit.contain),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Quick prompt chip
// ─────────────────────────────────────────────────────────────────────────────
class _QuickPromptChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _QuickPromptChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.border,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 13,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Meal Selection Card
// ─────────────────────────────────────────────────────────────────────────────
class _MealSelectionCard extends StatelessWidget {
  final _ChatMsg msg;
  final bool isDark;
  final Function(String) onSelect;

  const _MealSelectionCard({
    required this.msg,
    required this.isDark,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.darkSurfaceElevated.withValues(alpha: 0.5)
            : const Color(0xFF2A2A2A),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Where do you want to add?',
            style: TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _MealButton(
                  title: 'BREAKFAST',
                  onTap: () => onSelect('breakfast'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MealButton(
                  title: 'LUNCH',
                  onTap: () => onSelect('lunch'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _MealButton(
                  title: 'DINNER',
                  onTap: () => onSelect('dinner'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MealButton(
                  title: 'SNACKS',
                  onTap: () => onSelect('snacks'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MealButton extends StatelessWidget {
  final String title;
  final VoidCallback onTap;

  const _MealButton({required this.title, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: Colors.white54, width: 1),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
      child: Text(
        title,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _ChatDatabaseHelper {
  static final _ChatDatabaseHelper instance = _ChatDatabaseHelper._init();
  static Database? _database;

  _ChatDatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('chat_history.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    try {
      final dbPath = await getDatabasesPath();
      final path = p.join(dbPath, filePath);
      return await openDatabase(
        path,
        version: 2,
        onCreate: _createDB,
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            try {
              await db.execute(
                'ALTER TABLE messages ADD COLUMN timestamp TEXT',
              );
            } catch (e) {
              debugPrint('Error altering table messages: $e');
            }
          }
        },
      );
    } catch (e) {
      debugPrint('SQLite Init Error (Did you fully restart the app?): ');
      rethrow;
    }
  }

  Future _createDB(Database db, int version) async {
    await db.execute('''
CREATE TABLE messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  type INTEGER NOT NULL,
  content TEXT NOT NULL,
  docId TEXT NOT NULL,
  imagePath TEXT NOT NULL,
  data TEXT,
  timestamp TEXT,
  isActionCompleted INTEGER NOT NULL
)
''');
  }

  Future<_ChatMsg> insert(_ChatMsg msg) async {
    final db = await instance.database;
    final id = await db.insert('messages', msg.toMap());
    msg.id = id;
    return msg;
  }

  Future<int> update(_ChatMsg msg) async {
    final db = await instance.database;
    return db.update(
      'messages',
      msg.toMap(),
      where: 'id = ?',
      whereArgs: [msg.id],
    );
  }

  Future<List<_ChatMsg>> readAllMessages() async {
    final db = await instance.database;
    final result = await db.query('messages', orderBy: 'id ASC');
    return result.map((json) => _ChatMsg.fromMap(json)).toList();
  }

  Future<void> deleteOldMessages() async {
    try {
      final db = await instance.database;
      final cutoff = DateTime.now()
          .subtract(const Duration(days: 7))
          .toIso8601String();
      await db.delete('messages', where: 'timestamp < ?', whereArgs: [cutoff]);
    } catch (e) {
      debugPrint('Error deleting old messages: $e');
    }
  }

  Future<void> clearAll() async {
    final db = await instance.database;
    await db.delete('messages');
  }
}
