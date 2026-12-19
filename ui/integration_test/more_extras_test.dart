import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/more/backup_page.dart';
import 'package:booktale/features/more/import_kothagolp.dart';
import 'package:booktale/features/more/more_page.dart';
import 'package:booktale/features/more/notes_page.dart';
import 'package:booktale/features/more/settings_extras.dart';
import 'package:booktale/features/more/settings_pages.dart';
import 'package:booktale/features/more/stats_extras.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Section 7 extras: Notes & Highlights (7.22–7.29), stats extras (7.7–7.14), Settings rows (7.43–7.66),
/// Backup import (7.39), About (7.68–7.73).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-more')).path);
  });

  Future<void> shot() => Future<void>.delayed(Duration(seconds: const bool.fromEnvironment('SHOTS') ? 4 : 0));

  Future<void> pump(WidgetTester tester, [int ms = 200]) async {
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    await tester.pumpAndSettle();
  }

  Future<void> until(WidgetTester tester, Finder f, {int seconds = 20}) async {
    for (var i = 0; i < seconds * 4 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
    }
    expect(f, findsWidgets);
  }

  Widget app(Widget home) => MaterialApp(key: UniqueKey(), theme: Paper.theme(), home: home);

  testWidgets('Notes & Highlights: list, search, hold menu, edit, filter, export, empty', (tester) async {
    await tester.pumpWidget(app(const NotesPage()));
    await until(tester, find.byKey(const Key('notes-empty')));
    expect(find.text('No Notes Yet'), findsOneWidget);
    await shot();

    final text = List.generate(3, (i) => 'Chapter ${i + 1}\n\nThe lamp burned low over page ${i + 1}.\n').join('\n');
    final id = await importBook(fileName: 'Lamp.txt', bytes: utf8.encode(text));
    final chapters = await bookChapters(bookId: id);
    await addMark(
      bookId: id,
      chapterId: chapters[1].id,
      paragraphIndex: 0,
      start: 0,
      end: 8,
      colour: 0,
      note: 'Remember this',
      text: 'The lamp',
      media: '',
    );
    await addMark(
      bookId: id,
      chapterId: chapters[2].id,
      paragraphIndex: 0,
      start: 4,
      end: 8,
      colour: 1,
      note: '',
      text: 'lamp burned',
      media: '',
    );

    await tester.pumpWidget(app(const NotesPage()));
    await until(tester, find.byKey(Key('notes-novel-$id')));
    expect(find.text('2 highlights'), findsOneWidget);
    expect(find.text('Remember this'), findsOneWidget);
    expect(find.text('Chapter 2 · Today'), findsOneWidget);
    await shot();

    // 7.24 search
    await tester.enterText(find.byKey(const Key('notes-search')), 'burned');
    await pump(tester);
    expect(find.text('1 note matches'), findsOneWidget);
    expect(find.text('1 of 2 highlights'), findsOneWidget);
    await shot();
    await tester.tap(find.text('Cancel'));
    await pump(tester);

    // 7.25 hold menu → 7.26 edit note
    final marks = await bookMarks(bookId: id);
    final first = marks.firstWhere((m) => m.note == 'Remember this');
    await tester.longPress(find.byKey(Key('note-entry-${first.id}')));
    await pump(tester);
    expect(find.byKey(const Key('note-delete')), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('note-edit')));
    await pump(tester);
    await tester.enterText(find.byKey(const Key('note-field')), 'Lamp motif');
    await tester.tap(find.byKey(const Key('note-save')));
    await pump(tester, 400);
    expect(find.text('Lamp motif'), findsOneWidget);

    // 7.27 more menu → 7.28 export sheet
    await tester.tap(find.byKey(const Key('notes-more')));
    await pump(tester);
    expect(find.text('Export Notes…'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notes-export')));
    await pump(tester);
    expect(find.text('Works with Obsidian and Notion'), findsOneWidget);
    expect(find.text('2 notes'), findsOneWidget);
    await shot();
    await tester.tapAt(const Offset(20, 20)); // close without exporting
    await pump(tester, 500);

    // 7.23 one novel, colour filters
    await tester.tap(find.byKey(Key('notes-novel-$id')));
    await until(tester, find.byKey(const Key('novel-notes')));
    expect(find.text('All 2'), findsOneWidget);
    await tester.tap(find.text('Red'));
    await pump(tester);
    expect(find.text('Lamp motif'), findsNothing);
    await shot();

    final md = notesText([(book: (await bookItem(bookId: id))!, marks: await bookMarks(bookId: id))], markdown: true);
    expect(md, contains('> The lamp'));
    expect(md, contains('Lamp motif'));
  });

  testWidgets('Stats extras: daily goal, recap, milestone, award', (tester) async {
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Center(
            child: TextButton(onPressed: () => showDailyGoalSheet(context, 15), child: const Text('goal')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('goal'));
    await pump(tester);
    expect(find.text('No Goal'), findsOneWidget);
    await shot();

    await tester.pumpWidget(app(const RecapPage(previous: false)));
    await until(tester, find.textContaining('in Reading'));
    await shot();

    await tester.pumpWidget(app(const MilestonePage(days: 7)));
    await pump(tester);
    expect(find.text('7-day streak'), findsOneWidget);
    await shot();
  });

  testWidgets('Settings: storage, erase sheet, language, lock, tracking, AI key, icon, e-ink', (tester) async {
    await tester.pumpWidget(app(const SettingsPage()));
    await until(tester, find.byKey(const Key('settings-page')));
    await pump(tester, 500);
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings-cache')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await pump(tester);
    expect(find.text('Pages saved while browsing sources. Downloaded chapters aren’t affected.'), findsOneWidget);
    await shot();

    await tester.tap(find.byKey(const Key('settings-erase')));
    await pump(tester);
    expect(find.text('Erase everything on this phone?'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('erase-cancel')));
    await pump(tester, 500);
    expect(await libraryBooks(hidden: false, shelfId: null), isNotEmpty, reason: 'Cancel erases nothing');

    await tester.tap(find.byKey(const Key('settings-lock')));
    await until(tester, find.byKey(const Key('app-lock-page')));
    expect(find.text('Require Unlock'), findsOneWidget);
    await shot();

    await tester.pumpWidget(app(const LanguagePage()));
    await pump(tester);
    expect(find.text('System Default'), findsOneWidget);

    await tester.pumpWidget(app(const TrackingPage()));
    await pump(tester);
    expect(find.text('AniList'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tracker-anilist')));
    await pump(tester);
    expect(find.text('Connect AniList'), findsOneWidget);
    await shot();

    // 7.61 → 7.64 with a key Google rejects
    await tester.pumpWidget(app(const AddProviderPage()));
    await pump(tester);
    await tester.enterText(find.byKey(const Key('provider-key')), 'not-a-real-key');
    await tester.tap(find.byKey(const Key('provider-save')));
    await until(tester, find.byKey(const Key('provider-error')));
    expect(aiProviders(), isEmpty);
    await shot();

    await tester.pumpWidget(app(const AppIconPage()));
    await pump(tester);
    expect(find.text('Midnight'), findsOneWidget);
    await shot();

    await tester.pumpWidget(app(const AppearancePage()));
    await pump(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('appearance-eink')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('appearance-eink')));
    await pump(tester);
    expect(find.text('Set up Booktale for E-ink?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('eink-on')));
    await pump(tester, 500);
    expect((await readerSettings(bookId: null)).pageTurn, 'none');
    await tester.tap(find.byKey(const Key('appearance-eink')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('eink-restore')));
    await pump(tester, 500);
    expect((await readerSettings(bookId: null)).pageTurn, isNot('none'));
  });

  testWidgets('Backup import sheet, About sheets, crash screen', (tester) async {
    await tester.pumpWidget(app(const BackupPage()));
    await until(tester, find.byKey(const Key('import-kothagolp')));
    expect(find.text('Sync Across Devices'), findsOneWidget);
    await shot();

    final b = KothagolpBackup.parse(
      '{"library": [{"url": "https://example.com/n", "name": "N", "apiName": "NoSuchSource", "readingStatus": "READING"}]}',
    );
    final r = await tester.runAsync(() => importKothagolp(b));
    expect(r!.imported, 0);
    expect(r.missingSources, ['NoSuchSource']);

    await tester.pumpWidget(app(const AboutPage()));
    await pump(tester);
    await tester.tap(find.text('What’s New'));
    await pump(tester);
    expect(find.text('Have any chapter read aloud.'), findsOneWidget);
    await shot();
    await tester.tapAt(const Offset(20, 20));
    await pump(tester, 500);

    await tester.tap(find.text('Privacy'));
    await pump(tester);
    expect(find.text('No account'), findsOneWidget);
    await shot();

    await tester.pumpWidget(app(const LicensesPage(version: '0.1')));
    await pump(tester);
    expect(find.text('Booktale is licensed under GPL-3.0.'), findsOneWidget);

    await tester.pumpWidget(app(const ErrorScreen(details: 'boom')));
    await pump(tester);
    expect(find.text('Booktale ran into a problem'), findsOneWidget);
    await tester.tap(find.text('Copy Details'));
    await pump(tester);
    expect((await Clipboard.getData('text/plain'))?.text, 'boom');
    await shot();
  });
}
