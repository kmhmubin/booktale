import 'package:booktale/features/more/settings_parts.dart';
import 'package:booktale/features/reader/appearance.dart';
import 'package:booktale/features/reader/dial.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const settings = ReaderSettings(
  theme: 'paper',
  font: 'Newsreader',
  textScale: 1,
  lineSpacing: 1.6,
  margins: 24,
  paragraphSpacing: 16,
  letterSpacing: 0,
  wordSpacing: 0,
  justify: false,
  bold: false,
  nightInDarkMode: true,
  paged: false,
  pageTurn: 'slide',
  tapEdges: false,
  volumeKeys: false,
  keepScreenOn: false,
  orientation: 'auto',
  showProgress: true,
  hideStatusBar: false,
  hideBloat: false,
  warmth: 0,
);

Widget host(Widget child, {bool still = false}) => MediaQuery(
  data: MediaQueryData(disableAnimations: still),
  child: Directionality(
    textDirection: TextDirection.ltr,
    child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 400, child: child)),
  ),
);

void main() {
  testWidgets('A slider: the usual value in the middle, steps, a hold near the middle, saved once on lifting', (t) async {
    var s = settings;
    final shown = <double>[], saved = <double>[];
    final line = spacingDials.firstWhere((d) => d.id == 'line');
    await t.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, set) => Dial(
            line,
            settings: s,
            onChanged: shown.add,
            onDone: (v) {
              saved.add(v);
              set(() => s = line.set(s, v));
            },
          ),
        ),
      ),
    );
    await t.tapAt(const Offset(300, 25)); // halfway up the upper half
    await t.pumpAndSettle();
    expect(s.lineSpacing, 1.9);
    await t.tapAt(const Offset(205, 25)); // near enough to the middle
    await t.pumpAndSettle();
    expect(s.lineSpacing, 1.6);
    saved.clear();
    shown.clear();
    final g = await t.startGesture(const Offset(200, 25));
    await g.moveBy(const Offset(-60, 0));
    await g.moveBy(const Offset(-60, 0));
    await g.moveBy(const Offset(-140, 0));
    await t.pump();
    expect(shown.length, greaterThan(1), reason: 'shown while the finger moves');
    expect(saved, isEmpty);
    expect(find.text('1.2'), findsOneWidget);
    await g.up();
    await t.pumpAndSettle();
    expect(saved, [1.2]);
  });

  testWidgets('A slider answers screen readers', (t) async {
    final handle = t.ensureSemantics();
    var s = settings;
    await t.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, set) => Dial(
            textSizeDial,
            settings: s,
            onChanged: (_) {},
            onDone: (v) => set(() => s = textSizeDial.set(s, v)),
          ),
        ),
      ),
    );
    final node = t.getSemantics(find.byType(Dial));
    expect(node.label, 'Text Size');
    expect(node.value, '100%');
    t.semantics.increase(find.semantics.byLabel('Text Size'));
    await t.pumpAndSettle();
    expect(s.textScale, 1.05);
    handle.dispose();
  });

  testWidgets('Rows slide open, are gone when shut, and appear at once with Reduce Motion', (t) async {
    Widget rows(bool open, {bool still = false}) =>
        host(SlideOpen(open: open, children: const [SizedBox(height: 50, child: Text('row'))]), still: still);
    await t.pumpWidget(rows(false));
    expect(find.text('row'), findsNothing);
    await t.pumpWidget(rows(true));
    await t.pump();
    await t.pump(Motion.drop ~/ 2);
    final half = t.getSize(find.byType(SlideOpen)).height;
    expect(half, inExclusiveRange(0, 50));
    await t.pumpAndSettle();
    expect(t.getSize(find.byType(SlideOpen)).height, greaterThanOrEqualTo(50));
    await t.pumpWidget(rows(false));
    await t.pumpAndSettle();
    expect(find.text('row'), findsNothing);
    await t.pumpWidget(rows(true, still: true));
    expect(t.getSize(find.byType(SlideOpen)).height, greaterThanOrEqualTo(50));
  });

  test('The page uses the numbers as they are', () {
    final s = settings.copy(lineSpacing: 2, margins: 40, paragraphSpacing: 30, letterSpacing: 4, wordSpacing: 10);
    final t = readerText(s, ReaderLook.of(s, Brightness.light));
    final size = t.body.fontSize!;
    expect((t.body.height, t.side, t.gap), (2.0, 40.0, 30.0));
    expect(t.body.letterSpacing, closeTo(size * 0.04, 1e-9));
    expect(t.body.wordSpacing, closeTo(size * 0.1, 1e-9));
    final r = resetText(s);
    expect((r.lineSpacing, r.margins, r.paragraphSpacing, r.letterSpacing, r.wordSpacing), (1.6, 24.0, 16.0, 0.0, 0.0));
  });

  test('A theme picked in dark mode is the theme shown', () {
    expect(pickTheme(settings, 'sepia', Brightness.dark).nightInDarkMode, isFalse);
    expect(pickTheme(settings, 'night', Brightness.dark).nightInDarkMode, isTrue);
    expect(pickTheme(settings, 'sepia', Brightness.light).nightInDarkMode, isTrue);
  });
}
