import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

/// Generates and plays Tibetan singing bowl sounds.
/// Pre-renders WAV files to the local cache directory for zero-latency,
/// offline playback that bypasses Android network security limits.
class TibetanBowlAudio {
  static const double _sampleRate = 44100;
  static const int _numChannels = 1;
  static const int _bitsPerSample = 16;

  /// Bowl frequencies (C3 pentatonic-ish, soothing deep mid-range)
  static const List<double> bowlFrequencies = [
    130.81, // C3
    146.83, // D3
    164.81, // E3
    174.61, // F3
    196.00, // G3
    220.00, // A3
  ];

  static const int _poolSize = 3;
  final List<AudioPlayer> _players = [];
  int _currentPlayerIndex = 0;
  final Map<int, String> _wavFilePaths = {};
  bool _initialized = false;
  bool _disposed = false;

  /// Pre-generates the 6 bowl WAV clips and initializes the player pool.
  Future<void> initializePlayers() async {
    if (_initialized || _disposed) return;
    try {
      final tempDir = await getTemporaryDirectory();
      for (int i = 0; i < bowlFrequencies.length; i++) {
        final file = File('${tempDir.path}/tibetan_bowl_c3_$i.wav');
        if (!await file.exists() || (await file.length()) < 1000) {
          final bytes = generateBowlWav(
            baseFreq: bowlFrequencies[i],
            volume: 0.85,
            stepIndex: i,
            duration: 2.8,
          );
          await file.writeAsBytes(bytes, flush: true);
        }
        _wavFilePaths[i] = file.path;
      }

      for (int i = 0; i < _poolSize; i++) {
        _players.add(AudioPlayer());
      }

      _initialized = true;
    } catch (e) {
      debugPrint('TibetanBowlAudio init error: $e');
    }
  }

  /// Generate WAV bytes for a Tibetan bowl ding.
  Uint8List generateBowlWav({
    required double baseFreq,
    double volume = 0.85,
    int stepIndex = 0,
    double duration = 2.8,
  }) {
    // Dynamic volume curve (starts at audible 0.6 and gently peaks at 1.0)
    final progress = stepIndex / 5.0;
    final volumeMultiplier = 0.60 + (0.40 * pow(progress, 1.2));
    final finalVolume = volume * volumeMultiplier;

    // Brightness increases with step (simulated LP filter cutoff)
    final brightnessScale = 0.5 + 0.5 * progress;

    final numSamples = (_sampleRate * duration).toInt();
    final dataSize = numSamples * (_bitsPerSample ~/ 8) * _numChannels;

    // Build WAV header + data
    final buffer = ByteData(44 + dataSize);
    _writeWavHeader(buffer, dataSize);

    // Partial overtone definition for Tibetan singing bowl resonance
    final partials = <_Partial>[
      _Partial(ratio: 1.00, vol: 1.00, decay: 3.5, attack: 0.04),
      _Partial(ratio: 2.71, vol: 0.65, decay: 2.5, attack: 0.03),
      _Partial(
        ratio: 5.43,
        vol: 0.35 * brightnessScale,
        decay: 1.6,
        attack: 0.02,
      ),
      _Partial(
        ratio: 8.75,
        vol: 0.15 * brightnessScale,
        decay: 0.9,
        attack: 0.01,
      ),
    ];

    for (int i = 0; i < numSamples; i++) {
      final t = i / _sampleRate;
      double sample = 0;

      for (final p in partials) {
        final freq = baseFreq * p.ratio;
        // Attack envelope
        final attack = t < p.attack ? (t / p.attack) : 1.0;
        // Exponential decay
        final env = attack * exp(-t / (p.decay * 0.6));

        // Main oscillator + subtle beating oscillator
        sample += sin(2 * pi * freq * t) * p.vol * env;
        sample += sin(2 * pi * (freq + 0.7) * t) * p.vol * env * 0.35;
      }

      sample *= finalVolume;
      sample = _softLimit(sample);

      final intSample = (sample * 32767).toInt().clamp(-32768, 32767);
      buffer.setInt16(44 + i * 2, intSample, Endian.little);
    }

    return buffer.buffer.asUint8List();
  }

  /// Play a bowl ding for the given step (0-5).
  Future<void> playDing({required int stepIndex, double volume = 0.85}) async {
    if (_disposed) return;
    if (stepIndex < 0 || stepIndex >= bowlFrequencies.length) return;

    if (!_initialized) {
      await initializePlayers();
    }

    final filePath = _wavFilePaths[stepIndex];
    if (filePath == null || _players.isEmpty) return;

    try {
      final player = _players[_currentPlayerIndex];
      _currentPlayerIndex = (_currentPlayerIndex + 1) % _players.length;

      await player.stop();
      await player.setFilePath(filePath);
      await player.setVolume(volume.clamp(0.0, 1.0));
      await player.play();
    } catch (e) {
      debugPrint('TibetanBowlAudio play error: $e');
    }
  }

  /// Silences all playing audio immediately.
  void stopAll() {
    for (final player in _players) {
      try {
        player.stop();
      } catch (_) {}
    }
  }

  /// Releases all player resources.
  void dispose() {
    _disposed = true;
    for (final player in _players) {
      try {
        player.dispose();
      } catch (_) {}
    }
    _players.clear();
  }

  void _writeWavHeader(ByteData buffer, int dataSize) {
    final byteRate = (_sampleRate * _numChannels * _bitsPerSample / 8).toInt();
    final blockAlign = (_numChannels * _bitsPerSample / 8).toInt();

    // "RIFF"
    buffer.setUint8(0, 0x52);
    buffer.setUint8(1, 0x49);
    buffer.setUint8(2, 0x46);
    buffer.setUint8(3, 0x46);
    buffer.setUint32(4, 36 + dataSize, Endian.little);
    // "WAVE"
    buffer.setUint8(8, 0x57);
    buffer.setUint8(9, 0x41);
    buffer.setUint8(10, 0x56);
    buffer.setUint8(11, 0x45);
    // "fmt "
    buffer.setUint8(12, 0x66);
    buffer.setUint8(13, 0x6D);
    buffer.setUint8(14, 0x74);
    buffer.setUint8(15, 0x20);
    buffer.setUint32(16, 16, Endian.little);
    buffer.setUint16(20, 1, Endian.little); // PCM
    buffer.setUint16(22, _numChannels, Endian.little);
    buffer.setUint32(24, _sampleRate.toInt(), Endian.little);
    buffer.setUint32(28, byteRate, Endian.little);
    buffer.setUint16(32, blockAlign, Endian.little);
    buffer.setUint16(34, _bitsPerSample, Endian.little);
    // "data"
    buffer.setUint8(36, 0x64);
    buffer.setUint8(37, 0x61);
    buffer.setUint8(38, 0x74);
    buffer.setUint8(39, 0x61);
    buffer.setUint32(40, dataSize, Endian.little);
  }

  double _softLimit(double value) {
    final x = value * 0.85;
    final exp2x = exp(2 * x);
    return (exp2x - 1) / (exp2x + 1);
  }
}

class _Partial {
  final double ratio;
  final double vol;
  final double decay;
  final double attack;

  const _Partial({
    required this.ratio,
    required this.vol,
    required this.decay,
    required this.attack,
  });
}
