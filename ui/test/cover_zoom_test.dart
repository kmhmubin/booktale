import 'package:booktale/theme/cover_zoom.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _from = Rect.fromLTWH(250, 500, 100, 150);

void main() {
  late BuildContext home;

  Future<void> show(WidgetTester t, {bool calm = false, String book = 'A'}) async {
    t.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Widget cover(String k, Rect r) => Positioned.fromRect(
      rect: r,
      child: ZoomCover(key: Key(k), title: 'A', radius: 6, child: const ColoredBox(color: Color(0xFFAA0000))),
    );
    await t.pumpWidget(
      MaterialApp(
        theme: Paper.theme(),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: calm), child: child!),
        home: Builder(
          builder: (c) {
            home = c;
            return Stack(children: [cover('near', _from), cover('far', const Rect.fromLTWH(10, 10, 100, 150))]);
          },
        ),
      ),
    );
    await t.tapAt(_from.center);
    Navigator.of(home).push(
      ZoomRoute<void>(
        book: book,
        builder: (_) => const Material(child: Text('page')),
      ),
    );
    await t.pump();
  }

  // The card the page shows in.
  Rect card(WidgetTester t) {
    final f = find.descendant(of: find.byType(CoverZoom), matching: find.byType(ClipRRect)).first;
    final box = t.renderObject<RenderBox>(f);
    return t.widget<ClipRRect>(f).clipper!.getClip(box.size).outerRect;
  }

  testWidgets('grows out of the tapped cover, edges only outwards, and goes back into it', (t) async {
    await show(t);
    await t.pump(const Duration(milliseconds: 16));
    var last = card(t);
    expect((last.center - _from.center).distance, lessThan(20)); // the tapped one, not the other of that title
    while (last != const Rect.fromLTWH(0, 0, 400, 800)) {
      await t.pump(const Duration(milliseconds: 16));
      final now = card(t);
      expect(now.expandToInclude(last), now);
      last = now;
    }
    await t.pumpAndSettle();

    Navigator.of(home).pop();
    await t.pump();
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    final end = card(t);
    expect((end.topLeft - _from.topLeft).distance + (end.bottomRight - _from.bottomRight).distance, lessThan(8));
    await t.pumpAndSettle();
    expect(find.text('page'), findsNothing);
  });

  testWidgets('from its held menu it grows on from the lifted cover, and closes into its place', (t) async {
    await show(t, book: 'B');
    await t.pumpAndSettle();
    Navigator.of(home).pop();
    await t.pumpAndSettle();
    const held = Rect.fromLTWH(116, 60, 168, 252);
    Navigator.of(home).push(
      PageRouteBuilder<void>(
        opaque: false,
        pageBuilder: (_, _, _) => Stack(
          children: [
            Positioned.fromRect(rect: held, child: const ZoomCover(title: 'A', radius: 14, child: SizedBox.expand())),
          ],
        ),
      ),
    );
    await t.pumpAndSettle();
    Navigator.of(home).pop();
    Navigator.of(home).push(ZoomRoute<void>(book: 'A', builder: (_) => const Material(child: Text('page'))));
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    expect((card(t).center - held.center).distance, lessThan(20));
    await t.pumpAndSettle();
    Navigator.of(home).pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 650));
    expect((card(t).center - _from.center).distance, lessThan(20));
    await t.pumpAndSettle();
  });

  testWidgets('the page under is a picture only while the card moves', (t) async {
    bool still() => t
        .widget<SnapshotWidget>(
          find.ancestor(of: find.byKey(const Key('near'), skipOffstage: false), matching: find.byType(SnapshotWidget)).first,
        )
        .controller
        .allowSnapshotting;
    await show(t);
    await t.pump(const Duration(milliseconds: 100));
    expect(still(), isTrue);
    await t.pumpAndSettle();
    expect(find.text('page'), findsOneWidget);
    Navigator.of(home).pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(still(), isTrue);
    await t.pumpAndSettle();
    expect(still(), isFalse);

    await show(t);
    await t.pump(const Duration(milliseconds: 100));
    await t.pumpWidget(const SizedBox()); // the whole app taken away midway
    expect(t.takeException(), isNull);
  });

  testWidgets('turned back halfway', (t) async {
    await show(t);
    await t.pump(const Duration(milliseconds: 200));
    Navigator.of(home).pop();
    await t.pumpAndSettle();
    expect(find.text('page'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('a finger swiping back folds the card along with it, and letting go early opens it again', (t) async {
    await show(t);
    await t.pumpAndSettle();
    const full = Rect.fromLTWH(0, 0, 400, 800);
    final g = await t.startGesture(const Offset(4, 400));
    var last = full;
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(25, 0));
      await t.pump(const Duration(milliseconds: 16));
      final now = card(t);
      expect(last.expandToInclude(now), last);
      expect((last.width - now.width).abs(), lessThan(40)); // no jump
      last = now;
    }
    expect(last.width, lessThan(370));
    await t.pump(const Duration(milliseconds: 300)); // held still: no fling
    await g.up();
    await t.pumpAndSettle();
    expect(find.text('page'), findsOneWidget);
    expect(card(t), full);
  });

  testWidgets('no cover of that book, or Reduce Motion: no flight', (t) async {
    await show(t, book: 'B');
    expect(find.byType(CoverZoom), findsNothing);
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await show(t, calm: true);
    expect(find.byType(CoverZoom), findsNothing);
    await t.pumpAndSettle();
    expect(find.text('page'), findsOneWidget);
  });
}
