// Bookshelf layout: shelves always fit, titles fit their spine, the ribbon tells the truth, taps and slides turn books.
import 'dart:typed_data';

import 'package:booktale/features/library/bookshelf.dart';
import 'package:booktale/features/library/spines.dart';
import 'package:booktale/src/rust/api/library.dart' show BookItem;
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

BookItem book(int id, {String? title, int chapters = 100, int? at, int? unread, String? cover}) => BookItem(
  id: id,
  title: title ?? 'Book Number $id',
  totalChapters: chapters,
  currentChapterIndex: at,
  coverPath: cover,
  addedAt: 0,
  latestChapterAt: 0,
  unread: unread ?? chapters - (at ?? 0),
  downloaded: true,
  pdf: false,
  pdfAsText: false,
);

void main() {
  test('every shelf fits whichever book is turned, and keeps the order', () {
    final books = [for (var i = 0; i < 10000; i++) book(i, chapters: i * 37 % 3000 + 1)];
    for (final width in [288.0, 328.0, 1100.0]) {
      final watch = Stopwatch()..start();
      final rows = packShelves(books, width);
      expect(watch.elapsedMilliseconds, lessThan(1500));
      expect([for (final r in rows) ...r].map((b) => b.id), books.map((b) => b.id));
      for (final r in rows) {
        final shapes = [for (final b in r) SpineShape.of(b)];
        final still = shapes.fold(0.0, (a, s) => a + s.w) + 3 * (r.length - 1);
        for (final s in shapes) {
          expect(still - s.w + facingWidth(s), lessThanOrEqualTo(width));
        }
      }
    }
  });

  test('titles fit their spine', () {
    double width(String s) => s.length * 0.5; // each letter half as wide as it is tall
    for (final t in [
      'Moonwell',
      'The Lantern Cartographer',
      'I Reincarnated as the Villainess’s Third Gardener and Now the Whole Empire Wants My Cabbages',
      'Donaudampfschifffahrtsgesellschaftskapitänsmütze',
      '转生成为反派千金的园丁之后整个帝国都想要我的卷心菜',
      'A Donaudampfschifffahrtsgesellschaftskapitänsmütze B',
      '',
    ]) {
      final fit = fitTitle(t, width, room: 120, across: 27);
      expect(fit.size, inInclusiveRange(9, 20), reason: t);
      expect(fit.lines.length * fit.size * 1.03, lessThanOrEqualTo(27.01), reason: t);
      for (final l in fit.lines) {
        expect(width(l) * fit.size, lessThanOrEqualTo(120.01), reason: '$t: $l');
      }
    }
    expect(fitTitle('Moonwell', width, room: 120, across: 27).lines, ['Moonwell']);
    expect(fitTitle('The Lantern Cartographer', width, room: 120, across: 27).lines.length, 2);
  });

  test('the ribbon is the share read', () {
    expect(shareRead(book(1)), 0);
    expect(shareRead(book(1, at: 0)), 0.01, reason: 'started');
    expect(shareRead(book(1, at: 50)), 0.5);
    expect(shareRead(book(1, at: 99, unread: 1)), 0.99);
    expect(shareRead(book(1, at: 99, unread: 0)), 1);
  });

  test('spine colours follow the cover’s left edge', () {
    const w = 64, h = 96;
    final px = Uint8List(w * h * 4);
    for (var i = 0; i < w * h; i++) {
      final top = i < w * h ~/ 2;
      px.setAll(i * 4, top ? [200, 30, 30, 255] : [30, 30, 200, 255]);
    }
    final c = SpineColors.read(px, w, h);
    expect(c.edge.first.r, greaterThan(c.edge.first.b));
    expect(c.edge.last.b, greaterThan(c.edge.last.r));
    expect(SpineColors.fromJson(c.toJson())!.edge, c.edge);
    expect(SpineColors.fromJson([1, 2]), null);
  });

  testWidgets('tap turns a book, tap again opens it, sliding turns the last one', (tester) async {
    tester.view.physicalSize = const Size(780, 1400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final books = [for (var i = 0; i < 4; i++) book(i, at: i == 0 ? null : 10)];
    final opened = <int>[], held = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              Bookshelf(
                books: books,
                side: 16,
                scale: 1,
                showUnread: true,
                selected: null,
                onOpen: (b) => opened.add(b.id),
                onRead: (b) => opened.add(-b.id),
                onHold: (b, _) => held.add(b.id),
              ),
            ],
          ),
        ),
      ),
    );
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    await settle();
    expect(find.text('Book Number 0'), findsOneWidget);
    expect(find.text('Not started · 100 chapters'), findsOneWidget);
    await tester.tapAt(const Offset(262, 150)); // the last spine
    await settle();
    expect(find.text('Book Number 3'), findsOneWidget);
    expect(find.text('10% · Chapter 11 of 100 · 90 unread'), findsOneWidget);
    expect(opened, isEmpty);
    await tester.tapAt(const Offset(220, 150));
    expect(opened, [3]);
    await tester.tap(find.text('Continue'));
    expect(opened, [3, -3]);

    final finger = await tester.startGesture(const Offset(150, 150));
    for (var x = 150.0; x > 30; x -= 10) {
      await finger.moveTo(Offset(x, 150));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('Book Number 0'), findsOneWidget, reason: 'named while the finger is on it');
    await finger.up();
    await settle();
    expect(find.text('Start'), findsOneWidget);
    final hold = await tester.startGesture(const Offset(60, 150));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await hold.up();
    expect(held, [0]);
    expect(opened, [3, -3]);
    expect(tester.takeException(), null);
  });
}
