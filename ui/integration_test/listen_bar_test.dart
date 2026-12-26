import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:booktale/features/listen/listen.dart' show listening;
import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/features/reader/appearance.dart';
import 'package:booktale/features/reader/marks.dart' show MarkedParagraph;
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/tts.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// The listening bar hides and shows with the reader's controls; the voice keeps going (Scroll and Pages).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late final int novel, long;
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-bar')).path);
    if ((await libraryBooks(hidden: false)).isNotEmpty) throw StateError('not the empty test library');
    for (final k in ['reader.pagesCoach', 'reader.pinchCoach']) {
      await setAppPref(key: k, value: '1');
    }
    await setAppPref(key: 'whats-new-seen', value: appVersion);
    final text = StringBuffer('Chapter 1: The Bell\n\n');
    for (var i = 0; i < 40; i++) {
      text.write('Paragraph $i. The bell rang over the wet roofs, and nobody in the square looked up to see who had '
          'pulled the rope.\n\n');
    }
    novel = await importBook(fileName: 'Bells.txt', bytes: Uint8List.fromList(utf8.encode(text.toString())));
    // Long paragraphs (about 800 letters each, the importer's limit), so they run over page breaks.
    final lines = [
      for (var i = 0; i < 90; i++) 'L${'$i'.padLeft(3, '0')} is where the river turned under the old stone bridge and ran on.',
    ].join(' ');
    long = await importBook(
      fileName: 'River.txt',
      bytes: Uint8List.fromList(utf8.encode('Chapter 1: The River\n\nA short start.\n\n$lines\n\nThe end of it.\n\n')),
    );
  });

  Future<void> shot(String name) async {
    // ignore: avoid_print
    print('SHOT $name');
    await Future<void>.delayed(const Duration(seconds: 3));
  }

  // The voice repaints all the time: never pumpAndSettle while it reads.
  Future<void> until(WidgetTester tester, bool Function() ok, String why) async {
    for (var i = 0; i < 60 && !ok(); i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(ok(), isTrue, reason: why);
    await tester.pump(const Duration(milliseconds: 600));
  }

  final bar = find.byKey(const Key('listen-play-pause'));
  bool shown() => bar.hitTestable().evaluate().isNotEmpty;
  double timeLeft(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.ancestor(of: find.byKey(const Key('reader-time-left')), matching: find.byType(AnimatedOpacity)).first,
      )
      .opacity;

  for (final paged in [false, true]) {
    testWidgets('Listening bar follows the controls, ${paged ? 'Pages' : 'Scroll'}', (tester) async {
      addTearDown(listening.stop);
      final s = await readerSettings();
      await setReaderSettings(settings: s.copy(paged: paged));
      final first = (await bookChapters(bookId: novel)).first;
      await saveReadingPosition(bookId: novel, chapterId: first.id, paragraphIndex: 0, charOffset: 0, fraction: 0);
      await tester.pumpWidget(BooktaleApp(key: UniqueKey()));
      await until(tester, () => find.text('Bells').evaluate().isNotEmpty, 'library');
      await tester.tap(find.text('Bells').last);
      await tester.pumpAndSettle();
      final middle = tester.getCenter(find.byType(BooktaleApp));

      await tester.tapAt(middle);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reader-listen')));
      await until(tester, shown, 'bar shows when listening starts');
      await shot('lb-$paged-shown');

      await tester.tapAt(middle);
      await until(tester, () => !shown(), 'a tap hides the bar');
      // An open book (landscape tablet) prints its page numbers on the pages instead.
      final book = find.byKey(const Key('page-number-left')).evaluate().isNotEmpty;
      expect(timeLeft(tester), book ? 0 : 1);
      await shot('lb-$paged-hidden');
      final at = ttsState()?.block;
      await until(tester, () => ttsState()?.block != at, 'the voice keeps going');
      expect(listening.playing, isTrue);
      expect(shown(), isFalse, reason: 'and the bar stays away');

      await tester.tapAt(middle);
      await until(tester, shown, 'a tap brings it back');
      expect(timeLeft(tester), 0);
      await tester.tap(bar);
      await until(tester, () => !listening.playing, 'pause works');
      await listening.stop();
      await tester.pump(const Duration(seconds: 1));
      expect(bar, findsNothing);
    });
  }

  for (final paged in [false, true]) {
    testWidgets('The paragraph being read is tinted, ${paged ? 'Pages' : 'Scroll'}', (tester) async {
      addTearDown(listening.stop);
      final s = await readerSettings();
      await setReaderSettings(settings: s.copy(paged: paged));
      final first = (await bookChapters(bookId: long)).first;
      await saveReadingPosition(bookId: long, chapterId: first.id, paragraphIndex: 0, charOffset: 0, fraction: 0);
      final blocks = await chapterBlocks(chapterId: first.id);
      await tester.pumpWidget(BooktaleApp(key: UniqueKey()));
      await until(tester, () => find.text('River').evaluate().isNotEmpty, 'library');
      await tester.tap(find.text('River').last);
      await tester.pumpAndSettle();
      final size = tester.getSize(find.byType(BooktaleApp));
      final middle = size.center(Offset.zero);

      final tint = find.byKey(const Key('spoken'));
      List<String> tinted() => [
        for (final e in find.ancestor(of: tint, matching: find.byType(Stack)).evaluate())
          for (final m in find
              .descendant(of: find.byElementPredicate((x) => identical(x, e)), matching: find.byType(MarkedParagraph))
              .evaluate())
            if (find.descendant(of: find.byElementPredicate((x) => identical(x, e)), matching: tint).evaluate().length == 1)
              (m.widget as MarkedParagraph).text,
      ];
      // The first letters of the sentence being read are in a tinted paragraph on screen.
      bool follows() {
        final st = ttsState();
        if (st == null || tint.evaluate().isEmpty) return false;
        final text = blocks[st.block].text;
        final word = text.substring(st.at, (st.at + 4).clamp(0, text.length));
        return tinted().any((t) => t.contains(word));
      }

      await tester.tapAt(middle);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reader-listen')));
      await until(tester, follows, 'tinted from the start');
      await tester.tapAt(middle); // controls away
      await until(tester, () => !shown(), 'controls hide');

      var turned = false; // to the next page in the middle of a paragraph
      for (var i = 0; i < 15 && (paged ? !turned || i < 3 : i < 6); i++) {
        final was = (ttsState()!.block, ttsState()!.at), page = tinted().first;
        listening.seek(20);
        await until(tester, () => (ttsState()!.block, ttsState()!.at) != was, 'the voice moved');
        await until(tester, follows, 'the tint follows the voice (${ttsState()?.block}, ${ttsState()?.at})');
        turned |= ttsState()!.block == was.$1 && tinted().first != page;
        if (i == 2) await shot('sp-$paged-middle');
      }
      expect(tester.takeException(), isNull);
      expect(ttsState()!.block, greaterThan(2), reason: 'well into the chapter');
      if (!paged) return;
      expect(turned, isTrue, reason: 'the page turned inside a paragraph');
      await shot('sp-$paged-later');

      // Leafing away inside the paragraph: the next sentence doesn't pull the page back.
      final reading = tinted().first;
      await tester.tapAt(Offset(size.width * 0.1, size.height / 2));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      final away = tinted().firstOrNull;
      expect(away, isNot(reading));
      final (block, at) = (ttsState()!.block, ttsState()!.at);
      await until(tester, () => ttsState()!.at != at, 'the voice goes on');
      if (ttsState()!.block != block) return; // a new paragraph does bring the page back
      expect(tinted().firstOrNull, away);
    });
  }
}
