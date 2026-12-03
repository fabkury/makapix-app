// Layers file on replace (messages/0017-replace-with-layers): the "Share the layers file"
// switch mirrors the post being edited, a replacement carries the new file in the same call,
// and the "replacing removes the layers file" warning shows only when none is sent.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/edit/club_edit_request.dart';
import 'package:makapix_club/club/models/replace_result.dart';
import 'package:makapix_club/club/publish/publish_draft.dart';
import 'package:makapix_club/club/state/rules_gate.dart';
import 'package:makapix_club/club/ui/publish_page.dart';
import 'package:makapix_club/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n/club_fixtures.dart';
import 'l10n/l10n_test_support.dart';

/// A 1×1 transparent PNG: the publish page previews the draft's bytes.
final Uint8List _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

const _layersLength = 2048;

/// A draft from the editor. [postHasLayers] null = a brand-new post (no source).
PublishDraft _draft({required bool? postHasLayers, bool document = true}) => PublishDraft(
      bytes: _png,
      format: 'webp',
      filename: 'art.webp',
      width: 64,
      height: 64,
      frameCount: 1,
      source: postHasLayers == null
          ? null
          : ClubEditSource(
              postId: 1,
              sqid: 'p1',
              title: 'Sunset Tower',
              ownerHandle: 'pixel_ada',
              isOwner: true,
              hasMkpx: postHasLayers),
      mkpxBytes: document ? Uint8List(_layersLength) : null,
    );

Map<String, dynamic> _answer({required bool hasMkpx}) => {
      'message': 'Artwork replaced successfully',
      'post': {
        'id': 1,
        'public_sqid': 'p1',
        'art_url': '',
        'width': 64,
        'height': 64,
        'frame_count': 1,
        'public_visibility': true,
        'bumped': true,
        'bump_skipped_reason': null,
        'bump_available_at': null,
        'has_mkpx': hasMkpx,
        'mkpx_file_bytes': hasMkpx ? _layersLength : null,
        'mkpx_attached_at': hasMkpx ? '2026-12-03T15:04:05+00:00' : null,
      },
    };

/// The multipart file parts of every replace request: field name → byte length.
class _Replaces {
  final files = <Map<String, int>>[];
  int get count => files.length;
  Map<String, int> get last => files.last;
}

AppLocalizations get _en => l10nFor(const Locale('en'));

Future<void> _open(WidgetTester tester, _Replaces seen, PublishDraft draft) async {
  SharedPreferences.setMockInitialValues(const {kRulesPrefKey: kRulesVersion});
  final backend = fixtureBackend()
    ..on('GET', r'/license', (_) => {'items': const []})
    ..on('POST', r'/post/1/replace-artwork', (req) {
      final form = req.data as FormData;
      seen.files.add({for (final f in form.files) f.key: f.value.length});
      return _answer(hasMkpx: form.files.any((f) => f.key == 'mkpx'));
    });
  await pumpLocalized(tester, const Locale('en'), PublishPage(draft: draft),
      overrides: clubOverrides(me: fixtureMe(canPostPublic: true), backend: backend));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).first);
  await tester.pump();
}

Finder get _shareTile => find.widgetWithText(SwitchListTile, _en.publishShareLayers);
Finder get _dropsWarning => find.textContaining(_en.publishReplaceDropsLayers);

Future<bool> _shareValue(WidgetTester tester) async {
  await _reveal(tester, _shareTile);
  return tester.widget<SwitchListTile>(_shareTile).value;
}

Future<void> _toggleShare(WidgetTester tester) async {
  await _reveal(tester, _shareTile);
  await tester.tap(find.text(_en.publishShareLayers));
  await tester.pump();
}

Future<void> _tapReplace(WidgetTester tester) async {
  final button = find.widgetWithText(FilledButton, _en.publishReplace);
  await _reveal(tester, button);
  await tester.tap(button);
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  test('the replace answer reads the layers fields', () {
    Map<String, dynamic> post(bool has) => _answer(hasMkpx: has)['post'] as Map<String, dynamic>;
    expect(ReplaceResult.fromJson(post(true)).post.hasMkpx, isTrue);
    expect(ReplaceResult.fromJson(post(false)).post.hasMkpx, isFalse);
  });

  group('the switch mirrors the post', () {
    testWidgets('a post that shares layers: on', (tester) async {
      await _open(tester, _Replaces(), _draft(postHasLayers: true));
      expect(await _shareValue(tester), isTrue);
    });

    testWidgets('a post without layers: off', (tester) async {
      await _open(tester, _Replaces(), _draft(postHasLayers: false));
      expect(await _shareValue(tester), isFalse);
    });

    testWidgets('a brand-new post: on, as before', (tester) async {
      await _open(tester, _Replaces(), _draft(postHasLayers: null));
      expect(await _shareValue(tester), isTrue);
    });
  });

  group('replace', () {
    testWidgets('switch on: the new layers file goes in the same call, no warning',
        (tester) async {
      final seen = _Replaces();
      await _open(tester, seen, _draft(postHasLayers: true));
      await _reveal(tester, find.widgetWithText(FilledButton, _en.publishReplace));
      expect(_dropsWarning, findsNothing);

      await _tapReplace(tester);
      expect(seen.count, 1);
      expect(seen.last['image'], _png.length);
      expect(seen.last['mkpx'], _layersLength);
      expect(find.text(_en.replacedTitle), findsOneWidget);
    });

    testWidgets('switched off on a post with layers: warning, and no file is sent',
        (tester) async {
      final seen = _Replaces();
      await _open(tester, seen, _draft(postHasLayers: true));
      await _toggleShare(tester);
      await _reveal(tester, find.widgetWithText(FilledButton, _en.publishReplace));
      expect(_dropsWarning, findsOneWidget);

      await _tapReplace(tester);
      expect(seen.count, 1);
      expect(seen.last.containsKey('mkpx'), isFalse);
    });

    testWidgets('a post without layers: nothing sent and no warning until switched on',
        (tester) async {
      final seen = _Replaces();
      await _open(tester, seen, _draft(postHasLayers: false));
      await _reveal(tester, find.widgetWithText(FilledButton, _en.publishReplace));
      expect(_dropsWarning, findsNothing);

      await _toggleShare(tester);
      await _tapReplace(tester);
      expect(seen.last['mkpx'], _layersLength);
    });

    testWidgets('no document to send: the post\'s layers file is dropped, with the warning',
        (tester) async {
      final seen = _Replaces();
      await _open(tester, seen, _draft(postHasLayers: true, document: false));
      await _reveal(tester, find.widgetWithText(FilledButton, _en.publishReplace));
      expect(_shareTile, findsNothing);
      expect(_dropsWarning, findsOneWidget);

      await _tapReplace(tester);
      expect(seen.last.containsKey('mkpx'), isFalse);
    });
  });
}
