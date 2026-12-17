import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/masterclass_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:lottie/lottie.dart';
import 'package:video_player/video_player.dart';

class ModulePlayerScreen extends StatefulWidget {
  final String masterclassId;
  final String moduleId;
  final String fallbackTitle;

  const ModulePlayerScreen({
    super.key,
    required this.masterclassId,
    required this.moduleId,
    this.fallbackTitle = 'Module',
  });

  @override
  State<ModulePlayerScreen> createState() => _ModulePlayerScreenState();
}

class _ModulePlayerScreenState extends State<ModulePlayerScreen> {
  Map<String, dynamic>? _module;
  List<Map<String, dynamic>> _blocks = const [];
  bool _loading = true;
  bool _savingProgress = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadModule();
  }

  Future<void> _loadModule() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    try {
      final module = await MasterclassService.loadModuleContent(
        widget.moduleId,
      );
      if (!mounted) return;
      setState(() {
        _module = module;
        _blocks = _readBlocks(module['content']);
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = error.toString();
      });
    }
  }

  Future<void> _markComplete() async {
    if (_savingProgress) return;
    setState(() => _savingProgress = true);

    final response = await ApiService.authPost(
      'api/masterclass/progress',
      body: {
        'masterclass_id': widget.masterclassId,
        'module_id': widget.moduleId,
      },
    );

    if (!mounted) return;
    setState(() => _savingProgress = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          response.success
              ? 'Module marked complete.'
              : response.error ?? 'Failed to mark module complete.',
        ),
      ),
    );
  }

  List<Map<String, dynamic>> _readBlocks(dynamic raw) {
    dynamic decoded = raw;
    if (decoded is String && decoded.trim().isNotEmpty) {
      try {
        decoded = jsonDecode(decoded);
      } catch (_) {
        return [
          {
            'type': 'text',
            'data': {'text': decoded},
          },
        ];
      }
    }

    if (decoded is List) {
      return decoded
          .whereType<Map>()
          .map((block) => Map<String, dynamic>.from(block))
          .toList();
    }

    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      final nested = map['blocks'] ?? map['content'] ?? map['items'];
      if (nested is List) {
        return nested
            .whereType<Map>()
            .map((block) => Map<String, dynamic>.from(block))
            .toList();
      }
      if (map['type'] != null) {
        return [map];
      }
    }

    return const [];
  }

  @override
  Widget build(BuildContext context) {
    final title = (_module?['title'] ?? widget.fallbackTitle).toString();

    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? ApiErrorState(
                  message: ApiErrorState.defaultMessage,
                  onRetry: _loadModule,
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 36),
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 20),
                    if (_blocks.isEmpty)
                      const _EmptyContent()
                    else
                      ..._blocks.map(
                        (block) => Padding(
                          padding: const EdgeInsets.only(bottom: 18),
                          child: _ModuleBlock(
                            block: block,
                            onComplete: _markComplete,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: _savingProgress ? null : _markComplete,
                      child: _savingProgress
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Mark Complete'),
                    ),
                  ],
                ),
    );
  }
}

class _ModuleBlock extends StatelessWidget {
  final Map<String, dynamic> block;
  final VoidCallback onComplete;

  const _ModuleBlock({required this.block, required this.onComplete});

  @override
  Widget build(BuildContext context) {
    final type = (block['type'] ?? '').toString().toLowerCase();
    final rawData = block['data'];
    final data = rawData is Map ? Map<String, dynamic>.from(rawData) : block;

    switch (type) {
      case 'text':
        return _TextBlock(data: data);
      case 'image':
        return _ImageBlock(data: data);
      case 'video':
        return _VideoBlock(data: data);
      case 'lottie':
        return _LottieBlock(data: data);
      case 'quiz':
        return _QuizBlock(data: data);
      case 'flipcard':
        return _FlipCardBlock(data: data);
      case 'card':
        return _CardBlock(data: data, onComplete: onComplete);
      case 'row':
        return _RowBlock(data: data, onComplete: onComplete);
      case 'cta':
        return Center(
          child: FilledButton(
            onPressed: onComplete,
            child: Text(_stringValue(data['label'], fallback: 'Mark Complete')),
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }
}

class _TextBlock extends StatelessWidget {
  final Map<String, dynamic> data;

  const _TextBlock({required this.data});

  @override
  Widget build(BuildContext context) {
    final text = _stringValue(data['text']);
    if (text.isEmpty) return const SizedBox.shrink();

    final lines = text.split('\n');
    return _ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines) _TextLine(line: line),
        ],
      ),
    );
  }
}

