import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/models/board_model.dart';

void main() {
  test('BoardData parses updated board payload and sorts posts', () {
    final board = BoardData.fromJson({
      'profile': {
        'user_id': 'user-1',
        'profile_name': 'Ava Stone',
        'user_year': 2026,
        'progress_tracker': 84,
        'achievement_badge': 'legend',
      },
      'config': {
        'user_id': 'user-1',
        'theme': 'green',
        'header_bg_image_url': 'https://example.com/bg.png',
        'card_shape': 'hexagon',
        'profile_shape': 'fluid',
        'name_font': 'display',
        'name_effect': 'glow',
        'floating_effect': 'pulse',
        'interactive_fx': 'sparkle',
        'effect_color': '#10B981',
        'active_badge': 'crown',
      },
      'posts': [
        {
          'id': 'post-2',
          'user_id': 'user-1',
          'title': 'Second',
          'caption': 'Later with same order',
          'image_url': 'https://example.com/2.png',
          'display_order': 1,
          'likes_count': 10,
          'comments_count': 2,
          'created_at': '2026-04-02T11:00:00Z',
        },
        {
          'id': 'post-1',
          'user_id': 'user-1',
          'title': 'First',
          'caption': 'Earlier order',
          'image_url': 'https://example.com/1.png',
          'display_order': 0,
          'likes_count': 25,
          'comments_count': 4,
          'created_at': '2026-04-01T11:00:00Z',
        },
        {
          'id': 'post-3',
          'user_id': 'user-1',
          'title': 'Newest',
          'caption': 'Newest tie-breaker',
          'image_url': 'https://example.com/3.png',
          'display_order': 1,
          'likes_count': 30,
          'comments_count': 8,
          'created_at': '2026-04-03T11:00:00Z',
        },
      ],
    });

    expect(board.profile.userId, 'user-1');
    expect(board.profile.name, 'Ava Stone');
    expect(board.profile.progress, 84);
    expect(board.config.profileShape, 'fluid');
    expect(board.config.interactiveFx, 'sparkle');
    expect(board.config.activeBadge, 'crown');
    expect(board.posts.map((post) => post.id), ['post-1', 'post-3', 'post-2']);
    expect(board.posts[1].likesCount, 30);
    expect(board.posts[1].commentsCount, 8);
  });
}
