import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:booktale/features/browse/extensions.dart' show ExtensionDetailPage;
import 'package:booktale/features/more/privacy_page.dart';
import 'package:booktale/features/more/backup_page.dart';
import 'package:booktale/features/more/booktale_folder.dart' show folderWhere;
import 'package:booktale/features/more/import_backup.dart';
import 'package:booktale/features/more/more_page.dart';
import 'package:booktale/features/more/notes_page.dart';
import 'package:booktale/features/ai/ai.dart' show AiPage, aiHelperOn;
import 'package:booktale/features/more/settings_extras.dart';
import 'package:booktale/features/more/settings_pages.dart';
import 'package:booktale/features/more/stats_extras.dart';
import 'package:booktale/features/more/storage_page.dart';
import 'package:booktale/src/rust/api/downloads.dart' show contentDir;
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart' show setSourceWebsite, sourceWebsite;
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/look.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

/// Section 7 extras: Notes & Highlights (7.22–7.29), stats extras (7.7–7.14), Settings rows (7.43–7.66),
/// Backup import (7.39), About (7.68–7.73).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-more')).path);
    await addSites([siteA.id]);
  });

  Future<void> shot() => Future<void>.delayed(Duration(seconds: const bool.fromEnvironment('SHOTS') ? 4 : 0));

  // Fixed frames, not pumpAndSettle: Golpo (Rive) never stops moving, so settling waits out its 10 minute timeout.
  Future<void> pump(WidgetTester tester, [int ms = 200]) async {
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> until(WidgetTester tester, Finder f, {int seconds = 20}) async {
    for (var i = 0; i < seconds * 4 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
    }
    expect(f, findsWidgets);
  }

  /// Rows below the fold of a lazy list aren't built yet: scroll to [f], from the top.
  Future<void> reveal(WidgetTester tester, Finder f) async {
    if (f.evaluate().isEmpty) {
      final page = find.byType(Scrollable).first;
      await tester.drag(page, const Offset(0, 5000));
      await tester.scrollUntilVisible(f, 200, scrollable: page);
    }
    await tester.ensureVisible(f);
    await pump(tester);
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
    expect(find.text('Export Notes'), findsOneWidget);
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
    // Share Recap sends the card as a picture (the share sheet itself isn't opened here: it takes the focus).
    final card = find
        .ancestor(of: find.byKey(const Key('recap-chapters')), matching: find.byType(RepaintBoundary))
        .first;
    final png = await tester.runAsync(() async {
      final image = await tester.renderObject<RenderRepaintBoundary>(card).toImage(pixelRatio: 1);
      return image.toByteData(format: ui.ImageByteFormat.png);
    });
    expect(png!.lengthInBytes, greaterThan(1000));
    await shot();

    // Day 7 unlocks Night Ink (7.14): Try puts it on, and Appearance lists it.
    await tester.pumpWidget(app(const MilestonePage(days: 7)));
    await pump(tester);
    expect(find.text('7-day streak'), findsOneWidget);
    expect(find.text('Try Night Ink'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('milestone-try')));
    await pump(tester);
    expect(appLook.theme, 'nightink');
    expect(Paper.t, Tokens.nightInk);
    await tester.pumpWidget(app(const AppearancePage()));
    await pump(tester);
    expect(find.text('Night Ink is always dark.'), findsOneWidget, reason: 'Night Ink has no light version');
    expect(find.byKey(const Key('theme-golden')), findsNothing, reason: 'needs a 30-day streak');
    await shot();
    await appLook.set(theme: 'paper');
    await tester.pumpWidget(app(const MilestonePage(days: 100)));
    await pump(tester);
    expect(find.byKey(const Key('milestone-done')), findsOneWidget);
  });

  testWidgets('Settings: storage, erase sheet, language, lock, tracking, AI key, icon, e-ink', (tester) async {
    await tester.pumpWidget(app(const StoragePage()));
    await until(tester, find.byKey(const Key('storage-total')));
    await pump(tester, 500);
    expect(find.text('Clearing Saved Pages keeps your downloaded chapters.'), findsOneWidget);
    await shot();

    // Erase All Data sits alone at the bottom, after Storage.
    await tester.ensureVisible(find.byKey(const Key('settings-erase')));
    await pump(tester);
    expect(
      tester.getTopLeft(find.byKey(const Key('settings-erase'))).dy,
      greaterThan(tester.getTopLeft(find.byKey(const Key('storage-saved'))).dy),
      reason: 'Erase All Data is last',
    );
    await tester.tap(find.byKey(const Key('settings-erase')));
    await pump(tester);
    expect(find.text('Erase everything on this device?'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('erase-cancel')));
    await pump(tester, 500);
    expect(await libraryBooks(hidden: false, shelfId: null), isNotEmpty, reason: 'Cancel erases nothing');

    await tester.pumpWidget(app(const PrivacySettingsPage()));
    await pump(tester);
    expect(find.byKey(const Key('lock-require')), findsOneWidget);
    expect(find.byKey(const Key('lock-after')), findsNothing, reason: 'only once the lock is on');
    await shot();

    await tester.pumpWidget(app(const LanguagePage()));
    await pump(tester);
    expect(find.text('Match Device'), findsOneWidget);

    await tester.pumpWidget(app(const TrackingPage()));
    await pump(tester);
    expect(find.text('AniList'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tracker-anilist')));
    await pump(tester);
    expect(find.text('Connect AniList'), findsOneWidget);
    await shot();

    // 7.61 → 7.64 with a key Google rejects
    await tester.pumpWidget(app(const ProviderKeyPage('gemini')));
    await pump(tester);
    await tester.enterText(find.byKey(const Key('provider-key')), 'not-a-real-key');
    // The keyboard can drop Save from the lazy list, so close it first.
    FocusManager.instance.primaryFocus?.unfocus();
    await pump(tester, 600);
    await reveal(tester, find.byKey(const Key('provider-save')));
    await tester.tap(find.byKey(const Key('provider-save')));
    await until(tester, find.byKey(const Key('provider-error')));
    expect(aiProviders(), isEmpty);
    await shot();
    // Keys are sealed by the Android Keystore, not kept as plain text.
    await saveAiKey('ollama', '10.0.0.5:11434');
    expect(aiProviders()['ollama'], startsWith('ks1:'));
    expect(await aiKey('ollama'), '10.0.0.5:11434');
    await setAppPref(key: 'ai.providers', value: '{}');

    // Add Provider: everything in one place, with what each is for; one use shows only what can do it.
    await tester.pumpWidget(app(const AddProviderPage()));
    await pump(tester);
    expect(find.text('Text, voice'), findsOneWidget);
    expect(find.text('OpenRouter'), findsOneWidget);
    expect(find.byKey(const Key('ai-provider-other')), findsOneWidget, reason: 'any OpenAI-compatible service');
    // Seven keyed services push On This Phone and Free below the fold of the lazy list.
    await tester.scrollUntilVisible(find.byKey(const Key('ai-provider-horde')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('segment-images')));
    await pump(tester);
    expect(find.byKey(const Key('ai-provider-horde')), findsOneWidget);
    expect(find.byKey(const Key('ai-provider-gemini')), findsNothing);
    expect(find.text('On Your Devices'), findsNothing, reason: 'none of those draws');
    await tester.tap(find.byKey(const Key('segment-voice')));
    await pump(tester);
    expect(find.byKey(const Key('ai-provider-kokoro')), findsOneWidget);
    await tester.pumpWidget(app(const AiPage()));
    await pump(tester);
    // Without a provider a text feature first asks for one, and stays off when none is added.
    await tester.tap(find.byKey(const Key('ai-helper-recap')));
    await pump(tester, 600);
    expect(find.byKey(const Key('ai-providers')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await pump(tester, 600);
    expect(aiHelperOn('recap'), isFalse);
    // A key sealed on another phone reads as not set up, not a crash.
    await setAppPref(key: 'ai.providers', value: jsonEncode({'gemini': 'ks1:garbage'}));
    expect(await aiActive(), isNull);
    await setAppPref(key: 'ai.providers', value: '{}');

    await tester.pumpWidget(app(const AppearancePage()));
    await pump(tester);
    await reveal(tester, find.byKey(const Key('appearance-eink')));
    await tester.tap(find.byKey(const Key('appearance-eink')));
    await pump(tester);
    expect(find.text('Turn On E-ink Mode?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('eink-on')));
    await pump(tester, 500);
    expect((await readerSettings(bookId: null)).pageTurn, 'none');
    await tester.tap(find.byKey(const Key('appearance-eink')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('eink-restore')));
    await pump(tester, 500);
    expect((await readerSettings(bookId: null)).pageTurn, isNot('none'));
  });

  /// A stored (uncompressed) zip of [files], as LNReader's backup is a zip.
  List<int> zipOf(Map<String, String> files) {
    final table = List<int>.generate(256, (n) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      return c;
    });
    int crc(List<int> bytes) {
      var c = 0xFFFFFFFF;
      for (final x in bytes) {
        c = table[(c ^ x) & 0xFF] ^ (c >> 8);
      }
      return c ^ 0xFFFFFFFF;
    }

    final out = BytesBuilder(), central = BytesBuilder();
    void u16(BytesBuilder b, int v) => b.add([v & 255, v >> 8 & 255]);
    void u32(BytesBuilder b, int v) => b.add([v & 255, v >> 8 & 255, v >> 16 & 255, v >> 24 & 255]);
    for (final MapEntry(:key, :value) in files.entries) {
      final name = utf8.encode(key), data = utf8.encode(value), c = crc(data), at = out.length;
      u32(out, 0x04034b50);
      for (final v in [20, 0, 0, 0, 0]) {
        u16(out, v);
      }
      for (final v in [c, data.length, data.length]) {
        u32(out, v);
      }
      u16(out, name.length);
      u16(out, 0);
      out
        ..add(name)
        ..add(data);
      u32(central, 0x02014b50);
      for (final v in [20, 20, 0, 0, 0, 0]) {
        u16(central, v);
      }
      for (final v in [c, data.length, data.length]) {
        u32(central, v);
      }
      for (final v in [name.length, 0, 0, 0, 0]) {
        u16(central, v);
      }
      u32(central, 0);
      u32(central, at);
      central.add(name);
    }
    final cd = central.takeBytes(), start = out.length;
    out.add(cd);
    u32(out, 0x06054b50);
    for (final v in [0, 0, files.length, files.length]) {
      u16(out, v);
    }
    u32(out, cd.length);
    u32(out, start);
    u16(out, 0);
    return out.takeBytes();
  }

  testWidgets('Notifications and Appearance rows (7.51, 7.45)', (tester) async {
    Future<void> tap(String key) async {
      await reveal(tester, find.byKey(Key(key)));
      await tester.tap(find.byKey(Key(key)));
      await pump(tester, 400);
    }

    // Notifications: Backup problems, Reading reminder with its time, Quiet hours. Android keeps them.
    // The reminder starts on: turning it on asks for notification permission, and that system dialog would
    // take the app's focus for the rest of the run.
    await const NotifyPrefs(reminder: 21 * 60).save();
    await tester.pumpWidget(app(const NotificationsPage()));
    await until(tester, find.byKey(const Key('notify-backup')));
    await tap('notify-backup');
    expect((await NotifyPrefs.load()).backup, isFalse);
    expect(find.text('9 PM'), findsOneWidget);
    await tap('notify-reminder-time');
    await tap('time-${20 * 60}');
    expect((await NotifyPrefs.load()).reminder, 20 * 60);
    expect(find.text('8 PM'), findsOneWidget);
    await shot();
    await tap('notify-quiet');
    await until(tester, find.byKey(const Key('quiet-to')));
    await tap('quiet-to');
    await tap('time-${8 * 60}');
    expect((await NotifyPrefs.load()).quietFrom, 22 * 60);
    expect((await NotifyPrefs.load()).quietTo, 8 * 60);
    await shot();
    expect(find.text('10 PM'), findsOneWidget);
    expect(find.text('8 AM'), findsOneWidget);
    await tap('notify-reminder');
    await tap('notify-backup');
    await const NotifyPrefs().save();

    // Storage › Save Downloads To: this test phone has no SD card, so the card row says so and stays put. The row isn't
    // there once the reader picked a Booktale folder.
    if (await folderWhere() == null) {
      await tester.pumpWidget(app(const StoragePage()));
      await until(tester, find.byKey(const Key('downloads-save-to')));
      await tap('downloads-save-to');
      expect(find.text('No SD card in this device'), findsOneWidget);
      await shot();
      await tap('save-to-card');
      await tap('save-to-phone');
      expect(await contentDir(), isNull);
    }

    // Appearance: Reduce Motion, Pure black, and the novel page switches.
    await tester.pumpWidget(app(const AppearancePage()));
    await pump(tester);
    await tap('appearance-reduce-motion');
    expect(appLook.media(const MediaQueryData()).disableAnimations, isTrue);
    await appLook.set(mode: 'dark');
    await tap('appearance-pure-black');
    expect(Paper.t.bg, const Color(0xFF000000));
    await shot();
    await tap('appearance-tint');
    await tap('appearance-similar');
    expect(appPref(key: 'novel.tint'), 'on');
    expect(appPref(key: 'novel.similar'), 'on');
    // Put everything back for the other tests.
    await appLook.setPureBlack(false);
    expect(Paper.t.bg, isNot(const Color(0xFF000000)));
    await appLook.set(mode: 'light');
    await appLook.setReduceMotion(false);
  });

  testWidgets('LNReader and QuickNovel backups come over from their sources (7.39)', (tester) async {
    final dir = await Directory.systemTemp.createTemp('bt-import');
    Future<int> bring(String path, String app) async {
      final b = await AppBackup.read(path);
      expect(b.app, app);
      final r = await importAppBackup(b);
      expect(r.missingSources, isEmpty);
      return r.imported;
    }

    Future<BookItem> book(String title) async =>
        (await libraryBooks(hidden: false)).firstWhere((b) => b.title.contains(title));

    // LNReader: a novel kept as a path relative to the site, two chapters
    // read, the second bookmarked.
    final zip = File('${dir.path}/lnreader_backup_2026-12-19.zip')
      ..writeAsBytesSync(
        zipOf({
          'Version.json': '{"appVersion":"2.1.0","formatVersion":2,"sections":{}}',
          'Category.json': jsonEncode([
            {
              'id': 2,
              'name': 'Favourites',
              'sort': 1,
              'novelIds': [5],
            },
          ]),
          'NovelAndChapters/5.json': jsonEncode({
            'id': 5,
            'path': 'novel/martial-peak',
            'pluginId': siteA.alias,
            'name': 'Martial Peak',
            'inLibrary': true,
            'chapters': [
              {'path': 'c0', 'name': '1', 'unread': false, 'bookmark': false, 'readTime': '2026-01-01 10:00:00'},
              {'path': 'c1', 'name': '2', 'unread': false, 'bookmark': true, 'readTime': '2026-01-02 10:00:00'},
              {'path': 'c2', 'name': '3', 'unread': true, 'bookmark': false, 'readTime': null},
            ],
          }),
        }),
      );
    expect(await tester.runAsync(() => bring(zip.path, 'LNReader')), 1);
    // The import shelf (Figma 7.40): the novel's cover arrived, the count and the check mark.
    final run = importProgress.value!;
    expect(run.finished, isTrue);
    expect(run.arrived.single.title, contains('Martial Peak'));
    expect(run.summary, '1 novel · 2 chapters read');
    expect(const ImportRun(total: 9, chapters: 1203, notes: 1).summary, '0 novels · 1,203 chapters read · 1 note');
    final mol = (await tester.runAsync(() => book('Martial Peak')))!;
    final molChapters = (await tester.runAsync(() => bookChapters(bookId: mol.id)))!;
    expect([for (final c in molChapters.take(3)) c.isRead], [true, true, false]);
    expect(molChapters[1].bookmarked, isTrue);
    final favourites = (await tester.runAsync(libraryShelves))!.firstWhere((s) => s.name == 'Favourites');
    expect([
      for (final x in (await tester.runAsync(() => bookShelfIds(bookId: mol.id)))!) x.toInt(),
    ], contains(favourites.id.toInt()));

    // QuickNovel: a completed novel read to chapter 3, values stored as JSON text.
    final qn = File('${dir.path}/QN_Backup_2026-12-19')
      ..writeAsStringSync(
        jsonEncode({
          'datastore': {
            '_String': {
              'result_bookmarked/1': jsonEncode({
                'source': siteA.novel,
                'name': 'Shadow Slave',
                'apiName': siteA.name,
                'id': 1,
              }),
              'result_bookmarked_state/1': '3',
              'reader_epub_position/Shadow Slave': '2',
            },
          },
          'settings': {},
        }),
      );
    expect(await tester.runAsync(() => bring(qn.path, 'QuickNovel')), 1);
    final slave = (await tester.runAsync(() => book('Shadow Slave')))!;
    final slaveChapters = (await tester.runAsync(() => bookChapters(bookId: slave.id)))!;
    expect([for (final c in slaveChapters.take(3)) c.isRead], [true, true, false]);
    final completed = (await tester.runAsync(libraryShelves))!.firstWhere((s) => s.name == 'Completed');
    expect([
      for (final x in (await tester.runAsync(() => bookShelfIds(bookId: slave.id)))!) x.toInt(),
    ], contains(completed.id.toInt()));

    // Not a backup any app makes.
    final photo = File('${dir.path}/photo.zip')..writeAsBytesSync(zipOf({'img.txt': 'x'}));
    expect(() => AppBackup.read(photo.path), throwsFormatException);

    // Links that no longer open: the same title joins by itself; a close one waits for Check These Matches (0.8),
    // and only "Same novel" ones come in.
    expect(closeTitles('The Regressor’s Tale', 'A Regressor’s Tale of Cultivation'), isTrue);
    expect(closeTitles('Hollow Star', 'Bright Moon Rising'), isFalse);
    final moved = AppBackup.parse(
      jsonEncode({
        'library': [
          {'url': 'https://gone.example/novel/mp', 'apiName': siteA.name, 'name': 'MARTIAL PEAK'},
          {'url': 'https://gone.example/novel/ss', 'apiName': siteA.name, 'name': 'Shadow Slave (Web Novel)'},
        ],
      }),
    );
    final r = (await tester.runAsync(() => importAppBackup(moved)))!;
    expect(r.imported, 1, reason: 'Martial Peak by its title');
    expect([for (final c in r.checks) c.found.title], ['Shadow Slave']);
    await tester.pumpWidget(app(MatchesPage(backup: moved, checks: r.checks)));
    await pump(tester);
    expect(find.text('Check 1 Match'), findsOneWidget);
    expect(find.text('Shadow Slave (Web Novel)'), findsOneWidget);
    await shot();
    await tester.tap(find.descendant(of: find.byKey(const Key('match-0')), matching: find.text('Different')));
    await pump(tester);
    expect(await tester.runAsync(() => joinMatches(moved, [])), 0);
    await tester.tap(find.descendant(of: find.byKey(const Key('match-0')), matching: find.text('Same novel')));
    await pump(tester);
    expect(await tester.runAsync(() => joinMatches(moved, r.checks)), 1);

    // A source that moved (5.30): its requests go to the new address; empty goes back.
    await expectLater(setSourceWebsite(id: siteA.id, url: 'not a site'), throwsA(anything));
    await setSourceWebsite(id: siteA.id, url: '${Uri.parse(siteA.url).host}/');
    expect(sourceWebsite(id: siteA.id), siteA.url);
    await tester.pumpWidget(app(ExtensionDetailPage(id: siteA.id)));
    await until(tester, find.byKey(const Key('source-website')));
    await tester.tap(find.byKey(const Key('source-website')));
    await pump(tester);
    expect(find.text('Website Address'), findsOneWidget);
    await shot();
    await tester.enterText(find.byKey(const Key('shelf-name')), '');
    await tester.tap(find.byKey(const Key('shelf-name-save')));
    await pump(tester);
    expect(sourceWebsite(id: siteA.id), isNull);
  });

  testWidgets('Backup import sheet, About sheets, crash screen', (tester) async {
    await tester.pumpWidget(app(const BackupPage()));
    await until(tester, find.byKey(const Key('import-kothagolp')));
    expect(find.text('Sync Across Devices'), findsOneWidget);
    await shot();

    final b = AppBackup.parse(
      '{"library": [{"url": "https://example.com/n", "name": "N", "apiName": "NoSuchSource", "readingStatus": "READING"}]}',
    );
    final r = await tester.runAsync(() => importAppBackup(b));
    expect(r!.imported, 0);
    expect(r.missingSources, ['NoSuchSource']);

    await tester.pumpWidget(app(const AboutPage()));
    await pump(tester);
    await tester.tap(find.text('What’s New'));
    await pump(tester);
    expect(find.text('Listening Counts'), findsOneWidget);
    await shot();
    await tester.tapAt(const Offset(20, 20));
    await pump(tester, 500);

    await tester.tap(find.text('Privacy'));
    await pump(tester);
    expect(find.text('No account'), findsOneWidget);
    await shot();

    await tester.pumpWidget(app(const LicensesPage(version: '0.1')));
    await pump(tester);
    expect(find.text('Booktale is licensed under Apache-2.0.'), findsOneWidget);

    await tester.pumpWidget(app(const ErrorScreen(details: 'boom')));
    await pump(tester);
    expect(find.text('Booktale ran into a problem'), findsOneWidget);
    await tester.tap(find.text('Copy Details'));
    await pump(tester);
    expect((await Clipboard.getData('text/plain'))?.text, 'boom');
    await shot();
  });
}
