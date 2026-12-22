import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/browse/for_you.dart' show contentOn, tastePicks;
import 'package:booktale/features/onboarding/onboarding.dart';
import 'package:booktale/src/rust/api/backup.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/components.dart' show GlassButton;
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Onboarding (Figma 0.1–0.21): every path from Welcome to the shell. The import loads FreeWebNovel live.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUpAll(() async {
    await RustLib.init();
    dir = await Directory.systemTemp.createTemp('bt-onboard');
    await libraryOpen(dataDir: '${dir.path}/data');
  });

  Future<void> pump(WidgetTester tester, [int ms = 150]) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    // Golpo keeps moving, so the screen never settles: pump through the transitions instead.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> until(WidgetTester tester, Finder f, {int seconds = 30}) async {
    for (var i = 0; i < seconds * 4 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
    }
    expect(f, findsWidgets);
  }

  /// --dart-define=SHOTS=true holds each step on screen so `adb exec-out screencap` can catch it.
  Future<void> shot(WidgetTester tester) async {
    if (!const bool.fromEnvironment('SHOTS')) return;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, String key, [int ms = 400]) async {
    await shot(tester);
    final f = find.byKey(Key(key));
    // Rows below the fold aren't built until the list scrolls to them.
    for (var i = 0; i < 6 && f.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.ensureVisible(f);
    await tester.tap(f);
    await pump(tester, ms);
  }

  /// Onboarding over an empty screen; the result is how it closed.
  Future<List<bool>> start(WidgetTester tester) async {
    final closed = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: Paper.theme(),
        home: Onboarding(onDone: ({restored = false}) => closed.add(restored)),
      ),
    );
    await pump(tester);
    expect(find.byKey(const Key('ob-welcome')), findsOneWidget);
    expect(find.text('Welcome to Booktale'), findsOneWidget);
    await tap(tester, 'ob-next');
    // Booktale folder: the system picker can't be driven from a test, so keep files inside the app.
    expect(find.byKey(const Key('ob-folder')), findsOneWidget);
    await tap(tester, 'ob-link');
    expect(find.byKey(const Key('ob-start')), findsOneWidget);
    return closed;
  }

  Future<String> file(String name, String text) async {
    final f = File('${dir.path}/$name');
    await f.writeAsString(text);
    return f.path;
  }

  testWidgets('A new phone needs onboarding; Set Up Later closes it for good', (tester) async {
    expect(await needsOnboarding(), isTrue);
    final closed = await start(tester);
    await tap(tester, 'ob-link');
    expect(closed, [false]);
    expect(await needsOnboarding(), isFalse);
    await setAppPref(key: 'onboarded', value: '');
  });

  testWidgets('Bring From Another App: each app’s how first, a wrong file, then a Kothagolp backup (0.3–0.9, 0.19)', (
    tester,
  ) async {
    final closed = await start(tester);

    // 0.4 comes before the picker: which file, and how to make it. Not Now opens nothing.
    var picked = 0;
    pickFileForTest = () async {
      picked++;
      return null;
    };
    await tap(tester, 'ob-bring');
    expect(find.byKey(const Key('ob-where')), findsOneWidget);
    expect(find.textContaining('Open Kothagolp, then More › Storage & Backup'), findsOneWidget);
    expect(find.textContaining('ends in .kothagolp'), findsOneWidget);
    // Each app has its own steps and file.
    await tap(tester, 'ob-app-lnreader');
    expect(find.textContaining('Open LNReader, then More › Settings › Backup'), findsOneWidget);
    expect(find.textContaining('ends in .zip'), findsOneWidget);
    await tap(tester, 'ob-app-quicknovel');
    expect(find.textContaining('Tap Backup data'), findsOneWidget);
    expect(find.textContaining('starts with QN_Backup'), findsOneWidget);
    await shot(tester);
    await tap(tester, 'ob-where-no');
    expect(picked, 0, reason: 'the picker waits for Choose Backup File');
    await tap(tester, 'ob-bring');
    await tap(tester, 'ob-where-ok');
    expect(picked, 1);
    expect(find.byKey(const Key('ob-start')), findsOneWidget, reason: 'a cancelled picker stays put');

    // 0.6: not a backup any app makes, then Start Fresh Instead.
    final photo = await file('holiday.json', '{"photo": true}');
    pickFileForTest = () async => photo;
    await tap(tester, 'ob-bring');
    await tap(tester, 'ob-where-ok');
    expect(find.byKey(const Key('ob-unreadable')), findsOneWidget);
    await tap(tester, 'ob-link');
    expect(find.byKey(const Key('ob-sources')), findsOneWidget);
    await tester.tap(find.byType(GlassButton).first);
    await pump(tester, 400);

    // 0.5 → 0.9: one novel with reading progress and a reading list.
    final backup = await file(
      'kothagolp-backup.json',
      jsonEncode({
        'library': [
          {
            'url': 'https://freewebnovel.com/novel/shadow-slave',
            'apiName': 'FreeWebNovel',
            'readingStatus': 'READING',
            'lastReadChapterIndex': 2,
          },
        ],
        'bookmarks': [],
        'readChapters': [],
      }),
    );
    pickFileForTest = () async => backup;
    await tap(tester, 'ob-bring');
    await tap(tester, 'ob-where-ok', 50);
    await until(tester, find.byKey(const Key('ob-welcome-back')), seconds: 90);
    expect(find.textContaining('1 novel, 1 source'), findsOneWidget);
    final books = await libraryBooks(hidden: false);
    expect(books.map((b) => b.title), contains('Shadow Slave'));
    await tap(tester, 'ob-next');

    // 0.19: Turn On Backup closes onboarding.
    expect(find.byKey(const Key('ob-keep-safe')), findsOneWidget);
    await tap(tester, 'ob-next');
    expect(closed, [false]);
    expect((await backupState()).auto, isTrue);
  });

  testWidgets('Start Fresh: sources, taste, Not Now (0.14, 0.16, 0.18, 0.19)', (tester) async {
    await setAppPref(key: 'onboarded', value: '');
    final closed = await start(tester);
    await tap(tester, 'ob-fresh');
    expect(find.byKey(const Key('ob-sources')), findsOneWidget);
    await tap(tester, 'ob-community');
    await until(tester, find.byKey(const Key('ob-source-freewebnovel')));
    expect(find.textContaining('Continue With'), findsOneWidget, reason: 'installed sources start on');
    await tap(tester, 'ob-next', 800);

    expect(find.byKey(const Key('ob-taste')), findsOneWidget);
    await tap(tester, 'ob-genre-Fantasy');
    await tap(tester, 'ob-genre-Mystery');
    expect(find.text('2 picked'), findsOneWidget);
    await tap(tester, 'ob-mature');
    await tap(tester, 'ob-next');
    expect(tastePicks(), allOf(containsPair('Fantasy', 1), containsPair('Mystery', 1)));
    expect(contentOn('mature'), isTrue);

    expect(find.byKey(const Key('ob-keep-safe')), findsOneWidget);
    await tap(tester, 'ob-link');
    expect(closed, [false]);
    expect((await backupState()).auto, isFalse, reason: 'Not Now turns daily backup off');
  });

  testWidgets('Add a Source List: a wrong link says so; a GitHub page link finds the list (0.15)', (tester) async {
    await start(tester);
    await tap(tester, 'ob-fresh');
    expect(find.text('Add a Source List'), findsOneWidget);
    await tap(tester, 'ob-by-link');
    await tester.enterText(find.byKey(const Key('ob-link-field')), 'not a link');
    await tap(tester, 'ob-next', 1500);
    expect(find.textContaining('There’s no source list at that link'), findsOneWidget);

    // A GitHub file page, the way people share it; HEAD keeps it apart from the bundled test list.
    await tester.enterText(
      find.byKey(const Key('ob-link-field')),
      'https://github.com/kmhmubin/booktale/blob/HEAD/plugins/index.json',
    );
    await tap(tester, 'ob-next', 300);
    await until(tester, find.byKey(const Key('ob-link-preview')));
    expect(find.textContaining('3 sources'), findsOneWidget);
    expect(find.textContaining('not Booktale'), findsOneWidget);
    await tap(tester, 'ob-next', 300);
    for (final id in ['freewebnovel', 'novelbin', 'royalroad']) {
      await until(tester, find.byKey(Key('ob-source-$id')));
    }
  });

  testWidgets('Restore My Booktale Library from a file (0.10, 0.13, 0.13b)', (tester) async {
    await setBackupAuto(enabled: true);
    await backupNow();
    final saved = (await backupList()).first.path;
    final closed = await start(tester);
    await tap(tester, 'ob-restore');
    // ponytail: From Google Drive (0.11) opens Google's own sheet, which a test can't drive.
    expect(find.byKey(const Key('ob-drive')), findsOneWidget);
    pickFileForTest = () async => saved;
    await tap(tester, 'ob-file', 50);
    await until(tester, find.byKey(const Key('ob-welcome-back')));
    expect(find.textContaining('Daily backup is still on'), findsOneWidget);
    await tap(tester, 'ob-next', 600);
    expect(closed, [true], reason: 'backup on: Keep It Safe is skipped and the shell starts over');
  });

  testWidgets('After the first novel: New Chapters, once (0.20)', (tester) async {
    await setAppPref(key: 'ask.newChapters', value: '');
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: Paper.theme(),
        home: const Scaffold(body: SizedBox()),
      ),
    );
    final context = tester.element(find.byType(SizedBox));
    askAfterFirstAdd(context);
    await pump(tester, 400);
    expect(find.byKey(const Key('ob-notify')), findsOneWidget);
    expect(find.text('Know when new chapters arrive?'), findsOneWidget);
    await tap(tester, 'ob-notify-no');
    expect(find.byKey(const Key('ob-notify')), findsNothing);
    askAfterFirstAdd(context);
    await pump(tester, 400);
    expect(find.byKey(const Key('ob-notify')), findsNothing, reason: 'asked once');
  });
}
