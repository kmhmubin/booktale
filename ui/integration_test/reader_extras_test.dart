import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/reader/appearance.dart' show ReaderSettingsCopy, ReaderLook;
import 'package:booktale/features/reader/marks.dart' show voiceFolder;
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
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
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-rx')).path);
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
    expect(find.text('CHAPTER 2'), findsWidgets);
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
    }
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

    // Voice mode shows the record button.
    await select(tester);
    await mode(tester, 'voice');
    expect(find.byKey(const Key('voice-record')), findsOneWidget);
    await shot();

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
