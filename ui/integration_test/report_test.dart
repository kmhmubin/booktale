import 'dart:io';

import 'package:booktale/features/more/booktale_folder.dart' show logLine;
import 'package:booktale/features/more/settings_extras.dart' show reportUrl, showReportProblem;
import 'package:booktale/src/rust/api/folder.dart' show recentLog;
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Report a Problem (Figma 7.69) with Include App Logs: recent logs go into the issue, folded away, without file
/// names or full links, and short enough for GitHub's link limit.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-report')).path);
  });

  testWidgets('Report a Problem attaches app logs', (tester) async {
    logLine("Local: My Secret Diary.epub isn't a readable EPUB or TXT");
    logLine('Error: ClientException: failed https://site.example/novel/some-private-title/chapter-9');
    for (var i = 0; i < 400; i++) {
      logLine('Error: filler line $i ${'x' * 40}');
    }
    logLine('Booktale started LAST');
    final log = await recentLog(maxLines: 1000);
    expect(log, contains('My Secret Diary.epub'), reason: 'the log on the device keeps the name');

    final body = reportUrl('It crashed', '0.1 (12)', log).queryParameters['body']!;
    final url = reportUrl('It crashed', '0.1 (12)', log).toString();
    expect(url.length, lessThanOrEqualTo(7500));
    expect(body, startsWith('It crashed\n\n---\nBooktale 0.1 (12) · android'));
    expect(body, contains('<details><summary>App logs</summary>'));
    expect(body, contains('Booktale started LAST'), reason: 'the newest lines stay');
    expect(body, isNot(contains('filler line 0 ')), reason: 'the oldest lines go to fit');
    expect(body, isNot(contains('Secret Diary')));
    expect(body, isNot(contains('some-private-title')));

    // Short logs go in whole, with names and links cleaned.
    final small = reportUrl(
      'x',
      '1',
      "10:00:00 Local: Diary.epub isn't a readable EPUB or TXT\n10:00:01 Error: https://site.example/a/b",
    ).queryParameters['body']!;
    expect(small, contains("Local: a file isn't a readable EPUB or TXT"));
    expect(small, contains('https://site.example/…'));
    // Switch off: only what happened.
    expect(reportUrl('Only this', '1', null).queryParameters['body'], 'Only this');

    // The sheet says what Figma says.
    await tester.pumpWidget(
      MaterialApp(
        theme: Paper.theme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () => showReportProblem(context, '1'), child: const Text('Open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Include App Logs'), findsOneWidget);
    expect(find.text('Helps fix the problem. Logs never include your library or notes.'), findsOneWidget);
    debugPrint('REPORT OK');
  });
}
