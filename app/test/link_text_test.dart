// Web links in descriptions and comments, the widget side: the spans that
// `MentionText` builds and the dialog that asks before a link is opened.
//
// Which characters make a link is in `link_detect_test.dart`.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/models/mention_markup.dart';
import 'package:makapix_club/club/ui/widgets/external_links.dart';
import 'package:makapix_club/club/ui/widgets/mention_text.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

void main() {
  Widget host(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: Scaffold(body: child),
      );

  /// The tappable spans of the one rich text on screen, in order.
  List<TextSpan> tappable(WidgetTester tester) {
    final text = tester.widget<Text>(find.byType(Text));
    final out = <TextSpan>[];
    text.textSpan!.visitChildren((span) {
      if (span is TextSpan && span.recognizer is TapGestureRecognizer) out.add(span);
      return true;
    });
    return out;
  }

  void tap(TextSpan span) => (span.recognizer! as TapGestureRecognizer).onTap!();

  group('MentionText — links', () {
    testWidgets('a link in plain text is tappable and reports its address', (tester) async {
      String? opened;
      await tester.pumpWidget(host(MentionText(
        markup: null,
        plain: 'my shop: https://example.com/shop.',
        onTapLink: (u) => opened = u,
      )));

      final text = tester.widget<Text>(find.byType(Text));
      // The text reads exactly as written.
      expect(text.textSpan!.toPlainText(), 'my shop: https://example.com/shop.');

      final spans = tappable(tester);
      expect(spans, hasLength(1));
      expect(spans.single.text, 'https://example.com/shop');
      expect(spans.single.style?.decoration, TextDecoration.underline);
      tap(spans.single);
      expect(opened, 'https://example.com/shop');
    });

    testWidgets('a link and a mention live in the same text', (tester) async {
      String? opened;
      MentionedSegment? mentioned;
      await tester.pumpWidget(host(MentionText(
        markup: 'by <@t5>, see https://example.com/a',
        plain: 'by @fab, see https://example.com/a',
        mentions: const [MentionRef(sqid: 't5', handle: 'fab')],
        onTapLink: (u) => opened = u,
        onTapMention: (m) => mentioned = m,
      )));

      final text = tester.widget<Text>(find.byType(Text));
      expect(text.textSpan!.toPlainText(), 'by @fab, see https://example.com/a');

      final spans = tappable(tester);
      expect(spans.map((s) => s.text), ['@fab', 'https://example.com/a']);
      tap(spans[0]);
      tap(spans[1]);
      expect(mentioned?.sqid, 't5');
      expect(opened, 'https://example.com/a');
    });

    testWidgets('a mention glued to a link is not part of the address', (tester) async {
      await tester.pumpWidget(host(MentionText(
        markup: 'https://example.com/<@t5>',
        plain: 'https://example.com/@fab',
        mentions: const [MentionRef(sqid: 't5', handle: 'fab')],
        onTapLink: (_) {},
        onTapMention: (_) {},
      )));
      expect(tappable(tester).map((s) => s.text), ['https://example.com/', '@fab']);
    });

    testWidgets('text that only looks like a link stays one ordinary Text', (tester) async {
      await tester.pumpWidget(host(const MentionText(
        markup: null,
        plain: 'example.com and ftp://example.com',
      )));
      final w = tester.widget<Text>(find.byType(Text));
      expect(w.data, 'example.com and ftp://example.com');
      expect(w.textSpan, isNull);
    });

    testWidgets('rebuilding and removing does not throw on disposed recognizers',
        (tester) async {
      await tester.pumpWidget(host(const MentionText(markup: null, plain: 'https://a.example')));
      await tester.pumpWidget(host(const MentionText(markup: null, plain: 'https://b.example x')));
      await tester.pumpWidget(host(const MentionText(markup: null, plain: 'no link now')));
      await tester.pumpWidget(host(const SizedBox()));
      expect(tester.takeException(), isNull);
    });
  });

  group('confirmOpenExternalUrl', () {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    late List<String> launched;
    late List<String> clipboard;

    setUp(() {
      launched = [];
      clipboard = [];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(launcher, (call) async {
        if (call.method == 'canLaunch') return true;
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
          return true;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
    });

    tearDown(() {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(launcher, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Future<void> openDialog(WidgetTester tester, String url,
        {Locale locale = const Locale('en')}) async {
      await tester.pumpWidget(host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => confirmOpenExternalUrl(context, url),
            child: const Text('go'),
          ),
        ),
        locale: locale,
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
    }

    testWidgets('tapping a link asks first, and nothing opens yet', (tester) async {
      await tester.pumpWidget(host(const MentionText(
        markup: null,
        plain: 'see https://example.com/a',
      )));
      tap(tappable(tester).single);
      await tester.pumpAndSettle();

      expect(find.text('Open this link?'), findsOneWidget);
      expect(find.text('https://example.com/a'), findsOneWidget);
      expect(launched, isEmpty);
    });

    testWidgets('the dialog names the real host, not the user-info before it', (tester) async {
      await openDialog(tester, 'https://trusted.example@evil.example/login');
      expect(find.textContaining('opens evil.example in'), findsOneWidget);
      // The whole address is there to read as well.
      expect(find.text('https://trusted.example@evil.example/login'), findsOneWidget);
    });

    testWidgets('Open launches the address as written', (tester) async {
      await openDialog(tester, 'https://example.com/a?x=1#top');
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Open this link?'), findsNothing);
      expect(launched, ['https://example.com/a?x=1#top']);
      expect(clipboard, isEmpty);
    });

    testWidgets('Cancel opens nothing', (tester) async {
      await openDialog(tester, 'https://example.com/a');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Open this link?'), findsNothing);
      expect(launched, isEmpty);
      expect(clipboard, isEmpty);
    });

    testWidgets('dismissing the dialog opens nothing', (tester) async {
      await openDialog(tester, 'https://example.com/a');
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('Open this link?'), findsNothing);
      expect(launched, isEmpty);
    });

    testWidgets('Copy link copies the address and opens nothing', (tester) async {
      await openDialog(tester, 'https://example.com/a');
      await tester.tap(find.text('Copy link'));
      await tester.pumpAndSettle();
      expect(clipboard, ['https://example.com/a']);
      expect(launched, isEmpty);
      expect(find.text('Link copied'), findsOneWidget);
    });

    testWidgets('an address the app would not open shows no dialog', (tester) async {
      await openDialog(tester, 'javascript:alert(1)');
      expect(find.byType(AlertDialog), findsNothing);
      expect(launched, isEmpty);
    });

    testWidgets('the dialog fits a small phone in every language', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // A long address and a long host, the worst case for the layout.
      final url = 'https://a-rather-long-subdomain.of-a-long-site-name.example.com/'
          '${'path-segment/' * 12}?and=a&query=string';
      for (final locale in AppLocalizations.supportedLocales) {
        await openDialog(tester, url, locale: locale);
        expect(find.byType(AlertDialog), findsOneWidget, reason: '$locale');
        expect(tester.takeException(), isNull, reason: 'overflow in $locale');
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
      }
    });
  });
}
