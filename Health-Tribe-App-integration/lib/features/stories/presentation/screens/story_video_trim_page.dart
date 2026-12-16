import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_trimmer/video_trimmer.dart';

class StoryVideoTrimPage extends StatefulWidget {
  const StoryVideoTrimPage({super.key, required this.source});

  final File source;

  @override
  State<StoryVideoTrimPage> createState() => _StoryVideoTrimPageState();
}

class _StoryVideoTrimPageState extends State<StoryVideoTrimPage> {
  static const _maxDuration = Duration(seconds: 60);

  final _trimmer = Trimmer();
  double _start = 0;
  double _end = 0;
  bool _ready = false;
  bool _playing = false;
  bool _saving = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await _trimmer.loadVideo(videoPath: widget.source.path);
      if (!mounted) return;
      final duration = _trimmer.videoPlayerController!.value.duration;
      setState(() {
        _end = math.min(duration.inMilliseconds, _maxDuration.inMilliseconds)
            .toDouble();
        _ready = true;
      });
    } on Exception {
      if (mounted) setState(() => _loadError = 'Could not open this video.');
    }
  }

  Future<void> _apply() async {
    if (_saving || _end <= _start) return;
    setState(() => _saving = true);
    try {
      await _trimmer.videoPlayerController?.pause();
      String? outputPath;
      await _trimmer.saveTrimmedVideo(
        startValue: _start,
        endValue: _end,
        videoFileName: 'story_trim_${DateTime.now().microsecondsSinceEpoch}',
        onSave: (path) => outputPath = path,
      );
      final output = outputPath == null ? null : File(outputPath!);
      if (output == null || !await output.exists() || await output.length() == 0) {
        throw const FileSystemException('Trim produced no video');
      }
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop(output);
    } on Exception {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not trim this video. Try again.')),
      );
    }
  }

  @override
  void dispose() {
    _trimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          title: const Text('Trim video'),
          actions: [
            TextButton(
              onPressed: _ready && !_saving ? _apply : null,
              child: const Text('Apply trim'),
            ),
          ],
        ),
        body: !_ready
            ? Center(
                child: _loadError == null
                    ? const CircularProgressIndicator()
                    : Text(_loadError!, style: const TextStyle(color: Colors.white)),
              )
            : SafeArea(
                child: Column(
                  children: [
                    if (_saving) const LinearProgressIndicator(),
                    Expanded(child: VideoViewer(trimmer: _trimmer)),
                    IgnorePointer(
                      ignoring: _saving,
                      child: TrimViewer(
                        trimmer: _trimmer,
                        viewerHeight: 55,
                        viewerWidth: MediaQuery.sizeOf(context).width,
                        maxVideoLength: _maxDuration,
                        onChangeStart: (value) => _start = value,
                        onChangeEnd: (value) => _end = value,
                        onChangePlaybackState: (playing) {
                          if (mounted && _playing != playing) {
                            setState(() => _playing = playing);
                          }
                        },
                      ),
                    ),
                    IconButton(
                      tooltip: _playing ? 'Pause selection' : 'Play selection',
                      color: Colors.white,
                      icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                      onPressed: _saving
                          ? null
                          : () => _trimmer.videoPlaybackControl(
                                startValue: _start,
                                endValue: _end,
                              ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
