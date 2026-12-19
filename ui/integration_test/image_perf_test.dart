import 'dart:convert';
import 'dart:io';

import 'package:booktale/spike/image_spike.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Image stress suite: cover grids (local, simulated network, real internet), glass bar,
/// hi-res illustrations. Records frame timings, image load latency, blank tiles and memory.
/// Run with `mise run img-perf` (starts the laptop image server + adb reverse).
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const server = 'http://127.0.0.1:8765';
  const mb = 1024 * 1024;

  late List<String> covers; // Open Library cover ids (file names without .jpg)
  late List<String> hires;
  late Directory local;
  late List<String> paragraphs;

  setUpAll(() async {
    Golpo.animate = false; // the screens below settle; Golpo's idle loop never would
    final client = HttpClient();
    Future<List<int>> get(String path) async {
      final res = await (await client.getUrl(Uri.parse('$server$path'))).close();
      return res.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
    }

    final names = (jsonDecode(utf8.decode(await get('/list'))) as List).cast<String>();
    covers = names.where((n) => !n.startsWith('hires_')).map((n) => n.replaceAll('.jpg', '')).toList();
    hires = names.where((n) => n.startsWith('hires_')).toList();
    local = await Directory.systemTemp.createTemp('covers');
    for (final c in covers) {
      await File('${local.path}/$c.jpg').writeAsBytes(await get('/0/$c.jpg'));
    }
    client.close();
    final book = (await rootBundle.loadString('assets/spike/alice.txt')).replaceAll('\r\n', '\n');
    paragraphs = book.split('\n\n').map((p) => p.replaceAll('\n', ' ').trim()).where((p) => p.isNotEmpty).toList();
  });

  int pct(List<int> xs, double p) {
    if (xs.isEmpty) return 0;
    final s = [...xs]..sort();
    return s[((s.length - 1) * p).round()];
  }

  Future<void> scenario(
    String name,
    Widget Function(WidgetTester t) build, {
    int down = 8,
    int up = 3,
    int? cacheMb,
  }) async {
    // Run one scenario: mise run img-perf -- --dart-define=SCENARIO=<name>
    const only = String.fromEnvironment('SCENARIO');
    if (only.isNotEmpty && only != name) return;
    testWidgets(name, (t) async {
      final cache = PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages()
        ..maximumSizeBytes = (cacheMb ?? 100) * mb; // Flutter default is 100 MB
      ImageMetrics.reset();
      final viewport = t.view.physicalSize.height / t.view.devicePixelRatio;
      final rssBefore = ProcessInfo.currentRss;

      await t.pumpWidget(MaterialApp(home: build(t)));
      final first = Stopwatch()..start();
      while (ImageMetrics.visibleBlanks(0, viewport) > 0 && first.elapsedMilliseconds < 15000) {
        await t.pump(const Duration(milliseconds: 50));
      }
      first.stop();

      final scrollable = find.byType(Scrollable).first;
      var blanks = 0;
      await binding.traceAction(() async {
        for (var i = 0; i < down + up; i++) {
          await t.fling(scrollable, Offset(0, i < down ? -1200 : 1200), 5000);
          await t.pumpAndSettle();
          blanks += ImageMetrics.visibleBlanks(0, viewport);
        }
      }, reportKey: name);

      final l = ImageMetrics.latenciesMs;
      binding.reportData!['${name}_meta'] = {
        'first_screen_ms': first.elapsedMilliseconds,
        'blank_tiles_after_flings': blanks,
        'images_loaded': l.length,
        'load_p50_ms': pct(l, 0.5),
        'load_p95_ms': pct(l, 0.95),
        'load_max_ms': pct(l, 1),
        'image_cache_mb': cache.currentSizeBytes ~/ mb,
        'live_images': cache.liveImageCount,
        'rss_delta_mb': (ProcessInfo.currentRss - rssBefore) ~/ mb,
      };
      await t.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  // Decode covers at their on-screen pixel size (3 columns).
  int cellPx(WidgetTester t) => ((t.view.physicalSize.width - 56 * t.view.devicePixelRatio) / 3).round();
  int screenPx(WidgetTester t) => t.view.physicalSize.width.round();
  ImageProvider sized(ImageProvider p, int width) => ResizeImage(p, width: width);
  ImageProvider file(int i) => FileImage(File('${local.path}/${covers[i % covers.length]}.jpg'));
  // ?i= makes every tile a distinct URL, like a library of 1,000 different novels.
  ImageProvider net(int delayMs, int i) => NetworkImage('$server/$delayMs/${covers[i % covers.length]}.jpg?i=$i');

  scenario('grid_local_sized', (t) => CoverGrid(itemCount: 1000, image: (i) => sized(file(i), cellPx(t))));
  scenario('grid_local_fullsize', (t) => CoverGrid(itemCount: 1000, image: file));
  scenario('grid_net150_lazy', (t) => CoverGrid(itemCount: 1000, image: (i) => sized(net(150, i), cellPx(t))));
  scenario(
    'grid_net150_preload',
    (t) => CoverGrid(
      itemCount: 1000,
      cacheExtent: const ScrollCacheExtent.viewport(2),
      image: (i) => sized(net(150, i), cellPx(t)),
    ),
  );
  scenario(
    'grid_net150_preload_cache40mb',
    (t) => CoverGrid(
      itemCount: 1000,
      cacheExtent: const ScrollCacheExtent.viewport(2),
      image: (i) => sized(net(150, i), cellPx(t)),
    ),
    cacheMb: 40,
  );
  scenario(
    'grid_net600_preload',
    (t) => CoverGrid(
      itemCount: 1000,
      cacheExtent: const ScrollCacheExtent.viewport(2),
      image: (i) => sized(net(600, i), cellPx(t)),
    ),
  );
  scenario(
    'grid_internet_openlibrary',
    (t) => CoverGrid(
      itemCount: covers.length,
      cacheExtent: const ScrollCacheExtent.viewport(2),
      image: (i) => sized(NetworkImage('https://covers.openlibrary.org/b/id/${covers[i]}-M.jpg'), cellPx(t)),
    ),
    down: 6,
  );
  scenario(
    'grid_glass_bar_sized',
    (t) => CoverGrid(itemCount: 1000, glassBar: true, image: (i) => sized(file(i), cellPx(t))),
  );
  ImageProvider illustration(int i) => NetworkImage('$server/150/${hires[i % hires.length]}?i=$i');
  scenario(
    'reader_hires_sized',
    (t) => IllustratedReader(
      paragraphs: paragraphs,
      aspectRatio: 2 / 3,
      illustration: (i) => sized(illustration(i), screenPx(t)),
    ),
  );
  scenario(
    'reader_hires_fullsize',
    (t) => IllustratedReader(paragraphs: paragraphs, aspectRatio: 2 / 3, illustration: illustration),
  );
}
