import 'dart:convert';
import 'dart:io';

import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/tts.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:integration_test/integration_test.dart';

/// Read-aloud stress suite. Plays real audio on the device (~5 min).
/// Run: mise run tts-stress  (prints one TTSSTRESS line per scenario)
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  const channel = MethodChannel('booktale/tts');

  late String alice;
  late String gora;
  setUpAll(() async {
    final book = (await rootBundle.loadString('assets/spike/alice.txt')).replaceAll('\r\n', '\n');
    alice = book.substring(book.indexOf('CHAPTER I.\n'), book.indexOf('CHAPTER IV.\n'));
    gora = (await rootBundle.loadString('assets/spike/gora.txt')).substring(0, 3000);
  });

  Future<void> wait(WidgetTester t, int ms) => t.runAsync(() => Future.delayed(Duration(milliseconds: ms)));

  void scenario(
    String name,
    String Function() text, {
    int seconds = 20,
    Future<void> Function(WidgetTester t)? during,
  }) {
    // Run one scenario: mise run tts-stress -- --dart-define=SCENARIO=<name>
    const only = String.fromEnvironment('SCENARIO');
    if (only.isNotEmpty && only != name) return;
    testWidgets(name, (t) async {
      ttsLoad(text: text());
      await channel.invokeMethod('start');
      await wait(t, 1500); // let the service come up
      await channel.invokeMethod('speed', 1.0); // speed persists across runs; start each scenario at 1x
      await during?.call(t);
      await wait(t, seconds * 1000);
      final p = ttsProgress();
      // No service means it finished the text and stopped itself; that is only OK at the end.
      final stats = Map<String, dynamic>.from(
        await channel.invokeMethod('stats') ?? {'completed': p.playing == p.total - 1, 'errors': <String>[]},
      );
      stats['rust_playing'] = p.playing;
      stats['rust_total'] = p.total;
      // ignore: avoid_print
      print('TTSSTRESS ${jsonEncode({'scenario': name, ...stats})}');
      expect(stats['errors'], isEmpty);
      expect(stats['completed'] ?? true, isTrue);
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  Future<void> repeat(WidgetTester t, int times, int everyMs, Future<void> Function(int i) f) async {
    for (var i = 0; i < times; i++) {
      await f(i);
      await wait(t, everyMs);
    }
  }

  scenario('speed_1.0', () => alice, seconds: 25);
  for (final speed in [0.5, 2.0, 3.0]) {
    scenario('speed_$speed', () => alice, seconds: 30, during: (t) => channel.invokeMethod('speed', speed));
  }
  scenario(
    'speed_change_spam',
    () => alice,
    seconds: 10,
    during: (t) {
      const speeds = [0.5, 3.0, 1.0, 2.5, 0.8, 2.0];
      return repeat(t, 24, 300, (i) => channel.invokeMethod('speed', speeds[i % speeds.length]));
    },
  );
  scenario(
    'skip_spam',
    () => alice,
    seconds: 10,
    during: (t) => repeat(t, 25, 100, (_) => channel.invokeMethod('next')),
  );
  scenario(
    'pause_spam',
    () => alice,
    seconds: 8,
    during: (t) {
      return repeat(t, 30, 150, (i) => channel.invokeMethod(i.isEven ? 'pause' : 'play'));
    },
  );
  scenario(
    'restart_race',
    () => alice,
    seconds: 10,
    during: (t) {
      return repeat(t, 5, 300, (_) async {
        ttsLoad(text: alice);
        await channel.invokeMethod('start');
      });
    },
  );
  scenario('long_sentence_6000_chars', () => 'Short start. ${'word ' * 1200}end. After the long one.');
  scenario('tiny_sentences', () => 'Oh! ' * 200, seconds: 20);
  scenario('bengali_text', () => gora, seconds: 10);
  scenario(
    'mixed_bengali_english',
    () => 'Hello there. আমি বাংলায় কথা বলি। Back to English now. আবার বাংলা।',
    seconds: 12,
  );

  // Online voice with a key the service refuses: the first sentence falls back to the device voice, the cloud
  // rests 60 s (one error per request already under way, three for Gemini), and reading never stops. Run: mise run tts-stress -- --dart-define=SCENARIO=cloud_fallback
  const only = String.fromEnvironment('SCENARIO');
  if (only.isEmpty || only == 'cloud_fallback') {
    testWidgets('cloud_fallback', (t) async {
      await t.runAsync(() async {
        await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-cloud')).path);
        await setAppPref(key: 'ai.providers', value: jsonEncode({'gemini': 'not-a-real-key'}));
      });
      ttsLoad(text: alice);
      await channel.invokeMethod('start');
      await channel.invokeMethod('voice', 'gemini:Kore');
      await wait(t, 25000); // the voice applies from the next sentence synthesized
      final stats = Map<String, dynamic>.from(await channel.invokeMethod('stats'));
      final p = ttsProgress();
      // ignore: avoid_print
      print('TTSSTRESS ${jsonEncode({'scenario': 'cloud_fallback', 'rust_playing': p.playing, ...stats})}');
      await channel.invokeMethod('voice', '');
      await channel.invokeMethod('pause');
      final errors = (stats['errors'] as List).cast<String>();
      expect(errors.length, inInclusiveRange(1, 3));
      expect(errors, everyElement(startsWith('cloud: the key was refused')));
      expect(p.playing ?? 0, greaterThanOrEqualTo(2)); // Alice opens with long sentences: ~3 in 25 s
      expect(stats['underruns'], 0);
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  // Kokoro on the phone (model already in files/tts_models): how fast it makes speech, and whether playback keeps up.
  // Run: --dart-define=SCENARIO=kokoro
  if (only == 'kokoro') {
    testWidgets('kokoro', (t) async {
      await t.runAsync(() async {
        await libraryOpen(dataDir: (await getApplicationSupportDirectory()).path);
      });
      // --dart-define=KOKORO_PUSH=1: wait for the model to be pushed over adb instead of downloading it.
      for (var i = 0; const bool.fromEnvironment('KOKORO_PUSH') && i < 120 && ttsLocalSize(model: 'kokoro') == BigInt.zero; i++) {
        await wait(t, 2000);
      }
      await wait(t, 3000); // let the copy finish
      if (ttsLocalSize(model: 'kokoro') == BigInt.zero) {
        final sw = Stopwatch()..start();
        await t.runAsync(() => ttsLocalInstall(model: 'kokoro')); // the real download: 103 MB, checked, unpacked
        // ignore: avoid_print
        print('TTSSTRESS kokoro install ${sw.elapsed.inSeconds} s, ${ttsLocalSize(model: 'kokoro')} bytes');
      }
      expect(ttsLocalSize(model: 'kokoro'), greaterThan(BigInt.from(100000000)));
      ttsLoad(text: alice);
      await channel.invokeMethod('start');
      await channel.invokeMethod('voice', 'kokoro:1');
      await wait(t, 60000);
      final stats = Map<String, dynamic>.from(await channel.invokeMethod('stats'));
      final p = ttsProgress();
      // ignore: avoid_print
      print('TTSSTRESS ${jsonEncode({'scenario': 'kokoro', 'rust_playing': p.playing, ...stats})}');
      await channel.invokeMethod('voice', '');
      await channel.invokeMethod('pause');
    }, timeout: const Timeout(Duration(minutes: 6)));
  }

  // A Google network voice; the host turns Wi-Fi off ~20 s in (adb shell svc wifi disable): that sentence is redone in
  // the on-device twin and reading carries on. Run: --dart-define=SCENARIO=network_voice
  if (only == 'network_voice') {
    testWidgets('network_voice', (t) async {
      await t.runAsync(() async {
        await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-net')).path);
      });
      final voices = (await channel.invokeListMethod<Map<Object?, Object?>>('voices'))!;
      final net = voices.firstWhere((v) => v['network'] == true && '${v['lang']}'.startsWith('en-US'))['name'] as String;
      ttsLoad(text: alice);
      await channel.invokeMethod('start');
      await channel.invokeMethod('voice', net);
      await wait(t, 70000);
      final stats = Map<String, dynamic>.from(await channel.invokeMethod('stats'));
      final p = ttsProgress();
      // ignore: avoid_print
      print('TTSSTRESS ${jsonEncode({'scenario': 'network_voice', 'voice': net, 'rust_playing': p.playing, ...stats})}');
      await channel.invokeMethod('voice', '');
      await channel.invokeMethod('pause');
      expect(stats['playing'], true);
      expect(p.playing ?? 0, greaterThanOrEqualTo(4));
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
