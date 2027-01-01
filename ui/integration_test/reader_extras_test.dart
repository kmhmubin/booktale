import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/listen/listen.dart';
import 'package:booktale/features/reader/appearance.dart' show ReaderSettingsCopy, ReaderLook;
import 'package:booktale/features/reader/marks.dart' show voiceFolder;
import 'package:booktale/features/reader/session.dart' show ReadingSession, groupedCount;
import 'package:booktale/features/reader/page_curl.dart';
import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Reader batch: Fonts (3.23b–d), Create Theme (3.27–3.29), Pages mode (3.32, 3.33, 3.63–3.66), Share Quote
/// (3.52, 3.53), AI and tracker screens (3.54, 3.55, 3.57), Translate / Look Up (3.74, 3.75), Voice notes and
/// Scribble (3.79–3.83), Character cards (3.84–3.87), Chapter Overview (3.88–3.91).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final report = reportTestException;
  reportTestException = (details, description) {
    // ignore: avoid_print
    print('FAILED $description: ${details.exceptionAsString()}\n${details.stack}');
    report(details, description);
  };
  setUpAll(() async {
    Golpo.animate = false; // the screens below settle; Golpo's idle loop never would
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-rx')).path);
    await setAppPref(key: 'whats-new-seen', value: appVersion); // its sheet would cover the first screen
    final text = StringBuffer();
    for (var c = 1; c <= 3; c++) {
      text.write('Chapter $c\n\n');
      for (var i = 0; i < 40; i++) {
        text.write('Chapter $c paragraph $i. Cale set the cup down without a sound, and the Count watched him '
            'the way a man watches weather he cannot change.\n\n');
      }
    }
    await importBook(fileName: 'Two Fathers.txt', bytes: Uint8List.fromList(utf8.encode(text.toString())));
  });

  /// --dart-define=SHOTS=true holds each screen so `adb exec-out screencap` can catch it.
  Future<void> shot() => Future<void>.delayed(Duration(seconds: const bool.fromEnvironment('SHOTS') ? 4 : 0));

  Future<void> openReader(WidgetTester tester, String key) async {
    // Every test starts at the top of chapter 1.
    final id = (await libraryBooks(hidden: false)).firstWhere((b) => b.title == 'Two Fathers').id;
    final first = (await bookChapters(bookId: id)).first;
    await saveReadingPosition(bookId: id, chapterId: first.id, paragraphIndex: 0, charOffset: 0, fraction: 0);
    await tester.pumpWidget(BooktaleApp(key: Key(key)));
    await tester.pumpAndSettle();
    for (var i = 0; i < 40 && find.text('Two Fathers').evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250)); // the first launch after an install is slow
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Two Fathers').last);
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Future<void> themesSheet(WidgetTester tester) async {
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    await tester.tapAt(Offset(size.width / 2, size.height / 2));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-themes')));
    await tester.pumpAndSettle();
  }

  testWidgets('Fonts page: groups, search, pick a bundled font', (tester) async {
    await openReader(tester, 'fonts');
    // 3.88: the pinch coach shows once on a fresh install; any touch closes it.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1800)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pinch-coach')), findsOneWidget);
    await shot();
    final mid = tester.view.physicalSize / tester.view.devicePixelRatio / 2;
    await tester.tapAt(Offset(mid.width, mid.height));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pinch-coach')), findsNothing);
    await tester.tapAt(Offset(mid.width, mid.height)); // the tap also showed the controls: hide them again
    await tester.pumpAndSettle();
    await themesSheet(tester);
    await tester.tap(find.byKey(const Key('font-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Fonts'), findsOneWidget);
    expect(find.text('Booktale'), findsOneWidget);
    expect(find.text('Default'), findsOneWidget);
    await shot();
    await tester.enterText(find.byKey(const Key('font-search')), 'gar');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('font-Cormorant Garamond')), findsOneWidget);
    expect(find.byKey(const Key('font-EB Garamond')), findsOneWidget);
    expect(find.byKey(const Key('font-Inter')), findsNothing);
    await shot();
    await tester.enterText(find.byKey(const Key('font-search')), 'inter');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('font-Inter')));
    await tester.pumpAndSettle();
    expect((await readerSettings()).font, 'Inter');
    await tester.enterText(find.byKey(const Key('font-search')), 'system serif');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('font-System Serif')));
    await tester.pumpAndSettle();
    expect((await readerSettings()).font, 'System Serif');
    await setReaderSettings(settings: (await readerSettings()).copy(font: 'Newsreader'));
    await close(tester); // sheet
    await close(tester); // reader
  });

  testWidgets('Create Theme: make, pick, edit, delete with Undo', (tester) async {
    await openReader(tester, 'themes');
    await themesSheet(tester);
    await tester.tap(find.byKey(const Key('theme-new')));
    await tester.pumpAndSettle();
    expect(find.text('New Theme'), findsWidgets);
    expect(find.byKey(const Key('theme-contrast')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('theme-name')), 'Midnight Blue');
    await tester.pumpAndSettle();
    await shot();
    await tester.tap(find.byKey(const Key('theme-save')));
    await tester.pumpAndSettle();
    final s = await readerSettings();
    expect(s.theme, startsWith('custom-'));
    expect(ReaderLook.mine.single.name, 'Midnight Blue');
    expect(ReaderLook.mine.single.dark, isTrue);
    expect(find.text('Midnight Blue'), findsOneWidget);
    await shot();
    await tester.longPress(find.byKey(Key('theme-${s.theme}')));
    await tester.pumpAndSettle();
    expect(find.text('Edit Theme'), findsOneWidget);
    expect(find.text('Duplicate'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('theme-delete')));
    await tester.pumpAndSettle();
    expect(ReaderLook.mine, isEmpty);
    expect((await readerSettings()).theme, 'paper');
    await close(tester);
    await close(tester);
  });

  testWidgets('Pages mode: tap zones coach, turns, end of chapter, next chapter opening', (tester) async {
    await setReaderSettings(settings: (await readerSettings()).copy(paged: true, pageTurn: 'slide'));
    await openReader(tester, 'pages');
    expect(find.byKey(const Key('tap-zones')), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('tap-zones-done')));
    await tester.pumpAndSettle();
    String page() => tester.widget<Text>(find.byKey(const Key('reader-time-left'))).data!;
    expect(page(), startsWith('1 of '));
    final total = int.parse(page().split(' of ').last);
    expect(total, greaterThan(2));
    await shot();
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    await tester.tapAt(Offset(size.width * 0.9, size.height / 2));
    await tester.pumpAndSettle();
    expect(page(), '2 of $total');
    await tester.flingFrom(Offset(size.width * 0.3, size.height / 2), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(page(), '1 of $total');
    // Volume key down: on a page.
    for (var i = 0; i < total - 1; i++) {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'booktale/keys',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('turn', 1)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }
    expect(page(), '$total of $total');
    expect(find.byKey(const Key('pages-end-0')), findsOneWidget);
    expect(find.text('Marked as read'), findsOneWidget);
    await shot();
    await tester.tapAt(Offset(size.width * 0.9, size.height / 2));
    await tester.pumpAndSettle();
    expect(page(), startsWith('1 of '));
    // A title that is only its number shows once, as the heading (audit H8).
    expect(find.text('Chapter 2'), findsWidgets);
    expect(find.text('CHAPTER 2'), findsNothing);
    await shot();
    // Curl and Fade turn too.
    for (final t in ['curl', 'fade']) {
      await setReaderSettings(settings: (await readerSettings()).copy(pageTurn: t));
      await close(tester);
      await openReader(tester, 'pages-$t');
      final before = page();
      await tester.tapAt(Offset(size.width * 0.9, size.height / 2));
      await tester.pump(const Duration(milliseconds: 150));
      await shot();
      await tester.pumpAndSettle();
      expect(page(), isNot(before));
      if (t != 'curl') continue;
      // The corner follows the finger: hold mid-turn, then let go short and the page lies back down.
      final at = page();
      final g = await tester.startGesture(Offset(size.width * 0.9, size.height * 0.8));
      for (var i = 1; i <= 8; i++) {
        await g.moveTo(Offset(size.width * (0.9 - 0.06 * i), size.height * (0.8 - 0.02 * i)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.byType(PageCurl), findsOneWidget);
      await shot();
      await g.moveTo(Offset(size.width * 0.85, size.height * 0.8));
      await tester.pump(const Duration(milliseconds: 16));
      await g.up();
      await tester.pumpAndSettle();
      expect(page(), at);
    }
    // Auto-Scroll in Pages mode turns the pages at the reading pace.
    await setReaderSettings(settings: (await readerSettings()).copy(pageTurn: 'slide'));
    await close(tester);
    await openReader(tester, 'pages-auto');
    if (find.byKey(const Key('tap-zones-done')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('tap-zones-done')));
      await tester.pumpAndSettle();
    }
    final start = page();
    // Controls up (a tap in the middle), then Auto-Scroll; again until its capsule shows.
    for (var i = 0; i < 8 && find.byKey(const Key('auto-faster')).evaluate().isEmpty; i++) {
      final button = find.byKey(const Key('reader-auto-scroll')).hitTestable();
      if (button.evaluate().isEmpty) {
        await tester.tapAt(Offset(size.width / 2, size.height / 2));
      } else {
        await tester.tap(button);
      }
      await tester.pump(const Duration(milliseconds: 600));
    }
    for (var i = 0; i < 7; i++) {
      await tester.tap(find.byKey(const Key('auto-faster')));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Speed 10'), findsOneWidget);
    for (var i = 0; i < 150 && page() == start; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(page(), isNot(start), reason: 'Auto-Scroll turned the page');
    await shot();
    await tester.tap(find.byKey(const Key('auto-stop')));
    await tester.pumpAndSettle();
    await setReaderSettings(settings: (await readerSettings()).copy(paged: false, pageTurn: 'slide'));
    await close(tester);
  });
  Future<int> bookId() async => (await libraryBooks(hidden: false)).firstWhere((b) => b.title == 'Two Fathers').id;

  /// Select a few words of the first paragraph on screen: swipe across them (scroll mode).
  Future<Offset> select(WidgetTester tester) async {
    final para = tester.getTopLeft(find.textContaining('paragraph 0.').first) + const Offset(12, 15);
    await tester.timedDragFrom(para, const Offset(160, 0), const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mode-bar')), findsOneWidget);
    return para;
  }

  Future<void> mode(WidgetTester tester, String name) async {
    final f = find.byKey(Key('mark-mode-$name'));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  test('Page curl geometry: the fold mirrors the corner onto the finger', () {
    const size = Size(400, 700);
    expect(Fold.of(size, 0, 0), isNull);
    final f = Fold.of(size, 0.3, -60)!;
    expect(f.corner, const Offset(400, 700));
    // Reflecting the corner over the fold lands on where it was pulled to.
    expect((f.reflect(f.corner) - f.at).distance, lessThan(0.01));
    expect(f.kept.length, greaterThanOrEqualTo(3));
    expect(f.lifted.length, greaterThanOrEqualTo(3));
    // Bound at the spine: never further from the bottom-left than the page is wide.
    final far = Fold.of(size, 0.5, -900)!;
    expect((far.at - const Offset(0, 700)).distance, lessThanOrEqualTo(400.01));
    // Fully turned: nothing stays flat.
    expect(Fold.of(size, 1, 0)!.kept.where((p) => p.dx > 0.5), isEmpty);
  });

  testWidgets('Rail scrubs the open chapter only', (tester) async {
    await openReader(tester, 'rail');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 300));
    final rail = tester.getRect(find.byKey(const Key('chapter-rail')));
    final g = await tester.startGesture(Offset(rail.center.dx, rail.top + 8 + rail.height * 0.5));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('rail-bubble')), findsOneWidget);
    expect(find.textContaining(RegExp(r'^Chapter 1 · \d+%$')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('rail-bubble')), matching: find.textContaining('Chapter 1 paragraph ')),
      findsOneWidget,
      reason: 'the bubble shows the paragraph there',
    );
    await shot();
    await g.moveTo(Offset(rail.center.dx, rail.bottom - 10));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Chapter 1 · 100%'), findsOneWidget, reason: 'the bottom is the end of chapter 1, not the book');
    await g.moveTo(Offset(rail.center.dx, rail.top + 8 + rail.height * 0.75));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.textContaining('Moved to'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('reader-chapter'))).data, 'Chapter 1');
    expect(find.textContaining(RegExp('Chapter 1 paragraph (2[5-9]|3[0-9])')), findsWidgets);
    await shot();
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp('Chapter 1 paragraph [0-9]\\.')), findsWidgets);
    await close(tester);
  });

  testWidgets('Words read: live counter, rail jumps barely count, session card on close', (tester) async {
    ReadingSession.minSeconds = 5;
    addTearDown(() => ReadingSession.minSeconds = 60);
    await openReader(tester, 'words');
    int words() => int.parse(tester.widget<Text>(find.byKey(const Key('reader-words'))).data!.replaceAll(',', ''));
    expect(words(), 0);
    // Read down the chapter a screen at a time (~20 words a paragraph).
    for (var i = 0; i < 10; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -250));
      for (var k = 0; k < 8; k++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }
    // Show the controls; the counter rolls up to the total.
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    await tester.tapAt(Offset(size.width / 2, size.height / 2));
    await tester.pumpAndSettle();
    final read = words();
    debugPrint('words read: $read');
    expect(read, greaterThan(100), reason: 'paragraphs scrolled past count');
    expect(read, lessThanOrEqualTo(40 * 22), reason: 'never more than the chapter');
    await shot();
    // The counter is a button: this sitting so far, and back to the page.
    await tester.tap(find.byKey(const Key('reader-session')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('session-menu')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('session-menu')), findsNothing);
    expect(find.byKey(const Key('reader-words')), findsOneWidget);
    // Closing shows this sitting's card; dismissing it leaves the book.
    await tester.tap(find.byKey(const Key('reader-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('session-card')), findsOneWidget);
    expect(find.text(groupedCount(read)), findsWidgets);
    expect(find.text('Focus'), findsOneWidget);
    await shot();
    await tester.binding.handlePopRoute(); // closes the card
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('session-card')), findsNothing);
    expect(find.byKey(const Key('reader-words')), findsNothing, reason: 'the reader closed after the card');
  });

  testWidgets('Mode bar: every mode in reach, slide along it; handles drag across lines', (tester) async {
    await openReader(tester, 'modes');
    final para = await select(tester);
    for (final m in ['highlight', 'note', 'voice', 'scribble', 'look-up', 'translate', 'share']) {
      expect(tester.getRect(find.byKey(Key('mark-mode-$m'))).height, greaterThanOrEqualTo(48), reason: m);
    }
    await shot();
    // Slide a finger from Highlight to Share: the mode follows the finger.
    final from = tester.getCenter(find.byKey(const Key('mark-mode-highlight')));
    final to = tester.getCenter(find.byKey(const Key('mark-mode-share')));
    final g = await tester.startGesture(from);
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset.lerp(from, to, i / 10)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mark-share')), findsOneWidget);
    await shot();
    // The end handle sits after the swiped words; drag it two lines down. The page must not scroll.
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    final before = scroll.pixels;
    final h = await tester.startGesture(para + const Offset(160, 0));
    for (var i = 1; i <= 8; i++) {
      await h.moveTo(para + Offset(160 - 10.0 * i, 9.0 * i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await h.up();
    await tester.pumpAndSettle();
    expect(scroll.pixels, before, reason: 'dragging a handle must not scroll');
    await tester.tap(find.byKey(const Key('mark-copy')));
    await tester.pumpAndSettle();
    final copied = (await Clipboard.getData('text/plain'))?.text ?? '';
    expect(copied.split(' ').length, greaterThan(8), reason: 'the selection grew onto the next lines: "$copied"');
    await close(tester);
  });

  testWidgets('Share Quote, Look Up, Translate, AI recap', (tester) async {
    await openReader(tester, 'share');
    await select(tester);
    await mode(tester, 'share');
    await tester.tap(find.byKey(const Key('mark-share')));
    await tester.pumpAndSettle();
    expect(find.text('Share Quote'), findsOneWidget);
    expect(find.byKey(const Key('quote-card')), findsOneWidget);
    await tester.tap(find.byKey(const Key('quote-bg-2')));
    await tester.pumpAndSettle();
    await shot();
    await tester.tap(find.byKey(const Key('quote-save')));
    for (var i = 0; i < 30 && find.textContaining(RegExp('Saved to Photos|save the image')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
    }
    expect(find.text('Saved to Photos'), findsOneWidget);
    await shot();
    await close(tester);

    await select(tester);
    await mode(tester, 'look-up');
    await tester.tap(find.byKey(const Key('mark-look-up')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('look-up-card')), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 4)));
    await tester.pumpAndSettle();
    await shot();
    await tester.tap(find.byKey(const Key('mark-hide')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('look-up-card')), findsNothing);

    await select(tester);
    await mode(tester, 'translate');
    await tester.tap(find.byKey(const Key('mark-translate')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('translate-card')), findsOneWidget);
    expect(find.textContaining('Machine translation'), findsOneWidget);
    // ML Kit on the phone: the first time it gets the Bengali model, then translates.
    String said() => tester.widget<Text>(find.byKey(const Key('translate-text'))).data!;
    for (var i = 0; i < 180 && (said().startsWith('Getting') || said().startsWith('Translating')); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pump();
    }
    debugPrint('translated: ${said()}');
    expect(find.text('Copy'), findsOneWidget, reason: said());
    expect(said(), isNot(contains('paragraph')));
    await shot();
    await tester.tap(find.byKey(const Key('mark-hide')));
    await tester.pumpAndSettle();

    // 3.54 / 3.55: AI Helpers in More once a helper is on; the recap says AI isn't set up.
    await setAppPref(key: 'ai.recap', value: 'on');
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    await tester.tapAt(Offset(size.width / 2, size.height / 2));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('menu-ai')), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('menu-ai')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reader-recap')), findsOneWidget);
    expect(find.text('This chapter so far'), findsOneWidget);
    expect(find.byKey(const Key('ai-unavailable')), findsOneWidget);
    await shot();
    await setAppPref(key: 'ai.recap', value: 'off');
    await close(tester);
    await close(tester);
  });

  testWidgets('Voice note card and Scribble', (tester) async {
    final id = await bookId();
    final ch = (await bookChapters(bookId: id)).first;
    // A recorded note (recording itself needs the microphone permission dialog).
    final f = File('${(await voiceFolder()).path}/test.m4a')..writeAsBytesSync([0]);
    await addMark(
      bookId: id,
      chapterId: ch.id,
      paragraphIndex: 2,
      start: 0,
      end: 30,
      colour: 3,
      note: '',
      text: 'Chapter 1 paragraph 1.',
      media: jsonEncode({'voice': f.uri.pathSegments.last, 'secs': 12}),
    );
    await openReader(tester, 'voice');
    final voiced = tester.getTopLeft(find.textContaining('paragraph 1.').first) + const Offset(20, 12);
    await tester.tapAt(voiced);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-card')), findsOneWidget);
    expect(find.text('0:12'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('mark-delete')));
    await tester.pumpAndSettle();
    await eventually(() async => (await bookMarks(bookId: id)).length, 0);

    // Voice mode: record while the phone speaks a line; the note keeps what the phone heard (3.80, 3.81).
    // The runner grants the microphone (no permission dialog in tests).
    final at = await select(tester);
    await mode(tester, 'voice');
    expect(find.byKey(const Key('voice-record')), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('voice-record')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('voice-recording')), findsOneWidget);
    final voice = (await listening.voices()).firstWhere((v) => v.lang.startsWith('en') && !v.network);
    await listening.preview(voice.name);
    for (var i = 0; i < 70; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await shot();
    await tester.tap(find.byKey(const Key('voice-stop')));
    await tester.pumpAndSettle();
    await eventually(() async => (await bookMarks(bookId: id)).where((m) => m.media.contains('voice')).length, 1);
    final note = (await bookMarks(bookId: id)).single;
    debugPrint('voice note media: ${note.media}');
    expect((jsonDecode(note.media)['text'] as String? ?? '').length, greaterThan(3), reason: 'transcript');
    if (find.byKey(const Key('voice-card')).evaluate().isEmpty) {
      await tester.tapAt(at); // the marked paragraph opens its note (3.81)
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('voice-card')), findsOneWidget);
    expect(find.textContaining(jsonDecode(note.media)['text'] as String), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('mark-delete')));
    await tester.pumpAndSettle();
    await eventually(() async => (await bookMarks(bookId: id)).length, 0);
    await select(tester);

    // Scribble: draw, undo, draw, Done.
    await mode(tester, 'scribble');
    expect(find.byKey(const Key('scribble-done')), findsOneWidget);
    final para = tester.getTopLeft(find.textContaining('paragraph 0.').first);
    await tester.dragFrom(para + const Offset(30, 20), const Offset(120, 6));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('scribble-undo')));
    await tester.pumpAndSettle();
    await tester.dragFrom(para + const Offset(30, 20), const Offset(140, 4));
    await tester.pumpAndSettle();
    await shot();
    await tester.tap(find.byKey(const Key('scribble-done')));
    await tester.pumpAndSettle();
    await eventually(() async => (await bookMarks(bookId: id)).where((m) => m.media.contains('strokes')).length, 1);
    final m = (await bookMarks(bookId: id)).single;
    expect((jsonDecode(m.media)['strokes'] as List).length, 1, reason: 'undo dropped the first stroke');
    await shot();
    await deleteMark(id: m.id);
    await close(tester);
  });

  testWidgets('Pinch to Chapter Overview and All Chapters', (tester) async {
    await openReader(tester, 'pinch');
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final c = Offset(size.width / 2, size.height / 2);
    Future<void> pinch(double from, double to) async {
      final a = await tester.startGesture(c - Offset(from, 0), pointer: 7);
      final b = await tester.startGesture(c + Offset(from, 0), pointer: 8);
      for (var i = 1; i <= 6; i++) {
        final d = from + (to - from) * i / 6;
        await a.moveTo(c - Offset(d, 0));
        await b.moveTo(c + Offset(d, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
    }

    await pinch(140, 40);
    expect(find.byKey(const Key('overview-title')), findsOneWidget);
    expect(find.text('Chapters 1–3'), findsOneWidget);
    expect(find.byKey(const Key('overview-chapter-1')), findsOneWidget);
    await shot();
    await pinch(140, 40);
    expect(find.text('All Chapters'), findsOneWidget);
    expect(find.byKey(const Key('overview-block-0')), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('overview-block-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('overview-chapter-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('overview-title')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const Key('reader-chapter'))).data, 'Chapter 3');
    await close(tester);
  });
}

/// Saves go through async FFI calls: poll until [get] returns [want].
Future<void> eventually<T>(Future<T> Function() get, T want) async {
  for (var i = 0; i < 20 && await get() != want; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(await get(), want);
}
