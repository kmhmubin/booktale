import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:booktale/spike/image_spike.dart';
import 'package:booktale/spike/reader_spike.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Abnormal-scroll suite, built as a RELEASE app (no driver, no tracing):
/// frame timings from FrameTiming, memory = real PSS from /proc/self/smaps_rollup.
/// Results are printed as `ABUSE {json}` lines. Run with `mise run scroll-abuse`.
// Test images come from the laptop (tools/imgserver.py over HTTPS via adb reverse) into the app's cache.
const server = 'https://127.0.0.1:8766';
const mb = 1024 * 1024;

/// Copies the test images into the app cache. Trusts the throwaway test cert for 127.0.0.1 only.
Future<List<String>> downloadTestImages() async {
  final client = HttpClient()..badCertificateCallback = (cert, host, port) => host == '127.0.0.1';
  Future<List<int>> get(String path) async {
    final res = await (await client.getUrl(Uri.parse('$server$path'))).close();
    return res.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
  }

  final dir = await Directory('${Directory.systemTemp.path}/test-images').create();
  final names = (jsonDecode(utf8.decode(await get('/list'))) as List).cast<String>();
  for (final n in names) {
    final f = File('${dir.path}/$n');
    if (!f.existsSync()) await f.writeAsBytes(await get('/0/$n'));
  }
  client.close();
  return [for (final n in names) '${dir.path}/$n']..sort();
}

/// Local file that arrives after [delayMs], like a network download. [tile] keeps tiles distinct.
class SlowFileImage extends ImageProvider<SlowFileImage> {
  const SlowFileImage(this.path, this.delayMs, this.tile);

  final String path;
  final int delayMs;
  final int tile;

  @override
  Future<SlowFileImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(SlowFileImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_load(decode));

  Future<ImageInfo> _load(ImageDecoderCallback decode) async {
    await Future<void>.delayed(Duration(milliseconds: delayMs));
    final bytes = await File(path).readAsBytes();
    final codec = await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    return ImageInfo(image: (await codec.getNextFrame()).image);
  }

  @override
  bool operator ==(Object other) => other is SlowFileImage && other.path == path && other.tile == tile;

  @override
  int get hashCode => Object.hash(path, tile);
}

int pssMb() {
  try {
    final line = File('/proc/self/smaps_rollup').readAsLinesSync().firstWhere((l) => l.startsWith('Pss:'));
    return int.parse(line.split(RegExp(r'\s+'))[1]) ~/ 1024;
  } catch (_) {
    return ProcessInfo.currentRss ~/ mb; // fallback: RSS
  }
}

