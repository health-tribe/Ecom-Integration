import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';

void main() {
  group('StoryPost & StoryComment Model Tests', () {
    test('StoryComment parses from json correctly', () {
      final json = {
        'id': 'c1',
        'authorName': 'John Doe',
        'authorAvatar': 'https://example.com/avatar.jpg',
        'text': 'Great workout!',
        'createdAt': '2026-07-16T12:00:00.000',
      };

      final comment = StoryComment.fromJson(json);

      expect(comment.id, 'c1');
      expect(comment.authorName, 'John Doe');
      expect(comment.authorAvatar, 'https://example.com/avatar.jpg');
      expect(comment.text, 'Great workout!');
      expect(comment.createdAt, DateTime(2026, 7, 16, 12, 0));
    });

    test('StoryComment serializes to json correctly', () {
      final comment = StoryComment(
        id: 'c2',
        authorName: 'Jane Smith',
        text: 'Awesome bowl!',
        createdAt: DateTime(2026, 7, 16, 13, 0),
      );

      final json = comment.toJson();

      expect(json['id'], 'c2');
      expect(json['authorName'], 'Jane Smith');
      expect(json['text'], 'Awesome bowl!');
      expect(json['createdAt'], '2026-07-16T13:00:00.000');
    });

    test('StoryPost parses from json with nested comments and multi-images correctly', () {
      final json = {
        'id': 'p1',
        'authorName': 'Alice',
        'authorAvatar': 'https://example.com/alice.jpg',
        'imageUrls': ['https://example.com/post1.jpg', 'https://example.com/post2.jpg'],
        'caption': 'Feeling good',
        'createdAt': '2026-07-16T14:00:00.000',
        'likesCount': 10,
        'isLiked': true,
        'audience': 'friends',
        'location': 'Austin, TX',
        'fireCount': 8,
        'isFired': true,
        'comments': [
          {
            'id': 'c1',
            'authorName': 'Bob',
            'text': 'Nice post!',
            'createdAt': '2026-07-16T14:05:00.000',
          }
        ],
      };

      final post = StoryPost.fromJson(json);

      expect(post.id, 'p1');
      expect(post.authorName, 'Alice');
      expect(post.imageUrls, ['https://example.com/post1.jpg', 'https://example.com/post2.jpg']);
      expect(post.likesCount, 10);
      expect(post.isLiked, isTrue);
      expect(post.audience, 'friends');
      expect(post.location, 'Austin, TX');
      expect(post.fireCount, 8);
      expect(post.isFired, isTrue);
      expect(post.comments.length, 1);
      expect(post.comments.first.authorName, 'Bob');
      expect(post.comments.first.text, 'Nice post!');
    });

    test('StoryPost parses from legacy json with single imageUrl correctly', () {
      final json = {
        'id': 'p1',
        'authorName': 'Alice',
        'imageUrl': 'https://example.com/single.jpg',
        'caption': 'Feeling good',
        'createdAt': '2026-07-16T14:00:00.000',
        'audience': 'friends',
      };

      final post = StoryPost.fromJson(json);

      expect(post.id, 'p1');
      expect(post.imageUrls, ['https://example.com/single.jpg']);
    });

    test('StoryPost copyWith produces correct copies', () {
      final post = StoryPost(
        id: 'p1',
        authorName: 'Alice',
        imageUrls: ['https://example.com/post.jpg'],
        caption: 'Hello',
        createdAt: DateTime.now(),
        audience: 'friends',
      );

      final updated = post.copyWith(
        isLiked: true,
        likesCount: 5,
        caption: 'Updated Hello',
        fireCount: 1,
        isFired: true,
      );

      expect(updated.id, post.id);
      expect(updated.authorName, post.authorName);
      expect(updated.imageUrls, post.imageUrls);
      expect(updated.isLiked, isTrue);
      expect(updated.caption, 'Updated Hello');
      expect(updated.fireCount, 1);
      expect(updated.isFired, isTrue);
    });

    test('StoryComment parses and serializes userId correctly', () {
      final json = {
        'id': 'c3',
        'userId': 'user_123',
        'authorName': 'Sarah Connor',
        'text': 'Protect the future',
        'createdAt': '2026-07-16T15:00:00.000',
      };

      final comment = StoryComment.fromJson(json);
      expect(comment.userId, 'user_123');

      final serialized = comment.toJson();
      expect(serialized['userId'], 'user_123');
    });

    test('StoryPost.isVideoUrl identifies various video file extensions correctly', () {
      expect(StoryPost.isVideoUrl('https://example.com/video.mp4'), isTrue);
      expect(StoryPost.isVideoUrl('https://example.com/video.mov'), isTrue);
      expect(StoryPost.isVideoUrl('https://example.com/stream.m3u8'), isTrue);
      expect(StoryPost.isVideoUrl('https://example.com/clip.webm'), isTrue);
      expect(StoryPost.isVideoUrl('https://example.com/image.jpg'), isFalse);
      expect(StoryPost.isVideoUrl('https://example.com/photo.png'), isFalse);
      expect(StoryPost.isVideoUrl('https://example.com/banner.webp'), isFalse);
    });
  });
}
