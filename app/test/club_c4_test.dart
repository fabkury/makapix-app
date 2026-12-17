import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/config/monitored_hashtags.dart';
import 'package:makapix_club/club/models/club_user.dart';
import 'package:makapix_club/club/models/pmd.dart';
import 'package:makapix_club/club/state/pmd_providers.dart';

void main() {
  group('ClubUser (settings groundwork)', () {
    test('parses user_key and approved_hashtags', () {
      final u = ClubUser.fromJson({
        'public_sqid': 'abc123',
        'user_key': '11111111-2222-3333-4444-555555555555',
        'handle': 'pixel',
        'approved_hashtags': ['politics', 'nsfw'],
      });
      expect(u.sub, 'abc123');
      expect(u.userKey, '11111111-2222-3333-4444-555555555555');
      expect(u.approvedHashtags, ['politics', 'nsfw']);
    });

    test('defaults approved_hashtags to empty when absent', () {
      final u = ClubUser.fromJson({'public_sqid': 'x', 'handle': 'h'});
      expect(u.approvedHashtags, isEmpty);
      expect(u.userKey, '');
    });

    test('copyWith replaces only approved_hashtags', () {
      final u = ClubUser.fromJson({'public_sqid': 'x', 'user_key': 'k', 'handle': 'h'});
      final v = u.copyWith(approvedHashtags: ['violence']);
      expect(v.approvedHashtags, ['violence']);
      expect(v.userKey, 'k');
      expect(v.sub, 'x');
    });
  });

  group('monitored hashtags constant', () {
    test('mirrors the server set exactly', () {
      expect(kMonitoredHashtagTags, {'politics', 'nsfw', 'explicit', '13plus', 'violence'});
      expect(kMonitoredHashtags.length, 5);
    });

    test('tag set is derived from the labeled list', () {
      expect(kMonitoredHashtagTags, {for (final h in kMonitoredHashtags) h.tag});
    });
  });

  group('PMD models', () {
    test('PmdPostItem parses and derives native file format/size', () {
      final p = PmdPostItem.fromJson({
        'id': 7,
        'public_sqid': 'sq7',
        'title': 'Art',
        'created_at': '2026-05-01T00:00:00Z',
        'width': 64,
        'height': 64,
        'frame_count': 3,
        'art_url': 'https://x/y.gif',
        'hidden_by_user': true,
        'reaction_count': 4,
        'comment_count': 1,
        'view_count': 99,
        'impression_count': 17,
        'license_identifier': 'CC-BY-4.0',
        'files': [
          {'format': 'webp', 'file_bytes': 1000, 'is_native': false},
          {'format': 'gif', 'file_bytes': 2048, 'is_native': true},
        ],
      });
      expect(p.id, 7);
      expect(p.viewCount, 99);
      expect(p.impressionCount, 17);
      expect(p.copyWith(hiddenByUser: false).impressionCount, 17);
      expect(p.hiddenByUser, isTrue);
      expect(p.format, 'gif');
      expect(p.fileBytes, 2048);
      expect(p.licenseIdentifier, 'CC-BY-4.0');
    });

    test('PmdPostItem.copyWith toggles hidden and clears license', () {
      final p = PmdPostItem.fromJson({'id': 1, 'public_sqid': 's', 'hidden_by_user': false, 'license_identifier': 'CC0-1.0'});
      expect(p.copyWith(hiddenByUser: true).hiddenByUser, isTrue);
      expect(p.copyWith(clearLicense: true).licenseIdentifier, isNull);
      expect(p.copyWith(licenseIdentifier: 'CC-BY-4.0').licenseIdentifier, 'CC-BY-4.0');
    });

    test('Bdr status helpers', () {
      Bdr b(String s) => Bdr.fromJson({'id': 'i', 'status': s, 'artwork_count': 3});
      expect(b('pending').inProgress, isTrue);
      expect(b('processing').inProgress, isTrue);
      expect(b('ready').isReady, isTrue);
      expect(b('ready').inProgress, isFalse);
      expect(b('failed').isFailed, isTrue);
      expect(b('expired').isExpired, isTrue);
    });

    test('BatchActionResult and CreateBdrResult parse', () {
      final r = BatchActionResult.fromJson({'success': true, 'affected_count': 5, 'message': 'ok'});
      expect(r.success, isTrue);
      expect(r.affectedCount, 5);
      final c = CreateBdrResult.fromJson({'id': 'u', 'status': 'pending', 'artwork_count': 2, 'message': 'queued'});
      expect(c.id, 'u');
      expect(c.status, 'pending');
    });
  });

  group('pmdChunk', () {
    test('splits at the batch cap', () {
      final ids = List.generate(300, (i) => i);
      final chunks = pmdChunk(ids, kPmdBatchMax);
      expect(chunks.map((c) => c.length).toList(), [128, 128, 44]);
      expect(chunks.expand((c) => c).toList(), ids);
    });

    test('exact multiples and small lists', () {
      expect(pmdChunk(List.generate(128, (i) => i), 128).length, 1);
      expect(pmdChunk([1, 2, 3], 128), [
        [1, 2, 3],
      ]);
      expect(pmdChunk(<int>[], 128), isEmpty);
    });
  });
}
