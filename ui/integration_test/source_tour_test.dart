import 'dart:io';

import 'package:booktale/features/browse/browse.dart';
import 'package:booktale/features/browse/novel_page.dart';
import 'package:booktale/features/reader/marks.dart' show MarkedParagraph;
import 'package:booktale/features/reader/reader_page.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

/// Every source of the repository (sites.dart) on the phone, live, one after another and once: its list (scrolled at a reader's pace),
/// a novel page, two chapters and a search, through the same calls and pages the app uses. A line `TOUR` per source; the run
/// passes with sites down, so read the lines. Not a stress test: a site gets a handful of requests.
/// `--dart-define=ONLY=<id>,<id>` limits it.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const only = String.fromEnvironment('ONLY');
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-tour')).path);
    await addSites(only.isEmpty ? null : only.split(','));
    if ((await libraryBooks(hidden: false)).isNotEmpty) throw StateError('not the empty test library');
    for (final k in ['reader.pagesCoach', 'reader.pinchCoach']) {
      await setAppPref(key: k, value: '1');
    }
  });

  Widget page(Widget home) => MaterialApp(theme: Paper.theme(), key: UniqueKey(), home: home);

  testWidgets('tour', (tester) async {
    Future<bool> until(bool Function() ok, int seconds) async {
      for (var i = 0; i < seconds * 4 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        await tester.pump();
      }
      return ok();
    }

    Future<void> shot(String name) async {
      // ignore: avoid_print
      print('SHOT $name');
      await Future<void>.delayed(const Duration(seconds: 3));
    }

    for (final s in await sourcesList()) {
      if (only.isNotEmpty && !only.split(',').contains(s.id)) continue;
      final clock = Stopwatch()..start();
      final out = <String>[];
      try {
        await tester.pumpWidget(page(SourcePage(source: s)));
        final cell = find.byWidgetPredicate((w) => w is NovelCell);
        await until(() => cell.evaluate().isNotEmpty || find.byType(FailureView).evaluate().isNotEmpty, 60);
        if (cell.evaluate().isEmpty) {
          await shot('tour-${s.id}-failed');
          throw 'list: nothing after ${clock.elapsed.inSeconds} s';
        }
        out.add('list ${clock.elapsedMilliseconds} ms');
        final first = (tester.widget(cell.first) as NovelCell).novel;

        // A screen of novels every second or so: how often is the end in sight while more is coming?
        final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
        await Future<void>.delayed(const Duration(seconds: 2));
        await tester.pump();
        await shot('tour-${s.id}-list');
        var met = 0;
        for (var i = 0; i < 8; i++) {
          await tester.drag(find.byType(Scrollable).first, Offset(0, -scroll.viewportDimension * 0.7), warnIfMissed: false);
          for (var f = 0; f < 4; f++) {
            await Future<void>.delayed(const Duration(milliseconds: 220));
            await tester.pump();
          }
          if (scroll.extentAfter < 150 && find.byKey(const Key('source-more-failed')).evaluate().isEmpty) met++;
        }
        out.add('scrolled ${(scroll.pixels / scroll.viewportDimension).toStringAsFixed(1)} screens, end met $met/8, '
            '${(scroll.extentAfter / scroll.viewportDimension).toStringAsFixed(1)} screens left');

        clock.reset();
        final info = await solving(() => sourceNovel(sourceId: s.id, url: first.url), source: s.name);
        out.add('novel ${clock.elapsedMilliseconds} ms');
        await tester.pumpWidget(page(NovelPage(source: s, url: first.url, title: first.title, cover: first.cover)));
        await Future<void>.delayed(const Duration(seconds: 2));
        await tester.pump();
        await shot('tour-${s.id}-novel');
        final chapters = await bookChapters(bookId: info.bookId);
        out.add('${chapters.length} chapters');
        if (chapters.isEmpty) throw 'no chapters';

        clock.reset();
        final book = (await bookItem(bookId: info.bookId))!;
        await tester.pumpWidget(page(ReaderPage(book: book, startChapter: 0)));
        final text = find.byType(MarkedParagraph);
        final stop = find.byWidgetPredicate((w) => w.key == const Key('reader-retry') || w.key == const Key('reader-sign-in'));
        await until(() => text.evaluate().isNotEmpty || stop.evaluate().isNotEmpty, 60);
        await shot('tour-${s.id}-chapter');
        if (find.byKey(const Key('reader-sign-in')).evaluate().isNotEmpty) {
          out.add('chapter needs sign-in');
        } else if (stop.evaluate().isNotEmpty) {
          throw 'chapter: could not load';
        } else {
          final words = (await chapterBlocks(chapterId: chapters.first.id)).fold(0, (n, b) => n + b.text.split(' ').length);
          // A light novel volume opens on its illustrations: words, though no paragraph on the first screen.
          if (text.evaluate().isEmpty && words < 200) throw 'chapter: no text';
          out.add('chapter ${clock.elapsedMilliseconds} ms, $words words');
          if (chapters.length > 1) {
            final second = (await solving(() => chapterBlocks(chapterId: chapters[1].id), source: s.name)).length;
            if (second == 0) throw 'chapter 2: no text';
            out.add('chapter 2 ok');
          }
        }

        // Its own novel's title, cut to what any site's search takes.
        final query = first.title.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.isNotEmpty).take(3).join(' ');
        final hits = (await solving(() => sourceNovels(sourceId: s.id, query: query, picked: const [], page: 1), source: s.name)).novels;
        out.add('search "$query" ${hits.length} hits${hits.any((h) => h.title == first.title) ? '' : ', NOT ITS OWN'}');
        // ignore: avoid_print
        print('TOUR OK ${s.id}: ${out.join(' · ')}');
      } catch (e) {
        // ignore: avoid_print
        print('TOUR FAIL ${s.id}: ${[...out, '$e'.split('\n').first].join(' · ')}');
      }
      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }, timeout: const Timeout(Duration(minutes: 40)));
}
