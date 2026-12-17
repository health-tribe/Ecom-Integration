import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';

void main() {
  test('SessionModel parses video media fields', () {
    final session = SessionModel.fromJson({
      'id': 'session-1',
      'title': 'Deep Sleep Meditation',
      'description': 'A calming session',
      'audio_url': 'https://example.com/audio.mp3',
      'video_url': 'https://example.com/video.mp4',
      'video_mute': 'UNMUTE',
      'image_url': 'https://example.com/image.jpg',
      'duration_seconds': 600,
      'author': 'Dr. Wellness',
      'filter_tag': 'SLEEP',
      'level_type': 'Classical',
      'created_at': '2026-04-07T10:00:00Z',
    });

    expect(session.videoMute, isFalse);
    expect(session.videoUrl, 'https://example.com/video.mp4');
  });

  test('SessionModel loads Lottie JSON from media_url as video media', () {
    final session = SessionModel.fromJson({
      'id': 'session-2',
      'title': 'Calming Animation',
      'description': 'A lottie session loaded from media_url',
      'media_url': 'https://example.com/animation.json',
      'video_mute': 'UNMUTE',
      'image_url': 'https://example.com/image.jpg',
      'duration_seconds': 600,
      'author': 'Dr. Wellness',
      'filter_tag': 'SLEEP',
      'level_type': 'Classical',
      'created_at': '2026-04-07T10:00:00Z',
    });

    expect(session.videoUrl, 'https://example.com/animation.json');
  });

  test('MindMirrorSessionPayload serializes API-compatible media flags', () {
    const payload = MindMirrorSessionPayload(
      title: 'Deep Sleep Meditation',
      description: 'A calming session',
      audioUrl: 'https://example.com/audio.mp3',
      videoUrl: 'https://example.com/video.mp4',
      videoMute: true,
      imageUrl: 'https://example.com/image.jpg',
      durationSeconds: 600,
      author: 'Dr. Wellness',
      filterTag: 'SLEEP',
      levelType: 'Classical',
    );

    expect(payload.toJson(), {
      'title': 'Deep Sleep Meditation',
      'description': 'A calming session',
      'audio_url': 'https://example.com/audio.mp3',
      'video_url': 'https://example.com/video.mp4',
      'video_mute': 'MUTE',
      'image_url': 'https://example.com/image.jpg',
      'duration_seconds': 600,
      'author': 'Dr. Wellness',
      'filter_tag': 'SLEEP',
      'level_type': 'Classical',
      'lottie_offset_x': 0.0,
      'lottie_offset_y': 0.0,
    });
  });
}
