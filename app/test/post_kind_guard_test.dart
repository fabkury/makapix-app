// docs/adr/0077: an artwork is the only kind of post, and playlists are decided against
// until further notice. These tests pin the guard that keeps an install in the field
// working if a server ever sends a post of another kind: such a post never enters a list.
// Pure Dart: no engine binary, no network.
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/models/lineage.dart';
import 'package:makapix_club/club/models/post.dart';
import 'package:makapix_club/club/models/pulse_card.dart';
import 'package:makapix_club/club/models/user_profile.dart';

Map<String, dynamic> _json(int id, {String? kind}) => {
      'id': id,
      'public_sqid': 'p$id',
      'kind': ?kind,
      'title': 'post $id',
      'art_url': 'https://vault.makapix.club/$id.webp',
      'owner': {'handle': 'fab'},
    };

void main() {
  group('Post.isArtwork', () {
    test('an artwork, and a payload without kind, are artworks', () {
      expect(Post.fromJson(_json(1, kind: 'artwork')).isArtwork, isTrue);
      expect(Post.fromJson(_json(1)).isArtwork, isTrue);
    });

    test('any other kind is not, whatever its name', () {
      expect(Post.fromJson(_json(1, kind: 'playlist')).isArtwork, isFalse);
      expect(Post.fromJson(_json(1, kind: 'something-new')).isArtwork, isFalse);
    });
  });

  group('lists hold artworks only', () {
    test('artworksFromJson leaves out other kinds and entries that are not objects', () {
      final posts = Post.artworksFromJson([
        _json(1, kind: 'artwork'),
        _json(2, kind: 'playlist'),
        'junk',
        _json(3),
      ]);
      expect(posts.map((p) => p.id), [1, 3]);
      expect(Post.artworksFromJson(null), isEmpty);
    });

    test('pageFromJson keeps the cursor of a page it shortened', () {
      final page = Post.pageFromJson({
        'items': [_json(1, kind: 'playlist'), _json(2, kind: 'artwork')],
        'next_cursor': 'c2',
      });
      expect(page.items.map((p) => p.id), [2]);
      expect(page.nextCursor, 'c2');
    });

    test('a profile\'s highlights', () {
      final profile = UserProfile.fromJson({
        'handle': 'fab',
        'highlights': [_json(1, kind: 'playlist'), _json(2, kind: 'artwork')],
      });
      expect(profile.highlights.map((p) => p.id), [2]);
    });

    test('a Parent of another kind keeps its slot, as an unavailable one', () {
      final slot = LineageParentSlot.fromJson(
          {'position': 0, 'state': 'available', 'post': _json(1, kind: 'playlist')});
      expect(slot.position, 0);
      expect(slot.isAvailable, isFalse);
      expect(slot.post, isNull);
    });

    test('a Pulse comment on a post of another kind is dropped', () {
      expect(PulseComment.fromJson({'id': 'c1', 'post': _json(1, kind: 'playlist')}), isNull);
      expect(PulseComment.fromJson({'id': 'c1', 'post': _json(1, kind: 'artwork')}), isNotNull);
    });
  });
}