class _TextLine extends StatelessWidget {
  final String line;

  const _TextLine({required this.line});

  @override
  Widget build(BuildContext context) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return const SizedBox(height: 10);

    if (trimmed.startsWith('# ')) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          trimmed.substring(2),
          style: Theme.of(context).textTheme.headlineMedium,
        ),
      );
    }

    if (trimmed.startsWith('## ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 8),
        child: Text(
          trimmed.substring(3),
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: AppColors.primary,
              ),
        ),
      );
    }

    if (trimmed.startsWith('- ')) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('• ', style: TextStyle(color: AppColors.primary)),
            Expanded(
              child: Text(
                trimmed.substring(2),
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(trimmed, style: Theme.of(context).textTheme.bodyLarge),
    );
  }
}

class _ImageBlock extends StatelessWidget {
  final Map<String, dynamic> data;

  const _ImageBlock({required this.data});

  @override
  Widget build(BuildContext context) {
    final url = _stringValue(data['url'] ?? data['imageUrl']);
    final alt = _stringValue(data['alt'], fallback: 'Image');
    if (url.isEmpty) return _PlaceholderBlock(label: alt, icon: Icons.image);

    final lower = url.toLowerCase();
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: lower.endsWith('.svg')
          ? SvgPicture.network(
              url,
              fit: BoxFit.cover,
              placeholderBuilder: (_) => const _MediaLoader(),
            )
          : CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.cover,
              placeholder: (_, __) => const _MediaLoader(),
              errorWidget: (_, __, ___) =>
                  const _PlaceholderBlock(label: 'Image failed to load'),
            ),
    );
  }
}

class _VideoBlock extends StatefulWidget {
  final Map<String, dynamic> data;

  const _VideoBlock({required this.data});

  @override
  State<_VideoBlock> createState() => _VideoBlockState();
}

class _VideoBlockState extends State<_VideoBlock> {
  VideoPlayerController? _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final url = _stringValue(widget.data['url']);
    if (url.isEmpty ||
        url.contains('youtube.com') ||
        url.contains('youtu.be') ||
        url.contains('vimeo.com')) {
      setState(() => _error = url.isEmpty
          ? 'Video URL missing.'
          : 'Open this video link in the web Learning Hub.');
      return;
    }

    try {
      final controller = VideoPlayerController.networkUrl(Uri.parse(url));
      _controller = controller;
      await controller.initialize();
      await controller.setLooping(_boolValue(widget.data['loop'], true));
      await controller.setVolume(_boolValue(widget.data['muted'], true) ? 0 : 1);
      if (_boolValue(widget.data['autoplay'], false)) {
        await controller.play();
      }
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = 'Video failed to load.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_error != null) {
      return _PlaceholderBlock(label: _error!, icon: Icons.play_circle_outline);
    }
    if (controller == null || !controller.value.isInitialized) {
      return const _MediaLoader(height: 220);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Stack(
        alignment: Alignment.center,
        children: [
          AspectRatio(
            aspectRatio: controller.value.aspectRatio,
            child: VideoPlayer(controller),
          ),
          IconButton.filled(
            onPressed: () {
              setState(() {
                controller.value.isPlaying
                    ? controller.pause()
                    : controller.play();
              });
            },
            icon: Icon(
              controller.value.isPlaying ? Icons.pause : Icons.play_arrow,
            ),
          ),
        ],
      ),
    );
  }
}

class _LottieBlock extends StatelessWidget {
  final Map<String, dynamic> data;

  const _LottieBlock({required this.data});

  @override
  Widget build(BuildContext context) {
    final url = _stringValue(data['url']);
    if (url.isEmpty) {
      return const _PlaceholderBlock(label: 'Animation URL missing');
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Lottie.network(
        url,
        repeat: _boolValue(data['loop'], true),
        animate: _boolValue(data['autoplay'], true),
        errorBuilder: (_, __, ___) =>
            const _PlaceholderBlock(label: 'Animation failed to load'),
      ),
    );
  }
}

class _QuizBlock extends StatefulWidget {
  final Map<String, dynamic> data;

  const _QuizBlock({required this.data});

  @override
  State<_QuizBlock> createState() => _QuizBlockState();
}

class _QuizBlockState extends State<_QuizBlock> {
  int? _selected;
  bool _submitted = false;

