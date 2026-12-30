import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/browse/move_many.dart';
import 'package:booktale/features/browse/move_options.dart';
import 'package:booktale/features/browse/move_source.dart';
import 'package:booktale/features/library/find_chapters.dart';
import 'package:booktale/features/library/hidden_shelf.dart';
import 'package:booktale/features/more/privacy_page.dart';
import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

/// Library gaps: empty shelf (1.11), Hidden Shelf settings (1.42), Move N Novels (1.45), Find Chapters (1.52).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Golpo.animate = false; // the screens below settle; Golpo's idle loop never would
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-gaps')).path);
    await addSites([siteB.id]);
    await setAppPref(key: 'whats-new-seen', value: appVersion); // its sheet would cover the first screen
  });

  /// --dart-define=SHOTS=true holds each screen so `adb exec-out screencap` can catch it.
  Future<void> shot() => Future<void>.delayed(Duration(seconds: const bool.fromEnvironment('SHOTS') ? 4 : 0));

  Future<void> pump(WidgetTester tester) async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
  }

  /// A page with one button that runs [open] with a context under the app's theme.
  Widget host(Future<void> Function(BuildContext) open) => MaterialApp(
    key: UniqueKey(),
    theme: Paper.theme(),
    home: Builder(
      builder: (context) => Center(
        child: GestureDetector(key: const Key('open'), onTap: () => open(context), child: const Text('Open')),
      ),
    ),
  );

  const twoChapters = 'Chapter 1: The Lantern Road\n\nShe walked.\n\nChapter 2: A Debt of Salt\n\nHe paid.\n';

  testWidgets('Find Chapters: split choices, title, Add (Figma 1.52)', (tester) async {
    tester.testTextInput.register(); // the phone's own keyboard can put the old text back
    addTearDown(tester.testTextInput.unregister);
    final file = File('${Directory.systemTemp.path}/moonlit-sword.txt')..writeAsStringSync(twoChapters);
    int? added;
    await tester.pumpWidget(
      host(
        (c) async =>
            added = await showFindChapters(c, 'moonlit-sword.txt', file.path),
      ),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('open')));
    await pump(tester);
    expect(find.text('Found 2 chapters by their “Chapter 1” headings'), findsOneWidget);
    expect(find.text('Chapter 1: The Lantern Road'), findsOneWidget);
    expect(find.text('UTF-8 (found)'), findsOneWidget);
    await shot();

    await tester.tap(find.byKey(const Key('find-chapters-split')));
    await pump(tester);
    await tester.tap(find.text('One long chapter').last);
    await pump(tester);
    expect(find.byKey(const Key('find-chapters-found')), findsOneWidget);
    expect(find.text('One long chapter'), findsNWidgets(2)); // banner + row value

    // Every N lines asks for N.
    await tester.tap(find.byKey(const Key('find-chapters-split')));
    await pump(tester);
    await tester.tap(find.text('Every N lines'));
    await pump(tester);
    await tester.enterText(find.byKey(const Key('shelf-name')), '3');
    await tester.tap(find.byKey(const Key('shelf-name-save')));
    await pump(tester);
    expect(find.text('Cut into 3 parts of 3 lines'), findsOneWidget);
    expect(find.text('Every 3 lines'), findsOneWidget);
    await shot();
    await tester.tap(find.byKey(const Key('find-chapters-split')));
    await pump(tester);
    await tester.tap(find.text('One long chapter').last);
    await pump(tester);

    await tester.tap(find.byKey(const Key('find-chapters-title')));
    await pump(tester);
    await tester.enterText(find.byKey(const Key('shelf-name')), 'Moonlit Sword');
    await tester.tap(find.byKey(const Key('shelf-name-save')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('find-chapters-add')));
    await pump(tester);
    final book = (await libraryBooks(hidden: false, shelfId: null)).singleWhere((b) => b.id.toInt() == added);
    expect((book.title, book.totalChapters), ('Moonlit Sword', 1));
  });

  testWidgets('Empty shelf names the shelf (Figma 1.11)', (tester) async {
    await createShelf(name: 'Completed');
    await tester.pumpWidget(const BooktaleApp(key: Key('empty-shelf')));
    await pump(tester);
    await tester.tap(find.text('Completed'));
    await pump(tester);
    expect(find.text('No Books in Completed'), findsOneWidget);
    expect(find.text('Touch and hold a book, then choose Add to Shelf.'), findsOneWidget);
    await shot();
  });

  testWidgets('Hidden Shelf settings: turning it off puts hidden novels back (Figma 1.42)', (tester) async {
    final id = await importBook(fileName: 'Hidden Tale.txt', bytes: utf8.encode(twoChapters));
    await setHidden(bookIds: Int64List.fromList([id]), hidden: true);
    await tester.pumpWidget(
      host((c) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const PrivacySettingsPage()))),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('open')));
    await pump(tester);
    expect(find.byKey(const Key('hidden-use')), findsOneWidget);
    expect(find.byKey(const Key('hidden-require-unlock')), findsOneWidget);
    expect(hiddenShelfOn(), isTrue);
    await shot();

    await tester.tap(find.byKey(const Key('hidden-use')));
    await pump(tester);
    expect(find.text('Turn Off Hidden Shelf?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('hidden-off-confirm')));
    await pump(tester);
    expect(hiddenShelfOn(), isFalse);
    expect(find.byKey(const Key('hidden-require-unlock')), findsNothing);
    expect(await hiddenCount(), 0);

    await tester.tap(find.byKey(const Key('hidden-use')));
    await pump(tester);
    expect(hiddenShelfOn(), isTrue);
  });

  testWidgets('Move N Novels opens with the reason line (Figma 1.45)', (tester) async {
    final books = await libraryBooks(hidden: false, shelfId: null);
    const from = SourceInfo(id: 'gone-source', name: 'Novel Bin', baseUrl: '', lang: 'en', filters: [], pinned: false, nsfw: false, byAuthor: false);
    await tester.pumpWidget(
      host((c) => openMoveMany(c, from: from, books: books, why: 'Novel Bin hasn’t answered since Monday.')),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('open')));
    await pump(tester);
    expect(find.text(books.length == 1 ? 'Move 1 Novel' : 'Move ${books.length} Novels'), findsOneWidget);
    await shot();
    expect(find.text('Novel Bin hasn’t answered since Monday.'), findsOneWidget);
    expect(find.byKey(const Key('find-matches')), findsOneWidget);
  });

  testWidgets('Move Options: order, not searched, after moving (Figma 1.45b)', (tester) async {
    SourceInfo src(String id, String name) =>
        SourceInfo(id: id, name: name, baseUrl: '', lang: 'en', filters: const [], pinned: false, nsfw: false, byAuthor: false);
    final sources = [src('rr', 'Red Road'), src('ww', 'Wide World'), src('sh', 'Story House')];
    await tester.pumpWidget(
      host((c) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => MoveOptionsPage(sources: sources)))),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('open')));
    await pump(tester);
    expect(find.text('Move Options'), findsOneWidget);
    await shot();

    await tester.tap(find.text('Story House')); // stop searching it
    await pump(tester);
    expect(find.text('Not searched · tap to add'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await pump(tester);
    await tester.tap(find.byKey(const Key('move-options-delete-old')));
    await pump(tester);
    final o = MoveOptions.load();
    expect(o.off, {'sh'});
    expect(o.deleteOld, isTrue);
    expect(o.searched(sources).map((s) => s.id), ['rr', 'ww']);
    await shot();
  });

  testWidgets('Search Manually rows show the author (Figma 1.47d)', (tester) async {
    final nb = (await sourcesList()).firstWhere((s) => s.id == siteB.id);
    await tester.pumpWidget(
      host(
        (c) => Navigator.of(c).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                MoveSearchPage(bookId: 0, title: 'Shadow Slave', current: nb, sources: [nb], reading: 0, pick: true),
          ),
        ),
      ),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('open')));
    await pump(tester);
    for (var i = 0; i < 60 && find.textContaining('· searching…').evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pump();
    }
    await pump(tester);
    expect(find.textContaining('Guiltythree'), findsWidgets); // live search
    await shot();
  });

  testWidgets('Lock Hidden Shelf opens Android’s unlock sheet (Figma 1.38)', (tester) async {
    await tester.pumpWidget(
      host((c) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const PrivacySettingsPage()))),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('open')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('hidden-require-unlock')));
    // ignore: avoid_print
    print('UNLOCK-SHOWN'); // the host screenshots the sheet, then presses Back
    for (var i = 0; i < 100 && find.byKey(const Key('hidden-require-unlock')).hitTestable().evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await Future<void>.delayed(const Duration(seconds: 12));
    await pump(tester);
    expect(hiddenShelfLocked(), isFalse, reason: 'Back cancels: nothing changes');
  });
}
