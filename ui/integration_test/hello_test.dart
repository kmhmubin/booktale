import 'dart:io';

import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/hello.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-it')).path);
  });

  testWidgets('Flutter reaches the Rust core', (tester) async {
    expect(greet(name: 'Booktale'), startsWith('Hello, Booktale! Booktale core v0.1.0'));
  });

  testWidgets('import a TXT, read, jump chapters, resume where you left off', (tester) async {
    await tester.pumpWidget(const BooktaleApp());
    await tester.pumpAndSettle();
    expect(find.text('No books yet'), findsOneWidget);

    final bytes = (await rootBundle.load('assets/spike/alice.txt')).buffer.asUint8List();
    await importBook(fileName: 'Alice_in_Wonderland.txt', bytes: bytes);
    await tester.pumpWidget(const BooktaleApp(key: Key('reload')));
    await tester.pumpAndSettle();
    expect(find.text('13 chapters'), findsOneWidget);

    // Open: first chapter.
    await tester.tap(find.text('Alice in Wonderland').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Start · 1 of 13'), findsOneWidget);

    // Contents -> Chapter III.
    await tester.tap(find.byKey(const Key('reader-contents')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CHAPTER III. A Caucus-Race and a Long Tale'));
    await tester.pumpAndSettle();
    expect(find.textContaining('4 of 13'), findsOneWidget);
    expect(find.textContaining('They were indeed a queer-looking party'), findsOneWidget);

    // Scroll back into Chapter II: the previous chapter loads above without jumping.
    await tester.fling(find.byType(Scrollable).first, const Offset(0, 600), 2000);
    await tester.pumpAndSettle();
    expect(find.textContaining('3 of 13'), findsOneWidget);

    // Close -> Library shows progress; reopen resumes in Chapter II.
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first)); // dragging hid the bars; tap shows them
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-close')));
    await tester.pumpAndSettle();
    expect(find.text('Ch 3 of 13'), findsOneWidget);

    await tester.tap(find.text('Alice in Wonderland').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('3 of 13'), findsOneWidget);
  });

  testWidgets('import an EPUB: metadata title, cover image, TOC chapter titles', (tester) async {
    final bytes = (await rootBundle.load('assets/spike/alice.epub')).buffer.asUint8List();
    await importBook(fileName: 'alice.epub', bytes: bytes);
    await tester.pumpWidget(const BooktaleApp(key: Key('epub')));
    await tester.pumpAndSettle();
    expect(find.text('Alice’s Adventures in Wonderland'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget, reason: 'EPUB cover shown, TXT book keeps its text cover');

    await tester.tap(find.text('Alice’s Adventures in Wonderland'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CHAPTER I. Down the Rabbit-Hole · 1 of 12'), findsOneWidget);
    expect(find.textContaining('Alice was beginning to get very tired'), findsOneWidget);
  });

  testWidgets('shelves and the Hidden Shelf', (tester) async {
    const txt = 'Alice in Wonderland', epub = 'Alice’s Adventures in Wonderland';
    Future<void> pump() => tester.pumpAndSettle();
    // Real-time hold: on a device, pump(duration) doesn't wait, so tester.longPress can lift
    // the finger before the 500 ms long-press timer fires.
    Future<void> hold(Finder f) async {
      final g = await tester.startGesture(tester.getCenter(f));
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await tester.pump();
      await g.up();
      await pump();
    }

    Future<void> holdBook(String title) => hold(find.text(title).last);

    await tester.pumpWidget(const BooktaleApp(key: Key('shelves')));
    await pump();

    // New Shelf, then a duplicate name is refused with Rust's message.
    for (final name in ['Favourites', 'favourites']) {
      await tester.tap(find.byKey(const Key('library-more')));
      await pump();
      await tester.tap(find.text('New Shelf'));
      await pump();
      await tester.enterText(find.byKey(const Key('shelf-name')), name);
      await tester.tap(find.byKey(const Key('shelf-name-save')));
      await pump();
    }
    expect(find.text('You already have a shelf named “favourites”.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await pump();
    expect(find.widgetWithText(ChoiceChip, 'Favourites'), findsOneWidget);

    // Move the TXT book to the shelf; the chip narrows the grid.
    await holdBook(txt);
    await tester.tap(find.text('Move to Shelf'));
    await pump();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Favourites'));
    await tester.tap(find.byKey(const Key('move-to-shelf-done')));
    await pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Favourites'));
    await pump();
    expect(find.text(txt), findsWidgets);
    expect(find.text(epub), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await pump();

    // Hide the EPUB with Undo, then hide it for real: gone from All, only on the Hidden Shelf.
    Future<void> hideEpub() async {
      await holdBook(epub);
      await tester.tap(find.text('Move to Hidden Shelf'));
      await pump();
      expect(find.text('Moved to Hidden Shelf'), findsOneWidget);
      expect(find.text(epub), findsNothing);
    }

    await hideEpub();
    await tester.tap(find.text('Undo'));
    await pump();
    expect(find.text(epub), findsOneWidget);
    // Test-runner quirk: after an Undo toast, synthetic holds stop registering (checked with real
    // touches on the phone via adb: they work). A fresh app widget resets the runner's gesture state.
    await tester.pumpWidget(const BooktaleApp(key: Key('shelves-2')));
    await pump();
    await hideEpub();

    await hold(find.byKey(const Key('library-title')).hitTestable().first);
    await tester.tap(find.text('Show Hidden Shelf'));
    await pump();
    expect(find.text(epub), findsOneWidget);
    expect(find.text(txt), findsNothing);
    await tester.tap(find.byKey(const Key('hide-again')));
    await pump();
    expect(find.text(epub), findsNothing);
    expect(find.text(txt), findsWidgets);
  });
}
