import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/listen/listen.dart' show listening;
import 'package:booktale/features/browse/browse.dart' show NovelCell;
import 'package:booktale/features/browse/novel_page.dart';
import 'package:booktale/features/library/library_page.dart' show LibraryPage;
import 'package:booktale/features/more/stats_page.dart' show StatsPrefsCopy;
import 'package:booktale/features/reader/appearance.dart' show ReaderSettingsCopy;
import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/downloads.dart';
import 'package:booktale/src/rust/api/hello.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/api/stats.dart';
import 'package:booktale/src/rust/api/tts.dart';
import 'package:booktale/src/rust/api/updates.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/components.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // These follow the phone layout. A desktop window is wide enough for the tablet one, where More opens pages beside
  // the list: Back then has nothing to close but the app, which ends the run.
  if (Platform.isLinux) {
    binding.platformDispatcher.implicitView!
      ..devicePixelRatio = 1
      ..physicalSize = const Size(412, 915);
  }
  // A failed test can hang the runner before it reports; print failures as they happen.
  final report = reportTestException;
  reportTestException = (details, description) {
    // ignore: avoid_print
    print('FAILED $description: ${details.exceptionAsString()}\n${details.stack.toString().split('\n').where((l) => l.contains('hello_test')).join('\n')}');
    report(details, description);
  };
  setUpAll(() async {
    Golpo.animate = false; // the screens below settle; Golpo's idle loop never would
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-it')).path);
    await addSites([siteA.id, siteB.id, siteC.id]);
    await setAppPref(key: 'whats-new-seen', value: appVersion); // its sheet would cover the first screen
    // The New Chapters ask (Figma 0.20) has its own test (onboarding_test).
    await setAppPref(key: 'ask.newChapters', value: 'done');
    await setAppPref(key: 'browse.tab', value: 'sources'); // these tests browse sources, not For You
    await setAppPref(key: 'reader.pinchCoach', value: '1'); // its hint would cover the page
    await setAppPref(key: 'novel.similar', value: 'on'); // Similar is off by default (Figma 7.45)
  });

  testWidgets('Flutter reaches the Rust core', (tester) async {
    expect(greet(name: 'Booktale'), startsWith('Hello, Booktale! Booktale core v0.1.0'));
  });

  testWidgets('import a TXT, read, jump chapters, resume where you left off', (tester) async {
    await tester.pumpWidget(const BooktaleApp());
    await tester.pumpAndSettle();
    for (var i = 0; i < 40 && find.text('Your Library Is Empty').evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250)); // the first launch after an install is slow
      await tester.pump();
    }
    expect(find.text('Your Library Is Empty'), findsOneWidget);

    final bytes = (await rootBundle.load('assets/spike/alice.txt')).buffer.asUint8List();
    await importBook(fileName: 'Alice_in_Wonderland.txt', bytes: bytes);
    await tester.pumpWidget(const BooktaleApp(key: Key('reload')));
    await tester.pumpAndSettle();
    expect(find.text('Alice in Wonderland'), findsWidgets);

    // Open: first chapter.
    await tester.tap(find.text('Alice in Wonderland').last);
    await tester.pumpAndSettle();
    // Opens immersive (Figma 3.1): chapter opening and time left; a tap brings the controls (3.3).
    expect(chapterShown(tester), 'Chapter 1');
    expect(find.text('CHAPTER 1'), findsOneWidget);
    expect(find.text('Start'), findsWidgets);
    expect(find.byKey(const Key('reader-time-left')), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first));
    await tester.pumpAndSettle();

    // More > Themes & Text: larger text and Night are applied and saved; Reset restores the text size.
    await tester.tap(find.byKey(const Key('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-themes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('text-larger')));
    await tester.tap(find.byKey(const Key('theme-night')));
    await tester.pumpAndSettle();
    expect(find.text('110%'), findsOneWidget);
    await eventually(() async => (await readerSettings()).theme, 'night');
    expect((await readerSettings()).textScale, 1.1);
    await tester.ensureVisible(find.byKey(const Key('customize')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('customize')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('dial-line')));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const Key('dial-line')), const Offset(400, 0)); // Line Spacing, all the way up
    await tester.pumpAndSettle();
    await eventually(() async => (await readerSettings()).lineSpacing, 2.2);
    await tester.ensureVisible(find.byKey(const Key('customize-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('customize-reset')));
    await tester.pumpAndSettle();
    await eventually(() async => (await readerSettings()).textScale, 1.0);
    expect((await readerSettings()).lineSpacing, 1.6);
    await tester.tapAt(const Offset(20, 80)); // outside the sheet closes it; the controls come back
    await tester.pumpAndSettle();

    // More > Bookmark Page, then Contents > Bookmarks lists it; swiping left deletes it.
    final bookId = (await libraryBooks(hidden: false)).single.id;
    await tester.tap(find.byKey(const Key('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-bookmark')));
    await tester.pumpAndSettle();
    await eventually(() async => (await bookBookmarks(bookId: bookId)).length, 1);
    await tester.pumpAndSettle();
    expect(find.text('Page bookmarked'), findsOneWidget);
    Toast.hide();
    await tester.tap(find.byKey(const Key('reader-more')));
    await tester.pumpAndSettle();
    expect(find.text('Remove Bookmark'), findsOneWidget);
    await tester.tapAt(const Offset(20, 80));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-contents')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('segment-bookmarks')));
    await tester.pumpAndSettle();
    expect(find.text('Today'), findsOneWidget);
    await tester.drag(find.byType(Dismissible), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await eventually(() async => (await bookBookmarks(bookId: bookId)).length, 0);
    // Outside Contents on every screen: wide ones open it as a panel on the left.
    await tester.tapAt(Offset(tester.view.physicalSize.width / tester.view.devicePixelRatio - 20, 80));
    await tester.pumpAndSettle();

    // Highlights (Figma 3.76/3.77/3.73): swipe across words, pick a colour, tap the mark, Remove.
    final para = tester.getTopLeft(find.textContaining('MILLENNIUM')) + const Offset(12, 15);
    await tester.timedDragFrom(para, const Offset(160, 0), const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mode-bar')), findsOneWidget);
    await tester.tap(find.byKey(const Key('mark-colour-2')));
    await tester.pumpAndSettle();
    await eventually(() async => (await bookMarks(bookId: bookId)).length, 1);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mode-bar')), findsNothing);
    await tester.tapAt(para + const Offset(20, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mark-remove')));
    await tester.pumpAndSettle();
    await eventually(() async => (await bookMarks(bookId: bookId)).length, 0);
    await tester.pumpAndSettle();
    expect(find.text('Highlight deleted'), findsOneWidget);
    Toast.hide();
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first)); // controls back
    await tester.pumpAndSettle();

    // Auto-Scroll (Figma 3.34/3.35): hides the controls, speed steps, tap pauses, close stops.
    await tester.tap(find.byKey(const Key('reader-auto-scroll')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Speed 3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('auto-faster')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Speed 4'), findsOneWidget);
    await tester.tap(find.byKey(const Key('auto-play-pause')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Paused · tap ▶ to keep scrolling'), findsOneWidget);
    await tester.tap(find.byKey(const Key('auto-stop')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('auto-speed')), findsNothing);
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first)); // controls back
    await tester.pumpAndSettle();

    // Contents -> Chapter III.
    await tester.tap(find.byKey(const Key('reader-contents')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CHAPTER III. A Caucus-Race and a Long Tale'));
    await tester.pumpAndSettle();
    expect(chapterShown(tester), 'Chapter 4');
    expect(find.textContaining('They were indeed a queer-looking party'), findsOneWidget);

    // Scroll back into Chapter II: the previous chapter loads above without jumping.
    await tester.fling(find.byType(Scrollable).first, const Offset(0, 600), 2000);
    await tester.pumpAndSettle();
    expect(chapterShown(tester), 'Chapter 3');

    // Close -> the cover menu offers Continue Reading and says how far you are; it resumes in Chapter II.
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first)); // dragging hid the bars; tap shows them
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-close')));
    await tester.pumpAndSettle();
    final g = await tester.startGesture(tester.getCenter(find.text('Alice in Wonderland').last));
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    // Your own books say a share: a file's parts count its cover pages, so "part 3" can be Chapter 1.
    expect(
      find.descendant(of: find.byType(MenuRow), matching: find.textContaining(RegExp(r'^[1-9]\d?% read$'))),
      findsOneWidget,
    );
    await tester.tap(find.text('Continue Reading'));
    await tester.pumpAndSettle();
    expect(chapterShown(tester), 'Chapter 3');
    expect(find.textContaining('Resumed at'), findsOneWidget, reason: 'Figma 3.2 resume toast');
    Toast.hide();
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
    expect(chapterShown(tester), 'Chapter 1');
    expect(
      await bookChapters(
        bookId: (await libraryBooks(hidden: false)).firstWhere((b) => b.title.startsWith('Alice’s')).id,
      ),
      hasLength(12),
    );
    expect(find.text('CHAPTER I. Down the Rabbit-Hole'), findsWidgets);
    expect(find.textContaining('Alice was beginning to get very tired'), findsOneWidget);
  });

  testWidgets('shelves and the Hidden Shelf', (tester) async {
    const txt = 'Alice in Wonderland', epub = 'Alice’s Adventures in Wonderland';
    // Rust calls answer on another thread; give them a moment before settling frames.
    Future<void> pump() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
    }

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

    // Wait (up to 2 s) for an async Rust refresh to show the expected grid.
    Future<void> expectSoon(Finder f, Matcher m) async {
      for (var i = 0; i < 20 && !m.matches(f, {}); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
      }
      expect(f, m);
    }

    await tester.pumpWidget(const BooktaleApp(key: Key('shelves')));
    await pump();

    // New Shelf, then a duplicate name is refused with Rust's message.
    await tester.tap(find.byKey(const Key('library-more')));
    await pump();
    await tester.tap(find.byKey(const Key('menu-edit-shelves')));
    await pump();
    for (final name in ['Favourites', 'favourites']) {
      await tester.tap(find.byKey(const Key('new-shelf')));
      await pump();
      await tester.enterText(find.byKey(const Key('shelf-name')), name);
      await tester.tap(find.byKey(const Key('shelf-name-save')));
      await pump();
    }
    expect(find.text('You already have a shelf named “favourites”.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await pump();
    await tester.tapAt(const Offset(20, 60)); // outside the sheet
    await pump();
    expect(find.text('Favourites'), findsOneWidget);

    // Move the TXT book to the shelf; the chip narrows the grid.
    await holdBook(txt);
    await tester.tap(find.text('Add to Shelf'));
    await pump();
    await tester.tap(find.text('Favourites').last);
    await tester.tap(find.byKey(const Key('move-to-shelf-done')));
    await pump();
    await tester.tap(find.text('Favourites'));
    await pump();
    expect(find.text(txt), findsWidgets);
    expect(find.text(epub), findsNothing);
    await tester.tap(find.text('All'));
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
    // Test-runner quirk: after an Undo, synthetic holds stop registering (real touches on the
    // phone via adb work). A fresh app widget resets the runner's gesture state.
    await tester.pumpWidget(const BooktaleApp(key: Key('shelves-2')));
    await pump();
    await hideEpub();

    // Touch and hold the Library tab -> Open Hidden Shelf.
    await hold(find.byKey(const Key('tab-library')));
    await tester.tap(find.text('Open Hidden Shelf'));
    await pump();
    await expectSoon(find.text(epub), findsOneWidget);
    expect(find.text(txt), findsNothing);
    await tester.tap(find.byKey(const Key('hide-again')));
    await pump();
    await expectSoon(find.text(epub), findsNothing);
    expect(find.text(txt), findsWidgets);
    Toast.hide(); // no timer left behind
  });

  testWidgets('Library menu: layout, Show filter and Sort By persist', (tester) async {
    Future<void> pump() async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
    }

    Future<void> menu(List<String> keys) async {
      await tester.tap(find.byKey(const Key('library-more')));
      await pump();
      for (final k in keys) {
        await tester.tap(find.byKey(Key(k)));
        await pump();
      }
      await tester.tapAt(const Offset(20, 400)); // outside the menu
      await pump();
    }

    await tester.pumpWidget(const BooktaleApp(key: Key('view')));
    await pump();

    // List layout (Figma 1.4): the TXT book read in the first test shows its chapter line.
    await menu(['layout-list']);
    expect(find.textContaining(RegExp(r'^\d+% read$')), findsOneWidget);

    // Show › Started (1.16, 1.12): filter line under the title, Show All clears it.
    await menu(['menu-show', 'option-started']);
    expect(find.text('Started · 1 book'), findsOneWidget);
    await tester.tap(find.byKey(const Key('show-all')));
    await pump();
    expect(find.text('Started · 1 book'), findsNothing);

    // Sort By › Title (1.15), back to Grid; all of it is saved in Rust.
    await menu(['menu-sort', 'option-title', 'menu-back', 'layout-grid']);
    await eventually(() async => (await librarySettings()).sort, 'title');
    final v = await librarySettings();
    expect((v.layout, v.filter), ('grid', 'all'));
  });

  testWidgets('Select mode: Mark as Read, Remove, add the file back', (tester) async {
    const txt = 'Alice in Wonderland';
    Future<void> pump() async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
    }

    Future<void> select() async {
      await tester.tap(find.byKey(const Key('library-more')));
      await pump();
      await tester.tap(find.byKey(const Key('menu-select')));
      await pump();
      await tester.tap(find.text(txt).last);
      await pump();
      expect(find.text('1 Selected'), findsOneWidget);
    }

    Future<void> soon(Finder f) async {
      for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
        await pump();
      }
      expect(f, findsOneWidget);
    }

    await tester.pumpWidget(const BooktaleApp(key: Key('select')));
    await pump();

    await select();
    await tester.tap(find.byKey(const Key('select-read')));
    await pump();
    await soon(find.text('Marked 1 book as read'));
    expect(tester.widget<Text>(find.byKey(const Key('library-title'))).data, 'Library');
    final read = (await libraryBooks(hidden: false, shelfId: null)).firstWhere((b) => b.title == txt);
    expect(read.unread, 0);

    await select();
    await tester.tap(find.byKey(const Key('select-remove')));
    await pump();
    await soon(find.text('Remove 1 Book?'));
    await tester.tap(find.byKey(const Key('remove-confirm')));
    await pump();
    await soon(find.text('Removed 1 book'));
    expect(find.text(txt), findsNothing);

    // Adding the same file again brings the book back on the same rows, with its progress.
    final bytes = (await rootBundle.load('assets/spike/alice.txt')).buffer.asUint8List();
    expect(await importBook(fileName: 'Alice_in_Wonderland.txt', bytes: bytes), read.id);
    final back = (await libraryBooks(hidden: false, shelfId: null)).firstWhere((b) => b.id == read.id);
    expect(back.currentChapterIndex, read.currentChapterIndex);
    Toast.hide();
  });

  testWidgets('Cover menu: Mark as Read and Remove from Library, both with Undo', (tester) async {
    const txt = 'Alice in Wonderland';
    Future<void> pump() async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
    }

    Future<void> soon(Finder f) async {
      for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
        await pump();
      }
      expect(f, findsOneWidget);
    }

    Future<BookItem?> book() async =>
        (await libraryBooks(hidden: false, shelfId: null)).where((b) => b.title == txt).firstOrNull;

    // A fresh app widget per hold: after an Undo the runner stops registering synthetic holds.
    Future<void> menu(String key, String app) async {
      await tester.pumpWidget(BooktaleApp(key: Key(app)));
      await pump();
      final g = await tester.startGesture(tester.getCenter(find.text(txt).last));
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await tester.pump();
      await g.up();
      await pump();
      await tester.tap(find.byKey(Key(key)));
      await pump();
    }

    await markBooksRead(bookIds: Int64List.fromList([(await book())!.id]), read: false);
    final unread = (await book())!.unread;
    expect(unread, greaterThan(0));

    await menu('cover-mark-read', 'cover-1');
    await soon(find.text('Marked as read'));
    expect((await book())!.unread, 0);
    await tester.tap(find.text('Undo'));
    await pump();
    await eventually(() async => (await book())!.unread, unread);

    await menu('cover-remove', 'cover-2');
    await soon(find.text('Removed from Library'));
    expect(await book(), isNull);
    await tester.tap(find.text('Undo'));
    await pump();
    await eventually(() async => (await book()) != null, true);
    Toast.hide();
  });

  testWidgets('Search in Chapter: results, match bar, no results, Downloaded Chapters', (tester) async {
    await tester.pumpWidget(const BooktaleApp(key: Key('search')));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alice in Wonderland').last);
    for (var i = 0; i < 10 && find.byKey(const Key('reader-chapter')).evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
    }
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first));
    await tester.pumpAndSettle();

    Future<void> search(String q) async {
      await tester.tap(find.byKey(const Key('reader-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu-search')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('search-field')), q);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    int count() => int.parse(tester.widget<Text>(find.byKey(const Key('search-count'))).data!.split(' ').first);

    await search('alice');
    final inChapter = count();
    await tester.tap(find.byKey(const Key('segment-downloaded chapters')));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final all = count();
    expect(all, greaterThan(inChapter));

    // Pick the second result: the match bar shows it; next moves on, Done closes the bar.
    await tester.tap(find.byKey(const Key('search-result-1')));
    await tester.pumpAndSettle();
    expect(find.text('“alice” · 2 of $all'), findsOneWidget);
    await tester.tap(find.byKey(const Key('search-next')));
    await tester.pumpAndSettle();
    expect(find.text('“alice” · 3 of $all'), findsOneWidget);
    await tester.tap(find.byKey(const Key('search-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-position')), findsNothing);

    // No results (Figma 3.20), then the same in Downloaded Chapters.
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first));
    await tester.pumpAndSettle();
    await search('zzqxw');
    expect(find.text('No Results for “zzqxw”'), findsOneWidget);
    await tester.tap(find.byKey(const Key('search-all')));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-all')), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('Browse a source, open a novel, read online, add to library (live site)', (tester) async {
    Future<void> until(Finder f, {int tries = 60}) async {
      for (var i = 0; i < tries && f.evaluate().isEmpty; i++) {
        // Many short frames: a page's slide moves one step a frame, and the novel page shows its chapters after it.
        for (var frame = 0; frame < 10; frame++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }
      expect(f, findsWidgets);
    }

    await tester.pumpWidget(const BooktaleApp(key: Key('browse')));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Browse'));
    await until(find.byKey(Key('source-${siteA.id}')));
    await tester.tap(find.byKey(Key('source-${siteA.id}')));
    // Loading (Figma 5.38): grey covers until the first page arrives.
    for (var i = 0; i < 40 && find.byKey(const Key('source-skeleton')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50)); // frame by frame: a quick site answers in under half a second
    }
    expect(find.byKey(const Key('source-skeleton')), findsOneWidget);
    await until(find.byKey(const Key('novel-0')));

    // No Results (Figma 5.49), then back to Popular.
    await tester.tap(find.byKey(const Key('source-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('source-search-field')), 'zzqxwvk');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await until(find.byKey(const Key('source-empty')));
    expect(find.text('No Results for “zzqxwvk”'), findsOneWidget);
    await tester.tap(find.byKey(const Key('source-search-close')));
    await until(find.byKey(const Key('novel-0')));

    // Sort & Filter (Figma 5.41–5.43): a genre applies live, the header names it, the badge counts it; sort no
    // longer applies (this site has no sort inside a genre). Reset goes back to Popular.
    final popularFirst = tester.widget<NovelCell>(find.byKey(const Key('novel-0'))).novel.url;
    await tester.tap(find.byKey(const Key('source-filter')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('filter-genre-Fantasy')));
    await tester.tap(find.byKey(const Key('filter-genre-Fantasy')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('filter-done')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('source-subtitle'))).data, 'Fantasy');
    expect(find.descendant(of: find.byKey(const Key('source-filter-count')), matching: find.text('1')), findsOneWidget);
    for (var i = 0; i < 60; i++) {
      final first = find.byKey(const Key('novel-0'));
      if (first.evaluate().isNotEmpty && tester.widget<NovelCell>(first).novel.url != popularFirst) break;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await tester.pump();
    }
    expect(tester.widget<NovelCell>(find.byKey(const Key('novel-0'))).novel.url, isNot(popularFirst));
    await tester.tap(find.byKey(const Key('source-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sheet-reset')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('filter-done')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('source-subtitle'))).data, 'Sorted by Popular');
    await until(find.byKey(const Key('novel-0')));

    // More (5.39): List View (5.40) and back to the grid.
    await tester.tap(find.byKey(const Key('source-more')));
    await tester.pumpAndSettle();
    expect(find.text('Open Website'), findsOneWidget);
    await tester.tap(find.byKey(const Key('source-menu-view')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('novel-row-0')), findsOneWidget);
    expect(find.textContaining(' chapters'), findsWidgets);
    await tester.tap(find.byKey(const Key('source-more')));
    await tester.pumpAndSettle();
    expect(find.text('Show as Grid'), findsOneWidget);
    await tester.tap(find.byKey(const Key('source-menu-view')));
    await tester.pumpAndSettle();
    // Pin Source (5.39) puts it under Pinned on Sources (5.22), last used today.
    await tester.tap(find.byKey(const Key('source-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('source-menu-pin')));
    await until(find.text('Pinned'));
    Toast.hide();
    final fwn = (await sourcesList()).singleWhere((s) => s.id == siteA.id);
    expect((fwn.pinned, fwn.lastUsed != null), (true, true));
    final novelUrl = tester.widget<NovelCell>(find.byKey(const Key('novel-0'))).novel.url;
    final title = tester
        .widget<Text>(find.descendant(of: find.byKey(const Key('novel-0')), matching: find.byType(Text)).last)
        .data!;

    await tester.tap(find.byKey(const Key('novel-0')));
    await until(find.byKey(const Key('novel-read')));
    await until(find.byKey(const Key('chapter-0')));

    // Start Reading fetches chapter 1 from the site into the reader.
    await tester.tap(find.byKey(const Key('novel-read')));
    await until(find.byKey(const Key('reader-time-left')));
    expect(find.text('CHAPTER 1'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await until(find.byKey(const Key('novel-library')));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.byKey(const Key('novel-library')));
    await until(find.text('Added to Library'));
    Toast.hide();
    final books = await libraryBooks(hidden: false, shelfId: null);
    expect(books.map((b) => b.title), contains(title));
    expect(books.firstWhere((b) => b.title == title).coverUrl, isNotNull);
    // Kept on the device (slice 6): the page's metadata at once, and the cover for the shelf.
    final saved = (await sourceNovelSaved(sourceId: fwn.id, url: novelUrl))!;
    expect((saved.saved, saved.inLibrary), (true, true));
    expect(saved.status, isNotNull);
    expect(saved.genres, isNotEmpty);
    for (var i = 0; i < 30 && (await sourceNovelSaved(sourceId: fwn.id, url: novelUrl))!.coverPath == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    final kept = (await sourceNovelSaved(sourceId: fwn.id, url: novelUrl))!.coverPath;
    expect(File(kept!).lengthSync(), greaterThan(1000), reason: 'cover image on the device');

    // Shelf Menu (Figma 2.10): New Shelf… puts the novel on it and the button shows the shelf.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('novel-library')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shelf-new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('shelf-name')), 'Webnovels');
    await tester.tap(find.byKey(const Key('shelf-name-save')));
    await until(find.descendant(of: find.byKey(const Key('novel-library')), matching: find.text('Webnovels')));
    // Source Menu (Figma 2.11) opens with the source named.
    await tester.tap(find.byKey(const Key('novel-source')));
    await tester.pumpAndSettle();
    expect(find.text('Reading from ${siteA.name}'), findsOneWidget);
    expect(find.byKey(const Key('source-open')), findsOneWidget);
    // Move to New Source (2.12): the current source is listed with the place.
    await tester.tap(find.byKey(const Key('source-move')));
    await until(find.text('Current')); // not the title: the menu row just tapped says the same
    expect(find.textContaining('You’re on Chapter'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Find on Other Sources opens Search on the title.
    await tester.tap(find.byKey(const Key('novel-source')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('source-find')));
    await until(find.byKey(const Key('search-field')));
    expect(tester.widget<TextField>(find.byKey(const Key('search-field'))).controller!.text, isNotEmpty);
    await tester.tap(find.byKey(const Key('search-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search-close')));
    await tester.pumpAndSettle();

    // From the Library, the novel opens on its page with the saved chapters (Figma 2.1).
    for (var i = 0; i < 2; i++) {
      await tester.binding.handlePopRoute();
      for (var f = 0; f < 10; f++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    // Frames here run the clock slower than they say: going back into the cover takes more of them.
    for (var f = 0; f < 60 && find.byType(NovelPage).evaluate().isNotEmpty; f++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(NovelPage), findsNothing);
    // Browse scrolled down shrinks the tab bar (Figma 1.2); a tap opens it again.
    if (find.byKey(const Key('tab-mini')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('tab-mini')));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.tap(find.text('Library').last);
    await tester.pump(const Duration(milliseconds: 300));
    await until(find.descendant(of: find.byType(LibraryPage), matching: find.text(title)));
    await tester.tap(find.descendant(of: find.byType(LibraryPage), matching: find.text(title)).last);
    await until(find.byType(NovelPage));
    await until(find.byKey(const Key('chapter-0')), tries: 6);
    expect(find.text('Start Reading'), findsOneWidget); // a look of a few seconds isn't reading yet
    expect(find.byKey(const Key('reader-time-left')), findsNothing);

    // Chapter tools (Figma 2.18, 2.19, 2.23): search, sort, download.
    await tester.ensureVisible(find.byKey(const Key('chapter-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chapter-search')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byKey(const Key('chapter-search-field')), 'Chapter 2:');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('chapter-1')), findsOneWidget);
    expect(find.byKey(const Key('chapter-0')), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 300));

    Future<void> openFilter() async {
      // Mid-screen: at the very top the floating More button covers it.
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('chapter-filter'))), alignment: 0.3);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chapter-filter')));
      await tester.pumpAndSettle();
    }

    await openFilter();
    await tester.tap(find.byKey(const Key('chapters-newest')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chapter-0')), findsNothing, reason: 'newest first puts chapter 1 at the bottom');

    await tester.tap(find.byKey(const Key('novel-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('novel-menu-download')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('download-0')));
    // The Android download worker fetches them (Figma 7.16); the queue empties when the batch is done.
    final id = (await libraryBooks(hidden: false, shelfId: null)).firstWhere((b) => b.title == title).id;
    Future<void> downloaded() async {
      if (!Platform.isAndroid) {
        // No worker here: fetch what it would have, then clear the queue as it does.
        final n = (await downloadQueue()).single.total;
        for (final c in (await bookChapters(bookId: id)).where((c) => !c.downloaded).take(n)) {
          await downloadChapter(chapterId: c.id);
        }
        await downloadsCancel(bookId: id);
      }
      for (var i = 0; i < 120 && (await downloadQueue()).isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    await until(find.text('Downloading 5 chapters'));
    expect((await downloadQueue()).single.total, 5);
    await downloaded();
    expect(await downloadQueue(), isEmpty, reason: 'worker finished the batch');
    expect((await deviceBooks()).singleWhere((b) => b.bookId == id).chapters, greaterThanOrEqualTo(6));
    final chapters = await bookChapters(bookId: id);
    expect(chapters.take(6).where((c) => c.downloaded).length, 6, reason: 'chapter 1 (read) + next 5');

    // Notes and Similar tabs (Figma 2.16, 2.17).
    await tester.scrollUntilVisible(
      find.byKey(const Key('segment-notes')),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('segment-notes')));
    await until(find.byKey(const Key('notes-empty')));
    await tester.tap(find.byKey(const Key('segment-similar')));
    await until(find.byKey(const Key('similar-0')));
    await tester.tap(find.byKey(const Key('segment-chapters')));
    await tester.pumpAndSettle();

    // Select chapters (Figma 2.20, 2.20b) and touch-and-hold (2.21).
    await openFilter();
    await tester.tap(find.byKey(const Key('chapters-oldest')));
    await tester.pumpAndSettle();
    await openFilter();
    await tester.tap(find.byKey(const Key('chapters-select')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('chapter-1')));
    await tester.pumpAndSettle();
    // Rows mid-screen, clear of the select toolbar.
    await Scrollable.ensureVisible(tester.element(find.byKey(const Key('chapter-1'))), alignment: 0.3);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chapter-0')));
    // Hold another row › Select Up to Here (2.57).
    await tester.longPress(find.byKey(const Key('chapter-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('select-up-to-here')));
    await tester.pumpAndSettle();
    expect(find.text('4 Selected'), findsOneWidget);
    // Not row 3: the harness never lifts the finger that long-pressed it, so that row's tap stays busy.
    await tester.tap(find.byKey(const Key('chapter-0')));
    await tester.pumpAndSettle();
    expect(find.text('3 Selected'), findsOneWidget);
    expect(find.byKey(const Key('range-pill-read')), findsOneWidget); // a run of chapters: the range bar (2.55)
    await tester.tap(find.byKey(const Key('range-pill-read')));
    await until(find.text('3 marked as read'));
    Toast.hide();
    var now = await bookChapters(bookId: id);
    expect([for (final c in now.take(5)) c.isRead], [false, true, true, true, false]);

    await tester.longPress(find.byKey(const Key('chapter-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chapter-menu-delete')));
    await until(find.text('Deleted Download'));
    Toast.hide();
    now = await bookChapters(bookId: id);
    expect(now[1].downloaded, isFalse, reason: 'Delete Download');
    expect(now[2].downloaded, isTrue);
    // Dates on downloaded rows (2.1), bookmark from the hold menu (2.21), Bookmarked filter (2.18).
    expect(
      find.descendant(of: find.byKey(const Key('chapter-2')), matching: find.text('just now · Downloaded')),
      findsOneWidget,
    );
    await tester.longPress(find.byKey(const Key('chapter-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chapter-menu-bookmark')));
    await until(find.text('Bookmarked'));
    Toast.hide();
    expect((await bookChapters(bookId: id))[2].bookmarked, isTrue);
    await tester.scrollUntilVisible(
      find.byKey(const Key('chapter-filter')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await openFilter();
    await tester.tap(find.byKey(const Key('chapters-bookmarked')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chapter-2')), findsOneWidget);
    expect(find.byKey(const Key('chapter-3')), findsNothing);
    await openFilter();
    await tester.tap(find.byKey(const Key('chapters-all')));
    await tester.pumpAndSettle();
    // Go to Chapter (2.43): tap the count, type 3, Show in List.
    await tester.tap(find.byKey(const Key('novel-chapter-count')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goto-field')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('goto-field')), '3');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus(); // the keyboard covers the buttons
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goto-show')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chapter-2')).hitTestable(), findsOneWidget);

    // Edit Novel (2.42): a new title shows on the page and survives the source's refresh; Reset brings it back.
    Future<void> menu(String key) async {
      await tester.scrollUntilVisible(
        find.byKey(const Key('novel-more')),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('novel-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await menu('novel-menu-edit');
    await tester.tap(find.byKey(const Key('edit-title')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('edit-title-field')), 'My Own Title');
    await tester.pump();
    await tester.tap(find.byKey(const Key('edit-title-done')));
    await tester.pumpAndSettle();
    await until(find.byKey(const Key('edit-reset')));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('novel-title')),
      -400,
      scrollable: find.byType(Scrollable).first,
    );
    await until(
      find.byWidgetPredicate((w) => w.key == const Key('novel-title') && (w as Text).data == 'My Own Title'),
      tries: 60,
    );
    await menu('novel-menu-edit');
    await until(find.byKey(const Key('edit-reset')));
    await tester.ensureVisible(find.byKey(const Key('edit-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-reset-confirm')));
    await until(
      find.byWidgetPredicate((w) => w.key == const Key('novel-title') && (w as Text).data == title),
      tries: 60,
    );

    // Novel Settings (2.51): chapter numbers only; Reset to Defaults.
    await menu('novel-menu-settings');
    await tester.scrollUntilVisible(
      find.byKey(const Key('ns-numbers')),
      200,
      scrollable: find.descendant(of: find.byKey(const Key('novel-settings')), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ns-numbers')));
    await tester.pumpAndSettle();
    expect((await novelSettings(bookId: id)).numbersOnly, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('chapter-0')), matching: find.text('Chapter 1')), findsOneWidget);
    await menu('novel-menu-settings');
    await tester.scrollUntilVisible(
      find.byKey(const Key('ns-reset')),
      200,
      scrollable: find.descendant(of: find.byKey(const Key('novel-settings')), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ns-reset')));
    await tester.pumpAndSettle();
    expect((await novelSettings(bookId: id)).numbersOnly, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // Download Custom Amount (2.47): 1 more after +/- steps; then cancel the queue it starts.
    await tester.tap(find.byKey(const Key('novel-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('novel-menu-download')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('download-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('custom-count')), findsOneWidget);
    for (var i = 0; i < 20; i++) {
      await tester.tap(find.byKey(const Key('custom-less')));
    }
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('custom-count'))).data, '1');
    await tester.tap(find.byKey(const Key('custom-download')));
    await until(find.text('Downloading 1 chapter'));
    Toast.hide();
    await downloaded();
    // ponytail: cover menu (5.50) checked by hand; after a hold the test device drops taps on the grid, the phone doesn't.

    // A chapter counts as read, and enters History, after 10 s in it.
    await tester.scrollUntilVisible(
      find.byKey(const Key('novel-read')),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('novel-read')));
    await until(find.byKey(const Key('reader-time-left')));
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.binding.handlePopRoute();
    await until(find.byKey(const Key('novel-library')));

    // Recent (Figma 4.1–4.8, 4.19): opening the tab checks the library; a first check only sets the baseline, so
    // nothing is new yet. History lists the novel read above.
    for (var i = 0; i < 5 && find.byKey(const Key('tab-recent')).hitTestable().evaluate().isEmpty; i++) {
      await tester.binding.handlePopRoute();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('tab-recent')));
    await until(find.text('Checked just now'), tries: 120);
    expect(find.byKey(const Key('recent-empty')), findsOneWidget);
    expect(await updatesChecked(), isNotNull);
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(Key('history-$id')), matching: find.text(title)), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);

    // History actions (Figma 4.20–4.25): pause shows the banner, Resume ends it; hold a row, Remove, Undo.
    await tester.tap(find.byKey(const Key('recent-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('history-pause')));
    await until(find.byKey(const Key('history-paused')));
    await tester.tap(find.byKey(const Key('history-resume')));
    for (var i = 0; i < 20 && find.byKey(const Key('history-paused')).evaluate().isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await tester.pump();
    }
    expect(find.byKey(const Key('history-paused')), findsNothing);
    await tester.longPress(find.byKey(Key('history-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('history-menu-remove')));
    await until(find.text('Removed from History'));
    expect(find.byKey(Key('history-$id')), findsNothing);
    await tester.tap(find.text('Undo'));
    await until(find.byKey(Key('history-$id')));
    Toast.hide();
    await tester.pumpAndSettle();
    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();

    // New Chapters (Figma 4.10): a settings page; each change saves at once.
    await tester.tap(find.byKey(const Key('recent-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recent-settings')));
    await until(find.byKey(const Key('update-counts')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Checks 1 of your 1 novel.'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('update-charging')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('update-charging')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pumpAndSettle();
    expect((await updateSettings()).chargingOnly, true);
    expect((await updateSettings()).intervalHours, 12);
  });

  testWidgets('Listen: keeps playing into the next chapter and saves the place', (tester) async {
    const text =
        'Chapter 1\n\nThe bell rang once.\n\nShe looked up.\n\n'
        'Chapter 2\n\nThe road was long.\n\nNobody spoke on the way home that night.';
    addTearDown(listening.stop); // a failure mustn't leave the mini player over later tests
    final id = await importBook(fileName: 'Two Bells.txt', bytes: Uint8List.fromList(utf8.encode(text)));
    final chapters = await bookChapters(bookId: id);
    expect(chapters.length, 2);
    await setListenSettings(settings: const ListenSettings(speed: 2, pitch: 1, voice: '', keepPlaying: true, readTitles: false));
    await ttsStart(bookId: id, chapterId: chapters[0].id, block: 0);
    const tts = MethodChannel('booktale/tts');
    await tts.invokeMethod<void>('start', {'speed': 2.0, 'voice': ''});
    // Chapter 2 is queued by Rust while chapter 1 plays; the place follows the voice, after a 3 s countdown
    // (Figma 3.41b).
    var countdown = false;
    for (var i = 0; i < 120 && ttsState()?.chapterId != chapters[1].id; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    for (var i = 0; i < 12 && !countdown; i++) {
      countdown = (await tts.invokeMapMethod<String, Object?>('state'))?['countdown_ms'] != null;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(countdown, isTrue, reason: 'pause between chapters');
    expect(ttsState()?.chapterId, chapters[1].id, reason: 'walked into Chapter 2');
    expect(ttsState()?.chapterTitle, 'Chapter 2');
    for (var i = 0; i < 20 && (await readingPosition(bookId: id))?.chapterId != chapters[1].id; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    expect((await readingPosition(bookId: id))?.chapterId, chapters[1].id);
    expect((await bookChapters(bookId: id))[0].isRead, isTrue, reason: 'chapter 1 listened through');
    // The service stops itself at the end.
    for (var i = 0; i < 80 && await tts.invokeMapMethod<String, Object?>('state') != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    expect(await tts.invokeMapMethod<String, Object?>('state'), isNull);
    ttsEnd();

    // From the reader: Listen, mini player › Now Playing (Figma 3.36, 3.38), Speed (3.40), pause, close.
    await setListenSettings(settings: const ListenSettings(speed: 1, pitch: 1, voice: '', keepPlaying: true, readTitles: false));
    await saveReadingPosition(bookId: id, chapterId: chapters[0].id, paragraphIndex: 0, charOffset: 0, fraction: 0);
    await tester.pumpWidget(const BooktaleApp(key: Key('listen')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Two Bells').last);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-listen')));
    for (var i = 0; i < 40 && find.byKey(const Key('listen-open')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.tap(find.byKey(const Key('listen-open')));
    await tester.pumpAndSettle();
    expect(find.text('Listening'), findsOneWidget);
    expect(find.text('Two Bells'), findsWidgets);
    await tester.tap(find.byKey(const Key('now-playing-speed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('speed-1.5')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('1.5×'), findsOneWidget);
    expect((await listenSettings()).speed, 1.5);
    await tester.tap(find.byKey(const Key('now-playing-play')));
    await tester.pump(const Duration(milliseconds: 800));
    expect((await tts.invokeMapMethod<String, Object?>('state'))?['playing'], isFalse);
    // Voice menu › More Voices › Voice page (7.53).
    await tester.tap(find.byKey(const Key('now-playing-voice')));
    for (var i = 0; i < 50 && find.byKey(const Key('more-voices')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // the menu waits on the voice list
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more-voices')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1)); // voices come from the engine
    await tester.tap(find.byKey(const Key('voice-src-device')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    // Google's voices have names, others are numbered within their language; a ▷ preview each; the Language row
    // lists the phone's.
    expect(
      tester
          .widget<Text>(find.descendant(of: find.byKey(const Key('voice-language')), matching: find.byType(Text)).last)
          .data,
      'English',
    );
    expect(find.textContaining(RegExp(r'^(Sofia|Iris|Grace|Leo|Miles|Clara|Daniel|Fiona|Voice \d+)$')), findsWidgets);
    final preview = find.byWidgetPredicate((w) => w is Semantics && (w.properties.label ?? '').startsWith('Hear '));
    await tester.tap(preview.first);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await Future<void>.delayed(Duration(seconds: const bool.fromEnvironment('SHOTS') ? 4 : 0));
    await tester.tap(find.byKey(const Key('voice-language')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-lang-English')), findsOneWidget);
    await tester.tap(find.byKey(const Key('voice-lang-English')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // Chapters (3.38c) and Read Along (3.38b).
    await tester.tap(find.byKey(const Key('now-playing-chapters')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('listen-chapter-1')), findsOneWidget);
    expect(find.text('Keep Playing Next Chapters'), findsOneWidget);
    await tester.tap(find.byKey(const Key('listen-chapter-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('read-along')));
    for (var i = 0; i < 20 && find.byKey(const Key('read-along-now')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.byKey(const Key('read-along-now')), findsOneWidget);
    expect(find.text('Continue in Reader'), findsOneWidget);
    await tester.tap(find.byKey(const Key('now-playing-close')));
    await tester.pumpAndSettle();

    // Leaving the reader keeps it going: the mini player sits on the tab bar; touch and hold › Stop.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mini-player')), findsOneWidget);
    await Future<void>.delayed(Duration(seconds: const bool.fromEnvironment('SHOTS') ? 4 : 0));
    expect(await tts.invokeMapMethod<String, Object?>('state'), isNotNull, reason: 'still reading aloud');
    await tester.longPress(find.byKey(const Key('mini-player')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mini-stop')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mini-player')), findsNothing);
    expect(await tts.invokeMapMethod<String, Object?>('state'), isNull);
  }, skip: !Platform.isAndroid); // reads aloud with Android's speech service

  testWidgets('Extensions: uninstall, install again, invalid repository link', (tester) async {
    await tester.pumpWidget(const BooktaleApp(key: Key('extensions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more-sources')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ext-installed')));
    await tester.pumpAndSettle();
    // The added repository's, installed in setUpAll.
    for (final id in [siteA.id, siteB.id, siteC.id]) {
      expect(find.byKey(Key('ext-$id')), findsOneWidget);
    }

    // Extension Detail (5.29) → Uninstall (5.33): gone from Sources, listed under Add Novel Sources.
    await tester.tap(find.byKey(Key('ext-${siteB.id}')));
    for (var i = 0; i < 20 && find.byKey(const Key('ext-uninstall')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // its details load
    }
    await tester.pumpAndSettle();
    expect(find.text('Clear Cookies'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('ext-uninstall')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ext-uninstall')));
    await tester.pumpAndSettle();
    expect(find.text('Remove ${siteB.name}?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm-yes')));
    await tester.pumpAndSettle();
    expect((await sourcesList()).map((s) => s.id), isNot(contains(siteB.id)));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ext-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('ext-install-${siteB.id}')), findsOneWidget);

    // Install (from its repository, hash checked) → "is ready" toast (5.28).
    await Scrollable.ensureVisible(tester.element(find.byKey(Key('ext-install-${siteB.id}'))), alignment: 0.4);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('ext-install-${siteB.id}')));
    await tester.pumpAndSettle();
    expect(find.text('${siteB.name} is ready'), findsOneWidget);
    Toast.hide();
    expect((await sourcesList()).map((s) => s.id), contains(siteB.id));

    // Repositories (5.55): the added one is trusted; a bad link says so (5.58).
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ext-repos')));
    await tester.pumpAndSettle();
    expect(find.textContaining('until you trust it'), findsNothing);
    await tester.tap(find.byKey(const Key('repo-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('repo-add-field')), 'not a link');
    // The keyboard's Done key adds it, as the tick does.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('isn’t a repository'), findsOneWidget);
    await tester.tap(find.byKey(const Key('repo-add-confirm')));
    await tester.pumpAndSettle();
    expect(find.textContaining('isn’t a repository'), findsOneWidget);
  });

  testWidgets('More, Settings, About and Search', (tester) async {
    await importBook(
      fileName: 'Lantern Road.txt',
      bytes: Uint8List.fromList(utf8.encode('Chapter 1\n\nThe lantern swung.')),
    );
    await tester.pumpWidget(const BooktaleApp(key: Key('more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('more-page')), findsOneWidget);

    // Incognito (7.2) is History's pause.
    await tester.tap(find.byKey(const Key('more-incognito')));
    await eventually(historyPaused, true);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more-incognito')));
    await eventually(historyPaused, false);

    // Settings (7.42) › Listening (7.53): Read Chapter Titles is saved; About (7.67).
    await tester.tap(find.byKey(const Key('more-settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-page')), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings-listening')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('listening-page')), findsOneWidget);
    await tester.tap(find.byKey(const Key('voice-read-titles')));
    await eventually(() async => (await listenSettings()).readTitles, true);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('voice-read-titles')));
    await eventually(() async => (await listenSettings()).readTitles, false);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Settings › Reader (7.52) and Notifications (7.51).
    await tester.tap(find.byKey(const Key('settings-reader')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('reader-keep-screen-on')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-show-progress')));
    await eventually(() async => (await readerSettings()).showProgress, false);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-show-progress')));
    await eventually(() async => (await readerSettings()).showProgress, true);
    await tester.tap(find.byKey(const Key('reader-tap-edges')));
    await eventually(() async => (await readerSettings()).tapEdges, true);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-notifications')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notify-problems')));
    await eventually(() async => (await updateSettings()).notifyProblems, false);
    final u = await updateSettings();
    await setUpdateSettings(
      settings: UpdateSettings(
        intervalHours: u.intervalHours,
        wifiOnly: u.wifiOnly,
        chargingOnly: u.chargingOnly,
        shelf: u.shelf,
        skipCompleted: u.skipCompleted,
        skipUnstarted: u.skipUnstarted,
        notify: u.notify,
        notifyProblems: true,
      ),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Tracking'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tracking'));
    await tester.pumpAndSettle();
    expect(find.text('AniList'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('more-about')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more-about')));
    await tester.pumpAndSettle();
    expect(find.text('Open-Source Licenses'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // Search (6.1, 6.8): the library and every source; the search is remembered under Recent.
    await searchForget();
    await tester.tap(find.byKey(const Key('tab-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-page')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('search-field')), 'lantern');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    for (var i = 0; i < 20 && find.text('In Your Library').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('In Your Library'), findsOneWidget);
    expect(find.text('Lantern Road'), findsWidgets);
    expect(await searchRecents(), ['lantern']);
    expect(find.byKey(const Key('search-in')), findsOneWidget); // Search In (6.11)
    await tester.tap(find.byKey(const Key('search-clear')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('search-recent-lantern')), findsOneWidget);
    // Typing suggests past searches and library novels (6.6).
    await tester.tap(find.byKey(const Key('search-field')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('search-field')), 'lan');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('search-suggest-lantern')), findsOneWidget);
    expect(find.text('Lantern Road'), findsWidgets);
    await tester.tap(find.byKey(const Key('search-clear')));
    await tester.pump(const Duration(milliseconds: 500));
    // Touch and hold a recent search to delete it (6.2).
    await tester.longPress(find.byKey(const Key('search-recent-lantern')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search-recent-delete')));
    await tester.pumpAndSettle();
    expect(await searchRecents(), isEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byKey(const Key('search-recent-lantern')), findsNothing);
    await tester.tap(find.byKey(const Key('search-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-page')), findsNothing);
  });

  testWidgets('Downloads page and Settings › Downloads', (tester) async {
    await downloadsCancel();
    await tester.pumpWidget(const BooktaleApp(key: Key('downloads')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab-more')));
    await tester.pumpAndSettle();

    // More › Downloads (7.16).
    await tester.tap(find.byKey(const Key('more-downloads')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('downloads-page')), findsOneWidget);
    // Empty alone; after the live-site test its novel is On This Phone (7.16).
    final device = await deviceBooks();
    if (device.isEmpty) {
      expect(find.byKey(const Key('downloads-empty')), findsOneWidget);
    } else {
      expect(find.byKey(Key('downloads-book-${device.first.bookId}')), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // Settings › Downloads (7.50).
    await tester.tap(find.byKey(const Key('more-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-downloads')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('download-settings-page')), findsOneWidget);
    await tester.tap(find.byKey(const Key('downloads-wifi')));
    await eventually(() async => (await downloadPrefs()).wifiOnly, false);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('downloads-parallel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3'));
    await eventually(() async => (await downloadPrefs()).parallel, 3);
    await tester.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Any Network'), findsOneWidget);

    // Settings › New Chapters: Download Them slides its shelves open.
    await tester.tap(find.byKey(const Key('settings-chapters')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-download-shelf')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('update-download')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('update-download')));
    await eventually(() async => (await downloadPrefs()).autoNew, true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-download-shelf')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // Notifications › Finished downloads (7.51).
    await tester.tap(find.byKey(const Key('settings-notifications')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notify-downloads')));
    await eventually(() async => (await downloadPrefs()).notifyDone, false);
    await setDownloadPrefs(
      prefs: DownloadPrefs(
        pausedAll: false,
        paused: Int64List(0),
        wifiOnly: true,
        parallel: 2,
        deleteRead: false,
        autoNew: false,
        notifyDone: true,
      ),
    );
  });

  testWidgets('Chapter illustration and image viewer (Figma 3.58, 3.59)', (tester) async {
    await tester.pumpWidget(const BooktaleApp(key: Key('illustrated-open')));
    await tester.pumpAndSettle();
    final bytes = (await rootBundle.load('assets/spike/illustrated.epub')).buffer.asUint8List();
    await importBook(fileName: 'illustrated.epub', bytes: bytes);
    await tester.pumpWidget(const BooktaleApp(key: Key('illustrated')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The Lamp Road').last);
    await tester.pumpAndSettle();

    final picture = find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('chapter-image-'),
    );
    expect(picture, findsOneWidget);
    expect(find.text('Tap to view'), findsOneWidget, reason: 'from the book, not a source');
    final shown = tester.getSize(picture);
    expect(shown.height, greaterThan(shown.width * 0.6), reason: 'decoded and laid out at its aspect (800×560)');

    await tester.tap(picture);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('image-viewer')), findsOneWidget);
    expect(find.text('1×'), findsOneWidget);
    // Double tap zooms to 2×; again goes back.
    final centre = tester.getCenter(find.byKey(const Key('image-viewer')));
    await tester.tapAt(centre);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(centre);
    await tester.pumpAndSettle();
    expect(find.text('2×'), findsOneWidget);
    await tester.tapAt(centre);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(centre);
    await tester.pumpAndSettle();
    expect(find.text('1×'), findsOneWidget);
    // Swipe down closes.
    await tester.dragFrom(centre, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('image-viewer')), findsNothing);
    expect(picture, findsOneWidget);
  });

  testWidgets('Statistics: today, streak, goal, chart and badges', (tester) async {
    await tester.pumpWidget(const BooktaleApp(key: Key('stats-open')));
    await tester.pumpAndSettle();
    final id = await importBook(
      fileName: 'Stats Walk.txt',
      bytes: Uint8List.fromList(utf8.encode('Chapter 1\n\nOne two three.\n\nChapter 2\n\nFour five.')),
    );
    final offset = DateTime.now().timeZoneOffset.inMinutes;
    await setStatsPrefs(prefs: (await statsPrefs()).copy(goalMinutes: 30));
    // 25 minutes today, counting what the tests before this one read.
    final before = (await statsView(range: StatsRange.week, offsetMinutes: offset)).todaySeconds;
    await statsRecord(bookId: id, seconds: 1500 - before, offsetMinutes: offset);
    final ch = await bookChapters(bookId: id);
    await statsChapterRead(chapterId: ch[0].id, offsetMinutes: offset);
    await tester.pumpWidget(const BooktaleApp(key: Key('stats')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab-more')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('more-stats')), matching: find.text('This Week')), findsOneWidget);

    await tester.tap(find.byKey(const Key('more-stats')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('stats-page')), findsOneWidget);
    await tester.tap(find.byKey(const Key('help')));
    await tester.pumpAndSettle();
    expect(find.text('About Statistics'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // On a wide screen More's list stays beside it.
    final page = find.descendant(of: find.byKey(const Key('stats-page')), matching: find.byType(Scrollable)).first;
    expect(tester.widget<Text>(find.byKey(const Key('stats-today'))).data, '25');
    expect(find.text('No streak yet'), findsOneWidget, reason: '25 of 30 minutes: not met yet');
    expect(find.text('5 minutes to go'), findsOneWidget);

    // Lower the goal to 15 minutes: today counts, a 1-day streak.
    await tester.tap(find.byKey(const Key('stats-adjust-goal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goal-15')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goal-save')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('stats-streak'))).data, '1-day streak');
    expect(find.text('Goal met'), findsOneWidget);
    expect(find.text('of 15 min'), findsOneWidget);
    expect(find.byKey(const Key('stats-chart')), findsOneWidget);

    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(find.text('Week by week'), findsOneWidget);
    expect(find.text('1–7'), findsOneWidget);
    await tester.tap(find.text('Year'));
    await tester.pumpAndSettle();
    expect(find.text('Month by month'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const Key('stats-badges-all')),
      300,
      scrollable: page,
    );
    await tester.tap(find.byKey(const Key('stats-badges-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('badges-page')), findsOneWidget);
    await tester.tap(find.byKey(const Key('help')));
    await tester.pumpAndSettle();
    expect(find.text('About Badges'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('badge-nights')), findsNothing);
    await tester.tap(find.byKey(const Key('badges-more-Streaks')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('badge-nights')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // A typed goal is kept.
    await tester.drag(page, const Offset(0, 5000));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('stats-adjust-goal')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('goal-minutes')), '300');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goal-save')));
    await tester.pumpAndSettle();
    expect(find.text('of 300 min'), findsOneWidget);
    expect((await statsPrefs()).goalMinutes, 300);

    // No Goal is kept, and the card says so.
    await tester.tap(find.byKey(const Key('stats-adjust-goal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goal-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goal-save')));
    await tester.pumpAndSettle();
    expect(find.text('No daily goal'), findsOneWidget);
    expect((await statsPrefs()).goalMinutes, 0);
    await setStatsPrefs(prefs: (await statsPrefs()).copy(goalMinutes: 30));
  });

  testWidgets('Streak: calendar, streak goal, goal met signal (Figma 7.11–7.13)', (tester) async {
    await tester.pumpWidget(const BooktaleApp(key: Key('streak-open')));
    await tester.pumpAndSettle();
    final id = await importBook(
      fileName: 'Streak Walk.txt',
      bytes: Uint8List.fromList(utf8.encode('Chapter 1\n\nA short walk.')),
    );
    final offset = DateTime.now().timeZoneOffset.inMinutes;
    final start = await statsPrefs();
    await setStatsPrefs(prefs: start.copy(goalMinutes: 5, streakGoal: 7));
    final already = (await statsView(range: StatsRange.week, offsetMinutes: offset)).todaySeconds;
    if (already < 300) {
      expect(await statsRecord(bookId: id, seconds: 1, offsetMinutes: offset), isNull);
      expect(
        await statsRecord(bookId: id, seconds: 300, offsetMinutes: offset),
        isNotNull,
        reason: 'goal just met',
      );
    }
    expect(
      await statsRecord(bookId: id, seconds: 30, offsetMinutes: offset),
      isNull,
      reason: 'only once a day',
    );

    await tester.pumpWidget(const BooktaleApp(key: Key('streak')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more-stats')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('stats-open-streak')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('streak-page')), findsOneWidget);
    expect(int.parse(tester.widget<Text>(find.byKey(const Key('streak-number'))).data!), greaterThanOrEqualTo(1));
    expect(find.byKey(const Key('streak-left')), findsNothing, reason: 'today already met');
    final month = tester.widget<Text>(find.byKey(const Key('streak-month'))).data;
    await tester.tap(find.byKey(const Key('streak-prev')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('streak-month'))).data, isNot(month));

    await tester.scrollUntilVisible(
      find.byKey(const Key('streak-goal')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('streak-goal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('streak-goal-14')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('streak-goal-set')));
    await tester.pumpAndSettle();
    expect((await statsPrefs()).streakGoal, 14);
    expect(find.textContaining('of 14 days'), findsOneWidget);
    await setStatsPrefs(prefs: start);
  });

  testWidgets('Reading time stops while a voice reads: the player counts that', (tester) async {
    final id = await importBook(
      fileName: 'Quiet Road.txt',
      bytes: Uint8List.fromList(utf8.encode('Chapter 1\n\nA quiet road.')),
    );
    final offset = DateTime.now().timeZoneOffset.inMinutes;
    Future<int> today() async => (await statsView(range: StatsRange.week, offsetMinutes: offset)).todaySeconds;
    Future<int> read({required bool aloud}) async {
      final before = await today();
      listening.playing = aloud;
      await tester.pumpWidget(BooktaleApp(key: Key('quiet-$aloud')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quiet Road').last);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(const Duration(milliseconds: 300));
      listening.playing = false;
      return await today() - before;
    }

    expect(id, isPositive);
    expect(await read(aloud: false), greaterThanOrEqualTo(2));
    expect(await read(aloud: true), 0);
  });

  testWidgets('Reader settings: tap edges and volume keys move a screen', (tester) async {
    await tester.pumpWidget(const BooktaleApp(key: Key('reader-settings-open')));
    await tester.pumpAndSettle();
    final text = StringBuffer('Chapter 1\n\n');
    for (var i = 0; i < 120; i++) {
      text.write('Paragraph $i of the long walk, with enough words to fill a line or two on a device.\n\n');
    }
    await importBook(fileName: 'Long Walk.txt', bytes: Uint8List.fromList(utf8.encode(text.toString())));
    final s = await readerSettings();
    await setReaderSettings(settings: s.copy(tapEdges: true, volumeKeys: true));
    await tester.pumpWidget(const BooktaleApp(key: Key('reader-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Long Walk').last);
    await tester.pumpAndSettle();
    double at() => tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final start = at();
    await tester.tapAt(Offset(size.width * 0.9, size.height / 2));
    await tester.pumpAndSettle();
    expect(at(), greaterThan(start + 100), reason: 'right edge moves on');
    final mid = at();
    // Android sends the volume key over booktale/keys (MainActivity.dispatchKeyEvent).
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'booktale/keys',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('turn', -1)),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(at(), lessThan(mid - 100), reason: 'volume up goes back');
    await setReaderSettings(settings: s.copy(tapEdges: false, volumeKeys: false));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });
}

/// Saves go through async FFI calls: poll until [get] returns [want].
Future<void> eventually<T>(Future<T> Function() get, T want) async {
  for (var i = 0; i < 20 && await get() != want; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(await get(), want);
}

/// The chapter caption in the reader's top bar (present while the controls are hidden, too).
String? chapterShown(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('reader-chapter'))).data;
