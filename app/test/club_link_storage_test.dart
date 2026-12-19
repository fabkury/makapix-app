// The Club link a drawing is stored with (ADR 0099): what goes into `meta.json`, what comes
// back, and whose post it is under the account signed in now. No engine, no widgets.
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/club/edit/club_edit_request.dart';
import 'package:makapix_club/editor/persistence/drawing_meta.dart';

ClubEditSource opened({required bool owner}) => ClubEditSource(
      postId: 41,
      sqid: 'FQk8',
      title: 'Walk',
      ownerHandle: 'monster',
      isOwner: owner,
      hasMkpx: true,
      listedAt: DateTime.utc(2026, 12, 1, 9),
      ownerSub: owner ? 'sub-a' : null,
    );

DrawingMeta meta({Map<String, dynamic>? club}) => DrawingMeta(
      id: 'dwg_1',
      title: 'Walk',
      createdAt: DateTime.utc(2026, 12, 1),
      updatedAt: DateTime.utc(2026, 12, 2),
      width: 64,
      height: 64,
      frameCount: 3,
      club: club,
    );

void main() {
  test('a link survives the trip through meta.json', () {
    final stored = DrawingMeta.tryParse(meta(club: opened(owner: true).toJson()).encode())!;
    final back = ClubEditSource.fromJson(stored.club)!.forAccount('sub-a');
    expect((back.postId, back.sqid, back.title, back.ownerHandle), (41, 'FQk8', 'Walk', 'monster'));
    expect(back.hasMkpx, isTrue);
    expect(back.listedAt, DateTime.utc(2026, 12, 1, 9));
    expect(back.isOwner, isTrue);
  });

  test('ownership is stored as the account, never as a yes', () {
    final json = opened(owner: true).toJson();
    expect(json.containsKey('isOwner'), isFalse);
    final stored = ClubEditSource.fromJson(json)!;
    expect(stored.isOwner, isFalse, reason: "nobody's until an account is given");
    expect(stored.forAccount('sub-a').isOwner, isTrue);
    expect(stored.forAccount('sub-b').isOwner, isFalse, reason: 'another account never gets Replace');
    expect(stored.forAccount(null).isOwner, isFalse, reason: 'signed out');
    // Someone else's post stays someone else's under any account.
    final remix = ClubEditSource.fromJson(opened(owner: false).toJson())!;
    expect(remix.forAccount('sub-a').isOwner, isFalse);
    expect(remix.forAccount(null).isOwner, isFalse);
  });

  test('a link made in this session follows the account too', () {
    expect(opened(owner: true).forAccount('sub-a').isOwner, isTrue);
    expect(opened(owner: true).forAccount('sub-b').isOwner, isFalse);
    expect(opened(owner: false).forAccount('sub-a').isOwner, isFalse);
    // No account to name when it was opened: it keeps what the Club said.
    const bare = ClubEditSource(postId: 1, sqid: 'a', title: '', ownerHandle: '', isOwner: true);
    expect(bare.forAccount(null).isOwner, isTrue);
  });

  test('what is not a link reads as none', () {
    expect(ClubEditSource.fromJson(null), isNull);
    expect(ClubEditSource.fromJson('x'), isNull);
    expect(ClubEditSource.fromJson({'postId': 3}), isNull);
    expect(ClubEditSource.fromJson({'postId': 'x', 'sqid': 'a'}), isNull);
    final sparse = ClubEditSource.fromJson({'postId': 3, 'sqid': 'a'})!;
    expect((sparse.title, sparse.ownerHandle, sparse.hasMkpx, sparse.listedAt), ('', '', false, null));
  });

  test('a drawing without a link stores none, and a rename keeps the one it has', () {
    expect(meta().toJson().containsKey('club'), isFalse);
    expect(DrawingMeta.tryParse(meta().encode())!.club, isNull);
    final renamed = meta(club: opened(owner: true).toJson()).copyWith(title: 'Run');
    expect(renamed.club?['sqid'], 'FQk8');
    // meta.json written before the link existed still reads.
    expect(DrawingMeta.tryParse('{"id":"dwg_1","title":"Walk"}')!.club, isNull);
  });
}