int pct(List<num> xs, double p) {
  if (xs.isEmpty) return 0;
  final s = [...xs]..sort();
  return s[((s.length - 1) * p).round()].round();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late List<String> covers;
  late List<String> hires;
  late List<String> aliceParas;
  setUpAll(() async {
    await RustLib.init();
    final files = await downloadTestImages();
    hires = files.where((p) => p.contains('hires_')).toList();
    covers = files.where((p) => !p.contains('hires_')).toList();
    final book = (await rootBundle.loadString('assets/spike/alice.txt')).replaceAll('\r\n', '\n');
    aliceParas = book.split('\n\n').map((p) => p.replaceAll('\n', ' ').trim()).where((p) => p.isNotEmpty).toList();
  });

  /// Pump frames for [ms] of real time.
  Future<void> run(WidgetTester t, int ms) async {
    final sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < ms) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  ScrollPosition pos(WidgetTester t) => t.state<ScrollableState>(find.byType(Scrollable).first).position;

  final patterns = <String, Future<void> Function(WidgetTester t, Finder f)>{
    'extreme_fast': (t, f) async {
      for (var i = 0; i < 60; i++) {
        await t.fling(f, Offset(0, i < 30 ? -1500 : 1500), 15000);
        await run(t, 100);
      }
      await run(t, 2000);
    },
    'slow_crawl': (t, f) => t.timedDrag(f, const Offset(0, -3000), const Duration(seconds: 30)),
    'zigzag': (t, f) async {
      for (var i = 0; i < 40; i++) {
        await t.fling(f, Offset(0, i.isEven ? -1500 : 1200), 8000);
        await run(t, 150);
      }
      await run(t, 2000);
    },
    'jump_end_and_back': (t, f) async {
      for (var i = 0; i < 5; i++) {
        pos(t).jumpTo(pos(t).maxScrollExtent);
        await run(t, 1000);
        pos(t).jumpTo(0);
        await run(t, 1000);
      }
    },
    // How a real reader jumps (progress scrubber, restore position): by paragraph index.
    'jump_by_index': (t, f) async {
      final reader = t.state<ReaderSpikeState>(find.byType(ReaderSpike));
      for (var i = 0; i < 5; i++) {
        reader.jumpToParagraph(1 << 30); // clamped to the last paragraph
        await run(t, 1000);
        reader.jumpToParagraph(0);
        await run(t, 1000);
      }
    },
    'fling_interrupt': (t, f) async {
      for (var i = 0; i < 30; i++) {
        await t.fling(f, const Offset(0, -1500), 8000);
        await run(t, 100);
        await t.tapAt(t.getCenter(f)); // finger down stops the fling
        await run(t, 100);
      }
    },
    'long_session_2min': (t, f) async {
      final rnd = Random(42);
      final sw = Stopwatch()..start();
      while (sw.elapsed < const Duration(minutes: 2)) {
        final dy = (rnd.nextBool() ? -1 : 1) * (300 + rnd.nextInt(1500)).toDouble();
        await t.fling(f, Offset(0, dy), 2000 + rnd.nextInt(12000).toDouble());
        await run(t, 100 + rnd.nextInt(900));
      }
    },
  };

  void scenario(String name, String pattern, Widget Function(WidgetTester t) build, {int cacheMb = 40}) {
    const only = String.fromEnvironment('SCENARIO');
    if (only.isNotEmpty && !name.contains(only)) return;
    testWidgets(name, (t) async {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages()
        ..maximumSizeBytes = cacheMb * mb;
      ImageMetrics.reset();
      final viewport = t.view.physicalSize.height / t.view.devicePixelRatio;
      await t.pumpWidget(MaterialApp(home: build(t)));
      await run(t, 2500); // load + first screen
      final scrollable = find.byType(Scrollable).first;

      final build_ = <int>[], raster = <int>[];
      void onTimings(List<FrameTiming> ts) {
        for (final f in ts) {
          build_.add(f.buildDuration.inMicroseconds);
          raster.add(f.rasterDuration.inMicroseconds);
        }
      }

      final pss = <int>[], blanks = <int>[];
      final pssStart = pssMb();
      final sampler = Timer.periodic(const Duration(milliseconds: 250), (_) {
        pss.add(pssMb());
        blanks.add(ImageMetrics.visibleBlanks(0, viewport));
      });
      SchedulerBinding.instance.addTimingsCallback(onTimings);
      await patterns[pattern]!(t, scrollable);
      await run(t, 500);
      SchedulerBinding.instance.removeTimingsCallback(onTimings);
      sampler.cancel();

      const budget = 16667; // µs at 60 Hz
      final jank = [for (var i = 0; i < build_.length; i++) if (build_[i] > budget || raster[i] > budget) i].length;
      final cache = PaintingBinding.instance.imageCache;
      // ignore: avoid_print
      print('ABUSE ${jsonEncode({
        'scenario': name,
        'frames': build_.length,
        'janky': jank,
        'janky_pct': build_.isEmpty ? 0 : (100 * jank / build_.length).toStringAsFixed(1),
        'build_p99_ms': pct(build_, 0.99) / 1000,
        'build_worst_ms': pct(build_, 1) / 1000,
        'raster_p99_ms': pct(raster, 0.99) / 1000,
        'raster_worst_ms': pct(raster, 1) / 1000,
        'blank_avg': blanks.isEmpty ? 0 : (blanks.reduce((a, b) => a + b) / blanks.length).toStringAsFixed(1),
        'blank_max': blanks.isEmpty ? 0 : blanks.reduce(max),
        'load_p95_ms': pct(ImageMetrics.latenciesMs, 0.95),
        'pss_start_mb': pssStart,
        'pss_peak_mb': pss.isEmpty ? pssStart : pss.reduce(max),
        'pss_end_mb': pssMb(),
        'image_cache_mb': cache.currentSizeBytes ~/ mb,
      })}');
      await t.pumpWidget(const SizedBox());
      await run(t, 500);
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  int cellPx(WidgetTester t) => ((t.view.physicalSize.width - 56 * t.view.devicePixelRatio) / 3).round();
  CoverGrid grid(WidgetTester t, int delayMs) => CoverGrid(
        itemCount: 1000,
        cacheExtent: const ScrollCacheExtent.viewport(2),
        image: (i) => ResizeImage(SlowFileImage(covers[i % covers.length], delayMs, i), width: cellPx(t)),
      );

  for (final p in patterns.keys.where((p) => p != 'jump_by_index')) {
    scenario('grid_$p', p, (t) => grid(t, 150));
  }
  scenario('grid_extreme_fast_lowram_slownet', 'extreme_fast', (t) => grid(t, 600), cacheMb: 24);
  scenario(
    'grid_internet_extreme_fast',
    'extreme_fast',
    (t) => CoverGrid(
      itemCount: covers.length,
      cacheExtent: const ScrollCacheExtent.viewport(2),
      image: (i) => ResizeImage(
        NetworkImage('https://covers.openlibrary.org/b/id/${covers[i].split('/').last.replaceAll('.jpg', '')}-M.jpg'),
        width: cellPx(t),
      ),
    ),
  );
  for (final p in ['extreme_fast', 'slow_crawl', 'zigzag', 'jump_end_and_back']) {
    scenario(
      'reader_illustrated_$p',
      p,
      (t) => IllustratedReader(
        paragraphs: aliceParas,
        aspectRatio: 2 / 3,
        illustration: (i) => ResizeImage(SlowFileImage(hires[i % hires.length], 150, i), width: t.view.physicalSize.width.round()),
      ),
    );
    scenario('reader_bengali_$p', p, (t) => ReaderSpike(load: repeatedAsset('assets/spike/gora.txt')));
  }
  scenario('reader_bengali_jump_by_index', 'jump_by_index', (t) => ReaderSpike(load: repeatedAsset('assets/spike/gora.txt')));

  tearDownAll(() {
    // ignore: avoid_print
    print('ABUSE_DONE');
  });
}
