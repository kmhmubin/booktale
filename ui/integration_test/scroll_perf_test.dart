import 'dart:io';

import 'package:booktale/spike/reader_spike.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Reader scroll stress suite: each scenario records frame timings, split time and RSS.
/// Run with `mise run perf` (profile mode on a real device).
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  const mb = 1024 * 1024;
  Future<String> Function() text(String s) => () async => s;
  final gora = repeatedAsset('assets/spike/gora.txt');

  // Worst-case mixed paragraph: scripts, bidi, emoji, numbers, an unbreakable run, a long URL.
  const mixed = 'Chapter 12 — "Hello" বাংলা লেখা مرحبا بالعالم 😀👨‍👩‍👧‍👦🇧🇩 123,456.78 ٣٤٥ ১২৩ '
      'https://example.com/a/very/long/path/that/never/breaks/because/it/has/no/spaces/at/all '
      'Supercalifragilisticexpialidocious_ANDTHENSOMEunbreakableTEXTthatgoesonandonandonandonandon '
      '"quoted (العربية) text" — দুই ভাষা একসাথে — نص عربي مع English في الوسط.';

  Future<void> flings(WidgetTester tester, Finder list, {int down = 6, int up = 3}) async {
    for (var i = 0; i < down; i++) {
      await tester.fling(list, const Offset(0, -1500), 6000);
      await tester.pumpAndSettle();
    }
    for (var i = 0; i < up; i++) {
      await tester.fling(list, const Offset(0, 1500), 6000);
      await tester.pumpAndSettle();
    }
  }

  Future<void> scenario(
    String name,
    ReaderSpike reader, {
    Future<void> Function(WidgetTester tester, Finder list)? action,
  }) async {
    // Run one scenario: mise run perf -- --dart-define=SCENARIO=<name>
    const only = String.fromEnvironment('SCENARIO');
    if (only.isNotEmpty && only != name) return;
    testWidgets(name, (tester) async {
      final rssBefore = ProcessInfo.currentRss;
      final load = Stopwatch()..start();
      await tester.pumpWidget(MaterialApp(home: reader));
      final list = find.byKey(const Key('reader-list'));
      for (var i = 0; i < 1200 && list.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(list, findsOneWidget);
      load.stop();
      final rssLoaded = ProcessInfo.currentRss;

      await binding.traceAction(
        () => (action ?? flings)(tester, list),
        reportKey: name,
      );

      final stats = (tester.widget<Text>(find.byKey(const Key('reader-stats')))).data;
      binding.reportData!['${name}_meta'] = {
        'stats': stats,
        'load_ms': load.elapsedMilliseconds,
        'rss_before_mb': rssBefore ~/ mb,
        'rss_loaded_mb': rssLoaded ~/ mb,
        'rss_after_mb': ProcessInfo.currentRss ~/ mb,
      };
      await tester.pumpWidget(const SizedBox()); // dispose before the next scenario
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  // Hypothesis check: break paragraphs into ~800-char chunks at spaces before Rust splits them.
  Future<String> Function() chunked(Future<String> Function() load) => () async {
        final out = StringBuffer();
        for (final p in (await load()).split('\n\n')) {
          var start = 0;
          while (p.length - start > 800) {
            final cut = p.indexOf(' ', start + 800);
            if (cut < 0) break;
            out..write(p.substring(start, cut))..write('\n\n');
            start = cut + 1;
          }
          out..write(p.substring(start))..write('\n\n');
        }
        return out.toString();
      };

  scenario('bengali_1mb', ReaderSpike(load: gora));
  scenario('english_1mb', ReaderSpike(load: repeatedAsset('assets/spike/alice.txt')));
  scenario(
    'arabic_1mb_rtl',
    ReaderSpike(load: repeatedAsset('assets/spike/kalila.txt'), direction: TextDirection.rtl),
  );
  scenario(
    'one_paragraph_145kb',
    ReaderSpike(load: () async => (await rootBundle.loadString('assets/spike/gora.txt')).replaceAll('\n', ' ')),
  );
  scenario(
    'tiny_paragraphs_50k',
    ReaderSpike(load: text(List.generate(50000, (i) => 'Line $i: short.').join('\n\n'))),
    action: (tester, list) async {
      await flings(tester, list);
      final pos = tester.state<ScrollableState>(find.byType(Scrollable)).position;
      pos.jumpTo(pos.maxScrollExtent);
      await tester.pumpAndSettle();
      await flings(tester, list, down: 0, up: 4);
    },
  );
  scenario('mixed_scripts', ReaderSpike(load: text(List.filled(3000, mixed).join('\n\n'))));
  scenario('bengali_font_38', ReaderSpike(load: gora, fontSize: 38));
  scenario(
    'bengali_jump_90pct',
    ReaderSpike(load: gora),
    action: (tester, list) async {
      final pos = tester.state<ScrollableState>(find.byType(Scrollable)).position;
      pos.jumpTo(pos.maxScrollExtent * 0.9);
      await tester.pumpAndSettle();
      await flings(tester, list, down: 0, up: 6);
    },
  );
  scenario(
    'bengali_10mb',
    ReaderSpike(load: repeatedAsset('assets/spike/gora.txt', targetBytes: 10 * mb)),
  );
  scenario(
    'bengali_sustained_40_flings',
    ReaderSpike(load: gora),
    action: (tester, list) => flings(tester, list, down: 25, up: 15),
  );
  scenario(
    'arabic_chunked_800',
    ReaderSpike(load: chunked(repeatedAsset('assets/spike/kalila.txt')), direction: TextDirection.rtl),
  );
  scenario(
    'bengali_sustained_chunked_800',
    ReaderSpike(load: chunked(gora)),
    action: (tester, list) => flings(tester, list, down: 25, up: 15),
  );
}
