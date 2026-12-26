import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;

import 'package:booktale/features/ai/ai.dart';
import 'package:booktale/features/browse/novel_page.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

/// Novel page extras: rating (2.15), title/author hold (2.6, 2.7), Cover Viewer (2.8), Export as EPUB (2.48, 2.49),
/// AI Off (2.1b) and the AI screens (2.27–2.41). The novel page part loads a site live.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Golpo.animate = false; // the screens below settle; Golpo's idle loop never would
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-extras')).path);
    await addSites([siteA.id]);
  });

  /// --dart-define=SHOTS=true holds each screen so `adb exec-out screencap` can catch it.
  Future<void> shot() => Future<void>.delayed(Duration(seconds: const bool.fromEnvironment('SHOTS') ? 4 : 0));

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

  final url = siteA.novel;

  testWidgets('Novel page: rating, hold menus, cover, export, AI off and on', (tester) async {
    final source = (await sourcesList()).firstWhere((s) => s.id == siteA.id);
    final info = await sourceNovel(sourceId: source.id, url: url);
    expect(info.rating, isNotNull, reason: 'the site shows a score');
    // Two chapters on the phone, for Export.
    final chapters = await bookChapters(bookId: info.bookId);
    for (final c in chapters.take(2)) {
      await chapterBlocks(chapterId: c.id);
    }

    Future<void> open() async {
      await tester.pumpWidget(app(NovelPage(source: source, url: url, title: info.title)));
      await until(tester, find.byKey(const Key('novel-rating')));
      await pump(tester);
    }

    await open();
    // 2.1b: every helper off → no ✦.
    expect(find.byKey(const Key('novel-ai')), findsNothing);
    // Tracking sits under the source, "Track" until a tracker is linked.
    expect(find.descendant(of: find.byKey(const Key('novel-tracking')), matching: find.text('Track')), findsOneWidget);
    await shot();

    // 2.15
    await tester.tap(find.byKey(const Key('novel-rating')));
    await pump(tester);
    expect(find.byKey(const Key('ratings')), findsOneWidget);
    expect(find.text('out of 5'), findsOneWidget);
    expect(find.textContaining('ratings on ${siteA.name}'), findsOneWidget);
    await shot();
    Navigator.of(tester.element(find.byKey(const Key('ratings')))).pop();
    await pump(tester, 400);

    // 2.6
    await tester.longPress(find.byKey(const Key('novel-title')));
    await pump(tester);
    expect(find.byKey(const Key('title-copy')), findsOneWidget);
    expect(find.byKey(const Key('title-search')), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('title-copy')));
    await pump(tester);
    expect(find.text('Copied Title'), findsOneWidget);
    expect((await Clipboard.getData('text/plain'))?.text, info.title);

    // 2.7
    await tester.longPress(find.byKey(const Key('novel-author')));
    await pump(tester);
    expect(find.text('Copy Authors'), findsOneWidget);
    expect(find.byKey(const Key('author-more')), findsOneWidget);
    expect(find.text('Search Authors'), findsOneWidget);
    await shot();
    await tester.tapAt(const Offset(20, 700));
    await pump(tester, 400);

    // 2.8
    await tester.tap(find.byKey(const Key('novel-cover')));
    await pump(tester, 400);
    expect(find.byKey(const Key('cover-viewer')), findsOneWidget);
    expect(find.text('Save Image'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('cover-close')));
    await pump(tester, 400);

    // 2.19 → 2.48 → 2.49
    await tester.tap(find.byKey(const Key('novel-more')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('novel-menu-export')));
    await pump(tester);
    expect(find.byKey(const Key('export-epub')), findsOneWidget);
    expect(find.text('2 chapters'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('export-go')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await tester.pump();
    expect(find.textContaining('· 2 chapters'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    await shot();

    // AI on: ✦ opens the sheet; with no provider every action ends at "isn't set up yet" (2.33 → 2.35, 2.30 → 2.37).
    for (final h in aiHelpers) {
      await setAppPref(key: 'ai.$h', value: 'on');
    }
    await open();
    await tester.tap(find.byKey(const Key('novel-ai')));
    await pump(tester);
    expect(find.byKey(const Key('ai-recap-nothing')), findsOneWidget, reason: 'nothing read yet');
    await shot();
    await tester.tap(find.byKey(const Key('segment-characters')));
    await pump(tester);
    expect(find.byKey(const Key('ai-characters-none')), findsOneWidget);
    await tester.tap(find.byKey(const Key('segment-images')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('ai-create-image')));
    await pump(tester, 400);
    expect(find.byKey(const Key('ai-create')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ai-create-go')));
    await pump(tester);
    expect(find.byKey(const Key('ai-image-making')), findsNothing, reason: 'no description: nothing is sent');
    await shot();
    Navigator.of(tester.element(find.byKey(const Key('ai-create')))).pop();
    await pump(tester, 400);

    // Building for real against a stand-in provider (ollama on 127.0.0.1): two chapters read, a third not.
    await setChaptersRead(chapterIds: Int64List.fromList([chapters[0].id, chapters[1].id]), read: true);
    final asked = <String>[];
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      asked.add(body);
      final answer = body.contains('story so far')
          ? {
              'paragraphs': ['Sunny survived the First Nightmare.', 'He came back to the waking world.'],
            }
          : {
              'chapters': [
                {'chapter': 1, 'summary': 'Sunny is chosen by the Nightmare Spell.'},
                {'chapter': 2, 'summary': 'Sunny wakes up as a slave.'},
              ],
              'entries': [
                {
                  'name': 'Sunny',
                  'kind': 'person',
                  'role': 'Main character',
                  'aka': ['Sunless'],
                  'about': 'A boy from the outskirts.',
                  'chapters': [1, 2, 9],
                },
                {
                  'name': 'The Forgotten Shore',
                  'kind': 'place',
                  'role': 'A Nightmare realm',
                  'chapters': [2],
                },
              ],
            };
      req.response
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'choices': [
              {
                'message': {'content': jsonEncode(answer)},
              },
            ],
          }),
        );
      await req.response.close();
    });
    await setAppPref(key: 'ai.providers', value: jsonEncode({'ollama': '127.0.0.1:${server.port}'}));
    await setAppPref(key: 'ai.provider', value: 'ollama');
    await setAppPref(key: 'ai.model.ollama', value: 'tiny');
    // Two chapters read: too few for a useful Who's Who (5 needed), and nothing is sent.
    await tester.pumpWidget(app(WhosWhoPage(title: info.title, chaptersRead: 0, data: AiBook.of(info.bookId))));
    await pump(tester);
    expect(find.byKey(const Key('whos-who-locked')), findsOneWidget);
    expect(find.textContaining('Read 3 more chapters first'), findsOneWidget);
    expect(find.byKey(const Key('whos-who-build')), findsNothing);
    expect(asked, isEmpty);
    await shot();
    await setChaptersRead(chapterIds: Int64List.fromList([for (final c in chapters.take(5)) c.id]), read: true);
    await tester.pumpWidget(app(WhosWhoPage(title: info.title, chaptersRead: 0, data: AiBook.of(info.bookId))));
    await pump(tester);
    expect(find.text('Build from 5 Chapters'), findsOneWidget);
    await tester.tap(find.byKey(const Key('whos-who-build')));
    await until(tester, find.byKey(const Key('ai-entry-Sunny')), seconds: 60);
    expect(find.text('All · 2'), findsOneWidget);
    expect(asked.length, 2, reason: 'one batch, one story so far');
    expect(asked.first, contains('=== Chapter 5 ==='));
    expect(asked.first, isNot(contains('=== Chapter 6 ===')), reason: 'nothing past what was read');
    await shot();
    // Edit + Keep My Changes survives the next build.
    await tester.tap(find.byKey(const Key('ai-entry-Sunny')));
    await pump(tester, 400);
    // Graph links: chapter 9 was never sent, so it isn't linked; "Appears with" comes from the shared chapter 2.
    expect(find.text('Appears in 1–2 · last seen in Chapter 2'), findsOneWidget);
    expect(find.text('Appears with'), findsOneWidget);
    expect(find.text('1 chapter together'), findsOneWidget);
    await shot();
    await tester.tap(find.text('Edit'));
    await pump(tester, 400);
    await tester.enterText(find.byKey(const Key('ai-edit-name')), 'Sunny (mine)');
    await tester.tap(find.text('Keep My Changes'));
    await tester.tap(find.byKey(const Key('ai-edit-done')));
    await pump(tester, 400);
    final kept = AiBook.of(info.bookId).whosWho!.firstWhere((e) => e.keep);
    expect(kept.name, 'Sunny (mine)');
    // The recap is ready now.
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Center(
            child: GestureDetector(
              key: const Key('open'),
              onTap: () => showAiSheet(
                context,
                bookId: info.bookId,
                title: info.title,
                chaptersRead: 0,
                data: AiBook.of(info.bookId),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('open')));
    await pump(tester);
    expect(find.text('The story so far'), findsOneWidget);
    expect(find.text('Chapters 1–5 · No spoilers'), findsOneWidget);
    expect(find.text('Sunny survived the First Nightmare.'), findsOneWidget);
    await shot();
    await server.close(force: true);
    await setAppPref(key: 'ai.providers', value: '');
    for (final h in aiHelpers) {
      await setAppPref(key: 'ai.$h', value: 'off');
    }
  });

  testWidgets('AI screens with content: recap, characters, Who’s Who, edit (Figma 2.27–2.32, 2.41)', (tester) async {
    for (final h in aiHelpers) {
      await setAppPref(key: 'ai.$h', value: 'on');
    }
    final cale = AiEntry(
      name: 'Cale Henituse',
      role: 'Main character',
      aka: ['Trash of the Count’s family', 'Young Master Cale'],
      about: 'Woke up as the novel’s throwaway villain and wants a quiet life.',
      relations: [('Deruth Henituse', 'Father'), ('Choi Han', 'Sworn ally')],
    );
    final data = AiBook(
      recapUpto: 507,
      recap: ['Cale has spent the last arc in the Northern Alliance.', 'Most recently, Cale came home.'],
      lastChapter: 'His father asked to speak with him alone.',
      whosWho: [
        cale,
        AiEntry(name: 'Choi Han', role: 'Swordsman from the Forest of Darkness'),
        AiEntry(name: 'Henituse Territory', role: 'Cale’s home', kind: AiKind.place),
      ],
    );
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Center(
            child: GestureDetector(
              key: const Key('open'),
              onTap: () => showAiSheet(
                context,
                bookId: 1,
                title: 'Trash of the Count’s Family',
                chaptersRead: 507,
                data: data,
                continueLabel: 'Continue Chapter 508',
                onContinue: () {},
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('open')));
    await pump(tester);
    expect(find.text('The story so far'), findsOneWidget);
    expect(find.text('Chapters 1–507 · No spoilers'), findsOneWidget);
    expect(find.text('Continue Chapter 508'), findsOneWidget);
    await shot();

    await tester.tap(find.byKey(const Key('segment-characters')));
    await pump(tester);
    expect(find.byKey(const Key('ai-entry-Choi Han')), findsOneWidget);
    expect(find.byKey(const Key('ai-entry-Henituse Territory')), findsNothing, reason: 'People first');
    expect(find.text('See all 3 in Who’s Who'), findsOneWidget);
    await shot();

    // 2.32 → 2.41
    await tester.tap(find.byKey(const Key('ai-entry-Cale Henituse')));
    await pump(tester, 400);
    expect(find.byKey(const Key('ai-character')), findsOneWidget);
    expect(find.text('Only what you know by Chapter 507'), findsOneWidget);
    await shot();
    await tester.tap(find.text('Edit'));
    await pump(tester, 400);
    expect(find.byKey(const Key('ai-edit')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('ai-edit-name')), 'Cale');
    await tester.tap(find.text('Keep My Changes'));
    await pump(tester);
    await shot();
    await tester.tap(find.byKey(const Key('ai-edit-done')));
    await pump(tester, 400);
    expect((cale.name, cale.keep), ('Cale', true));
    Navigator.of(tester.element(find.byKey(const Key('ai-character')))).pop();
    await pump(tester, 400);

    // 2.31 Who's Who from See all
    await tester.ensureVisible(find.byKey(const Key('ai-see-all')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('ai-see-all')));
    await pump(tester, 400);
    expect(find.byKey(const Key('whos-who')), findsOneWidget);
    expect(find.text('All · 3'), findsOneWidget);
    await tester.tap(find.text('Places · 1'));
    await pump(tester);
    expect(find.byKey(const Key('ai-entry-Henituse Territory')), findsOneWidget);
    expect(find.byKey(const Key('ai-entry-Choi Han')), findsNothing);
    await shot();

    // 2.33 → 2.35
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Center(
            child: GestureDetector(
              key: const Key('open'),
              onTap: () => showAiSheet(context, bookId: 1, title: 'Trash', chaptersRead: 507, data: AiBook()),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('open')));
    await pump(tester);
    expect(find.text('Catch up on 507 chapters?'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('ai-prepare')));
    await pump(tester);
    expect(find.byKey(const Key('ai-unavailable')), findsOneWidget);
    await shot();

    // 2.39 → 2.35, and 2.40
    await tester.pumpWidget(app(WhosWhoPage(title: 'Trash', chaptersRead: 507, data: AiBook())));
    await pump(tester);
    expect(find.text('Build from 507 Chapters'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('whos-who-build')));
    await pump(tester);
    expect(find.byKey(const Key('ai-unavailable')), findsOneWidget);
    await tester.pumpWidget(
      app(
        Material(
          child: Center(
            child: AiProgress(
              title: 'Building Who’s Who',
              body: '',
              job: const AiJob(done: 203, total: 507, found: 38),
              onStop: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('203 of 507 chapters'), findsOneWidget);
    expect(find.text('38 names so far'), findsOneWidget);
    await shot();

    // 7.60 switches
    await tester.pumpWidget(app(const AiHelpersPage()));
    await pump(tester);
    await tester.tap(find.byKey(const Key('ai-helper-images')));
    await pump(tester);
    expect(aiHelperOn('images'), isFalse);
    expect(aiHelperOn('recap'), isTrue);
    for (final h in aiHelpers) {
      await setAppPref(key: 'ai.$h', value: 'off');
    }
    expect(aiOn, isFalse);
  });
}
