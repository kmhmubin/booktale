import 'dart:async';
import 'dart:io';

import 'package:booktale/features/more/streak_page.dart';
import 'package:booktale/features/reader/pdf_import.dart';
import 'package:booktale/features/reader/reader_page.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/pdf.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/loading_cat.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart' show PdfViewer, PdfVisibleRenderState;

/// Every format but PDF (pdf_test.dart has those), made by tools/make_test_books.py and pushed to
/// /sdcard/Android/data/app.booktale/files/books. Run on a phone as a profile build:
///   flutter build apk --profile --target-platform android-arm64 -t integration_test/formats_test.dart
/// then `adb install -r`, start the app and read `FMT ` lines in logcat. Uses its own empty library.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  late final Directory from, tmp;
  final ids = <String, int>{};

  void say(String s) => print('FMT $s'); // ignore: avoid_print
  int mb() => ProcessInfo.currentRss >> 20;
  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  setUpAll(() async {
    await RustLib.init();
    tmp = await Directory.systemTemp.createTemp('bt-fmt');
    await libraryOpen(dataDir: '${tmp.path}/data');
    if ((await libraryBooks(hidden: false)).isNotEmpty) throw StateError('not the empty test library');
    await setAppPref(key: 'reader.pinchCoach', value: '1');
    await setAppPref(key: 'reader.pagesCoach', value: '1');
    from = Directory('${(await getExternalStorageDirectory())!.path}/books');
  });

  tearDownAll(() => tmp.delete(recursive: true));

  /// Add as the picker does: from a private copy. Meanwhile the library must keep answering.
  Future<Object> add(String name) async {
    final copy = await File('${from.path}/$name').copy('${tmp.path}/$name');
    final size = await copy.length();
    var done = false, peak = 0, slowest = 0;
    final w = Stopwatch()..start();
    final asking = () async {
      while (!done) {
        final a = Stopwatch()..start();
        await libraryBooks(hidden: false);
        if (a.elapsedMilliseconds > slowest) slowest = a.elapsedMilliseconds;
        if (mb() > peak) peak = mb();
        await wait(30);
      }
    }();
    try {
      final id = await addBookFile(copy.path, name);
      final took = w.elapsedMilliseconds;
      done = true;
      await asking;
      final chapters = await bookChapters(bookId: id);
      final item = (await bookItem(bookId: id))!;
      say(
        'ADD $name ${(size / 1e6).toStringAsFixed(1)}MB ${took}ms peak=${peak}MB slowest=${slowest}ms | '
        '${item.title} by ${item.author} cover=${item.coverPath != null} chapters=${chapters.length} '
        '${chapters.take(2).map((c) => c.title).join(' / ')}',
      );
      return ids[name] = id;
    } catch (e) {
      say('REFUSED $name ${w.elapsedMilliseconds}ms: $e');
      return '$e';
    } finally {
      done = true;
      expect(copy.existsSync(), isFalse, reason: '$name: the copy is taken or removed');
    }
  }

  test('kinds', () async {
    for (final n in ['words.docx', 'broken.epub']) {
      expect(await add(n), isA<String>(), reason: n);
    }
    await add('broken.mobi'); // half a book or a refusal, no crash
    for (final (n, chapters, pictures) in [
      ('epub2.epub', 8, 0), ('epub33.epub', 3, 3), ('comic.epub', 1, 39), ('small.fb2', 6, 3),
      ('zipped.fb2.zip', 6, 3), ('small.mobi', 8, 2), //
    ]) {
      expect(await add(n), isA<int>(), reason: n);
      final c = await bookChapters(bookId: ids[n]!);
      expect(c.length, chapters, reason: n);
      var found = 0;
      for (final x in c) {
        for (final b in await chapterBlocks(chapterId: x.id)) {
          if (b.image case final path?) {
            found++;
            expect(File(path).existsSync(), isTrue, reason: path);
          }
        }
      }
      expect(found, greaterThanOrEqualTo(pictures), reason: n);
    }
    expect(await add('small.mobi'), ids['small.mobi'], reason: 'added twice is one book');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('sizes', () async {
    for (final n in ['big400.epub', 'many5000.epub', 'big.mobi', 'big.fb2', 'big.txt', 'scan.djvu', 'scan3000.djvu']) {
      expect(await add(n), isA<int>(), reason: n);
    }
  }, timeout: const Timeout(Duration(minutes: 6)));

  testWidgets(
    'reading',
    (tester) async {
      final frames = <FrameTiming>[];
      SchedulerBinding.instance.addTimingsCallback(frames.addAll);
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          theme: Paper.theme(),
          home: Scaffold(body: SizedBox.expand()),
        ),
      );
      void report(String what) {
        if (frames.isEmpty) return say('FRAMES $what none');
        final b = [for (final f in frames) f.buildDuration.inMicroseconds / 1000]..sort();
        final r = [for (final f in frames) f.rasterDuration.inMicroseconds / 1000]..sort();
        String p(List<double> l) => [
          for (final q in [.5, .9, .99, 1.0]) l[((l.length - 1) * q).floor()].toStringAsFixed(1),
        ].join('/');
        say('FRAMES $what n=${b.length} build=${p(b)} raster=${p(r)} rss=${mb()}MB');
        frames.clear();
      }

      Future<void> shot(String name) async {
        await wait(700);
        say('SHOT $name');
        await wait(1500);
      }

      for (final n in [
        'epub33.epub',
        'comic.epub',
        'small.fb2',
        'big400.epub',
        'many5000.epub',
        'big.mobi',
        'big.txt',
      ]) {
        final book = (await bookItem(bookId: ids[n]!))!;
        final w = Stopwatch()..start();
        unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => readerFor(book))));
        final words = find.byType(RichText);
        while (w.elapsed.inSeconds < 20 && find.byType(ReaderPage).evaluate().isEmpty) {
          await wait(5);
        }
        while (w.elapsed.inSeconds < 20 && words.evaluate().length < 2 && find.byType(Image).evaluate().isEmpty) {
          await wait(5);
        }
        say('OPEN $n ${w.elapsedMilliseconds}ms');
        await shot(n);
        frames.clear();
        for (var i = 0; i < 6; i++) {
          await tester.flingFrom(tester.getCenter(find.byType(ReaderPage)), const Offset(0, -500), 4000);
          await wait(500);
        }
        report('$n fling');
        if (n == 'epub33.epub') await shot('$n-below');
        nav.currentState!.pop();
        await wait(600);
      }

      for (final n in ['scan.djvu', 'scan3000.djvu']) {
        final book = (await bookItem(bookId: ids[n]!))!;
        expect(book.pdf, isTrue);
        final w = Stopwatch()..start();
        unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => readerFor(book))));
        PdfViewer? viewer() => find.byType(PdfViewer).evaluate().firstOrNull?.widget as PdfViewer?;
        Future<void> drawn() async {
          while (w.elapsed.inSeconds < 20 && !(viewer()?.controller?.isReady ?? false)) {
            await wait(5);
          }
          while (viewer()!.controller!.visibleRenderState.value != PdfVisibleRenderState.ready &&
              w.elapsed.inSeconds < 20) {
            await wait(5);
          }
        }

        await drawn();
        say('OPEN $n drawn=${w.elapsedMilliseconds}ms rss=${mb()}MB');
        final c = viewer()!.controller!;
        await c.goToPage(pageNumber: 2, duration: Duration.zero);
        await shot(n);
        frames.clear();
        for (var i = 0; i < 6; i++) {
          await tester.flingFrom(tester.getCenter(find.byKey(const Key('pdf-viewer'))), const Offset(0, -500), 4000);
          await wait(500);
        }
        report('$n fling');
        for (final page in [5, c.pageCount]) {
          w
            ..reset()
            ..start();
          await c.goToPage(pageNumber: page, duration: Duration.zero);
          await wait(30);
          await drawn();
          say('JUMP $n to $page ${w.elapsedMilliseconds}ms rss=${mb()}MB');
          if (page == 5) await shot('$n-colour');
        }
        nav.currentState!.pop();
        await wait(1500);
        w
          ..reset()
          ..start();
        PdfView v;
        while ((v = (await pdfView(bookId: ids[n]!))!).state == 0 && w.elapsed.inSeconds < 60) {
          await wait(50);
        }
        final chapters = await bookChapters(bookId: ids[n]!);
        say(
          'TEXT $n state=${v.state} +${w.elapsedMilliseconds}ms page=${v.page + 1}/${v.pages} chapters=${chapters.length}',
        );
        expect(v.page, greaterThan(0));
        expect(v.state, 1);
        for (final x in (await chapterBlocks(chapterId: chapters.first.id)).take(3)) {
          say('  ${x.text.length > 90 ? x.text.substring(0, 90) : x.text}');
        }
      }
      // Dark pages: letters light, the cover as it is.
      await setAppPref(key: 'pdf.look', value: 'dark');
      final scan = (await bookItem(bookId: ids['scan.djvu']!))!;
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => readerFor(scan))));
      await wait(1500);
      await shot('djvu-dark');
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const StreakPage())));
      await shot('streak');
      unawaited(
        nav.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: Center(
                child: Wrap(
                  children: [
                    const LoadingCat(),
                    const LoadingCat.small(color: Colors.brown),
                    for (final pose in Golpo.poses) Golpo(pose, size: 110),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await wait(600);
      frames.clear();
      await wait(2000);
      report('cats');
      await shot('cats');
      say('DONE');
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
