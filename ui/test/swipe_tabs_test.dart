import 'package:booktale/theme/components.dart';
import 'package:booktale/theme/swipe_tabs.dart';
import 'package:flutter/gestures.dart' show DeviceGestureSettings;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late List<String> acts;
  late int tab;
  late ValueNotifier<bool> edge;
  var enabled = true;

  Future<void> show(WidgetTester t, {int second = 40, int count = 2}) async {
    t.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    acts = [];
    tab = 0;
    edge = ValueNotifier(false);
    await t.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (_, set) => Material(
            child: SwipeTabs(
              count: count,
              index: tab,
              enabled: enabled,
              edge: edge,
              onChanged: (i) => set(() => tab = i),
              builder: (at, scroll, still) => ListView(
                controller: scroll,
                clipBehavior: Clip.none,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  still(const SizedBox(height: 60, child: Text('Title'))),
                  still(Segments(labels: ['One', 'Two', 'Three'].sublist(0, count), index: tab, onChanged: (i) => set(() => tab = i))),
                  SizedBox(height: 60, child: Text('blank $at')),
                  for (var i = 0; i < (at == 0 ? 40 : second); i++)
                    Swipe(
                      id: '$at-$i',
                      start: SwipeAction('S', 'tick', () => acts.add('start')),
                      end: SwipeAction('E', 'tick', () => acts.add('end')),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => acts.add('tap'),
                        child: SizedBox(height: 50, width: double.infinity, child: Text('row $at-$i')),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('blank space: the page follows the finger, the title stays, and back again', (t) async {
    await show(t);
    final title = t.getTopLeft(find.text('Title'));
    final g = await t.startGesture(const Offset(200, 130));
    await g.moveBy(const Offset(-30, 0));
    await g.moveBy(const Offset(-100, 0));
    await t.pump();
    final one = t.getTopLeft(find.text('blank 0')).dx, two = t.getTopLeft(find.text('blank 1')).dx;
    expect(one, lessThan(-60));
    expect(two - one, 400);
    expect(t.getTopLeft(find.text('Title').first), title);
    await g.moveBy(const Offset(-100, 0));
    await g.up();
    await t.pumpAndSettle();
    expect(tab, 1);
    expect(find.text('blank 0'), findsNothing);
    expect(t.getTopLeft(find.text('blank 1')).dx, 16);
    await t.flingFrom(const Offset(200, 130), const Offset(150, 0), 1000);
    await t.pumpAndSettle();
    expect(tab, 0);
    // Not far enough, and the side with no page.
    await t.timedDragFrom(const Offset(200, 130), const Offset(-80, 0), const Duration(seconds: 1));
    await t.pumpAndSettle();
    await t.flingFrom(const Offset(100, 130), const Offset(200, 0), 1000);
    await t.pumpAndSettle();
    expect(tab, 0);
    expect(t.getTopLeft(find.text('blank 0')).dx, 16);
  });

  testWidgets('a row keeps its swipe; the edge moves the page, and taps still reach the row', (t) async {
    await show(t);
    await t.timedDragFrom(const Offset(300, 300), const Offset(-250, 0), const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect((tab, acts.join()), (0, 'end'));
    await t.tapAt(const Offset(200, 300));
    await t.pumpAndSettle();
    expect(acts, ['end', 'tap']);
    acts.removeLast();
    await t.tapAt(const Offset(378, 300));
    await t.pumpAndSettle();
    expect(acts, ['end', 'tap']);
    await t.timedDragFrom(const Offset(378, 300), const Offset(-250, 0), const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect((tab, acts.length), (1, 2));
    await t.timedDragFrom(const Offset(20, 300), const Offset(250, 0), const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect((tab, acts.length), (0, 2));
  });

  testWidgets('scrolled far, a short page opens at its top', (t) async {
    await show(t, second: 2);
    await t.dragFrom(const Offset(200, 600), const Offset(0, -500));
    await t.pumpAndSettle();
    expect(edge.value, isTrue);
    await t.timedDragFrom(const Offset(390, 300), const Offset(-250, 0), const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect((tab, edge.value), (1, false));
    expect(t.getTopLeft(find.text('Title')), const Offset(16, 0));
  });

  testWidgets('a tap changes the page; turned off, a swipe does not', (t) async {
    await show(t);
    await t.tap(find.text('Two'));
    await t.pumpAndSettle();
    expect(find.text('blank 1'), findsOneWidget);
    enabled = false;
    addTearDown(() => enabled = true);
    await show(t);
    await t.flingFrom(const Offset(200, 130), const Offset(-200, 0), 1000);
    await t.pumpAndSettle();
    expect(tab, 0);
  });

  testWidgets('three tabs: the middle one goes both ways, even in one drag', (t) async {
    await show(t, count: 3);
    await t.flingFrom(const Offset(200, 130), const Offset(-150, 0), 1000);
    await t.pumpAndSettle();
    expect(tab, 1);
    final g = await t.startGesture(const Offset(200, 130));
    await g.moveBy(const Offset(-30, 0));
    await g.moveBy(const Offset(-100, 0));
    await t.pump();
    expect(find.text('blank 2'), findsOneWidget);
    await g.moveBy(const Offset(200, 0));
    await t.pump();
    expect(find.text('blank 2'), findsNothing);
    expect(t.getTopLeft(find.text('blank 1')).dx - t.getTopLeft(find.text('blank 0')).dx, 400);
    await g.moveBy(const Offset(-230, 0));
    await g.moveBy(const Offset(-100, 0));
    await g.up();
    await t.pumpAndSettle();
    expect(tab, 2);
    await t.flingFrom(const Offset(200, 130), const Offset(-150, 0), 1000); // nothing further
    await t.pumpAndSettle();
    expect(tab, 2);
    for (final to in [1, 0]) {
      await t.timedDragFrom(const Offset(20, 300), const Offset(250, 0), const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect((tab, acts.length), (to, 0));
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('a page with no list, such as an empty tab, swipes both ways', (t) async {
    var at = 1;
    await t.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (_, set) => SwipeTabs(
            count: 3,
            index: at,
            stillFor: () => 0,
            onChanged: (i) => set(() => at = i),
            builder: (tab, scroll, _) =>
                tab == 1 ? const Text('Empty') : ListView(controller: scroll, children: [Text('list $tab')]),
          ),
        ),
      ),
    );
    await t.flingFrom(const Offset(400, 300), const Offset(-200, 0), 1000);
    await t.pumpAndSettle();
    expect((at, find.text('list 2').evaluate().length), (2, 1));
    await t.flingFrom(const Offset(400, 300), const Offset(200, 0), 1000);
    await t.pumpAndSettle();
    expect((at, find.text('Empty').evaluate().length), (1, 1));
    await t.flingFrom(const Offset(400, 300), const Offset(200, 0), 1000);
    await t.pumpAndSettle();
    expect((at, find.text('list 0').evaluate().length), (0, 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('a row that only swipes left: right moves the page, left stays the row\'s', (t) async {
    var at = 1, gone = false;
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 8)), // Android's
          child: child!,
        ),
        home: StatefulBuilder(
          builder: (_, set) => SwipeTabs(
            index: at,
            stillFor: () => 0,
            bleed: 20,
            onChanged: (i) => set(() => at = i),
            builder: (tab, scroll, _) => ListView(
              controller: scroll,
              children: [
                if (tab == 1 && !gone)
                  Dismissible(
                    key: const Key('row'),
                    direction: DismissDirection.endToStart,
                    onDismissed: (_) => set(() => gone = true),
                    child: const SwipeBack(child: SizedBox(height: 80, child: Text('row'))),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    // In small steps, as a finger: whichever starts first has it.
    final g = await t.startGesture(const Offset(300, 40));
    for (var i = 0; i < 100; i++) {
      await g.moveBy(const Offset(5, 0), timeStamp: Duration(milliseconds: 4 * i));
    }
    await g.up(timeStamp: const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect((at, gone), (0, false));
    await t.flingFrom(const Offset(400, 300), const Offset(-250, 0), 1000);
    await t.pumpAndSettle();
    expect(at, 1);
    await t.flingFrom(const Offset(600, 40), const Offset(-450, 0), 1500);
    await t.pumpAndSettle();
    expect((at, gone), (1, true));
  });
}
