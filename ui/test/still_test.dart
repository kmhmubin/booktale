// Nothing moves where nobody sees it: hidden tabs, covered pages, and the kitten after a while. A phone that keeps
// drawing frames runs warm and empties its battery.
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/liquid.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  bool moving() => SchedulerBinding.instance.transientCallbackCount > 0;

  Future<void> tabs(WidgetTester t, int index) async {
    await t.pumpWidget(
      MaterialApp(
        theme: Paper.theme(),
        home: FadeStack(index: index, children: const [Text('Library'), Center(child: Golpo('Caught Up'))]),
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('a hidden tab stands still and is not read aloud', (t) async {
    final handle = t.ensureSemantics();
    await tabs(t, 1);
    expect(moving(), isTrue, reason: 'seen, the kitten moves');
    expect(find.bySemanticsLabel('Library'), findsNothing);
    await tabs(t, 0);
    expect(moving(), isFalse);
    expect(find.bySemanticsLabel('Library'), findsOneWidget);
    await tabs(t, 1);
    expect(moving(), isTrue, reason: 'back in sight, it goes on');
    handle.dispose();
  });

  testWidgets('a page on top stops the one below', (t) async {
    await t.pumpWidget(MaterialApp(theme: Paper.theme(), home: const Center(child: Golpo('Caught Up'))));
    await t.pump(const Duration(seconds: 1));
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(builder: (_) => const Text('On top')));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(moving(), isFalse);
    nav.pop();
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(moving(), isTrue);
  });

  testWidgets('left alone, the kitten settles; a tap wakes it', (t) async {
    await t.pumpWidget(MaterialApp(theme: Paper.theme(), home: const Center(child: Golpo('Caught Up'))));
    await t.pump();
    await t.pump(const Duration(seconds: 15));
    expect(moving(), isTrue);
    await t.pump(const Duration(seconds: 10));
    await t.pump();
    expect(moving(), isFalse);
    await t.tap(find.byType(Golpo));
    await t.pump();
    expect(moving(), isTrue);
  });
}
