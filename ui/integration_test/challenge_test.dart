import 'dart:io';

import 'package:booktale/features/browse/browse.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/net.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sites.dart';

/// Verify Site end to end against a live Cloudflare-protected site (spec §9.1 steps 1–3, Figma 5.53, 5.24, 5.25).
/// Kept out of hello_test: it depends on a site still serving a challenge that passes by itself.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-ch')).path);
  });

  testWidgets('Needs a Quick Check → Verify → Rust replays the clearance', (tester) async {
    final url = checkedSites.split(',').first;
    final plain = await fetchProbe(url: url);
    expect(plain, startsWith('CHALLENGE'), reason: 'the site must challenge a plain client for this test');

    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: FailureView(
              error: SourceFailure(problem: SourceProblem.check, url: url, message: 'check'),
              source: 'The Site',
              url: url,
              onRetry: () => retried = true,
            ),
          ),
        ),
      ),
    );
    expect(find.text('The Site Needs a Quick Check'), findsOneWidget);
    await tester.tap(find.text('Verify in Browser'));

    // The sheet passes the check by itself (8–10 s in Phase 0.5); then the toast and the retry.
    for (var i = 0; i < 120 && !retried; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await tester.pump();
    }
    expect(retried, isTrue, reason: 'Verify should solve and retry');
    expect(find.text('The Site is ready'), findsOneWidget);

    // No cookie passed: Rust uses the saved clearance and the WebView's User-Agent.
    expect(await fetchProbe(url: url), startsWith('OK'));
  });
}
