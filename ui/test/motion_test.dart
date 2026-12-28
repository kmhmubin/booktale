// What a slow phone showed as sloppy motion, checked frame by frame.
import 'package:booktale/theme/components.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a page that is slow to build still starts its slide from the edge', (t) async {
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(navigatorKey: nav, navigatorObservers: [SettleObserver()], home: const SizedBox()));
    final route = PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 400),
      pageBuilder: (_, _, _) => const Text('page'),
    );
    nav.currentState!.push(route);
    await t.pump(); // built
    await t.pump(const Duration(milliseconds: 200)); // the phone was busy that long
    expect(route.animation!.value, lessThan(0.1));
    await t.pumpAndSettle();
    expect(route.animation!.isCompleted, isTrue);
  });

  testWidgets('a page closed before it started leaves nothing behind', (t) async {
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(navigatorKey: nav, navigatorObservers: [SettleObserver()], home: const SizedBox()));
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('page')));
    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(find.text('page'), findsNothing);
    expect(nav.currentState!.canPop(), isFalse);
  });

  testWidgets('a quick tap shows, then lets go', (t) async {
    await t.pumpWidget(MaterialApp(home: Center(child: Pressable(onTap: () {}, child: const Text('tap')))));
    double scale() => t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    await t.tap(find.text('tap'));
    await t.pump();
    expect(scale(), lessThan(1));
    await t.pump(const Duration(milliseconds: 150));
    expect(scale(), 1);
    await t.pumpAndSettle();
  });

  testWidgets('the piece under a segment slides', (t) async {
    var at = 0;
    await t.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (_, set) => Material(
          child: Segments(labels: const ['One', 'Two'], index: at, onChanged: (i) => set(() => at = i)),
        ),
      ),
    ));
    double x() => t.getCenter(find.descendant(of: find.byType(SlidingDrop), matching: find.byType(DecoratedBox))).dx;
    final from = x();
    await t.tap(find.text('Two'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    final mid = x();
    await t.pumpAndSettle();
    expect(mid, allOf(greaterThan(from), lessThan(x())));
  });
}
