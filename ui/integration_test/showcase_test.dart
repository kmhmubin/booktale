import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/browse/browse.dart' show InLibraryBadge;
import 'package:booktale/features/shell.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/components.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/look.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Manual look check: every theme, light and dark, and E-ink, held on screen for a host screencap after each
/// "SHOT name" line. Temp library; nothing of the user's is touched.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('showcase', (tester) async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-show')).path);
    appLook.load();
    for (var i = 0; i < 14; i++) {
      await importBook(fileName: 'Shelf Book $i.txt', bytes: utf8.encode('Chapter 1\n\nA short line $i.'));
    }

    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      debugPrint('SHOT $name');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    }

    Widget app(Widget home) => MaterialApp(
      key: UniqueKey(),
      theme: Paper.theme(),
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(data: appLook.media(MediaQuery.of(context)), child: child!),
      home: home,
    );

    Widget swatch() => Scaffold(
      backgroundColor: Paper.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text('${appLook.theme} ${appLook.mode}${Paper.eink ? ' e-ink' : ''}', style: Txt.headline),
            const SizedBox(height: 16),
            Row(
              children: [
                for (final c in [const Color(0xFF3A4A6B), const Color(0xFFE9E2D0), const Color(0xFF7A5A2E)])
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Stack(
                      children: [
                        Container(width: 90, height: 130, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(6))),
                        const Positioned(top: 6, right: 6, child: InLibraryBadge()),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ShelfChip(label: 'All', selected: true, onTap: () {}),
                ShelfChip(label: 'Reading', selected: false, onTap: () {}),
                // The novel page's range pill and the select tick: on-accent text (H3).
                Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(color: Paper.accent, borderRadius: BorderRadius.circular(18)),
                  child: Center(widthFactor: 1, child: Text('Chapters 1–20', style: Txt.body.copyWith(color: Paper.onInverse))),
                ),
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                  child: Icon(Icons.check, size: 18, color: Paper.onInverse),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                PillButton(label: 'Read', onTap: () {}),
                const SizedBox(width: 12),
                TintButton(label: 'Add', icon: 'plus', onTap: () {}),
              ],
            ),
            const SizedBox(height: 16),
            Text('Accent text on the page', style: Txt.body.copyWith(color: Paper.accent)),
            const SizedBox(height: 8),
            Container(
              color: Paper.accentTint,
              padding: const EdgeInsets.all(8),
              child: Text('Accent text on the tint', style: Txt.body.copyWith(color: Paper.accent)),
            ),
            const SizedBox(height: 16),
            Group(children: [MenuRow(label: 'Downloads', onTap: () {}), MenuRow(label: 'Notes & Highlights', onTap: () {})]),
          ],
        ),
      ),
    );

    final looks = [
      for (final e in Tokens.themes.entries)
        for (final mode in e.key == 'nightink' ? ['dark'] : ['light', 'dark']) (e.key, mode, false),
      ('paper', 'light', true),
    ];
    for (final (theme, mode, eink) in looks) {
      appLook
        ..theme = theme
        ..mode = mode;
      appLook.setEink(eink);
      final name = '$theme-$mode${eink ? '-eink' : ''}';
      await tester.pumpWidget(app(swatch()));
      await shot('$name-swatch');
      await tester.pumpWidget(app(const HomeShell()));
      await tester.pumpAndSettle();
      await tester.drag(find.text('Shelf Book 0').first, const Offset(0, -500));
      await shot('$name-library');
    }
    appLook.setEink(false);
    debugPrint('SHOWCASE DONE');
  });
}