  @override
  Widget build(BuildContext context) {
    final question = _stringValue(widget.data['question']);
    final options = _stringList(widget.data['options']);
    final correct = _intValue(widget.data['correct']);

    return _ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(question, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 14),
          for (var i = 0; i < options.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton(
                onPressed: _submitted
                    ? null
                    : () => setState(() => _selected = i),
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  backgroundColor: _selected == i
                      ? AppColors.primary.withOpacity(0.08)
                      : null,
                ),
                child: Text(options[i]),
              ),
            ),
          if (_selected != null && !_submitted)
            FilledButton(
              onPressed: () => setState(() => _submitted = true),
              child: const Text('Submit Answer'),
            ),
          if (_submitted)
            Text(
              _selected == correct
                  ? 'Correct.'
                  : 'Incorrect. The correct answer is highlighted.',
              style: TextStyle(
                color: _selected == correct ? AppColors.success : AppColors.error,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}

class _FlipCardBlock extends StatefulWidget {
  final Map<String, dynamic> data;

  const _FlipCardBlock({required this.data});

  @override
  State<_FlipCardBlock> createState() => _FlipCardBlockState();
}

class _FlipCardBlockState extends State<_FlipCardBlock> {
  bool _flipped = false;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: () => setState(() => _flipped = !_flipped),
      child: _ContentCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _flipped ? 'Answer' : 'Flash Card',
              style: const TextStyle(
                color: AppColors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _stringValue(
                _flipped ? widget.data['back'] : widget.data['front'],
              ),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            const Text(
              'Tap to flip',
              style: TextStyle(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardBlock extends StatelessWidget {
  final Map<String, dynamic> data;
  final VoidCallback onComplete;

  const _CardBlock({required this.data, required this.onComplete});

  @override
  Widget build(BuildContext context) {
    return _ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_stringValue(data['heading']).isNotEmpty)
            Text(
              _stringValue(data['heading']),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          if (_stringValue(data['subheading']).isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              _stringValue(data['subheading']),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          if (_stringValue(data['body']).isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              _stringValue(data['body']),
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ],
          if (_stringValue(data['buttonLabel']).isNotEmpty) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _stringValue(data['buttonAction']) == 'complete'
                  ? onComplete
                  : null,
              child: Text(_stringValue(data['buttonLabel'])),
            ),
          ],
        ],
      ),
    );
  }
}

class _RowBlock extends StatelessWidget {
  final Map<String, dynamic> data;
  final VoidCallback onComplete;

  const _RowBlock({required this.data, required this.onComplete});

  @override
  Widget build(BuildContext context) {
    final columns = data['columns'];
    if (columns is! List) return const SizedBox.shrink();

    return Column(
      children: columns
          .whereType<Map>()
          .map(
            (column) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _ModuleBlock(
                block: Map<String, dynamic>.from(column),
                onComplete: onComplete,
              ),
            ),
          )
          .toList(),
    );
  }
}

class _ContentCard extends StatelessWidget {
  final Widget child;

  const _ContentCard({required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.border,
        ),
      ),
      child: child,
    );
  }
}

class _EmptyContent extends StatelessWidget {
  const _EmptyContent();

  @override
  Widget build(BuildContext context) {
    return const _PlaceholderBlock(label: 'No content available.');
  }
}

class _PlaceholderBlock extends StatelessWidget {
  final String label;
  final IconData icon;

  const _PlaceholderBlock({
    required this.label,
    this.icon = Icons.info_outline,
  });

  @override
  Widget build(BuildContext context) {
    return _ContentCard(
      child: Column(
        children: [
          Icon(icon, size: 42, color: AppColors.textMuted),
          const SizedBox(height: 10),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _MediaLoader extends StatelessWidget {
  final double? height;

  const _MediaLoader({this.height});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: const Center(child: CircularProgressIndicator()),
    );
  }
}

String _stringValue(dynamic value, {String fallback = ''}) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

int _intValue(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

bool _boolValue(dynamic value, bool fallback) {
  if (value is bool) return value;
  final normalized = value?.toString().trim().toLowerCase();
  if (normalized == 'true' || normalized == '1' || normalized == 'yes') {
    return true;
  }
  if (normalized == 'false' || normalized == '0' || normalized == 'no') {
    return false;
  }
  return fallback;
}

List<String> _stringList(dynamic value) {
  if (value is List) {
    return value.map((item) => item?.toString() ?? '').toList();
  }
  return const [];
}
