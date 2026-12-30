import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:booktale/features/browse/browse.dart' show NovelCell;
import 'package:booktale/features/more/badges.dart';
import 'package:booktale/features/more/settings_pages.dart' show SwitchRow;
import 'package:booktale/features/more/stats_cards.dart';
import 'package:booktale/features/more/stats_charts.dart';
import 'package:booktale/features/more/stats_extras.dart';
import 'package:booktale/features/more/stats_page.dart' show Meter;
import 'package:booktale/src/rust/api/library.dart' show BookItem;
import 'package:booktale/src/rust/api/sources.dart' show NovelCard;
import 'package:booktale/src/rust/api/stats.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

BadgeItem badge(String id, int have, int need, {bool earned = false, int? day, int? times}) =>
    BadgeItem(id: id, progress: have, target: need, earned: earned, day: day, times: times ?? (earned ? 1 : 0));

final today = DateTime.utc(2026, 12, 29).difference(DateTime.utc(1970)).inDays; // a Tuesday

StreakDay _day(int back, String mark) => StreakDay(day: today - back, mark: mark);

/// Statistics on December 29, 2026.
StatsView view({
  int today_ = 0,
  int goal = 30,
  int? pace,
  int seconds = 0,
  int before = 0,
  int chapters = 0,
  int listened = 0,
  List<GenreGroupView> genres = const [],
  List<MostRead> mostRead = const [],
  List<StatsBar> bars = const [],
}) => StatsView(
  range: StatsRange.month,
  today: today,
  from: today - 28,
  to: today + 2,
  libraryCounts: Uint32List.fromList([212, 148, 61, 0]),
  todaySeconds: today_,
  goalMinutes: goal,
  streak: 25,
  bestStreak: 25,
  restUsed: 1,
  week: const [],
  bars: bars,
  seconds: seconds,
  previousSeconds: before,
  daysSoFar: 29,
  chapters: chapters,
  novels: 14,
  words: BigInt.from(1100000),
  mostRead: mostRead,
  daysRead: 20,
  listened: listened,
  lastDays: [_day(6, 'rest'), for (var i = 5; i > 1; i--) _day(i, 'done'), _day(1, 'rest'), _day(0, 'open')],
  paceSeconds: pace,
  genreGroups: genres,
);

GenreGroupView genre(String name, List<(String, int)> novels) => GenreGroupView(
  name: name,
  seconds: novels.fold(0, (n, x) => n + x.$2),
  novels: [for (final (t, s) in novels) GenreNovel(title: t, seconds: s)],
);

final sampleGenres = [
  genre('Fantasy', [('Tower of Small Hours', 33000), ('The Lantern Keeper', 24000), ('Salt and Iron', 11400)]),
  genre('Cultivation', [('Ninth Gate Sect', 30000), ('A Quiet Regression', 9600)]),
  genre('Mystery', [('The Paper Dragon', 14400), ('Clockwork Orchard', 9000)]),
  genre('Romance', [('Winter Court', 9000), ('River Sutra', 5400)]),
  genre('Other', [
    ('Moon Over Vale', 7200),
    ('Iron Lotus', 5400),
    ('Deep Archive', 3600),
    ('Old Star Inn', 1800),
    ('Glass Empire', 1800),
  ]),
];

BookItem book(int id, String title) => BookItem(
  id: id,
  title: title,
  totalChapters: 10,
  addedAt: 0,
  latestChapterAt: 0,
  unread: 0,
  downloaded: false,
  pdf: false,
  pdfAsText: false,
);

/// 14 weeks from Monday, September 28: `seconds(i)` read on day i, none after today.
OverallView overall(int Function(int i) seconds, {List<GenreKeptView> strength = const [], List<int>? hours}) {
  final from = today - 1 - 91;
  return OverallView(
    from: from,
    today: today,
    days: Uint32List.fromList([for (var i = 0; i < 98; i++) from + i > today ? 0 : seconds(i)]),
    hours: Uint32List.fromList(hours ?? [2, 1, 0, 0, 0, 0, 1, 3, 3, 1, 0, 1, 3, 2, 0, 0, 1, 2, 3, 4, 6, 9, 10, 6]),
    strength: strength,
  );
}

