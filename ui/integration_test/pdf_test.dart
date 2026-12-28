import 'dart:async';
import 'dart:io';

import 'package:booktale/features/reader/pdf_import.dart';
import 'package:booktale/features/reader/reader_page.dart';
import 'package:booktale/src/rust/api/folder.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/pdf.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart' show PdfViewer, PdfVisibleRenderState;

/// --dart-define=ONLY=big300 runs just that file and the controls.
const only = String.fromEnvironment('ONLY');

/// PDFs of many kinds and sizes, made by tools/make_test_pdfs.py and pushed to
/// /sdcard/Android/data/app.booktale/files/pdfs. Run on a phone as a profile build:
///   flutter build apk --profile --target-platform android-arm64 -t integration_test/pdf_test.dart
/// then `adb install -r`, start the app and read `PDF ` lines in logcat. Uses its own empty library.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  late final Directory from, tmp;
  final ids = <String, int>{};

  void say(String s) => print('PDF $s'); // ignore: avoid_print
  int mb() => ProcessInfo.currentRss >> 20;

  setUpAll(() async {
    await RustLib.init();
    tmp = await Directory.systemTemp.createTemp('bt-pdf');
    await libraryOpen(dataDir: '${tmp.path}/data');
    if ((await libraryBooks(hidden: false)).isNotEmpty) throw StateError('not the empty test library');
    await setAppPref(key: 'reader.pinchCoach', value: '1');
    from = Directory('${(await getExternalStorageDirectory())!.path}/pdfs');
  });

  tearDownAll(() => tmp.delete(recursive: true));

  /// Add as the picker does: from a private copy. Returns the book, or the message it was turned away with.
  Future<Object> add(String name, {List<String?> passwords = const []}) async {
    final copy = await File('${from.path}/$name.pdf').copy('${tmp.path}/$name.pdf');
    final size = await copy.length();
    var n = 0;
    final w = Stopwatch()..start();
    try {
      final id = await addPdf(copy.path, '$name.pdf', password: (_) async => passwords.elementAtOrNull(n++));
      say('ADD $name ${(size / 1e6).toStringAsFixed(1)}MB ${w.elapsedMilliseconds}ms rss=${mb()}MB');
      return ids[name] = id;
    } on PdfProblem catch (e) {
      say('REFUSED $name ${w.elapsedMilliseconds}ms: $e');
      return e.message;
    }
  }

  Future<PdfView> textOf(String name) async {
    final w = Stopwatch()..start();
    PdfView v;
    while ((v = (await pdfView(bookId: ids[name]!))!).state == 0 && w.elapsed.inSeconds < 240) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final chapters = await bookChapters(bookId: ids[name]!);
    say('TEXT $name state=${v.state} ${w.elapsedMilliseconds}ms pages=${v.pages} chapters=${chapters.length} '
        'rss=${mb()}MB | ${chapters.take(3).map((c) => c.title).join(' / ')}');
    return v;
  }

  test('kinds', skip: only != '', () async {
    for (final n in ['empty', 'fake']) {
      expect(await add(n), isA<String>(), reason: n);
    }
    say('truncated: ${await add('truncated')}'); // either way, no crash
    for (final (n, pages, state) in [
      ('outline', 60, 1), ('headings', 60, 1), ('plain', 45, 1), ('columns', 20, 1), ('v14', 6, 1), ('onepage', 1, 1),
      ('mixed', 6, 2), ('scan', 8, 2), ('bengali', null, 1), ('arabic', null, 1), ('chinese', null, 1),
      ('owner_only', 60, 1), ('objstm17', 60, 1), ('badxref', 60, 1), ('junkhead', 60, 1),
    ]) {
      expect(await add(n), isA<int>(), reason: n);
      final v = await textOf(n);
      if (pages != null) expect(v.pages, pages, reason: n);
      expect(v.state, state, reason: n);
      if (state == 1) {
        final c = await bookChapters(bookId: ids[n]!);
        final b = await chapterBlocks(chapterId: c[c.length > 1 ? 1 : 0].id);
        for (final x in b.take(3)) {
          say('  $n | ${x.text}');
        }
      }
    }
    expect(await add('locked'), contains('locked'), reason: 'no password given');
    expect(await add('locked', passwords: ['nope', 'open123']), isA<int>());
    expect((await textOf('locked')).state, 1);
    expect(await add('pdf20locked', passwords: ['open123']), isA<int>(), reason: 'PDF 2.0, AES-256');
    expect((await textOf('pdf20locked')).state, 1);
    expect(await add('locked', passwords: []), ids['locked'], reason: 'known: not asked again');
    expect(await add('outline'), ids['outline'], reason: 'added twice is one book');
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('sizes', () async {
    for (final n in ['big60', 'hires', 'big300', 'p2000', 'p5000']) {
      if (only != '' && only != n) continue;
      expect(await add(n), isA<int>(), reason: n);
      // The long ones are read while the next test scrolls them, as it happens to people.
      if (!n.startsWith('p') || const bool.fromEnvironment('WAIT')) await textOf(n);
    }
    expect(await add('biglocked', passwords: ['open123']), isA<int>());
  }, timeout: const Timeout(Duration(minutes: 8)));

  testWidgets('reading', (tester) async {
    final frames = <FrameTiming>[];
    SchedulerBinding.instance.addTimingsCallback(frames.addAll);
    Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: nav, theme: Paper.theme(), home: const Scaffold(body: SizedBox.expand())),
    );
    void report(String what) {
      if (frames.isEmpty) return say('FRAMES $what none');
      final t = [for (final f in frames) f.totalSpan.inMicroseconds / 1000]..sort();
      final b = [for (final f in frames) f.buildDuration.inMicroseconds / 1000]..sort();
      final r = [for (final f in frames) f.rasterDuration.inMicroseconds / 1000]..sort();
      String p(List<double> l) =>
          '${l[l.length ~/ 2].toStringAsFixed(1)}/${l[(l.length * .9).floor()].toStringAsFixed(1)}/${l[(l.length * .99).floor()].toStringAsFixed(1)}/${l.last.toStringAsFixed(0)}';
      say('FRAMES $what n=${t.length} build(p50/90/99/max)=${p(b)} raster=${p(r)} '
          'late=${frames.where((f) => f.buildDuration.inMilliseconds > 16 || f.rasterDuration.inMilliseconds > 16).length} rss=${mb()}MB');
      frames.clear();
    }

    for (final n in ['outline', 'mixed', 'columns', 'big60', 'hires', 'big300', 'p2000', 'p5000']) {
      if (only != '' && only != n) continue;
      final book = (await bookItem(bookId: ids[n]!))!;
      final w = Stopwatch()..start();
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => readerFor(book))));
      PdfViewer? viewer;
      while (w.elapsed.inSeconds < 20) {
        await wait(5);
        viewer = find.byType(PdfViewer).evaluate().firstOrNull?.widget as PdfViewer?;
        if (viewer?.controller?.isReady ?? false) break;
      }
      final ready = w.elapsedMilliseconds;
      var c = viewer!.controller!;
      while (c.visibleRenderState.value != PdfVisibleRenderState.ready && w.elapsed.inSeconds < 20) {
        await wait(5);
      }
      say('OPEN $n ready=${ready}ms drawn=${w.elapsedMilliseconds}ms rss=${mb()}MB');
      await wait(700);
      frames.clear();
      final at = tester.getCenter(find.byKey(const Key('pdf-viewer')));
      for (var i = 0; i < 8; i++) {
        await tester.flingFrom(at, Offset(0, i < 6 ? -500 : 500), 4000);
        await wait(500);
      }
      report('$n fling');
      if (n == 'big300') {
        // A long sitting: every page. Memory must not grow with the file.
        var peak = 0;
        final last = c.pageCount;
        for (var i = 1; i <= last; i += 2) {
          for (var k = 0; k < 100 && !tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!.isReady; k++) {
            await wait(20);
          }
          await tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!.goToPage(pageNumber: i, duration: Duration.zero);
          // Rests now and then, part way down a page: that is where it opens anew, on the same spot.
          if (i % 100 == 99) {
            var v = tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
            await v.goTo(v.calcMatrixFor(v.visibleRect.center + const Offset(0, 200)), duration: Duration.zero);
            await wait(100);
            Offset spot() => v.visibleRect.center - v.layout.pageLayouts[v.pageNumber! - 1].topLeft;
            final (page, was) = (v.pageNumber, spot());
            await wait(4000);
            final anew = tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
            say('REST $n page=$page ${anew == v ? 'same' : 'opened anew'} rss=${mb()}MB');
            v = anew;
            expect(v.pageNumber, page);
            expect((spot() - was).distance, lessThan(3));
          } else {
            await wait(60);
          }
          if (mb() > peak) peak = mb();
        }
        say('SITTING $n peak rss=${peak}MB');
        frames.clear();
        await wait(1500);
        c = tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
      }
      // Straight to the far end and back: nothing in between may be loaded.
      final far = Stopwatch()..start();
      await c.goToPage(pageNumber: c.pageCount, duration: Duration.zero);
      await wait(30);
      while (c.visibleRenderState.value != PdfVisibleRenderState.ready && far.elapsed.inSeconds < 20) {
        await wait(5);
      }
      say('JUMP $n to ${c.pageNumber} ${far.elapsedMilliseconds}ms');
      say('SHOT $n');
      await wait(1200);
      nav.currentState!.pop();
      await wait(1500);
      final v = await pdfView(bookId: ids[n]!);
      say('PLACE $n page=${v!.page + 1} of ${v.pages} rss=${mb()}MB');
      expect(v.page, greaterThan(0), reason: n);
      frames.clear();
    }

    if (only != '') return;
    // Controls, search, then Read as Text and back, on the same page.
    Future<void> until(Finder f) async {
      for (var i = 0; i < 100 && f.evaluate().isEmpty; i++) {
        await wait(50);
      }
      expect(f, findsWidgets);
    }

    await pdfSavePage(bookId: ids['outline']!, page: 23);
    final book = (await bookItem(bookId: ids['outline']!))!;
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => readerFor(book))));
    await until(find.byKey(const Key('pdf-viewer')));
    await wait(1500);
    await tester.tapAt(tester.getCenter(find.byKey(const Key('pdf-viewer'))));
    await wait(800);
    expect(find.text('24 of 60'), findsOneWidget);
    say('SHOT controls');
    await wait(1200);
    await tester.tap(find.byKey(const Key('pdf-find')));
    await until(find.byKey(const Key('pdf-find-field')));
    // Not enterText: on a phone the real keyboard connection wipes it.
    final field = tester.widget<TextField>(find.byKey(const Key('pdf-find-field')));
    field.controller!.text = 'winter';
    field.onChanged!('winter');
    final found = Stopwatch()..start();
    while (!RegExp(r'^\d+ of \d+$').hasMatch((find.byKey(const Key('pdf-find-count')).evaluate().single.widget as Text).data!) &&
        found.elapsed.inSeconds < 15) {
      await wait(50);
    }
    say('FIND ${(find.byKey(const Key('pdf-find-count')).evaluate().single.widget as Text).data} ${found.elapsedMilliseconds}ms');
    expect((find.byKey(const Key('pdf-find-count')).evaluate().single.widget as Text).data, matches(r'^\d+ of \d+$'));
    say('SHOT search');
    await wait(1200);
    await tester.tap(find.byKey(const Key('pdf-find-close')));
    await wait(300);
    final v = tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
    await v.goToPage(pageNumber: 31, duration: Duration.zero);
    await wait(800);
    await tester.tapAt(tester.getCenter(find.byKey(const Key('pdf-viewer'))));
    await wait(600);
    await tester.tap(find.byKey(const Key('pdf-as-text')));
    await until(find.byType(ReaderPage));
    await wait(1500);
    say('SHOT text');
    await wait(1200);
    expect((await pdfView(bookId: ids['outline']!))!.asText, isTrue);
    await tester.tapAt(tester.getCenter(find.byType(ReaderPage)));
    await wait(600);
    await tester.tap(find.byKey(const Key('reader-more')));
    await until(find.byKey(const Key('menu-pdf')));
    await wait(400);
    await tester.tap(find.byKey(const Key('menu-pdf')));
    await until(find.byKey(const Key('pdf-viewer')));
    await wait(1500);
    final back = await pdfView(bookId: ids['outline']!);
    expect((back!.asText, back.page), (false, 30));
    for (final n in ['p2000', 'p5000']) {
      expect((await textOf(n)).state, 1, reason: n);
    }
    say('ALL DONE');
  }, semanticsEnabled: false, timeout: const Timeout(Duration(minutes: 6)));

  testWidgets('controls', (tester) async {
    Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: nav, home: ColoredBox(color: Paper.bg)));
    final id = ids['headings'] ??= await add('headings') as int;
    await textOf('headings');
    final viewer = find.byKey(const Key('pdf-viewer'));
    int page() => tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!.pageNumber!;
    Future<void> open() async {
      final book = (await bookItem(bookId: id))!;
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => readerFor(book))));
      await wait(1800);
    }

    Future<void> tap(String key) async {
      await tester.tap(find.byKey(Key(key)));
      await wait(700);
    }

    Future<void> bars() async {
      if (find.byKey(const Key('pdf-more')).hitTestable().evaluate().isNotEmpty) return;
      await tester.tapAt(tester.getCenter(viewer));
      await wait(700);
    }

    Future<void> more(String key) async {
      await bars();
      await tap('pdf-more');
      await tap(key);
    }

    Future<void> shot(String name) async {
      say('SHOT $name');
      await wait(1300);
    }

    await pdfSetAsText(bookId: id, on_: false);
    await open();
    await tester.tapAt(tester.getCenter(viewer));
    await wait(700);
    await tap('pdf-more');
    await shot('menu');
    await tap('pdf-goto');
    final field = tester.widget<TextField>(find.byKey(const Key('pdf-goto')));
    field.controller!.text = '41';
    await shot('goto');
    await tap('pdf-goto-go');
    expect(page(), 41);
    await more('pdf-bookmark');
    expect((await pdfMarkPages(bookId: id)).length, 1);
    await bars();
    await tap('pdf-contents');
    await shot('contents');
    await tester.tap(find.textContaining('Chapter 10').last);
    await wait(900);
    expect(page(), inInclusiveRange(44, 52));
    final at = page();
    await more('pdf-turn');
    await wait(500);
    expect(page(), at, reason: 'turning pages keeps the page');
    await shot('turn');
    await tester.flingFrom(tester.getCenter(viewer), const Offset(-250, 0), 1500);
    await wait(900);
    expect(page(), at + 1, reason: 'one swipe, one page');
    await more('pdf-look-dark');
    await shot('dark');
    await more('pdf-look-paper');
    await shot('paper');
    await more('pdf-look-original');
    await more('pdf-turn');
    expect(page(), at + 1);

    // The file is gone from the phone: says so, no crash.
    nav.currentState!.pop();
    await wait(700);
    final file = File((await pdfView(bookId: id))!.path!);
    await file.rename('${file.path}.away');
    await open();
    await shot('missing');
    expect(find.byType(PdfViewer), findsNothing);
    await File('${file.path}.away').rename(file.path);
    nav.currentState!.pop();
    await wait(500);

    // The password question.
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => Builder(
        builder: (context) => Center(
          child: TextButton(
            key: const Key('ask'),
            onPressed: () => askPdfPassword(context, 'locked.pdf', true).ignore(),
            child: const Text('ask'),
          ),
        ),
      ),
    )));
    await wait(700);
    await tap('ask');
    await shot('password');
    nav.currentState!.pop('');

    // Dropped into the Booktale folder's Local.
    final local = await Directory('${tmp.path}/data/Local').create(recursive: true);
    await File('${from.path}/v14.pdf').copy('${local.path}/dropped.pdf');
    // With a folder picked on this phone, put a PDF in its Local first.
    say('LOCAL folder=${folderOn()} ${await bringLocalFiles()} then ${await bringLocalFiles()}');
    say('CONTROLS DONE');
  }, semanticsEnabled: false, timeout: const Timeout(Duration(minutes: 3)));
}
