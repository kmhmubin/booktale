import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/browse/move_options.dart';
import 'package:booktale/features/browse/novel_page.dart';
import 'package:booktale/features/more/settings_extras.dart' show TrackingPage;
import 'package:booktale/features/trackers/trackers.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/api/trackers.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

/// Tracking: Settings (7.55, 7.57, 7.58), the novel's chips and sheet (2.24, 2.24d, 2.24g, 2.24k), the toast
/// (3.57) with Undo, and Move Options' Tracking row (1.45b). No real sign-in: links are put in directly.
/// The novel page loads a site live.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-track')).path);
    await addSites([siteA.id]);
  });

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

  TrackerEntry entry(String service, double chapter, {bool private = false}) => TrackerEntry(
    service: service,
    remoteId: '1',
    title: 'Shadow Slave',
    url: '',
    status: 'reading',
    chapter: chapter,
    total: 2000,
    score: 80,
    started: '2026-01-03',
    finished: '',
    private: private,
    pending: false,
    problem: '',
  );

  testWidgets('Tracking: settings, chips, sheet, toast, move options', (tester) async {
    // The phone keeps its data between runs (adb install -r): put the real sign-ins back afterwards.
    final saved = {
      for (final k in ['tracker.anilist', 'tracker.mangabaka']) k: appPref(key: k) ?? '',
    };
    addTearDown(() async {
      for (final e in saved.entries) {
        await setAppPref(key: e.key, value: e.value);
      }
    });
    // 7.57 connected, 7.58 expired.
    await setAppPref(key: 'tracker.anilist', value: jsonEncode({'id': '5', 'name': 'reader_cat', 'scale': '10.5'}));
    await setAppPref(
      key: 'tracker.mangabaka',
      value: jsonEncode({'id': '6', 'name': 'reader_cat', 'scale': '100', 'expired': true}),
    );
    await tester.pumpWidget(app(const TrackingPage()));
    await pump(tester);
    for (final t in trackers) {
      expect(find.byKey(Key('tracker-${t.id}')), findsOneWidget);
    }
    expect(find.text('Connected as reader_cat'), findsOneWidget);
    expect(find.text('Sign-in expired'), findsOneWidget);
    expect(find.text('Reconnect'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('tracker-hardcover')));
    await pump(tester);
    expect(find.text('Connect Hardcover'), findsOneWidget);
    await shot();

    // A novel linked on two services.
    final source = (await sourcesList()).firstWhere((s) => s.id == siteA.id);
    final url = siteA.novel;
    final info = await sourceNovel(sourceId: source.id, url: url);
    final book = info.bookId;
    final before = await trackedServices(bookId: book);
    addTearDown(() async {
      for (final s in ['anilist', 'mangabaka']) {
        if (!before.contains(s)) await trackerUnlink(bookId: book, service: s, remote: false);
      }
    });
    await trackerRestore(bookId: book, entry: entry('anilist', 20), remoteId: '1');
    await trackerRestore(bookId: book, entry: entry('mangabaka', 20, private: true), remoteId: '1');
    expect(await trackedServices(bookId: book), ['anilist', 'mangabaka']);

    await tester.pumpWidget(app(NovelPage(source: source, url: url, title: info.title)));
    await until(tester, find.byKey(const Key('novel-tracking')));
    await pump(tester);
    await shot();

    // 2.24
    await tester.tap(find.byKey(const Key('novel-tracking')));
    await until(tester, find.byKey(const Key('tracker-card-anilist')));
    await pump(tester, 600);
    expect(find.byKey(const Key('tracker-card-mangabaka')), findsOneWidget);
    expect(find.byKey(const Key('tracker-private-mangabaka')), findsOneWidget);
    expect(find.text('20 / 2,000'), findsWidgets);
    expect(find.text('8 /10'), findsWidgets, reason: '80/100 on a 10-with-halves scale');
    // Same title as the novel: not repeated under the service name.
    expect(
      find.descendant(of: find.byKey(const Key('tracker-card-anilist')), matching: find.text('Shadow Slave')),
      findsNothing,
    );
    expect(find.text('Started 3 Jan 2026'), findsWidgets);
    expect(find.text('Add'), findsOneWidget);
    expect(find.text('Add Tracking'), findsNothing);
    expect(find.byKey(const Key('tracker-add-myanimelist')), findsOneWidget);
    await shot();

    // 2.24d: chapter up by one, kept here and queued.
    await tester.tap(find.byKey(const Key('tracker-chapter-anilist')));
    await pump(tester, 400);
    await tester.tap(find.bySemanticsLabel('More').last);
    await pump(tester);
    expect(find.text('21'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('tracker-chapter-done')));
    await until(tester, find.text('21 / 2,000'));
    final a = (await bookTrackers(bookId: book)).firstWhere((e) => e.service == 'anilist');
    expect((a.chapter, a.pending), (21.0, true));

    // 2.24e: one value, a word and a slider instead of a grid of numbers.
    await tester.tap(find.byKey(const Key('tracker-score-anilist')));
    await pump(tester, 400);
    expect(find.text('Very Good'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tracker-score-more')));
    await pump(tester);
    expect(find.text('Great'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('tracker-score-done')));
    await pump(tester, 400);
    expect((await bookTrackers(bookId: book)).firstWhere((e) => e.service == 'anilist').score, 85.0);

    // 2.24g → 2.24k: Stop Tracking, then Undo.
    await tester.tap(find.byKey(const Key('tracker-more-mangabaka')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('tracker-menu-stop')));
    await pump(tester);
    expect(find.text('Stop Tracking?'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('tracker-stop')));
    await until(tester, find.text('Stopped Tracking'));
    expect(await trackedServices(bookId: book), ['anilist']);
    await shot();
    await tester.tap(find.text('Undo'));
    await pump(tester, 400);
    expect(await trackedServices(bookId: book), ['anilist', 'mangabaka']);
    Navigator.of(tester.element(find.byKey(const Key('tracking-sheet')))).pop();
    await pump(tester, 400);

    // 3.57: a chapter read moves the links that are behind, with Undo.
    await Trackers.chapterRead(tester.element(find.byKey(const Key('novel-tracking'))), book, 30);
    await pump(tester);
    expect(find.text('Updated to chapter 30'), findsOneWidget);
    await shot();
    var all = await bookTrackers(bookId: book);
    expect(all.map((e) => e.chapter), [30.0, 30.0]);
    await tester.tap(find.text('Undo'));
    await pump(tester, 400);
    all = await bookTrackers(bookId: book);
    expect(all.map((e) => e.chapter), [21.0, 20.0]);

    // 1.45b
    await tester.pumpWidget(app(const MoveOptionsPage(sources: [])));
    await pump(tester);
    expect(find.text('Tracking'), findsOneWidget);
    expect(MoveOptions.load().choices.tracking, isTrue);
    await shot();
  });
}