const sampleStrength = [
  GenreKeptView(name: 'Fantasy', kept: 7, started: 10),
  GenreKeptView(name: 'Cultivation', kept: 8, started: 10),
  GenreKeptView(name: 'Mystery', kept: 3, started: 5),
  GenreKeptView(name: 'Slice of Life', kept: 2, started: 4),
  GenreKeptView(name: 'Romance', kept: 1, started: 3),
  GenreKeptView(name: 'Sci-Fi', kept: 2, started: 5),
];

Widget host(Widget child, {double width = 390, double text = 1}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(size: Size(width, 900), textScaler: TextScaler.linear(text)),
    child: Material(
      child: SingleChildScrollView(
        child: Center(
          child: SizedBox(width: width - 32, child: child),
        ),
      ),
    ),
  ),
);

void main() {
  group('badges', () {
    test('every badge has its words and its drawing', () {
      // The core's list, in its order: an id it sends that has no words here would break the page.
      final core = File('../crates/bt-core/src/badges.rs').readAsStringSync();
      final firsts = RegExp(r'^    \("([\w-]+)", "SELECT', multiLine: true).allMatches(core).map((m) => m[1]!).toList();
      final list = core.substring(core.indexOf('// Getting Started'), core.indexOf('#[cfg(test)]'));
      final ids = RegExp(
        r'^            \(?(?:FIRSTS\[(\d)\]|\(?\s*"([\w-]+)"),?',
        multiLine: true,
      ).allMatches(list).map((m) => m[2] ?? firsts[int.parse(m[1]!)]);
      expect(badgeCatalog.map((b) => b.id), ids);
      expect(badgeCatalog.length, 54);
      for (final b in badgeCatalog) {
        for (final part in ['', if (b.family == 'Secrets') '-secret']) {
          expect(File('assets/badges/${b.id}$part.svg').existsSync(), isTrue, reason: b.id);
        }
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
      expect(progressWords(badge('fat-cat', 999999, 1000000)), '999k of 1M');
      expect(progressWords(badge('chonky-cat', 3290000, 5000000)), '3.2M of 5M');
      expect(progressWords(badge('mega-chonk', 9999999, 10000000)), '9.9M of 10M');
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
        ids([
          badge('explorer', 5, 25),
          badge('weekender', 5, 8),
          badge('month', 29, 30),
          badge('marathon', 1, 1, earned: true, day: 1),
        ]),
        ['marathon', 'weekender', 'explorer'],
      );
    });

    testWidgets('every stamp draws, earned and locked, in light and dark', (t) async {
      t.view.physicalSize = const Size(800, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (final theme in [Tokens.paper, Tokens.midnight]) {
        Paper.t = theme;
        for (final earned in [true, false]) {
          await t.pumpWidget(
            host(
              Wrap(children: [for (final b in badgeCatalog) BadgeStamp(b.id, size: 102, earned: earned)]),
              width: 780,
            ),
          );
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
          await t.pump();
          expect(t.takeException(), isNull);
          expect(find.bySemanticsLabel('Night Owl badge${earned ? '' : ', not earned yet'}'), findsOneWidget);
        }
      }
      Paper.t = Tokens.paper;
    });

    testWidgets('every badge is the same size on a small phone', (t) async {
      final data = File('assets/fonts/Inter.ttf').readAsBytesSync();
      await t.runAsync(() => (FontLoader('Inter')..addFont(Future.value(ByteData.sublistView(data)))).load());
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(); // the font asks for a frame of its own
      t.view.physicalSize = const Size(360, 5000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      // Every state in one row, each with the widest number it can show.
      BadgeItem locked(BadgeInfo b) => switch (b) {
        _ when b.one.isEmpty => badge(b.id, 0, 1),
        _ when b.one == 'word' => badge(b.id, 9999999, 25000000),
        _ when b.hours => badge(b.id, 239 * 60, 240 * 60),
        _ => badge(b.id, 9999, 10000),
      };
      for (final earned in [null, 0, 1, 2]) {
        final all = [
          for (final (i, b) in badgeCatalog.indexed)
            i % 3 == earned ? badge(b.id, 1, 1, earned: true, day: today) : locked(b),
        ];
        await t.pumpWidget(host(BadgeGrid(all), width: 360));
        final line = t.getSize(find.text('100 chapters')).height;
        for (final b in badgeCatalog) {
          final words = find.text(b.caption);
          if (words.evaluate().isEmpty) {
            expect(b.family, 'Secrets', reason: '"${b.caption}" is missing');
            continue;
          }
          expect(t.getSize(words).height, 16, reason: '"${b.caption}" wraps');
        }
        expect(line, 16);
        final cells = {for (final b in badgeCatalog) t.getSize(find.byKey(Key('badge-${b.id}')))};
        expect(cells.map((c) => c.height).toSet().length, 1, reason: 'one height for all: $cells');
      }
      // Two cards side by side on an upright tablet are narrower than a phone.
      for (final width in [301.0, 313.0]) {
        await t.pumpWidget(
          host(
            BadgeFamily(key: ValueKey(width), 'Badges', [for (final b in badgeCatalog) locked(b)]),
            width: width + 32,
          ),
        );
        await t.tap(find.text('Show All'));
        await t.pumpAndSettle();
        for (final b in badgeCatalog.where((b) => b.family != 'Secrets')) {
          expect(
            t.getSize(find.text(b.caption)).height,
            lessThanOrEqualTo(16),
            reason: '"${b.caption}" wraps at $width',
          );
        }
      }
      // Larger text wraps, and still nothing in a row sits off its neighbours.
      await t.pumpWidget(host(BadgeGrid([for (final b in badgeCatalog) locked(b)]), width: 360, text: 1.5));
      expect(t.takeException(), isNull);
      for (var i = 0; i < badgeCatalog.length; i += 3) {
        final tops = {
          for (final b in badgeCatalog.sublist(i, i + 3))
            if (b.one.isNotEmpty)
              t.getTopLeft(find.descendant(of: find.byKey(Key('badge-${b.id}')), matching: find.byType(Meter))).dy,
        };
        expect(tops.length, lessThan(2), reason: '${badgeCatalog[i].family}: $tops');
      }
    });

    test('a card shows the two you earned last, then the closest', () {
      List<String> ids(List<BadgeItem> all) => [for (final b in firstThree(all)) b.id];
      BadgeItem streak(String id, int need) =>
          badge(id, min(62, need), need, earned: need <= 62, day: need <= 62 ? need : null);
      final streaks = [
        streak('first-page', 3), streak('first-week', 7), streak('page-turner', 14), streak('month', 30), //
        streak('plot-twist', 50), streak('slow-burn', 75), streak('hundred-days', 100), streak('nights', 1001),
      ];
      expect(ids(streaks), ['month', 'plot-twist', 'slow-burn']);
      expect(waiting(streaks), {'hundred-days'});
      expect(
        ids([badge('tiny-nibble', 0, 9), badge('snack-cat', 0, 99), badge('bookworm', 0, 9), badge('finisher', 1, 9)]),
        ['finisher', 'tiny-nibble', 'bookworm'],
        reason: 'the second step waits for the first',
      );
      expect(ids([for (final b in badgeCatalog.take(5)) badge(b.id, 1, 1, earned: true, day: 9)]).length, 3);
      expect(
        ids([
          for (var i = 0; i < 5; i++)
            badge(badgeCatalog[i].id, i < 4 ? 1 : 0, 1, earned: i < 4, day: i < 4 ? 9 - i : null),
        ]),
        ['first-find', 'once-upon-a-time', 'first-mark'],
      );
    });

    testWidgets('Show All opens a card and Show Less closes it', (t) async {
      final streaks = [
        for (final (i, b) in badgeCatalog.where((b) => b.family == 'Streaks').indexed)
          i < 2 ? badge(b.id, 7, 7, earned: true, day: today) : badge(b.id, 7, 14 + i),
      ];
      t.view.physicalSize = const Size(400, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final card = BadgeFamily('Streaks', streaks);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ListView(children: [const SizedBox(height: 300), card, const SizedBox(height: 900)])),
        ),
      );
      expect(find.text('2 of 12'), findsOneWidget);
      expect(find.byType(BadgeStamp), findsNWidgets(3));
      double height() => t.getSize(find.byType(BadgeFamily)).height;
      final closed = height();
      await t.tap(find.text('Show All'));
      final heights = <double>[];
      for (var i = 0; i < 25; i++) {
        await t.pump(const Duration(milliseconds: 16));
        heights.add(height());
      }
      await t.pumpAndSettle();
      expect(
        heights.where((h) => h > closed && h < height()).length,
        greaterThan(8),
        reason: 'it grows, it does not jump',
      );
      expect(find.byType(BadgeStamp), findsNWidgets(12));
      expect(find.byType(Meter), findsOneWidget, reason: 'one bar a ladder: the next step');
      await t.drag(find.byType(ListView), const Offset(0, -500));
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.byType(BadgeFamily)).dy, lessThan(0));
      await t.tap(find.text('Show Less'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(BadgeStamp), findsNWidgets(15), reason: 'the old badges fade, they do not vanish');
      final fading = t.widget<Stack>(find.ancestor(of: find.byType(BadgeGrid), matching: find.byType(Stack)).first);
      expect(fading.clipBehavior, Clip.none, reason: 'cut to the short grid they would vanish anyway');
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.byType(BadgeFamily)).dy, 60, reason: 'its title is back, below the header');
      expect(find.byType(BadgeStamp), findsNWidgets(3));
      expect(t.takeException(), isNull);
    });

    testWidgets('secrets give nothing away, and a badge earned again says so', (t) async {
      final secrets = [
        badge('zoomies', 1, 1, earned: true, day: today),
        badge('cat-loaf', 200, 360),
        badge('touched-grass', 2, 3),
      ];
      await t.pumpWidget(host(BadgeFamily('Secrets', secrets)));
      expect(find.text('???'), findsNWidgets(2));
      expect(find.text('Read at 3 am'), findsOneWidget);
      expect(find.text('6 hours in a day'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Loaf|Grass')), findsNothing);
      expect(find.byType(Meter), findsNothing);
      expect(find.text('Show All'), findsNothing);
      expect(showcase(secrets).map((b) => b.id), ['zoomies']);
      expect(nextBadge(secrets), isNull);
      await t.pumpWidget(
        host(BadgeGrid([badge('top-cat', 1, 1, earned: true, times: 2), badge('marathon', 1, 1, earned: true)])),
      );
      expect(find.text('×2'), findsOneWidget);
      expect(find.textContaining('×'), findsOneWidget);
    });

    testWidgets('records are four tiles of one height, however long a title', (t) async {
      final novel = book(1, 'The Extraordinarily Long Title of a Novel Nobody Can Say in One Breath');
      await t.pumpWidget(
        host(
          RecordsCard(
            v: BadgesView(
              badges: const [],
              bestStreak: 25,
              streakFrom: today - 25,
              streakTo: today,
              biggestDay: RecordDay(day: today, seconds: 37320, chapters: 120, books: [novel]),
              binge: RecordBinge(book: novel, chapters: 120, day: today),
              month: RecordMonth(year: 2026, month: 9, novels: 12, books: [novel]),
            ),
          ),
          width: 360,
        ),
      );
      final tiles = find.byWidgetPredicate(
        (w) => w is Container && (w.decoration as BoxDecoration?)?.color == Paper.accentTint,
      );
      expect(tiles, findsNWidgets(4));
      expect({for (var i = 0; i < 4; i++) t.getSize(tiles.at(i)).height.round()}.length, 1);
    });

    testWidgets('cover grids leave room for two title lines at any text size', (t) async {
      for (final (text, source) in [(1.0, null), (1.5, null), (1.5, 'Royal Road'), (2.0, null)]) {
        await t.pumpWidget(
          host(
            Builder(
              builder: (context) => UnconstrainedBox(
                child: SizedBox(
                  width: 100,
                  height: NovelCell.heightFor(context, 100, source: source != null),
                  child: NovelCell(
                    novel: const NovelCard(
                      title: 'A Long Title That Always Takes Two Lines',
                      url: '',
                      inLibrary: false,
                    ),
                    source: source,
                    onTap: () {},
                  ),
                ),
              ),
            ),
            text: text,
          ),
        );
        expect(t.takeException(), isNull, reason: 'text x$text');
      }
    });

    testWidgets('the card says what is next', (t) async {
      await t.pumpWidget(
        host(
          BadgesCard(
            badges: [
              badge('weekender', 5, 8),
              badge('month', 29, 30),
              badge('explorer', 3, 25),
              badge('finisher', 4, 10),
              badge('cat-nap', 1, 1, earned: true),
              badge('binge', 50, 50, earned: true),
              badge('marathon', 1, 1, earned: true),
            ],
            onAll: () {},
          ),
          width: 320,
          text: 1.3,
        ),
      );
      expect(find.text('3 more weekends to Weekender'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(host(BadgesCard(badges: [for (final b in badgeCatalog) badge(b.id, 0, 5)], onAll: () {})));
      expect(find.textContaining(' to '), findsNothing, reason: 'nothing started, nothing next');
    });
  });

  group('cards', () {
    test('goal words', () {
      expect(goalWords(view(today_: 22 * 60, pace: 500)), ('8 minutes to go', 'About 1 chapter at your pace.'));
      expect(goalWords(view(today_: 0, pace: 500)), ('30 minutes to go', 'About 4 chapters at your pace.'));
      expect(goalWords(view(today_: 22 * 60)), ('8 minutes to go', null));
      expect(goalWords(view(today_: 1790)), ('1 minute to go', null));
      expect(goalWords(view(today_: 1800)), ('Goal met', 'Your streak is safe for today.'));
      expect(goalWords(view(goal: 0)), ('No daily goal', 'Any reading keeps your streak.'));
    });

    test('comparisons say what they compare', () {
      String? words(int now, int before, StatsRange r) => compareWords(view(seconds: now, before: before), r);
      expect(words(46 * 3600, 37 * 3600, StatsRange.month), '9 hours more than at this point in November');
      expect(words(3600, 5100, StatsRange.week), '25 minutes less than at this point last week');
      expect(words(7200, 3600, StatsRange.year), '1 hour more than at this point in 2025');
      expect(words(3600, 3590, StatsRange.year), 'The same as at this point in 2025');
      expect(words(3600, 0, StatsRange.month), isNull);
      expect(words(3600, 0, StatsRange.all), isNull);
    });

    test('totals', () {
      expect([0, 2700, 22320, 46 * 3600 + 1800].map(totalWords), ['0m', '45m', '6h 12m', '46 hours']);
    });

    test('the two hours you read most, also across midnight', () {
      expect([21, 23, 11, 10, 22].map((h) => windowWords(h).replaceAll('\u00a0', ' ')), [
        '9 to 11 pm',
        '11 pm to 1 am',
        '11 am to 1 pm',
        '10 am to 12 pm',
        '10 pm to 12 am',
      ]);
      expect(bestWindow(List.filled(24, 0)), isNull);
      expect(bestWindow([5, for (var h = 1; h < 23; h++) 1, 5]), 23);
      expect(bestWindow(overall((_) => 60).hours), 21);
    });

    testWidgets('time reading: values on bars, so far, and days read when you never listen', (t) async {
      final bars = [
        const StatsBar(label: '1–7', seconds: 37800, now: false),
        const StatsBar(label: '8–14', seconds: 0, now: false),
        const StatsBar(label: '29–31', seconds: 1320, now: true),
      ];
      await t.pumpWidget(
        host(
          TimeCard(
            v: view(seconds: 39120, chapters: 9, bars: bars),
            range: StatsRange.month,
          ),
        ),
      );
      expect(find.text('10h 30m'), findsOneWidget);
      expect(find.text('so far'), findsOneWidget);
      expect(find.text('Week by week'), findsOneWidget);
      expect(find.text('days read'), findsOneWidget);
      await t.pumpWidget(
        host(
          TimeCard(
            v: view(seconds: 39120, listened: 21900, bars: [bars.last]),
            range: StatsRange.month,
          ),
        ),
      );
      expect(find.text('22m'), findsOneWidget, reason: 'the only bar is the highest: it shows its value');
      expect(find.text('listened'), findsOneWidget);
    });

    testWidgets('tapping a genre shows its novels, tapping the middle goes back', (t) async {
      final v = view(
        seconds: 165600,
        genres: sampleGenres,
        mostRead: [MostRead(book: book(1, 'Tower of Small Hours'), seconds: 33000)],
      );
      await t.pumpWidget(host(HoursCard(v: v, onAll: () {})));
      expect(find.text('Most read: Tower of Small Hours'), findsOneWidget);
      expect(find.text('14'), findsOneWidget);
      await t.tap(find.text('Fantasy'));
      await t.pumpAndSettle();
      expect(find.text('41% of your time went to Fantasy.'), findsOneWidget);
      expect(find.text('Salt and Iron'), findsOneWidget);
      expect(find.text('3h 10m'), findsOneWidget);
      final ring = t.getCenter(find.byKey(const Key('hours-ring')));
      await t.tapAt(ring);
      await t.pumpAndSettle();
      expect(find.text('Most read: Tower of Small Hours'), findsOneWidget);
      await t.tapAt(ring + const Offset(-20, -50)); // the ring's last slice, up and left
      await t.pumpAndSettle();
      expect(find.text('12% of your time went to other novels.'), findsOneWidget);
      expect(find.text('2 more'), findsOneWidget, reason: 'three novels, then the other two together');
      await t.pumpWidget(
        host(
          HoursCard(
            v: view(seconds: 60, genres: [sampleGenres[1]], mostRead: v.mostRead),
            onAll: () {},
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Most read: Tower of Small Hours'), findsOneWidget, reason: 'a new period starts unpicked');
    });

    testWidgets('genre names show whole, and a sliver is not 0%', (t) async {
      final v = view(
        seconds: 60100,
        genres: [
          genre('Cultivation', [('A', 60000)]),
          genre('Other', [('B', 100)]),
        ],
      );
      await t.pumpWidget(host(HoursCard(v: v, onAll: () {}), width: 328));
      final name = t.renderObject<RenderParagraph>(find.text('Cultivation', findRichText: true).last);
      expect(name.didExceedMaxLines, isFalse);
      expect(find.text('<1%'), findsOneWidget);
      await t.tap(find.text('Other'));
      await t.pumpAndSettle();
      expect(find.text('Less than 1% of your time went to other novels.'), findsOneWidget);
    });

    testWidgets('tapping a genre keeps the card its size', (t) async {
      final v = view(seconds: 60100, genres: sampleGenres.skip(2).toList());
      await t.pumpWidget(host(HoursCard(v: v, onAll: () {}), width: 328));
      final before = t.getSize(find.byType(HoursCard));
      await t.tap(find.text('Other'));
      await t.pumpAndSettle();
      expect(find.text('2 more'), findsOneWidget);
      expect(t.getSize(find.byType(HoursCard)), before);
    });

    testWidgets('any daily goal can be typed', (t) async {
      Future<void> open(int current) async {
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => showDailyGoalSheet(context, current), child: const Text('goal')),
            ),
          ),
        );
        await t.tap(find.text('goal'));
        await t.pumpAndSettle();
      }

      String shown() => t.widget<TextField>(find.byKey(const Key('goal-minutes'))).controller!.text;
      Future<void> tap(Finder f) async {
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await open(30);
      expect(shown(), '30');
      await tap(find.byKey(const Key('goal-minutes')));
      final picked = t.widget<TextField>(find.byKey(const Key('goal-minutes'))).controller!.selection;
      expect((picked.start, picked.end), (0, 2), reason: 'typing replaces the number');
      for (final bad in ['', '4', '721']) {
        await t.enterText(find.byKey(const Key('goal-minutes')), bad);
        await tap(find.byKey(const Key('goal-save')));
        expect(find.text('Enter 5 to 720 minutes'), findsOneWidget, reason: '"$bad" stays open and says why');
      }
      await t.enterText(find.byKey(const Key('goal-minutes')), '152');
      await t.pump();
      expect(find.text('minutes a day'), findsOneWidget);
      await tap(find.byKey(const Key('goal-more')));
      expect(shown(), '155', reason: 'steps land on fives');
      await tap(find.byKey(const Key('goal-fewer')));
      await tap(find.byKey(const Key('goal-fewer')));
      expect(shown(), '145');
      await tap(find.text('2 hours'));
      expect(shown(), '120');

      // No Goal greys the number; picking one turns it off again.
      bool none() => t.widget<SwitchRow>(find.byKey(const Key('goal-0'))).on;
      await tap(find.byKey(const Key('goal-0')));
      expect(none(), isTrue);
      await tap(find.byKey(const Key('goal-more')));
      expect((none(), shown()), (false, '125'));
      await t.enterText(find.byKey(const Key('goal-minutes')), '900');
      await tap(find.byKey(const Key('goal-0')));
      expect(shown(), '30', reason: 'no impossible number left behind No Goal');

      // The ends of the range.
      await t.pumpWidget(const SizedBox());
      await open(5);
      await tap(find.byKey(const Key('goal-fewer')));
      expect(shown(), '5');
      await t.pumpWidget(const SizedBox());
      await open(0);
      expect((none(), shown()), (true, '30'));
    });

    testWidgets('the goal sheet fits a small phone with large text', (t) async {
      // The app's own font: the test font's wide squares wrap where real text does not.
      await t.runAsync(() async {
        final data = File('assets/fonts/Inter.ttf').readAsBytesSync();
        await (FontLoader('Inter')..addFont(Future.value(ByteData.sublistView(data)))).load();
      });
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAllTestValues);
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) =>
                TextButton(onPressed: () => showDailyGoalSheet(context, 720), child: const Text('goal')),
          ),
        ),
      );
      await t.tap(find.text('goal'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('a screen reader can leave a picked genre', (t) async {
      final semantics = t.ensureSemantics();
      await t.pumpWidget(
        host(
          HoursCard(
            v: view(seconds: 165600, genres: sampleGenres),
            onAll: () {},
          ),
        ),
      );
      await t.tap(find.text('Fantasy'));
      await t.pumpAndSettle();
      final back = find.semantics.byLabel('Show every genre');
      expect(back, findsOne);
      t.semantics.tap(back);
      await t.pumpAndSettle();
      expect(find.text('Tap a genre to see its novels.'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a narrow tablet pane keeps genre names readable', (t) async {
      final v = view(seconds: 60100, genres: sampleGenres);
      await t.pumpWidget(host(HoursCard(v: v, onAll: () {}), width: 270));
      final name = find.text('Cultivation');
      expect(t.getRect(name).height, greaterThan(14), reason: 'not shrunk beside the ring');
      expect(t.getTopLeft(name).dy, greaterThan(t.getBottomLeft(find.byKey(const Key('hours-ring'))).dy));
    });

    testWidgets('without genres the ring shows novels', (t) async {
      final v = view(
        seconds: 1000,
        genres: [
          genre('Other', [('A', 500), ('B', 200), ('C', 150), ('D', 100), ('E', 30), ('F', 20)]),
        ],
        mostRead: [MostRead(book: book(1, 'A'), seconds: 500)],
      );
      await t.pumpWidget(host(HoursCard(v: v, onAll: () {})));
      expect(find.byKey(const Key('hours-ring')), findsOneWidget);
      expect(find.text('6'), findsOneWidget, reason: 'novels in the middle');
      for (final s in ['A', '50%', 'D', '10%', 'Other', '5%', 'Tap a novel to see its time.']) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(find.text('E'), findsNothing);
      await t.tap(find.text('A'));
      await t.pumpAndSettle();
      expect(find.text('50% of your time went to A.'), findsOneWidget);
      expect(find.text('8m'), findsWidgets);
      await t.tap(find.byKey(const Key('hours-ring')));
      await t.pumpAndSettle();
      await t.tap(find.text('Other'));
      await t.pumpAndSettle();
      expect(find.text('5% of your time went to other novels.'), findsOneWidget);
      expect(find.text('E'), findsOneWidget);
      expect(find.text('<1m'), findsWidgets, reason: 'never 0m for something you read');
    });

    testWidgets('six days of reading claim no pattern', (t) async {
      await t.pumpWidget(host(RhythmCard(o: overall((i) => i < 6 ? 600 : 0), goalMinutes: 30)));
      expect(find.text('Your pattern shows after 7 days of reading.'), findsOneWidget);
      expect(find.byKey(const Key('rhythm-curve')), findsNothing);
      await t.pumpWidget(host(RhythmCard(o: overall((i) => i % 7 == 0 ? 1800 : 60), goalMinutes: 30)));
      expect(find.text('You read most on Mondays.'), findsOneWidget);
      expect(find.byKey(const Key('rhythm-curve')), findsOneWidget);
      expect(find.text('93 days with reading'), findsOneWidget);
    });

    testWidgets('genre strength needs three genres', (t) async {
      await t.pumpWidget(host(StrengthCard(o: overall((_) => 0, strength: sampleStrength.take(2).toList()))));
      expect(find.text('Start a few more novels to see which genres hold you.'), findsOneWidget);
      await t.pumpWidget(host(StrengthCard(o: overall((_) => 0, strength: sampleStrength))));
      expect(find.text('You stick with Cultivation the most.'), findsOneWidget);
      final none = [for (final g in sampleStrength) GenreKeptView(name: g.name, kept: 0, started: 3)];
      await t.pumpWidget(host(StrengthCard(o: overall((_) => 0, strength: none))));
      expect(find.text('No novel past chapter 25 yet.'), findsOneWidget);
    });

    testWidgets('cards fit a small phone with large text and No Goal', (t) async {
      final v = view(
        goal: 0,
        today_: 60,
        seconds: 165600,
        before: 1,
        listened: 9,
        genres: sampleGenres,
        bars: [for (var i = 0; i < 12; i++) StatsBar(label: 'JFMAMJJASOND'[i], seconds: 360000 * i, now: i == 11)],
      );
      final o = overall((i) => i * 60, strength: sampleStrength);
      for (final card in [
        TodayCard(v: v, onEdit: () {}, onStreak: () {}),
        for (final r in StatsRange.values) TimeCard(v: v, range: r),
        HoursCard(v: v, onAll: () {}),
        RhythmCard(o: o, goalMinutes: 0),
        StrengthCard(o: o),
      ]) {
        await t.pumpWidget(host(card, width: 320, text: 1.3));
        expect(t.takeException(), isNull, reason: '$card');
      }
      await t.pumpWidget(host(HoursCard(v: v, onAll: () {}), width: 320, text: 1.3));
      await t.tap(find.text('Other'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  });
}
