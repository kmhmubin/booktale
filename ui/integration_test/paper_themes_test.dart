import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show FrameTiming;

import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/features/reader/appearance.dart';
import 'package:booktale/features/reader/marks.dart' show MarkedParagraph;
import 'package:booktale/features/reader/paper_page.dart';
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/components.dart' show wideTablet;
import 'package:booktale/theme/golpo.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Paper themes: gradient, grain, drop cap; on a landscape tablet two pages as an open book.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const themes = ['parchment', 'aged-gold', 'clean', 'midnight'];
  late final int book;
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-paper')).path);
    if ((await libraryBooks(hidden: false)).isNotEmpty) throw StateError('not the empty test library');
    for (final k in ['reader.pagesCoach', 'reader.pinchCoach']) {
      await setAppPref(key: k, value: '1');
    }
    await setAppPref(key: 'whats-new-seen', value: appVersion);
    final text = StringBuffer();
    for (var c = 1; c <= 2; c++) {
      text.write('Chapter $c: The Bell\n\n');
      for (var i = 0; i < 40; i++) {
        text.write('The bell rang over the wet roofs, and nobody in the square looked up to see who had pulled the '
            'rope. A lamp went out, and somewhere behind the market a door closed for the $i-th time.\n\n');
      }
    }
    book = await importBook(fileName: 'The Bell Tower.txt', bytes: Uint8List.fromList(utf8.encode(text.toString())));
  });

  Future<void> shot(String name) async {
    // ignore: avoid_print
    print('SHOT $name');
    await Future<void>.delayed(const Duration(seconds: 5));
  }

  Future<void> open(WidgetTester tester, String theme, {required bool paged}) async {
    final view = tester.view.physicalSize / tester.view.devicePixelRatio;
    final tablet = view.shortestSide >= 600; // a phone's pages stay upright
    await setReaderSettings(
      settings: (await readerSettings()).copy(theme: theme, paged: paged, pageTurn: 'curl', orientation: paged && tablet ? 'landscape' : 'auto'),
    );
    final first = (await bookChapters(bookId: book)).first;
    await saveReadingPosition(bookId: book, chapterId: first.id, paragraphIndex: 0, charOffset: 0, fraction: 0);
    await tester.pumpWidget(BooktaleApp(key: UniqueKey()));
    for (var i = 0; i < 40 && find.text('The Bell Tower').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('The Bell Tower').last);
    await tester.pumpAndSettle();
    for (var i = 0; i < 40 && (grain.value == null || find.byType(MarkedParagraph).evaluate().isEmpty); i++) {
      await tester.pump(const Duration(milliseconds: 250)); // grain, and the turn to landscape
    }
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  /// The first paragraph starts with one big letter and still holds exactly its own text.
  void cap(WidgetTester tester, Color colour) {
    final para = find.byWidgetPredicate((w) => w is MarkedParagraph && w.cap != null);
    expect(para, findsOneWidget);
    final w = tester.widget<MarkedParagraph>(para);
    final rich = tester.widget<RichText>(find.descendant(of: para, matching: find.byType(RichText)).first);
    expect(rich.text.toPlainText(), w.text);
    final found = <InlineSpan>[];
    rich.text.visitChildren((s) {
      if (s is TextSpan && s.text != null) found.add(s);
      return true;
    });
    expect((found.first as TextSpan).text, 'T');
    expect(found.first.style!.color, colour);
  }

  test('drop caps only on capitals', () {
    expect([for (final t in ['The', '“No', 'no', '鐘が', '', '3 men']) capLength(t)], [1, 2, 0, 0, 0, 0]);
  });

  test('new themes stay readable', () {
    for (final l in ReaderLook.builtIn.where((l) => l.paper != null)) {
      for (final page in [l.paper!.inner, l.bg, l.paper!.outer]) {
        expect(contrast(l.fg, page), greaterThan(7), reason: l.name);
        expect(contrast(l.paper!.sub, page), greaterThan(3), reason: '${l.name} small text');
      }
    }
  });

  for (final id in themes) {
    testWidgets('$id: scroll and pages', (tester) async {
      final look = ReaderLook.all.firstWhere((l) => l.id == id);
      await open(tester, id, paged: false);
      expect((await readerSettings()).theme, id, reason: 'saved, not reset to Paper');
      cap(tester, look.paper!.cap);
      await shot('pt-$id-scroll');
      await open(tester, id, paged: true);
      cap(tester, look.paper!.cap);
      final spread = wideTablet(tester.element(find.byType(MarkedParagraph).first));
      expect(find.byKey(const Key('page-number-left')), spread ? findsOneWidget : findsNothing);
      await shot('pt-$id-pages');
      final size = tester.getSize(find.byType(BooktaleApp));
      final g = await tester.startGesture(Offset(size.width * 0.95, size.height * 0.8));
      for (var i = 0; i < 12; i++) {
        await g.moveBy(Offset(-size.width * 0.04, -4));
        await tester.pump(const Duration(milliseconds: 16));
      }
      if (id == 'parchment' || id == 'midnight') await shot('pt-$id-curl');
      await g.up();
      await tester.pumpAndSettle();
      expect(find.text(spread ? '– 3 –' : 'CHAPTER 1'), spread ? findsOneWidget : findsNothing, reason: 'turned');
      if (id == 'parchment') {
        await shot('pt-$id-next');
        await tester.tapAt(size.center(Offset.zero));
        await tester.pumpAndSettle();
        await shot('pt-$id-controls');
        await tester.tap(find.byKey(const Key('reader-more')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('menu-themes')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('theme-midnight')), findsOneWidget);
        await shot('pt-$id-picker');
      }
    });
  }

  testWidgets('scrolling stays smooth on paper', (tester) async {
    for (final id in ['paper', 'parchment']) {
      await open(tester, id, paged: false);
      final frames = <FrameTiming>[];
      void add(List<FrameTiming> t) => frames.addAll(t);
      SchedulerBinding.instance.addTimingsCallback(add);
      for (var i = 0; i < 4; i++) {
        await tester.fling(find.byType(Scrollable).first, Offset(0, i.isEven ? -500 : 500), 2500);
        await tester.pumpAndSettle();
      }
      await Future<void>.delayed(const Duration(seconds: 2));
      SchedulerBinding.instance.removeTimingsCallback(add);
      final r = [for (final f in frames) f.rasterDuration.inMicroseconds]..sort();
      final b = [for (final f in frames) f.buildDuration.inMicroseconds]..sort();
      // ignore: avoid_print
      print('PERF $id frames ${r.length} raster p50 ${r[r.length ~/ 2]} p90 ${r[r.length * 9 ~/ 10]} '
          'build p50 ${b[b.length ~/ 2]} p90 ${b[b.length * 9 ~/ 10]} us');
    }
  });
}
