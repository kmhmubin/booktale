import 'dart:io';

import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/hello.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-it')).path);
  });

  testWidgets('Flutter reaches the Rust core', (tester) async {
    expect(greet(name: 'Booktale'), startsWith('Hello, Booktale! Booktale core v0.1.0'));
  });

  testWidgets('import a TXT, read, jump chapters, resume where you left off', (tester) async {
    await tester.pumpWidget(const BooktaleApp());
    await tester.pumpAndSettle();
    expect(find.text('No books yet'), findsOneWidget);

    final bytes = (await rootBundle.load('assets/spike/alice.txt')).buffer.asUint8List();
    await importBook(fileName: 'Alice_in_Wonderland.txt', bytes: bytes);
    await tester.pumpWidget(const BooktaleApp(key: Key('reload')));
    await tester.pumpAndSettle();
    expect(find.text('13 chapters'), findsOneWidget);

    // Open: first chapter.
    await tester.tap(find.text('Alice in Wonderland').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Start · 1 of 13'), findsOneWidget);

    // Contents -> Chapter III.
    await tester.tap(find.byKey(const Key('reader-contents')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CHAPTER III. A Caucus-Race and a Long Tale'));
    await tester.pumpAndSettle();
    expect(find.textContaining('4 of 13'), findsOneWidget);
    expect(find.textContaining('They were indeed a queer-looking party'), findsOneWidget);

    // Scroll back into Chapter II: the previous chapter loads above without jumping.
    await tester.fling(find.byType(Scrollable).first, const Offset(0, 600), 2000);
    await tester.pumpAndSettle();
    expect(find.textContaining('3 of 13'), findsOneWidget);

    // Close -> Library shows progress; reopen resumes in Chapter II.
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first)); // dragging hid the bars; tap shows them
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-close')));
    await tester.pumpAndSettle();
    expect(find.text('Ch 3 of 13'), findsOneWidget);

    await tester.tap(find.text('Alice in Wonderland').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('3 of 13'), findsOneWidget);
  });

  testWidgets('import an EPUB: metadata title, cover image, TOC chapter titles', (tester) async {
    final bytes = (await rootBundle.load('assets/spike/alice.epub')).buffer.asUint8List();
    await importBook(fileName: 'alice.epub', bytes: bytes);
    await tester.pumpWidget(const BooktaleApp(key: Key('epub')));
    await tester.pumpAndSettle();
    expect(find.text('Alice’s Adventures in Wonderland'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget, reason: 'EPUB cover shown, TXT book keeps its text cover');

    await tester.tap(find.text('Alice’s Adventures in Wonderland'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CHAPTER I. Down the Rabbit-Hole · 1 of 12'), findsOneWidget);
    expect(find.textContaining('Alice was beginning to get very tired'), findsOneWidget);
  });
}
