import 'dart:io';
import 'dart:ui' as ui;

import 'package:booktale/features/more/downloads_page.dart';
import 'package:booktale/src/rust/api/downloads.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/look.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Downloads: select from ••• or by holding, delete with the bar, the menu or a swipe. Linux only: python3 marks the
/// chapters of imported files as downloaded from a site.
/// Pictures: --dart-define=SETTINGS_SHOTS=/some/folder
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const shots = String.fromEnvironment('SETTINGS_SHOTS');
  final edge = GlobalKey();
  final ids = <int>[];

  Finder key(String k) => find.byKey(Key(k));

  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    final dir = (await Directory.systemTemp.createTemp('bt-downloads')).path;
    await libraryOpen(dataDir: dir);
    for (final (i, title) in ['The Quiet Shelf', 'Salt and Lanterns', 'A Very Long Title That Will Not Fit on One Line'].indexed) {
      final text = [for (var c = 1; c <= 3 + i; c++) 'Chapter $c: Part $c\n\n${'She walked on. ' * 200}\n'].join('\n');
      final file = File('$dir/$i.txt')..writeAsStringSync(text);
      ids.add(await importTxt(fileName: '$i.txt', path: file.path, title: title, split: ''));
    }
    final r = await Process.run('python3', [
      '-c',
      '''
import glob,sqlite3,sys
for f in glob.glob(sys.argv[1]+'/**/*.sqlite',recursive=True):
    c=sqlite3.connect(f)
    c.execute("UPDATE chapters SET remote_url='http://127.0.0.1:9/'||id, byte_size=COALESCE(byte_size,40000)")
    c.execute("UPDATE books SET source_id='test'")
    c.execute("UPDATE chapters SET content_rel_path=NULL WHERE book_id=? AND chapter_index>2",(sys.argv[2],))
    c.commit()
''',
      dir,
      '${ids.last}',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect((await deviceBooks()).length, 3);
  });

  Future<void> pump(WidgetTester t) async {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    for (var i = 0; i < 14; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t, {Size size = const Size(412, 915), double text = 1}) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RepaintBoundary(
        key: edge,
        child: MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          theme: Paper.theme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: const DownloadsPage(),
        ),
      ),
    );
    await pump(t);
  }

  Future<void> tap(WidgetTester t, String k) async {
    await t.tap(key(k));
    await pump(t);
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (shots.isEmpty) return;
    await t.runAsync(() async {
      final image = await (edge.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$shots/$name.png').writeAsBytes(png!.buffer.asUint8List());
    });
  }

  testWidgets('Looks: light, dark, large text, tablet', (t) async {
    await downloadsPause(paused: true);
    await downloadsEnqueue(
      chapterIds: Int64List.fromList([for (final c in (await bookChapters(bookId: ids.last)).skip(3)) c.id]),
    );
    for (final (name, mode, size, text) in const [
      ('light', 'light', Size(412, 915), 1.0),
      ('dark', 'dark', Size(412, 915), 1.0),
      ('large', 'light', Size(360, 720), 1.6),
      ('tablet', 'light', Size(689, 1164), 1.0),
    ]) {
      await appLook.set(mode: mode);
      await open(t, size: size, text: text);
      expect(key('downloads-queue-${ids.last}'), findsOneWidget);
      expect(find.text('Resume All'), findsOneWidget);
      await shot(t, 'dl-$name');
      await tap(t, 'downloads-more');
      await shot(t, 'dl-$name-menu');
      await tap(t, 'downloads-select');
      await t.ensureVisible(key('downloads-book-${ids.first}'));
      await tap(t, 'downloads-book-${ids.first}');
      await shot(t, 'dl-$name-select');
      expect(t.takeException(), isNull, reason: name);
    }
    await appLook.set(mode: 'light');
    await downloadsCancel();
  });

  testWidgets('Select: from the menu, Select All, Back and Done leave it', (t) async {
    await open(t);
    await tap(t, 'downloads-more');
    await tap(t, 'downloads-select');
    expect(find.text('0 Selected'), findsOneWidget);
    await tap(t, 'select-delete');
    expect(key('downloads-delete-confirm'), findsNothing, reason: 'nothing picked');
    await tap(t, 'downloads-select-all');
    expect(find.text('3 Selected'), findsOneWidget);
    await tap(t, 'downloads-select-all');
    expect(find.text('0 Selected'), findsOneWidget);
    await t.binding.handlePopRoute();
    await pump(t);
    expect(key('downloads-page'), findsOneWidget);
    expect(key('downloads-more'), findsOneWidget);

    await t.longPress(key('downloads-book-${ids.first}'));
    await pump(t);
    await shot(t, 'dl-hold');
    await tap(t, 'downloads-menu-select');
    expect(find.text('1 Selected'), findsOneWidget);
    await tap(t, 'downloads-select-done');
    expect(find.text('1 Selected'), findsNothing);
  });

  testWidgets('Delete: swipe asks first, the bar deletes what is picked, the last one shows No Downloads', (t) async {
    await open(t);
    Future<List<int>> left() async => [for (final b in await deviceBooks()) b.bookId]..sort();
    final row = key('downloads-book-${ids[0]}');
    await t.fling(row, const Offset(-380, 0), 1500);
    await pump(t);
    await shot(t, 'dl-confirm');
    await t.tap(find.text('Cancel'));
    await pump(t);
    expect(await left(), ids);
    await t.fling(row, const Offset(-380, 0), 1500);
    await pump(t);
    await tap(t, 'downloads-delete-confirm');
    expect(await left(), ids.sublist(1));

    await t.longPress(key('downloads-book-${ids[1]}'));
    await pump(t);
    await tap(t, 'downloads-menu-select');
    await tap(t, 'select-delete');
    await tap(t, 'downloads-delete-confirm');
    expect(await left(), [ids[2]]);
    expect(key('downloads-more'), findsOneWidget, reason: 'selecting is over');

    await t.longPress(key('downloads-book-${ids[2]}'));
    await pump(t);
    await tap(t, 'downloads-menu-delete');
    await tap(t, 'downloads-delete-confirm');
    expect(await left(), isEmpty);
    expect(key('downloads-empty'), findsOneWidget);
    expect(key('help'), findsOneWidget);
    await shot(t, 'dl-empty');
  });
}
