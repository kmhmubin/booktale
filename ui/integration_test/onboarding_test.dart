import 'dart:io';

import 'package:booktale/features/library/folder_books.dart';
import 'package:booktale/features/library/library_page.dart' show pickBooksForTest;
import 'package:booktale/features/more/booktale_folder.dart' show pickFolderForTest;
import 'package:booktale/features/onboarding/onboarding.dart';
import 'package:booktale/features/onboarding/restore.dart' show pickFileForTest;
import 'package:booktale/src/rust/api/backup.dart';
import 'package:booktale/src/rust/api/found.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/components.dart' show GlassButton;
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// The first launch: every way from Welcome to the library.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir, books;
  setUpAll(RustLib.init);
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('bt-onboard');
    books = await Directory('${dir.path}/Books/Booktale').create(recursive: true).then((d) => d.parent);
    await libraryOpen(dataDir: '${dir.path}/data');
    await foundDir(path: books.path);
    pickFolderForTest = () async => 'Books';
    FolderBooks.result.value = null;
  });
  tearDown(() => dir.delete(recursive: true));

  Future<String> book(String title, {String? at}) async {
    final f = File(at ?? '${books.path}/$title.fb2');
    await f.writeAsString(
      '<?xml version="1.0" encoding="utf-8"?><FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0"><description>'
      '<title-info><book-title>$title</book-title></title-info></description><body>'
      '<section><title><p>One</p></title><p>First of $title.</p></section>'
      '<section><title><p>Two</p></title><p>Second of $title.</p></section></body></FictionBook>',
    );
    return f.path;
  }

  Future<List<String>> shelf() async => [for (final b in await libraryBooks(hidden: false)) b.title]..sort();

  Future<void> pump(WidgetTester tester, [int ms = 150]) async {
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    // Golpo keeps moving, so the screen never settles: pump through the transitions instead.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> until(WidgetTester tester, bool Function() ok) async {
    for (var i = 0; i < 100 && !ok(); i++) {
      await pump(tester, 50);
    }
    expect(ok(), isTrue);
  }

  Finder k(String key) => find.byKey(Key(key));

  Future<void> see(WidgetTester tester, String key) => until(tester, () => k(key).evaluate().isNotEmpty);

  /// --dart-define=SHOTS=true holds each step on screen so it can be caught.
  Future<void> tap(WidgetTester tester, String key, [int ms = 300]) async {
    for (var i = 0; const bool.fromEnvironment('SHOTS') && i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.ensureVisible(k(key).last);
    await tester.tap(k(key).last);
    await pump(tester, ms);
  }

  /// Opens it over an empty screen; the result is how it closed.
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
    expect(k('ob-welcome'), findsOneWidget);
    return closed;
  }

  testWidgets('Not Now goes straight to the library, for good', (tester) async {
    expect(await needsOnboarding(), isTrue);
    final closed = await start(tester);
    await tap(tester, 'ob-next');
    expect(k('ob-folder'), findsOneWidget);
    await tester.tap(find.text('Not Now'));
    await pump(tester);
    expect(closed, [false]);
    expect(await needsOnboarding(), isFalse);
    expect(foundOn(), isFalse);
  });

  testWidgets('a folder, the books in it, notifications', (tester) async {
    await book('Ash');
    await book('Birch');
    final closed = await start(tester);
    await tap(tester, 'ob-next');
    await tap(tester, 'ob-next');
    await see(tester, 'found-books');
    expect(find.text('Found 2 books'), findsOneWidget);
    await tap(tester, 'found-Birch.fb2');
    await tap(tester, 'ob-next');
    expect(k('ob-notify-step'), findsOneWidget);
    expect(find.text('Ash'), findsOneWidget, reason: 'the sample names their book');
    await until(tester, () => FolderBooks.result.value != null);
    await tap(tester, 'ob-next');
    await until(tester, () => closed.isNotEmpty);
    expect(closed, [false]);
    expect(await shelf(), ['Ash']);
  });

  testWidgets('closing the picker stays on the page', (tester) async {
    pickFolderForTest = () async => null;
    await start(tester);
    await tap(tester, 'ob-next');
    await tap(tester, 'ob-next');
    expect(k('ob-folder'), findsOneWidget);
    expect(k('found-books').evaluate().length + k('found-none').evaluate().length, 0);
  });

  testWidgets('a folder without books can still be kept', (tester) async {
    final closed = await start(tester);
    await tap(tester, 'ob-next');
    await tap(tester, 'ob-next');
    await see(tester, 'found-none');
    expect(find.text('No books in Books'), findsOneWidget);
    await tap(tester, 'found-continue');
    expect(k('ob-notify-step'), findsOneWidget);
    await tap(tester, 'notify-skip');
    expect(closed, [false]);
    expect(foundOn(), isTrue);
  });

  testWidgets('files instead of a folder', (tester) async {
    final path = await book('Cedar', at: '${dir.path}/Cedar.fb2');
    pickBooksForTest = () async => [(name: 'Cedar.fb2', path: path)];
    addTearDown(() => pickBooksForTest = null);
    await start(tester);
    await tap(tester, 'ob-next');
    await tap(tester, 'ob-files');
    await see(tester, 'ob-notify-step');
    expect(await shelf(), ['Cedar']);
    await tester.pump(const Duration(seconds: 9)); // its toast
  });

  testWidgets('going back adds nothing, and the same folder can be chosen again', (tester) async {
    await book('Ash');
    await start(tester);
    await tap(tester, 'ob-next');
    for (var i = 0; i < 2; i++) {
      await tap(tester, 'ob-next');
      await see(tester, 'found-books');
      expect(find.text('Found 1 book'), findsOneWidget);
      if (i == 0) {
        await tester.tap(find.byType(GlassButton).last);
        await pump(tester, 400);
        expect(k('found-books'), findsNothing);
      }
    }
    expect(await shelf(), isEmpty);
    expect(foundOn(), isFalse);
  });

  testWidgets('back from notifications, every button still works', (tester) async {
    await book('Ash');
    await book('Birch');
    final closed = await start(tester);
    await tap(tester, 'ob-next');
    await tap(tester, 'ob-next');
    await see(tester, 'found-books');
    await tap(tester, 'ob-next');
    await until(tester, () => FolderBooks.result.value != null);
    await tester.tap(find.byType(GlassButton).last);
    await pump(tester, 400);
    expect(k('ob-notify-step'), findsNothing);
    await tap(tester, 'ob-next');
    expect(k('ob-notify-step'), findsOneWidget);
    // All the way back, and the same folder again: its books are in the library, not missing.
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byType(GlassButton).last);
      await pump(tester, 400);
    }
    await tap(tester, 'ob-next');
    await see(tester, 'found-none');
    expect(find.text('Nothing new in Books'), findsOneWidget);
    await tap(tester, 'found-continue');
    await tap(tester, 'notify-skip');
    expect(closed, [false]);
    expect(await shelf(), ['Ash', 'Birch']);
  });

  Future<List<bool>> restore(WidgetTester tester, String saved) async {
    final closed = await start(tester);
    await tap(tester, 'ob-restore');
    expect(k('ob-drive'), findsOneWidget);
    pickFileForTest = () async => saved;
    await tap(tester, 'ob-file');
    await see(tester, 'ob-welcome-back');
    await pump(tester, 300);
    return closed;
  }

  /// A backup of Ash, read up to its second chapter.
  Future<String> backup() async {
    await book('Ash');
    await FolderBooks.confirm(['Ash.fb2'], []);
    final b = (await libraryBooks(hidden: false)).single;
    final two = (await bookChapters(bookId: b.id))[1].id;
    await saveReadingPosition(bookId: b.id, chapterId: two, paragraphIndex: 0, charOffset: 0, fraction: 0);
    await backupNow();
    return File((await backupList()).first.path).copy('${dir.path}/copy.booktale').then((f) => f.path);
  }

  testWidgets('restored on a new phone: the files come back, and the place', (tester) async {
    final saved = (await tester.runAsync(backup))!;
    await libraryOpen(dataDir: '${dir.path}/new phone');
    final closed = await restore(tester, saved);
    await tap(tester, 'ob-next');
    expect(k('ob-bring-back'), findsOneWidget);
    await tap(tester, 'ob-next');
    await until(tester, () => FolderBooks.result.value != null);
    expect(closed, [true]);
    expect(FolderBooks.words(FolderBooks.result.value!), 'Brought back 1 book');
    final b = (await libraryBooks(hidden: false)).single;
    expect((b.title, b.currentChapterIndex), ('Ash', 1));
    expect(await missingCount(), 0);
  });

  testWidgets('restored where the files still are: straight to the library', (tester) async {
    final saved = (await tester.runAsync(backup))!;
    final closed = await restore(tester, saved);
    await tap(tester, 'ob-next');
    expect(k('ob-bring-back'), findsNothing);
    expect(closed, [true]);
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
    expect(find.text('New Chapter Alerts'), findsOneWidget);
    await tap(tester, 'ob-notify-no');
    expect(find.byKey(const Key('ob-notify')), findsNothing);
    askAfterFirstAdd(context);
    await pump(tester, 400);
    expect(find.byKey(const Key('ob-notify')), findsNothing, reason: 'asked once');
    // Settled at the first launch: not asked again.
    await setAppPref(key: 'ask.background', value: 'due');
    askAfterFirstAdd(context);
    await pump(tester, 400);
    expect(find.byKey(const Key('ob-notify')), findsNothing);
    expect(appPref(key: 'ask.background'), 'done');
  });
}
