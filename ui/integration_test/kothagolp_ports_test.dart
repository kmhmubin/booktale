import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/reader/reader_settings_page.dart';
import 'package:booktale/features/listen/listen.dart';
import 'package:booktale/features/listen/voice_page.dart';
import 'package:booktale/features/reader/appearance.dart';
import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/api/tts.dart';
import 'package:booktale/src/rust/api/updates.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

/// Reading features carried over from Kothagolp: hidden titles and credits, spacing, Night Warmth, Screen Rotation,
/// voice pitch, Refresh Novel Details (live).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late final int book;
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-ports')).path);
    await addSites([siteA.id]);
    await setAppPref(key: 'whats-new-seen', value: appVersion); // its sheet would cover the first screen
    final text = StringBuffer('Chapter 1: The Bell\n\nThe Bell\n\nTranslator: Ann\n\n');
    for (var i = 0; i < 40; i++) {
      text.write('Paragraph $i. The bell rang over the wet roofs, and nobody in the square looked up to see who had '
          'pulled the rope.\n\n');
    }
    book = await importBook(fileName: 'Bells.txt', bytes: Uint8List.fromList(utf8.encode(text.toString())));
  });

  Future<void> shot(String name) async {
    // ignore: avoid_print
    print('SHOT $name');
    await Future<void>.delayed(Duration(seconds: const bool.fromEnvironment('SHOTS') ? 3 : 0));
  }

  Future<void> open(WidgetTester tester, ReaderSettings s) async {
    await setReaderSettings(settings: s);
    await setAppPref(key: 'reader.pagesCoach', value: '1');
    await setAppPref(key: 'reader.pinchCoach', value: '1');
    final first = (await bookChapters(bookId: book)).first;
    await saveReadingPosition(bookId: book, chapterId: first.id, paragraphIndex: 0, charOffset: 0, fraction: 0);
    await tester.pumpWidget(BooktaleApp(key: UniqueKey()));
    await tester.pumpAndSettle();
    for (var i = 0; i < 40 && find.text('Bells').evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250)); // the first launch after an install is slow
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bells').last);
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  for (final paged in [false, true]) {
    testWidgets('Reader: credits hidden, wide gaps, warmth (${paged ? 'pages' : 'scroll'})', (tester) async {
      final s = (await readerSettings()).copy(paged: paged, pageTurn: 'slide', warmth: 0, hideBloat: false);
      await open(tester, s);
      expect(find.textContaining('Translator: Ann', findRichText: true), findsWidgets);
      await shot('plain-$paged');
      await close(tester);

      await open(
        tester,
        s.copy(hideBloat: true, warmth: 0.7, paragraphSpacing: 28, wordSpacing: 16),
      );
      expect(find.textContaining('Translator: Ann', findRichText: true), findsNothing);
      expect(find.textContaining('Paragraph 0.', findRichText: true), findsWidgets);
      if (!paged) {
        await tester.tapAt(tester.getCenter(find.byType(Scrollable).first));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('reader-more')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('menu-themes')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('dial-warmth')));
        await tester.pumpAndSettle();
        await shot('themes');
        final page = tester.state(find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(Scrollable)).first);
        await tester.drag(find.byKey(const Key('dial-warmth')), const Offset(-300, 0));
        await tester.pumpAndSettle();
        expect((await readerSettings()).warmth, 0);
        expect(page.mounted, isTrue, reason: 'the page keeps its place when warmth goes off');
        await tester.tap(find.byKey(const Key('customize')));
        await tester.pumpAndSettle();
        await shot('customize');
        await tester.ensureVisible(find.byKey(const Key('customize-hide-bloat')));
        await tester.tap(find.byKey(const Key('customize-hide-bloat')));
        await tester.pumpAndSettle();
        expect((await readerSettings()).hideBloat, isFalse);
        await shot('customize-end');
        await tester.tapAt(const Offset(20, 80)); // closes the sheet
        await tester.pumpAndSettle();
        expect(find.textContaining('Translator: Ann', findRichText: true), findsWidgets, reason: 'back at once');
      }
      await shot('changed-$paged');
      await close(tester);
    });
  }

  testWidgets('Settings: rotation holds and lets go, credits switch', (tester) async {
    await setReaderSettings(settings: (await readerSettings()).copy(hideBloat: false, paged: false, warmth: 0));
    await tester.pumpWidget(MaterialApp(theme: Paper.theme(), home: const ReaderSettingsPage()));
    // pump, not settle: the picked reading mode's picture keeps moving.
    Future<void> pump() => tester.pump(const Duration(milliseconds: 600));
    await pump();
    await pump();
    await tester.scrollUntilVisible(
      find.byKey(const Key('reader-orientation')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(tester.element(find.byKey(const Key('reader-hide-bloat'))), alignment: 0.5);
    await pump();
    await tester.tap(find.byKey(const Key('reader-hide-bloat')));
    await tester.tap(find.byKey(const Key('reader-orientation')));
    await pump();
    await pump();
    await tester.tap(find.byKey(const Key('orientation-landscape')));
    await pump();
    await pump();
    await shot('reader-settings');
    final s = await readerSettings();
    expect((s.hideBloat, s.orientation), (true, 'landscape'));

    bool wide() => tester.view.physicalSize.width > tester.view.physicalSize.height;
    Future<void> turns(bool to) async {
      for (var i = 0; i < 20 && wide() != to; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await open(tester, s);
    await turns(true);
    expect(wide(), isTrue, reason: 'reader held in landscape');
    await shot('landscape');
    await close(tester);
    // Lying flat the device may stay as it was; `dumpsys activity` shows whether the app still asks for landscape.
    await shot('released');
    await setReaderSettings(settings: s.copy(orientation: 'auto'));
  });

  testWidgets('Voice: pitch is saved and reaches the player', (tester) async {
    addTearDown(listening.stop);
    await listening.setSpeed(1.2);
    expect((await listenSettings()).speed, 1.2, reason: 'reads "1.2×", not 1.2000000476837158×');
    await tester.pumpWidget(MaterialApp(theme: Paper.theme(), home: const ListeningPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('voice-pitch')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('voice-pitch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pitch-1.3')));
    await tester.pumpAndSettle();
    await shot('voice');
    expect((await listenSettings()).pitch, 1.3);
    final item = (await libraryBooks(hidden: false)).firstWhere((b) => b.id == book);
    final chapter = (await bookChapters(bookId: book)).first;
    expect(await listening.start(item, chapter.id, 0), isTrue);
    Map<String, Object?>? st;
    for (var i = 0; i < 40 && st?['pitch'] == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      st = await const MethodChannel('booktale/tts').invokeMapMethod<String, Object?>('state');
    }
    expect(st?['pitch'] as double?, closeTo(1.3, 0.001));
    await listening.setSpeed(1.5);
    st = await const MethodChannel('booktale/tts').invokeMapMethod<String, Object?>('state');
    expect(st?['pitch'] as double?, closeTo(1.3, 0.001), reason: 'a new speed keeps the pitch');
  });

  testWidgets('Refresh Novel Details: loads again, keeps edits', (tester) async {
    final info = await sourceNovel(sourceId: siteA.id, url: siteA.novel);
    expect(await refreshTargets(), isEmpty, reason: 'only library novels');
    await restoreBooks(bookIds: Int64List.fromList([info.bookId]));
    expect((await refreshTargets()).map((t) => t.bookId), [info.bookId]);
    await refreshDetails(bookId: info.bookId);
    Future<BookItem> now() async => (await libraryBooks(hidden: false)).firstWhere((b) => b.id == info.bookId);
    expect((await now()).coverPath, isNotNull);
    await editNovel(bookId: info.bookId, title: 'Mine', author: 'Me', synopsis: null, tags: ['x']);
    await refreshDetails(bookId: info.bookId);
    expect((await now()).title, 'Mine');
  });
}
