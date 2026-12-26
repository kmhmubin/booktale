import 'dart:async';

import 'package:booktale/theme/loading_cat.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the cat runs, and holds still with Reduce Motion', (tester) async {
    for (final still in [false, true]) {
      await tester.pumpWidget(
        MediaQuery(
          key: UniqueKey(),
          data: MediaQueryData(disableAnimations: still),
          child: const Directionality(textDirection: TextDirection.ltr, child: Center(child: LoadingCat())),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(SchedulerBinding.instance.transientCallbackCount > 0, !still);
    }
  });

  testWidgets('pull to refresh: the cat follows the pull, stays while working, then leaves', (tester) async {
    final work = Completer<void>();
    var runs = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CatRefresh(
          enabled: true,
          top: 20,
          onRefresh: () {
            runs++;
            return work.future;
          },
          child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: const [SizedBox(height: 50)]),
        ),
      ),
    );
    final cat = find.byKey(const Key('refresh-cat'));
    expect(cat, findsNothing);

    // A short pull shows it and lets go without refreshing.
    var g = await tester.startGesture(const Offset(200, 100));
    await g.moveBy(const Offset(0, 30));
    await g.moveBy(const Offset(0, 30));
    await tester.pump();
    final part = tester.getTopLeft(cat).dy;
    await g.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect((runs, cat.evaluate().length), (0, 0));

    g = await tester.startGesture(const Offset(200, 100));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(0, 30));
    }
    await tester.pump();
    expect(tester.getTopLeft(cat).dy, greaterThan(part));
    await g.up();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect((runs, tester.getTopLeft(cat).dy), (1, 20.0));

    work.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(cat, findsNothing);
  });
}
