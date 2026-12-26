import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/features/reader/appearance.dart';
import 'package:booktale/features/reader/marks.dart' show MarkedParagraph;
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/look.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Switching looks quickly and for long: app themes, reader themes, fonts, text size and pages/scroll. Build it as a
/// profile app. Prints `SWITCH {json}` lines: build and raster times in ms, memory in MB.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-switch')).path);
    if ((await libraryBooks(hidden: false)).isNotEmpty) throw StateError('not the empty test library');
    for (final k in ['reader.pagesCoach', 'reader.pinchCoach']) {
      await setAppPref(key: k, value: '1');
    }
    await setAppPref(key: 'whats-new-seen', value: appVersion);
    final text = StringBuffer();
    for (var c = 1; c <= 3; c++) {
      text.write('Chapter $c: The Bell\n\n');
      for (var i = 0; i < 120; i++) {
        text.write('The bell rang over the wet roofs, and nobody in the square looked up to see who had pulled the '
            'rope. A lamp went out, and somewhere behind the market a door closed for the $i-th time.\n\n');
      }
    }
    for (var i = 1; i <= 24; i++) {
      await importBook(fileName: 'Bell Tower $i.txt', bytes: Uint8List.fromList(utf8.encode('$text\n\n$i')));
    }
  });

  int pss() => int.parse(File('/proc/self/smaps_rollup').readAsLinesSync().firstWhere((l) => l.startsWith('Pss:')).split(RegExp(r'\s+'))[1]) ~/ 1024;

  /// Runs [step] [n] times, each given [ms] of real frames.
  Future<void> measure(WidgetTester tester, String name, int n, Future<void> Function(int) step, {int ms = 350}) async {
    final frames = <FrameTiming>[];
    void add(List<FrameTiming> t) => frames.addAll(t);
    final before = pss();
    SchedulerBinding.instance.addTimingsCallback(add);
    for (var i = 0; i < n; i++) {
      await step(i);
      await Future<void>.delayed(Duration(milliseconds: ms));
      expect(tester.takeException(), isNull, reason: '$name, switch $i');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    SchedulerBinding.instance.removeTimingsCallback(add);
    int at(Iterable<Duration> d, double p) {
      final s = [for (final x in d) x.inMicroseconds]..sort();
      return s.isEmpty ? 0 : s[((s.length - 1) * p).round()] ~/ 100;
    }

    final build = frames.map((f) => f.buildDuration), raster = frames.map((f) => f.rasterDuration);
    double t(Iterable<Duration> d, double p) => at(d, p) / 10;
    // ignore: avoid_print
    print('SWITCH ${jsonEncode({
      'what': name, 'switches': n, 'frames': frames.length,
      'build_p50': t(build, .5), 'build_p99': t(build, .99), 'build_max': t(build, 1),
      'raster_p50': t(raster, .5), 'raster_p99': t(raster, .99), 'raster_max': t(raster, 1),
      'over_100ms': frames.where((f) => f.buildDuration.inMilliseconds > 100 || f.rasterDuration.inMilliseconds > 100).length,
      'pss_before': before, 'pss_after': pss(),
    })}');
  }

  Future<void> until(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await tester.pump();
    }
    expect(f, findsWidgets);
  }

  testWidgets('app themes over a full library', (tester) async {
    await tester.pumpWidget(BooktaleApp(key: UniqueKey()));
    await until(tester, find.textContaining('Bell Tower'));
    const themes = ['paper', 'mist', 'sage', 'harbor'], modes = ['light', 'dark'];
    Future<void> step(int i) => appLook.set(theme: themes[i % 4], mode: modes[(i ~/ 4) % 2]);
    await measure(tester, 'app theme', 40, step);
    await measure(tester, 'app theme, no pause', 60, step, ms: 40);
    await measure(tester, 'app theme while scrolling', 20, (i) async {
      await tester.fling(find.byType(Scrollable).first, Offset(0, i.isEven ? -400 : 400), 3000, warnIfMissed: false);
      await step(i);
    });
    await appLook.set(theme: 'paper', mode: 'light');
  });

  testWidgets('reader themes, fonts, sizes and modes', (tester) async {
    await tester.pumpWidget(BooktaleApp(key: UniqueKey()));
    await until(tester, find.textContaining('Bell Tower'));
    await tester.tap(find.textContaining('Bell Tower').first);
    await until(tester, find.byType(MarkedParagraph));
    await tester.pump(const Duration(seconds: 1));
    final size = tester.getSize(find.byType(BooktaleApp));
    Future<void> tap(String key) async {
      await until(tester, find.byKey(Key(key)));
      await tester.ensureVisible(find.byKey(Key(key)).first);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.byKey(Key(key)).first, warnIfMissed: false);
      await tester.pump();
    }

    await tester.tapAt(size.center(Offset.zero));
    await tester.pump(const Duration(milliseconds: 500));
    await tap('reader-more');
    await tap('menu-themes');
    await until(tester, find.byKey(const Key('font-menu')));
    final looks = [for (final l in ReaderLook.builtIn) l.id];
    await measure(tester, 'reader theme', looks.length * 4, (i) => tap('theme-${looks[i % looks.length]}'));
    await measure(tester, 'text size', 24, (i) => tap(i % 8 < 4 ? 'text-larger' : 'text-smaller'), ms: 150);
    // Saved and still the picked one after all that.
    final last = looks[(looks.length * 4 - 1) % looks.length];
    expect((await readerSettings()).theme, last);

    await tap('font-menu');
    await tester.pump(const Duration(milliseconds: 600));
    final keys = {
      for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && RegExp(r'^font-(?!menu|search)').hasMatch((w.key! as ValueKey<String>).value)).evaluate())
        (e.widget.key! as ValueKey<String>).value,
    }.toList();
    // ignore: avoid_print
    print('FONTS ${keys.join(', ')}');
    expect(keys.length, greaterThan(1));
    await measure(tester, 'font', keys.length * 4, (i) async {
      if (find.byKey(const Key('font-menu')).evaluate().isNotEmpty) await tap('font-menu');
      await tester.pump(const Duration(milliseconds: 300));
      final f = find.byKey(Key(keys[i % keys.length]));
      if (f.evaluate().isNotEmpty) await tester.tap(f.first, warnIfMissed: false);
    });
    expect(find.byType(MarkedParagraph), findsWidgets);
  });
}
