import 'dart:io';

import 'package:booktale/features/browse/novel_page.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/components.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

/// Range select on the novel page (Figma 2.53–2.57). Loads a site live.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-range')).path);
    await addSites([siteA.id]);
  });

  Future<void> until(WidgetTester tester, Finder f, {int seconds = 30}) async {
    for (var i = 0; i < seconds * 4 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
    }
    expect(f, findsWidgets);
  }

  final url = siteA.novel;

  testWidgets('Range select: hold menu, checkbox drag, range bar, toast, two fingers', (tester) async {
    final source = (await sourcesList()).firstWhere((s) => s.id == siteA.id);
    final info = await sourceNovel(sourceId: source.id, url: url);
    await tester.pumpWidget(
      MaterialApp(
        theme: Paper.theme(),
        home: NovelPage(source: source, url: url, title: info.title),
      ),
    );
    await until(tester, find.byKey(const Key('chapter-0')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await tester.pumpAndSettle();

    Future<void> rowsMidScreen() async {
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('chapter-0'))), alignment: 0.15);
      await tester.pumpAndSettle();
    }

    Future<List<bool>> read(int n) async => [
      for (final c in (await bookChapters(bookId: info.bookId)).take(n)) c.isRead,
    ];

    await tester.tap(find.byKey(const Key('chapter-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chapters-select')));
    await tester.pumpAndSettle();
    await rowsMidScreen();

    // 2.57: tap row 1, hold row 5 › Select Up to Here.
    await tester.tap(find.byKey(const Key('chapter-0')));
    await tester.pump();
    expect(find.byKey(const Key('select-read')), findsOneWidget, reason: 'one chapter: the plain select bar');
    await tester.longPress(find.byKey(const Key('chapter-4')));
    await tester.pumpAndSettle();
    expect(find.text('Selects 1–5'), findsOneWidget);
    expect(find.byKey(const Key('select-all-below')), findsOneWidget);
    expect(find.byKey(const Key('select-all-unread')), findsOneWidget);
    await tester.tap(find.byKey(const Key('select-up-to-here')));
    await tester.pumpAndSettle();
    expect(find.text('5 Selected'), findsOneWidget);

    // 2.55: two or more → the range bar, Mark as Read first.
    expect(find.text('Chapters 1–5 · 5 selected'), findsOneWidget);
    expect(find.byKey(const Key('range-pill-read')), findsOneWidget);
    expect(find.byKey(const Key('select-read')), findsNothing);

    // 2.54: drag down the checkbox column from row 6 to row 9, with the count bubble while dragging.
    final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('check-5'))));
    await g.moveBy(const Offset(0, 20));
    await tester.pump();
    await g.moveBy(const Offset(0, 160));
    await tester.pump();
    expect(find.byKey(const Key('range-bubble')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('range-bubble')), matching: find.text('4 chapters')),
      findsOneWidget,
    );
    expect(find.descendant(of: find.byKey(const Key('range-bubble')), matching: find.text('6–9')), findsOneWidget);
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('range-bubble')), findsNothing);
    expect(find.text('Chapters 1–9 · 9 selected'), findsOneWidget);
    // A gap breaks the run: the label drops the span. (Not row 5: the harness never lifts the finger that
    // long-pressed it, so that row's tap stays busy.)
    await tester.tap(find.byKey(const Key('chapter-2')));
    await tester.pump();
    expect(find.text('8 selected'), findsOneWidget);
    await tester.tap(find.byKey(const Key('chapter-2')));
    await tester.pump();

    // 2.56: Mark as Read → one toast, Undo takes it back.
    await tester.tap(find.byKey(const Key('range-pill-read')));
    await until(tester, find.byKey(const Key('range-toast')));
    expect(find.text('9 marked as read'), findsOneWidget);
    expect(await read(10), [...List.filled(9, true), false]);
    await tester.tap(find.text('Undo'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 800)));
    await tester.pumpAndSettle();
    expect(await read(10), List.filled(10, false));

    // 2.53: two fingers down the list enter select mode and select the rows they pass (11–13).
    expect(find.text('Select All'), findsNothing, reason: 'the action ended select mode');
    await rowsMidScreen();
    final at = tester.getCenter(find.byKey(const Key('chapter-10')));
    final a = await tester.startGesture(at.translate(-60, 0), pointer: 21);
    final b = await tester.startGesture(at.translate(60, 0), pointer: 22);
    for (var i = 0; i < 6; i++) {
      await a.moveBy(const Offset(0, 20));
      await b.moveBy(const Offset(0, 20));
      await tester.pump();
    }
    expect(find.byKey(const Key('range-bubble')), findsOneWidget);
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(find.text('3 Selected'), findsOneWidget);
    expect(find.text('Chapters 11–13 · 3 selected'), findsOneWidget);

    // The last range action leads next time (2.55): Bookmark, then the pill is Bookmark.
    await tester.tap(find.byKey(const Key('range-bookmark')));
    await until(tester, find.text('Bookmarked'));
    Toast.hide();
    await tester.tap(find.byKey(const Key('chapter-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chapters-select')));
    await tester.pumpAndSettle();
    await rowsMidScreen();
    await tester.tap(find.byKey(const Key('chapter-0')));
    await tester.tap(find.byKey(const Key('chapter-1')));
    await tester.pump();
    expect(find.byKey(const Key('range-pill-bookmark')), findsOneWidget);
    expect(find.byKey(const Key('range-read')), findsOneWidget);
  });
}
