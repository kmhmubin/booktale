// Found Books: what is in the folder, ticked or left out, before anything is added.
import 'package:booktale/features/library/found_books_page.dart';
import 'package:booktale/src/rust/api/found.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Rust implements RustLibApi {
  var books = <FoundBook>[];
  List<String>? added, left;

  @override
  Future<List<FoundBook>> crateApiFoundFoundScan() async => books;
  @override
  int crateApiFoundFoundCount() => 7;
  @override
  bool crateApiFoundFoundOn() => false;
  @override
  Future<Uint8List?> crateApiFoundFoundCover({required String rel}) async => null;
  @override
  Future<void> crateApiFoundFoundConfirm({required List<String> add, required List<String> leave}) async {
    added = add;
    left = leave;
  }

  @override
  Future<List<FoundWaiting>> crateApiFoundFoundWaiting() async => [];
  @override
  Future<void> crateApiFoundFoundDone({required List<(String, String)> done}) async {}

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

FoundBook _book(String rel, {int mb = 1, bool before = false}) {
  final name = rel.split('/').last, dot = name.lastIndexOf('.');
  return FoundBook(
    rel: rel,
    title: name.substring(0, dot),
    format: name.substring(dot + 1).toUpperCase(),
    size: BigInt.from(mb * 1000000),
    before: before,
  );
}

void main() {
  final rust = _Rust();
  setUpAll(() {
    Golpo.animate = false;
    RustLib.initMock(api: rust);
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('booktale/folder'),
      (_) async => null,
    );
  });

  (bool, String?)? done;
  Future<void> open(WidgetTester t, List<FoundBook> books, {int free = 1 << 40, int? step = 2, double text = 1, Size size = const Size(390, 844)}) async {
    rust
      ..books = books
      ..added = null
      ..left = null;
    done = null;
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: Paper.theme(),
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(text)),
          child: FoundBooksPage(
            step: step,
            freeSpace: () async => free,
            onDone: ({bool skipped = false, String? first}) => done = (skipped, first),
          ),
        ),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(milliseconds: 100)); // the folder is looked through
    }
    await t.pumpAndSettle();
  }

  final three = [_book('Dune.epub', mb: 400), _book('in/Emma.pdf', mb: 9), _book('in/readme.txt')];
  final pill = find.byKey(const Key('ob-next'));
  Finder says(String s) => find.descendant(of: pill, matching: find.text(s));

  testWidgets('shows what is there, text files left out', (t) async {
    await open(t, three);
    expect(find.text('Found 3 books'), findsOneWidget);
    expect(find.text('2 folders · 410 MB'), findsOneWidget);
    expect(says('Add 2 Books'), findsOneWidget);
    await t.tap(find.byKey(const Key('found-in/Emma.pdf')));
    await t.pumpAndSettle();
    expect(says('Add 1 Book'), findsOneWidget);
    await t.tap(pill);
    await t.pump();
    expect(rust.added, ['Dune.epub']);
    expect(rust.left, ['in/Emma.pdf', 'in/readme.txt']);
    expect(done, (false, 'Dune'));
  });

  testWidgets('what was left out before starts left out', (t) async {
    await open(t, [_book('Dune.epub'), _book('Emma.epub', before: true)]);
    expect(says('Add 1 Book'), findsOneWidget);
  });

  testWidgets('everything off and on again', (t) async {
    await open(t, three);
    await t.tap(find.text('Deselect All'));
    await t.pumpAndSettle();
    expect(says('Continue'), findsOneWidget);
    await t.tap(find.text('Select All'));
    await t.pumpAndSettle();
    expect(says('Add 3 Books'), findsOneWidget);
    await t.tap(find.text('Deselect All'));
    await t.pumpAndSettle();
    await t.tap(pill);
    await t.pump();
    expect(rust.added, isEmpty);
    expect(rust.left, hasLength(3));
    expect(done, (false, null));
  });

  testWidgets('says what room it needs', (t) async {
    await open(t, three, free: 200000000);
    expect(find.text('Needs 409 MB. 200 MB is free.'), findsOneWidget);
    await t.tap(pill);
    await t.pump();
    expect(rust.added, isNull);
    expect(done, isNull);
    await t.tap(find.byKey(const Key('found-Dune.epub')));
    await t.pumpAndSettle();
    expect(find.textContaining('Needs'), findsNothing);
  });

  testWidgets('a folder without books', (t) async {
    await open(t, []);
    expect(find.text('No books in that folder'), findsOneWidget);
    expect(find.text('Choose Another Folder'), findsOneWidget);
    await t.tap(find.text('Continue'));
    await t.pump();
    expect([...rust.added!, ...rust.left!], isEmpty);
    expect(done, (false, null));
    await open(t, []);
    await t.tap(find.text('Not Now'));
    await t.pump();
    expect(rust.added, isNull, reason: 'nothing is turned on');
    expect(done, (true, null));
  });

  testWidgets('a screen reader hears each book and whether it is ticked', (t) async {
    await open(t, three);
    expect(t.getSemantics(find.byKey(const Key('found-in/readme.txt'))), isSemantics(label: 'readme', isButton: true, isSelected: false, hasSelectedState: true, hasTapAction: true));
    expect(t.getSemantics(find.byKey(const Key('found-Dune.epub'))), isSemantics(label: 'Dune', isSelected: true, hasSelectedState: true));
  });

  for (final books in [three, <FoundBook>[]]) {
    testWidgets('fits a small phone with large text (${books.length})', (t) async {
      await open(t, books, text: 2, free: 0, size: const Size(360, 640));
      expect(t.takeException(), isNull);
      expect(pill.hitTestable(), findsOneWidget);
    });
  }
}
