// Member text in any script (messages/0022-international-text/): the Club's screens with the
// worst text members can write — the server team's test strings — in every handle, title,
// description, comment, bio and tagline the fixture backend answers with. The sweep's own
// rules hold: no overflow, no exception. Text cut with an ellipsis is the designed answer to a
// long handle or title, so it is allowed; the pictures (build/l10n_shots/member-text-*) are
// for the eye.
//
// English only: the screens' own words are swept in every language elsewhere; here the
// member's text is what varies.
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/state/rules_gate.dart';
import 'package:makapix_club/club/ui/artwork_detail_page.dart';
import 'package:makapix_club/club/ui/club_home_page.dart';
import 'package:makapix_club/club/ui/comments_page.dart';
import 'package:makapix_club/club/ui/follows_page.dart';
import 'package:makapix_club/club/ui/notifications_page.dart';
import 'package:makapix_club/club/ui/profile_page.dart';
import 'package:makapix_club/club/ui/reactions_page.dart';
import 'package:makapix_club/club/ui/widgets/comments_section.dart';

import 'club_fixtures.dart';
import 'sweep.dart';

// The server team's test text (0001 §4), all valid on the server today.
const _cjkHandle = '像素藝術家協會ピクセルアート한국픽셀像素藝術家協會ピクセルアート';
const _thaiHandle = 'ศิลปินพิกเซลผู้ยิ่งใหญ่ที่สุดศิล';
const _wideHandle = 'WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW';
const _astralHandle = '\u{1D4DF}\u{1D4F2}\u{1D501}\u{1D4EE}\u{1D4F5}'; // 𝓟𝓲𝔁𝓮𝓵
const _handles = [_cjkHandle, _thaiHandle, _wideHandle, _astralHandle];

/// Emoji sequences repeated to 128 code points, cut between sequences.
final String _emojiTitle = () {
  const seed = '👩‍👩‍👧‍👦🏳️‍🌈👨🏽‍🚀🇧🇷🧑🏿‍🎨❤️‍🔥';
  final out = StringBuffer();
  var n = 0;
  while (true) {
    for (final g in seed.characters) {
      if (n + g.runes.length > 128) return out.toString();
      n += g.runes.length;
      out.write(g);
    }
  }
}();

/// Text stored before the server's mark cap: 29 marks on one letter.
final String _zalgo = 'Z${'\u0301\u0300\u0302' * 9}\u0303\u0304algo';

final String _longText = [
  'x' * 600,
  'https://example.com/${'a/' * 120}end',
  _zalgo,
  'แก้ไข ภาษาไทย',
].join(' ');

/// The fixture backend with every piece of member text replaced by worst-case text.
class _HostileBackend extends FakeBackend {
  var _n = 0;
  String _next(List<String> pool) => pool[_n++ % pool.length];

  void _rewrite(Object? json) {
    if (json is List) {
      json.forEach(_rewrite);
    } else if (json is Map) {
      for (final key in json.keys.toList()) {
        final value = json[key];
        if (value is String && value.isNotEmpty) {
          switch (key) {
            // handle, actor_handle, author_handle, user_handle, …
            case String k when k == 'handle' || k.endsWith('_handle'):
              json[key] = _next(_handles);
            case 'title' || 'content_title':
              json[key] = (_n++).isEven ? _emojiTitle : '${'Ż' * 120}$_zalgo';
            case 'description' || 'bio' || 'body' || 'comment_preview' || 'preview':
              json[key] = _longText;
            case 'tagline':
              json[key] = '像素' * 24;
          }
        } else {
          _rewrite(value);
        }
      }
    }
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream,
      Future<void>? cancelFuture) async {
    final answer = await super.fetch(options, requestStream, cancelFuture);
    final bytes = await answer.stream.expand((chunk) => chunk).toList();
    final json = jsonDecode(utf8.decode(bytes));
    _rewrite(json);
    return ResponseBody.fromString(jsonEncode(json), answer.statusCode, headers: answer.headers);
  }
}

FakeBackend _hostile() => fixtureBackend(_HostileBackend())
  // Feeds with posts in them, so the grid tiles show member text.
  ..on('GET', r'/post/recent', (_) => {
        'items': [for (var i = 1; i <= 6; i++) fixturePostJson(i)],
      })
  ..on('GET', r'/feed/promoted', (_) => {
        'items': [for (var i = 1; i <= 6; i++) fixturePostJson(i)],
      });

/// One sweep in English, with ellipsized member text allowed.
void _sweep(String name, Widget Function() build,
        {Future<void> Function(WidgetTester tester)? act, Map<String, Object> prefs = const {}}) =>
    sweepScreen(
      'Member text, $name',
      locales: const [Locale('en')],
      build: build,
      backend: _hostile,
      overrides: (b) => clubOverrides(backend: b),
      allowTruncated: [RegExp('.')],
      prefs: prefs,
      act: act,
    );

void main() {
  _sweep('artwork', () => const Scaffold(body: SafeArea(child: ArtworkDetailPage(sqid: 'p1'))));
  _sweep('artwork, owner with moderator tags',
      () => const Scaffold(body: SafeArea(child: ArtworkDetailPage(sqid: 'p2'))));
  _sweep(
      'comments',
      () => const Scaffold(
            body: SingleChildScrollView(
                padding: EdgeInsets.all(12), child: CommentsSection(postId: 1)),
          ));
  _sweep('comments, replying', () => const Scaffold(
            body: SingleChildScrollView(
                padding: EdgeInsets.all(12), child: CommentsSection(postId: 1)),
          ), act: (tester) async {
    final reply = find.byIcon(Icons.reply).first;
    await tester.ensureVisible(reply);
    await tester.pump();
    await tester.tap(reply);
  });
  _sweep('comments page', () => CommentsPage(post: fixturePost(1)));
  _sweep('profile', () => const ProfilePage(sqid: 'b7'));
  _sweep('own profile', () => const ProfilePage(sqid: 't5'));
  _sweep('followers', () => const FollowsPage(sqid: 'b7', handle: _cjkHandle));
  _sweep('reactions', () => ReactionsPage(post: fixturePost(1)));
  _sweep('notifications', () => const NotificationsPage());
  _sweep('home, Pulse', () => const ClubHomePage(),
      prefs: const {kRulesPrefKey: kRulesVersion});
  _sweep('home, Recent feed', () => const ClubHomePage(),
      prefs: const {kRulesPrefKey: kRulesVersion},
      act: (tester) => tester.tap(find.byIcon(Icons.visibility_outlined)));
}
