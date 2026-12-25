import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/listen/listen.dart';
import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/features/browse/novel_settings.dart';
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Find & Replace: rules added from the reader's menu change the page, highlights stay on their words, search and
/// read-aloud use the new text, and deleting a rule brings the original back.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late final int book;
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-rules')).path);
    for (final k in ['reader.pagesCoach', 'reader.pinchCoach']) {
      await setAppPref(key: k, value: '1');
    }
    await setAppPref(key: 'whats-new-seen', value: appVersion);
    final text = StringBuffer('Chapter 1: The Bell\n\n');
    for (var i = 0; i < 30; i++) {
      text.write('Paragraph $i. Li Wei heard the bell over the wet roofs and nobody looked up.\n\n');
    }
    book = await importBook(fileName: 'Bells.txt', bytes: Uint8List.fromList(utf8.encode(text.toString())));
  });

  Future<void> shot(String name) async {
    // ignore: avoid_print
    print('SHOT $name');
    await Future<void>.delayed(const Duration(seconds: 3));
  }

  Finder page(String t) => find.textContaining(t, findRichText: true);

  Future<void> rule(WidgetTester tester, String find_, String to) async {
    await tester.enterText(find.byKey(const Key('rule-find')), find_);
    await tester.enterText(find.byKey(const Key('rule-replace')), to);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('Rules from the reader menu', (tester) async {
    final chapter = (await bookChapters(bookId: book)).first.id;
    final blocks = await chapterBlocks(chapterId: chapter);
    final p = blocks.indexWhere((b) => b.text.startsWith('Paragraph 2.'));
    final at = blocks[p].text.indexOf('heard the bell');
    await addMark(bookId: book, chapterId: chapter, paragraphIndex: p, start: at, end: at + 14, colour: 0, note: '',
        text: 'heard the bell', media: '');

    await tester.pumpWidget(BooktaleApp(key: UniqueKey()));
    for (var i = 0; i < 60 && find.text('Bells').evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bells').last);
    await tester.pumpAndSettle();
    expect(page('Li Wei heard'), findsWidgets);

    // Listening while the rules change: the voice carries on from the same paragraph with the new text.
    final item = (await bookItem(bookId: book))!;
    expect(await listening.start(item, chapter, 1), isTrue);
    addTearDown(listening.stop);
    for (var i = 0; i < 20 && listening.state == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    listening.playPause();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tapAt(tester.getCenter(find.byType(MaterialApp)));
    await tester.pumpAndSettle();
    await tap(tester, 'reader-more');
    await shot('fr-menu');
    await tap(tester, 'menu-replace');
    await shot('fr-empty');
    await tap(tester, 'rule-add');
    await rule(tester, 'Li Wei ', 'Alexander');
    await shot('fr-sheet');
    await tap(tester, 'rule-done');
    await tap(tester, 'rule-add');
    await rule(tester, ' over the wet roofs', '');
    await tap(tester, 'rule-done');
    await shot('fr-list');
    expect((await novelRules(bookId: book)).map((r) => r.find), ['Li Wei', 'over the wet roofs']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(page('Alexander heard the bell'), findsWidgets);
    expect(page('Li Wei'), findsNothing);
    expect(page('wet roofs'), findsNothing);
    expect(page('heard the bell and nobody'), findsWidgets);
    final m = (await bookMarks(bookId: book)).single;
    final now = (await chapterBlocks(chapterId: chapter))[p].text;
    expect(now.substring(m.startOffset, m.endOffset), 'heard the bell');
    expect((await searchBook(bookId: book, query: 'alexander')).length, 30);
    expect(await searchBook(bookId: book, query: 'li wei'), isEmpty);
    expect(listening.active, isTrue);
    expect(listening.playing, isFalse, reason: 'still paused');
    await shot('fr-reader');
    await listening.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('Edit, delete, undo from Novel Settings', (tester) async {
    await tester.pumpWidget(MaterialApp(home: NovelSettingsPage(bookId: book, title: 'Bells', sourceName: 'File')));
    await tester.pumpAndSettle();
    await shot('fr-settings');
    await tap(tester, 'ns-replace');
    await tap(tester, 'rule-0');
    await rule(tester, 'Li Wei', 'Leo');
    await tap(tester, 'rule-done');
    expect((await novelRules(bookId: book)).map((r) => r.replace), ['Leo', '']);
    await tap(tester, 'rule-delete-0');
    expect((await novelRules(bookId: book)).length, 1);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((await novelRules(bookId: book)).length, 2);
    await tap(tester, 'rule-delete-0');
    await tap(tester, 'rule-delete-0');
    expect((await chapterBlocks(chapterId: (await bookChapters(bookId: book)).first.id))[1].text, contains('Li Wei'));
  });
}
