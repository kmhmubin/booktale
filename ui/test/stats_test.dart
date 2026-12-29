import 'dart:io';

import 'package:booktale/features/more/badges.dart';
import 'package:booktale/src/rust/api/stats.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

BadgeItem badge(String id, int have, int need, {bool earned = false, int? day}) =>
    BadgeItem(id: id, progress: have, target: need, earned: earned, day: day);

Widget host(Widget child, {double width = 390, double text = 1}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(size: Size(width, 900), textScaler: TextScaler.linear(text)),
    child: Material(
      child: SingleChildScrollView(child: Center(child: SizedBox(width: width - 32, child: child))),
    ),
  ),
);

void main() {
  group('badges', () {
    test('every badge has its words and its drawing', () {
      expect(badgeCatalog.map((b) => b.id).toSet().length, 30);
      for (final b in badgeCatalog) {
        expect(File('assets/badges/${b.id}.svg').existsSync(), isTrue, reason: b.id);
      }
    });

    test('next badge skips streaks, Comeback, Top Cat, one-step and untouched ones', () {
      final all = [
        badge('month', 29, 30),
        badge('comeback', 59, 60),
        badge('top-cat', 299, 300),
        badge('fresh-start', 0, 1),
        badge('explorer', 0, 25),
        badge('bookworm', 100, 100, earned: true),
        badge('finisher', 3, 10),
        badge('weekender', 5, 8),
      ];
      expect(nextBadge(all)!.id, 'weekender');
      expect(toGo(nextBadge(all)!), '3 more weekends to Weekender');
      expect(nextBadge([badge('month', 29, 30)]), isNull);
    });

    test('minutes read as hours', () {
      expect(toGo(badge('big-appetite', 5950, 6000)), '1 more hour to Big Appetite');
      expect(progressWords(badge('big-appetite', 2300, 6000)), '38 of 100 hours');
      expect(progressWords(badge('top-cat', 2799, 3125)), '46 of 53 hours');
      expect(progressWords(badge('library', 420, 1000)), '420 of 1,000');
      expect(toGo(badge('fat-cat', 1, 1000000)), '999,999 more words to Fat Cat');
    });

    test('the card shows the newest three, then the closest ones', () {
      List<String> ids(List<BadgeItem> all) => [for (final b in showcase(all)) b.id];
      expect(
        ids([
          badge('bookworm', 1, 1, earned: true, day: 5),
          badge('library', 1, 1, earned: true),
          badge('finisher', 1, 1, earned: true, day: 9),
          badge('cat-nap', 1, 1, earned: true, day: 7),
        ]),
        ['finisher', 'cat-nap', 'bookworm'],
      );
      expect(
        ids([badge('explorer', 5, 25), badge('weekender', 5, 8), badge('month', 29, 30), badge('marathon', 1, 1, earned: true, day: 1)]),
        ['marathon', 'weekender', 'explorer'],
      );
    });

    testWidgets('every stamp draws, earned and locked, in light and dark', (t) async {
      t.view.physicalSize = const Size(800, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (final theme in [Tokens.paper, Tokens.midnight]) {
        Paper.t = theme;
        for (final earned in [true, false]) {
          await t.pumpWidget(
            host(Wrap(children: [for (final b in badgeCatalog) BadgeStamp(b.id, size: 102, earned: earned)]), width: 780),
          );
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
          await t.pump();
          expect(t.takeException(), isNull);
          expect(find.bySemanticsLabel('Night Owl badge${earned ? '' : ', not earned yet'}'), findsOneWidget);
        }
      }
      Paper.t = Tokens.paper;
    });

    testWidgets('the card says what is next', (t) async {
      await t.pumpWidget(host(BadgesCard(badges: [badge('weekender', 5, 8), badge('month', 29, 30), badge('explorer', 3, 25), badge('finisher', 4, 10), badge('cat-nap', 1, 1, earned: true), badge('binge', 50, 50, earned: true), badge('marathon', 1, 1, earned: true)], onAll: () {}), width: 320, text: 1.3));
      expect(find.text('3 more weekends to Weekender'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(host(BadgesCard(badges: [for (final b in badgeCatalog) badge(b.id, 0, 5)], onAll: () {})));
      expect(find.textContaining(' to '), findsNothing, reason: 'nothing started, nothing next');
    });
  });
}
