import 'dart:convert';
import 'dart:io';
import 'dart:math' show max, min;

import 'package:booktale/features/browse/browse.dart' show InLibraryBadge;
import 'package:booktale/features/reader/appearance.dart' show showAppearanceSheet;
import 'package:booktale/features/reader/reader_page.dart' show chapterHead;
import 'package:booktale/features/recent/recent_page.dart' show emptySubtitle;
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

/// The UI audit's high findings (H1–H8), one check each.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-audit')).path);
    appLook.load();
  });
  tearDown(() => Paper.t = Tokens.paper);

  Widget app(Widget home) => MaterialApp(
    key: UniqueKey(),
    theme: Paper.theme(),
    builder: (context, child) => MediaQuery(data: appLook.media(MediaQuery.of(context)), child: child!),
    home: home,
  );

  double contrast(Color a, Color b) {
    final (x, y) = (a.computeLuminance(), b.computeLuminance());
    return (max(x, y) + 0.05) / (min(x, y) + 0.05);
  }

  testWidgets('H1 buttons and rows answer the finger', (tester) async {
    await tester.pumpWidget(
      app(
        Scaffold(
          body: Column(
            children: [
              PillButton(key: const Key('pill'), label: 'Read', onTap: () {}),
              OptionRow(key: const Key('row'), label: 'Row', onTap: () {}),
            ],
          ),
        ),
      ),
    );
    double dim() => tester
        .widget<AnimatedOpacity>(find.descendant(of: find.byKey(const Key('pill')), matching: find.byType(AnimatedOpacity)))
        .opacity;
    final held = await tester.startGesture(tester.getCenter(find.byKey(const Key('pill'))));
    await tester.pump(const Duration(milliseconds: 150));
    expect(dim(), lessThan(1), reason: 'held: dimmed');
    expect(
      tester.widget<AnimatedScale>(find.descendant(of: find.byKey(const Key('pill')), matching: find.byType(AnimatedScale))).scale,
      0.97,
      reason: 'held: shrinks',
    );
    await held.up();
    await tester.pumpAndSettle();
    expect(dim(), 1);

    Color? fill() => (tester
            .widget<AnimatedContainer>(
              find.descendant(of: find.byKey(const Key('row')), matching: find.byType(AnimatedContainer)),
            )
            .decoration as BoxDecoration?)
        ?.color;
    final row = await tester.startGesture(tester.getCenter(find.byKey(const Key('row'))));
    await tester.pump(const Duration(milliseconds: 150));
    expect(fill()?.a, greaterThan(0), reason: 'held row: filled');
    await row.up();
    await tester.pumpAndSettle();
    expect(fill()?.a, 0);
    debugPrint('AUDIT H1 OK');
  });

  testWidgets('H2 the title moves into the scroll edge', (tester) async {
    await tester.pumpWidget(
      app(TitlePage(children: [pageTitle('Settings'), for (var i = 0; i < 40; i++) SizedBox(height: 60, child: Text('Row $i'))])),
    );
    double edge() => tester.widget<AnimatedOpacity>(find.byKey(const Key('scroll-edge'), skipOffstage: false)).opacity;
    expect(edge(), 0, reason: 'at the top the large title shows');
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(edge(), 1, reason: 'scrolled: frosted edge');
    expect(tester.widget<Text>(find.byKey(const Key('scroll-edge-title'))).data, 'Settings');
    debugPrint('AUDIT H2 OK');
  });

  testWidgets('H3 text on accent reads in every theme', (tester) async {
    for (final (name, (light, dark)) in Tokens.themes.entries.map((e) => (e.key, e.value))) {
      for (final t in [light, dark]) {
        Paper.t = t;
        expect(contrast(Paper.onInverse, Paper.accent), greaterThanOrEqualTo(4.5), reason: '$name ${t.dark ? 'dark' : 'light'}');
        // Accent text on the page and on the accent tint (M11).
        expect(contrast(Paper.accent, t.bg), greaterThanOrEqualTo(4.5), reason: '$name page');
        expect(contrast(Paper.accent, Color.alphaBlend(Paper.accentTint, t.bg)), greaterThanOrEqualTo(4.5), reason: '$name tint');
      }
    }
    debugPrint('AUDIT H3 OK');
  });

  testWidgets('H4 In Library badge follows the theme', (tester) async {
    Paper.t = Tokens.mistDark;
    await tester.pumpWidget(app(const Scaffold(body: Center(child: InLibraryBadge()))));
    expect(tester.widget<BtIcon>(find.byType(BtIcon)).color, Paper.accent);
    debugPrint('AUDIT H4 OK');
  });

  testWidgets('H5 reader sheets arrive in one frame on E-ink', (tester) async {
    final settings = ValueNotifier(await tester.runAsync(() => readerSettings()) as ReaderSettings);
    final nav = GlobalKey<NavigatorState>();
    Future<bool> oneFrame() async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          navigatorKey: nav,
          theme: Paper.theme(),
          builder: (context, child) => MediaQuery(data: appLook.media(MediaQuery.of(context)), child: child!),
          home: const Scaffold(body: SizedBox()),
        ),
      );
      showAppearanceSheet(nav.currentContext!, settings);
      await tester.pump();
      await tester.pump();
      final route = ModalRoute.of(tester.element(find.byType(BottomSheet)))!;
      final done = route.animation!.isCompleted;
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      return done;
    }

    appLook.setEink(false);
    expect(await oneFrame(), isFalse, reason: 'normally the sheet slides up');
    appLook.setEink(true);
    expect(await oneFrame(), isTrue, reason: 'E-ink: no in-between frames');
    appLook.setEink(false);
    debugPrint('AUDIT H5 OK');
  });

  testWidgets('H6 weight overrides move the variable font', (tester) async {
    double width(TextStyle s) =>
        (TextPainter(text: TextSpan(text: 'Wednesday reading 1234', style: s), textDirection: TextDirection.ltr)..layout())
            .width;
    final base = width(Txt.caption);
    final weightOnly = width(Txt.caption.copyWith(fontWeight: FontWeight.w800));
    final withAxis = width(
      Txt.caption.copyWith(fontWeight: FontWeight.w800, fontVariations: const [FontVariation.weight(800)]),
    );
    debugPrint('AUDIT H6 widths base=$base weightOnly=$weightOnly withAxis=$withAxis');
    // Why every override in the app also sets the axis: the weight alone changes nothing.
    expect(weightOnly, base);
    expect(withAxis, greaterThan(base));
    debugPrint('AUDIT H6 OK');
  });

  testWidgets('H7 Recent tells an empty library from own books', (tester) async {
    expect(emptySubtitle(0), 'Your library is empty');
    expect(emptySubtitle(1), 'Nothing to check');
    debugPrint('AUDIT H7 OK');
  });

  testWidgets('H8 chapter headings say the number once', (tester) async {
    expect(chapterHead(0, 'Chapter 1'), (null, 'Chapter 1'));
    expect(chapterHead(0, 'Chapter 1: Lu Yin'), ('Chapter 1', 'Lu Yin'));
    expect(chapterHead(4, 'Chapter 7 - The Storm'), ('Chapter 7', 'The Storm'));
    expect(chapterHead(2, 'ch. 12 Arrival'), ('Chapter 12', 'Arrival'));
    expect(chapterHead(0, 'Prologue'), ('Chapter 1', 'Prologue'));
    expect(chapterHead(3, 'Chapters of Fire'), ('Chapter 4', 'Chapters of Fire'));
    debugPrint('AUDIT H8 OK');
  });

  testWidgets('Figma 1.2 scrolled Library: chips pinned, tab bar shrinks', (tester) async {
    for (var i = 0; i < 14; i++) {
      await importBook(fileName: 'Shelf Book $i.txt', bytes: utf8.encode('Chapter 1\n\nA short line $i.'));
    }
    await tester.pumpWidget(app(const HomeShell()));
    await tester.pumpAndSettle();
    final edge = find.byKey(const Key('scroll-edge'));
    expect(find.descendant(of: edge, matching: find.text('All')), findsNothing, reason: 'top: chips only in the list');
    await tester.drag(find.text('Shelf Book 0').first, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.descendant(of: edge, matching: find.text('All')), findsOneWidget, reason: 'scrolled: chips pinned');
    expect(find.byKey(const Key('tab-mini')), findsOneWidget);
    expect(find.byKey(const Key('tab-recent')), findsNothing);
    await tester.tap(find.byKey(const Key('tab-mini')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tab-recent')), findsOneWidget, reason: 'tapping the shrunk bar opens it');
    await tester.dragFrom(tester.getCenter(find.byType(HomeShell)), const Offset(0, 800));
    await tester.pumpAndSettle();
    expect(find.descendant(of: edge, matching: find.text('All')), findsNothing);
    debugPrint('AUDIT 1.2 OK');
  });

  testWidgets('Motion: toast rises in and sinks out, popover grows from its button', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: Builder(
            builder: (context) {
              ctx = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    Toast.show(ctx, 'Saved');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final mid = tester.widget<Opacity>(find.ancestor(of: find.text('Saved'), matching: find.byType(Opacity)).first).opacity;
    expect(mid, inExclusiveRange(0, 1), reason: 'toast fades in');
    await tester.pumpAndSettle();
    Toast.hide();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('Saved'), findsOneWidget, reason: 'toast is still leaving');
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsNothing);

    // A ⋯ in the top-right corner: the menu opens down and grows from the button's bottom-right.
    final size = MediaQuery.sizeOf(ctx);
    showPopover<void>(ctx, anchor: Rect.fromLTWH(size.width - 60, 60, 44, 44), items: (_) => [const Text('Item')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final grow = tester.widget<ScaleTransition>(find.ancestor(of: find.text('Item'), matching: find.byType(ScaleTransition)).first);
    final at = grow.alignment;
    expect(at.x, greaterThan(0.5), reason: 'grows from the right');
    expect(at.y, lessThan(-0.5), reason: 'grows from the top');
    await tester.pumpAndSettle();
    debugPrint('AUDIT MOTION OK');
  });
}
