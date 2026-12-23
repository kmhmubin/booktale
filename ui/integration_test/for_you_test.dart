import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/browse/browse.dart';
import 'package:booktale/features/browse/for_you.dart';
import 'package:booktale/features/browse/links.dart';
import 'package:booktale/features/browse/novel_page.dart';
import 'package:booktale/features/library/library_page.dart' show libraryChanged;
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// For You (Figma 5.1–5.21) and novel links (5.60, 5.61). Picks load from FreeWebNovel and NovelBin live.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Golpo.animate = false; // the screens below settle; Golpo's idle loop never would
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-foryou')).path);
  });

  Future<void> pump(WidgetTester tester, [int ms = 150]) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    await tester.pumpAndSettle();
  }

  Future<void> until(WidgetTester tester, Finder f, {int seconds = 30}) async {
    for (var i = 0; i < seconds * 4 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
    }
    expect(f, findsWidgets);
  }

  Widget app(Widget home) => MaterialApp(key: UniqueKey(), theme: Paper.theme(), home: home);

  Future<void> scrollTo(WidgetTester tester, Finder f) async {
    await tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);
    await pump(tester);
  }

  testWidgets('For You: getting started, picks, why it’s here, Not for Me, Hidden, taste, AI, genre', (tester) async {
    await tester.pumpWidget(app(const Scaffold(body: BrowsePage())));
    // 5.21: nothing in the library yet.
    await until(tester, find.byKey(const Key('foryou-start')));

    // One library novel with genres and related novels teaches For You.
    final info = await sourceNovel(sourceId: 'freewebnovel', url: 'https://freewebnovel.com/novel/shadow-slave');
    await restoreBooks(bookIds: Int64List.fromList([info.bookId]));
    libraryChanged.value++;
    await until(tester, find.byKey(const Key('foryou-top')), seconds: 120);
    expect(find.text('Top Picks'), findsOneWidget);
    expect(find.byKey(const Key('row-more-like')), findsOneWidget, reason: 'Shadow Slave has related novels');
    expect(find.textContaining('Because you liked Shadow Slave'), findsWidgets);

    // 5.2 hint goes away for good.
    await tester.tap(find.text('Got It'));
    await pump(tester);
    expect(find.byKey(const Key('foryou-hint')), findsNothing);

    // 5.8 Why It's Here, then 5.9 Not for Me: the pick leaves and shows up in Hidden (5.18).
    final first = tester.widget<Text>(
      find.descendant(of: find.byKey(const Key('top-pick-0')), matching: find.byType(Text)).first,
    );
    final title = first.data!;
    await tester.longPress(find.byKey(const Key('top-pick-0')));
    await pump(tester);
    expect(find.byKey(const Key('why-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const Key('why-not-for-me')));
    await pump(tester, 400);
    expect(hiddenNovels().map((n) => n['t']), contains(title));
    final topTitles = find.descendant(of: find.byKey(const Key('foryou-top')), matching: find.text(title));
    expect(topTitles, findsNothing, reason: 'Not for Me removes the pick');

    // 5.6 menu › Hidden › Show Again (5.19).
    await tester.tap(find.byKey(const Key('foryou-menu')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('foryou-hidden')));
    await pump(tester);
    expect(find.byKey(const Key('hidden-page')), findsOneWidget);
    expect(find.text(title), findsOneWidget);
    await tester.tap(find.byKey(Key('show-again-${hiddenNovels().first['u']}')));
    await pump(tester, 400);
    expect(hiddenNovels(), isEmpty);
    Navigator.of(tester.element(find.byKey(const Key('hidden-page')))).pop();
    await pump(tester, 400);

    // 5.17 Your Taste: like, avoid, reset.
    await tester.tap(find.byKey(const Key('foryou-menu')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('foryou-taste')));
    await pump(tester);
    expect(find.byKey(const Key('your-taste')), findsOneWidget);
    final chip = find
        .byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('taste-'))
        .first;
    final genre = (tester.widget(chip).key! as ValueKey<String>).value.substring('taste-'.length);
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await pump(tester);
    expect(tastePicks()[genre], 1, reason: 'one tap likes');
    await tester.tap(chip);
    await pump(tester);
    expect(tastePicks()[genre], -1, reason: 'two taps avoid');
    await tester.tap(chip);
    await pump(tester);
    expect(tastePicks()[genre] ?? 0, 0, reason: 'three taps reset');
    Navigator.of(tester.element(find.byKey(const Key('your-taste')))).pop();
    await pump(tester, 400);

    // 5.14–5.16 AI Picks against a fake OpenAI-compatible server on the phone (as an "Ollama" address).
    var requests = 0, busy = true;
    String? asked;
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      requests++;
      asked = await utf8.decoder.bind(req).join();
      final picks = [for (var i = 0; i < 8; i++) {'id': '$i', 'reason': 'Because you read Shadow Slave'}];
      req.response
        ..statusCode = busy ? 429 : 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'choices': [{'message': {'content': jsonEncode({'picks': picks})}}]}));
      await req.response.close();
    });
    // No provider: says so.
    await scrollTo(tester, find.byKey(const Key('ai-picks-card')));
    await tester.tap(find.descendant(of: find.byKey(const Key('ai-picks-card')), matching: find.text('Turn On')));
    await pump(tester);
    expect(find.byKey(const Key('ai-picks-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ai-picks-turn-on')));
    await until(tester, find.byKey(const Key('ai-picks-problem')));
    expect(find.text('AI isn’t set up yet'), findsOneWidget);
    // A provider that's busy: the plain sentence and Try Again.
    await setAppPref(key: 'ai.providers', value: jsonEncode({'ollama': '127.0.0.1:${server.port}'}));
    await setAppPref(key: 'ai.provider', value: 'ollama');
    await setAppPref(key: 'ai.model.ollama', value: 'tiny');
    expect(requests, 0, reason: 'nothing is sent before a provider is set');
    await tester.tap(find.descendant(of: find.byKey(const Key('ai-picks-problem')), matching: find.text('Add Key')));
    await pump(tester);
    expect(find.byKey(const Key('ai-providers')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await until(tester, find.byKey(const Key('ai-picks-error')));
    expect(find.text('The AI is busy right now. Try again in a minute.'), findsOneWidget);
    // Answers: the row of picks, chosen only from what For You found.
    busy = false;
    await tester.tap(find.descendant(of: find.byKey(const Key('ai-picks-error')), matching: find.text('Try Again')));
    await until(tester, find.byKey(const Key('row-ai')));
    expect(asked, contains('Reader profile'));
    expect(asked, contains('Shadow Slave'));
    expect(appPref(key: 'foryou.cache'), contains('Because you read Shadow Slave'));
    await setAppPref(key: 'ai.picks', value: 'off');
    await setAppPref(key: 'ai.providers', value: '{}');
    await server.close(force: true);
    await pump(tester);

    // 5.13 a genre from every source, with Filters (5.13b).
    final row = find.byKey(const Key('row-top-genre'));
    await tester.dragUntilVisible(row, find.byType(Scrollable).first, const Offset(0, 300));
    await pump(tester);
    await tester.tap(find.descendant(of: row, matching: find.textContaining('See All')));
    await pump(tester);
    await until(tester, find.byKey(const Key('genre-filters')), seconds: 60);
  });

  testWidgets('Novel links: a source opens the novel, an unknown site says so (5.60, 5.61)', (tester) async {
    await tester.pumpWidget(app(const Scaffold(body: SizedBox())));
    final context = tester.element(find.byType(SizedBox));

    openLink(context, 'https://example.org/novel/nothing-here');
    await until(tester, find.byKey(const Key('link-no-source')));
    Navigator.of(tester.element(find.byKey(const Key('link-no-source')))).pop();
    await pump(tester, 400);

    openLink(context, 'https://freewebnovel.com/novel/shadow-slave');
    await until(tester, find.byType(NovelPage), seconds: 60);
    expect(find.text('Shadow Slave'), findsWidgets);
  });
}
