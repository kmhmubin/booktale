import 'dart:io';

import 'package:booktale/features/browse/extensions.dart';
import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/extensions.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/api/updates.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/components.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

/// Novels whose source isn't installed: Library banner, More › Update Problems, and moving them together (live sites).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final ids = <int>[];
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-dead')).path);
    await addSites([siteA.id, siteC.id, siteD.id]);
    // This test uninstalls sources: never on a real library.
    if ((await libraryBooks(hidden: false)).isNotEmpty) throw StateError('not the empty test library');
    await setAppPref(key: 'whats-new-seen', value: appVersion);
    ids.add((await sourceNovel(sourceId: siteA.id, url: siteA.novel)).bookId);
    final other = (await sourceNovels(sourceId: siteC.id, query: null, picked: const [], page: 1)).novels[1];
    ids.add((await sourceNovel(sourceId: siteC.id, url: other.url)).bookId);
    await restoreBooks(bookIds: Int64List.fromList(ids));
  });

  Future<void> shot(String name) async {
    // ignore: avoid_print
    print('SHOT $name');
    await Future<void>.delayed(const Duration(seconds: 3));
  }

  Future<void> wait(WidgetTester tester, Finder f, {int seconds = 20}) async {
    for (var i = 0; i < seconds * 4 && f.evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(f, findsWidgets);
  }

  Finder key(String k) => find.byKey(Key(k));

  Future<void> tap(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).hitTestable().last, const Offset(0, -300)); // below the fold
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  testWidgets('Dead sources: banner, page, move together', (tester) async {
    expect(await updateProblems(), isEmpty);
    for (final id in [siteA.id, siteC.id]) {
      await extensionUninstall(id: id);
    }
    await expectLater(updateBook(bookId: ids.first), throwsA(isA<SourceFailure>()));
    final dead = await updateProblems();
    expect(dead.map((p) => p.problem).toSet(), {SourceProblem.removed});
    expect(dead.map((p) => p.sourceName).toSet(), {siteA.name, siteC.name});

    await tester.pumpWidget(BooktaleApp(key: UniqueKey()));
    await wait(tester, key('broken-open'));
    await shot('ds-banner');
    await tap(tester, key('broken-open'));
    expect(find.textContaining('isn’t installed'), findsNWidgets(2));
    expect(key('problems-try-all'), findsNothing, reason: 'nothing here can be retried');
    await shot('ds-page');

    await tester.longPress(key('problem-${ids.first}'));
    await tester.pumpAndSettle();
    await tap(tester, key('problems-select-all'));
    await shot('ds-select');
    await tester.tap(find.descendant(of: find.byType(SelectBar), matching: find.text('Move')));
    await tester.pumpAndSettle();
    await wait(tester, key('move-many-${siteD.id}'));
    expect(find.textContaining('different sources'), findsOneWidget);
    await tap(tester, key('move-many-${siteD.id}'));
    await tap(tester, key('find-matches'));
    await wait(tester, key('move-many-go'), seconds: 60);
    await shot('ds-review');
    await tap(tester, key('move-many-go'));
    await wait(tester, find.textContaining('moved'), seconds: 60);
    expect((await updateProblems()).map((p) => p.book.id), isNot(contains(ids.first)));
    expect((await libraryBooks(hidden: false)).map((b) => b.sourceId), contains(siteD.id));
    Toast.hide();
  });

  testWidgets('Banner closes, More keeps the count', (tester) async {
    await extensionUninstall(id: siteD.id);
    final n = (await updateProblems()).length;
    expect(n, 2);
    await tester.pumpWidget(BooktaleApp(key: UniqueKey()));
    await wait(tester, key('broken-close'));
    for (var i = 0; i < 2 && key('broken-close').evaluate().isNotEmpty; i++) {
      await tap(tester, key('broken-close')); // one banner per source
    }
    expect(key('broken-open'), findsNothing);
    Toast.hide();
    await tester.pumpAndSettle();
    await tester.tap(find.text('More').last);
    await tester.pumpAndSettle();
    await wait(tester, key('more-problems'));
    await tester.ensureVisible(key('more-problems'));
    await tester.pumpAndSettle();
    await wait(tester, find.descendant(of: key('more-problems'), matching: find.text('$n')));
    await shot('ds-more');
    await tap(tester, key('more-problems'));
    expect(find.textContaining('isn’t installed'), findsWidgets);
    await shot('ds-more-page');
  });

  testWidgets('Extensions header', (tester) async {
    await extensionInstall(id: siteD.id); // the tests before took them all away
    await tester.pumpWidget(const MaterialApp(home: SourcesPage()));
    await wait(tester, find.text('Installed'));
    await shot('ds-extensions');
    await tap(tester, key('help'));
    await tester.tap(find.text('What is a novel source?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('each website needs its own'), findsOneWidget);
    await shot('ds-help');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, key('ext-repos'));
    expect(find.text('The lists your novel sources are installed from.'), findsOneWidget);
  });
}
