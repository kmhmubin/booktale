import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vector_graphics/vector_graphics_compat.dart' show RenderingStrategy;

import '../../src/rust/api/library.dart' show BookItem;
import '../../src/rust/api/stats.dart';
import '../../theme/components.dart';
import '../../theme/faq.dart' show helpButton;
import '../../theme/paper.dart';
import 'settings_help.dart' show badgesFaq;
import 'stats_page.dart';

const _screen = MethodChannel('booktale/screen');

/// A badge's words. The core counts (`badges.rs`), the drawing is `assets/badges/<id>.svg` (`tool/badge_stamps.py`).
class BadgeInfo {
  const BadgeInfo(this.id, this.family, this.title, this.caption, this.how, [this.one = '', this.many = ''])
    : hours = false;

  /// Counted in minutes, shown in hours.
  const BadgeInfo.hours(this.id, this.family, this.title, this.caption, this.how)
    : one = 'hour',
      many = 'hours',
      hours = true;

  final String id, family, title, caption, how, one, many;
  final bool hours;
}

// dart format off
/// In the core's order, which is the page's order.
const badgeCatalog = [
  BadgeInfo('first-week', 'Streaks', 'First Week', '7 days in a row', 'Meet your goal 7 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('month', 'Streaks', 'Month Strong', '30 days in a row', 'Meet your goal 30 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('hundred-days', 'Streaks', 'Hundred Days', '100 days in a row', 'Meet your goal 100 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('bookworm', 'Chapters', 'Bookworm', '100 chapters', 'Read 100 chapters of any novels.', 'chapter', 'chapters'),
  BadgeInfo('library', 'Chapters', 'Library Card', '1,000 chapters', 'Read 1,000 chapters of any novels.', 'chapter', 'chapters'),
  BadgeInfo('deep-reader', 'Chapters', 'Deep Reader', '10,000 chapters', 'Read 10,000 chapters of any novels.', 'chapter', 'chapters'),
  BadgeInfo('finisher', 'Novels', 'Finisher', 'Finish 10 novels', 'Finish 10 novels. Short ones count too.', 'novel', 'novels'),
  BadgeInfo('explorer', 'Novels', 'Explorer', 'Start 25 novels', 'Read at least one chapter of 25 novels.', 'novel', 'novels'),
  BadgeInfo('grand-shelf', 'Novels', 'Grand Shelf', 'Start 100 novels', 'Read at least one chapter of 100 novels.', 'novel', 'novels'),
  BadgeInfo('night-owl', 'Habits', 'Night Owl', '20 nights', 'Read after 11 pm on 20 nights.', 'night', 'nights'),
  BadgeInfo('early-bird', 'Habits', 'Early Bird', '20 mornings', 'Read between 4 and 7 am on 20 mornings.', 'morning', 'mornings'),
  BadgeInfo('weekender', 'Habits', 'Weekender', '8 full weekends', 'Read on both Saturday and Sunday, 8 times.', 'weekend', 'weekends'),
  BadgeInfo('comeback', 'Feats', 'Comeback', '60 days away', 'Come back to reading after 60 days away.'),
  BadgeInfo.hours('marathon', 'Feats', 'Marathon', '3 hours in a day', 'Read for 3 hours in one day.'),
  BadgeInfo('binge', 'Feats', 'Binge', '50 in one day', 'Read 50 chapters in one day.', 'chapter', 'chapters'),
  BadgeInfo('world-hopper', 'Tastes', 'World Hopper', 'Read 5 genres', 'Read novels from 5 different genres.', 'genre', 'genres'),
  BadgeInfo.hours('true-fan', 'Tastes', 'True Fan', '100h in one genre', 'Spend 100 hours in one genre.'),
  BadgeInfo.hours('good-listener', 'Tastes', 'Good Listener', 'Listen 10 hours', 'Listen to novels for 10 hours on this device.'),
  BadgeInfo('cat-nap', 'Cats', 'Cat Nap', '10 afternoons', 'Read between 12 and 5 pm on 10 days.', 'afternoon', 'afternoons'),
  BadgeInfo('curious-cat', 'Cats', 'Curious Cat', 'Start 5 in a week', 'Start 5 novels in one week, Monday to Sunday.', 'novel', 'novels'),
  BadgeInfo('fat-cat', 'Cats', 'Fat Cat', '1 million words', 'Read 1 million words.', 'word', 'words'),
  BadgeInfo('lap-cat', 'Cats', 'Lap Cat', 'One novel, 7 days', 'Read the same novel 7 days in a row.', 'day', 'days'),
  BadgeInfo('nine-lives', 'Cats', 'Nine Lives', 'Resume 9 novels', 'Go back to 9 novels you left for 30 days or more.', 'novel', 'novels'),
  BadgeInfo.hours('top-cat', 'Cats', 'Top Cat', 'Best month yet', 'Read more in a month than in any month before it.'),
  BadgeInfo.hours('big-appetite', 'Animals', 'Big Appetite', 'Read 100 hours', 'Read for 100 hours in all.'),
  BadgeInfo('speedy-bunny', 'Animals', 'Speedy Bunny', 'Finish in a week', 'Finish a novel of 10 or more chapters within 7 days.'),
  BadgeInfo('fresh-start', 'Animals', 'Fresh Start', 'Read on January\u00a01', 'Read on the first day of a year.'),
  BadgeInfo('slow-sunday', 'Animals', 'Slow Sunday', '10 Sundays', 'Read on 10 Sundays.', 'Sunday', 'Sundays'),
  BadgeInfo('loyal-friend', 'Animals', 'Loyal Friend', '500 chapters of one novel', 'Read 500 chapters of the same novel.', 'chapter', 'chapters'),
  BadgeInfo('no-rush', 'Animals', 'No Rush', '90 days with one novel', 'Read the same novel on 90 different days.', 'day', 'days'),
];
// dart format on

final _info = {for (final b in badgeCatalog) b.id: b};

extension on BadgeItem {
  BadgeInfo get info => _info[id]!;
  double get share => progress / max(1, target);

  /// Comeback and one-step badges show no bar: there is no half of them.
  bool get counts => !earned && info.one.isNotEmpty;

  /// Worth pointing at. Streaks and Top Cat run on their own clock.
  bool get canBeNext => counts && progress > 0 && progress < target && info.family != 'Streaks' && id != 'top-cat';
}

/// "1,000", "999,999".
String _grouped(int n) => '$n'.replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');

/// The badge you are closest to.
BadgeItem? nextBadge(List<BadgeItem> all) =>
    (all.where((b) => b.canBeNext).toList()..sort((a, b) => b.share.compareTo(a.share))).firstOrNull;

/// Three for the Statistics card: the latest you earned, then the closest ones.
List<BadgeItem> showcase(List<BadgeItem> all) {
  final order = {for (final (i, b) in all.indexed) b.id: i}; // List.sort isn't stable
  int by(BadgeItem a, BadgeItem b, num x, num y) => y != x ? y.compareTo(x) : order[a.id]!.compareTo(order[b.id]!);
  final earned = all.where((b) => b.earned).toList()..sort((a, b) => by(a, b, a.day ?? -1, b.day ?? -1));
  final close = all.where((b) => !b.earned).toList()
    ..sort((a, b) => by(a, b, a.canBeNext ? a.share : -1, b.canBeNext ? b.share : -1));
  return [...earned, ...close].take(3).toList();
}

/// "3 more weekends to Weekender".
String toGo(BadgeItem b) {
  final left = b.target - b.progress;
  final n = b.info.hours ? (left / 60).ceil() : left;
  return '${_grouped(n)} more ${n == 1 ? b.info.one : b.info.many} to ${b.info.title}';
}

/// "5 of 8", "38 of 100 hours".
String progressWords(BadgeItem b) => b.info.hours
    ? '${_grouped(b.progress ~/ 60)} of ${_grouped((b.target / 60).ceil())} hours'
    : '${_grouped(b.progress)} of ${_grouped(b.target)}';

/// Greys for a stamp not earned yet: its brightness laid between a dark and a light grey that suit the theme.
ColorFilter _lockedInk(bool dark) {
  final (a, z) = dark
      ? (const [0x27, 0x27, 0x2E], const [0x96, 0x96, 0x9E])
      : (const [0x82, 0x7C, 0x71], const [0xF3, 0xF0, 0xE9]);
  return ColorFilter.matrix([
    for (var i = 0; i < 3; i++) ...[
      for (final w in const [.30, .59, .11]) (z[i] - a[i]) / 255 / .86 * w,
      0,
      a[i] - (z[i] - a[i]) * .13 / .86,
    ],
    0, 0, 0, 1, 0, //
  ]);
}

/// A badge's stamp, its name lettered in the drawing.
class BadgeStamp extends StatelessWidget {
  const BadgeStamp(this.id, {super.key, required this.size, required this.earned});

  final String id;
  final double size;
  final bool earned;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: '${_info[id]!.title} badge${earned ? '' : ', not earned yet'}',
    child: SvgPicture.asset(
      'assets/badges/$id.svg',
      width: size,
      height: size,
      excludeFromSemantics: true,
      renderingStrategy: RenderingStrategy.raster, // hundreds of shapes: drawn once, not on every scroll frame
      colorFilter: earned ? null : _lockedInk(Paper.t.dark),
    ),
  );
}

/// Badges on Statistics: three stamps, See All, and the badge you are closest to.
class BadgesCard extends StatelessWidget {
  const BadgesCard({super.key, required this.badges, required this.onAll});

  final List<BadgeItem> badges;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) {
    final shown = showcase(badges);
    final near = nextBadge(badges);
    final next = shown.contains(near) ? null : near; // already among the three
    return StatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CardHead('Badges', link: 'See All', linkKey: const Key('stats-badges-all'), onLink: onAll),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, c) => Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [for (final b in shown) _Tap(b, size: min(102, (c.maxWidth - 16) / 3))],
            ),
          ),
          if (next != null) ...[
            const SizedBox(height: 18),
            hairline(),
            const SizedBox(height: 16),
            Row(
              children: [
                _Tap(next, size: 64),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(toGo(next), style: StatTxt.line),
                      const SizedBox(height: 7),
                      Meter(value: next.share, height: 6),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A stamp that opens its sheet.
class _Tap extends StatelessWidget {
  const _Tap(this.badge, {required this.size});

  final BadgeItem badge;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Pressable(
      onTap: () => showBadgeSheet(context, badge),
      child: BadgeStamp(badge.id, size: size, earned: badge.earned),
    ),
  );
}

/// Badge: how it is earned, and when it was or how far along you are.
Future<void> showBadgeSheet(BuildContext context, BadgeItem b) {
  final date = b.day == null ? null : dayDate(b.day!);
  return showBtSheet<void>(
    context,
    title: 'Badge',
    builder: (context, _) => Column(
      key: Key('badge-sheet-${b.id}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 6),
        BadgeStamp(b.id, size: 160, earned: b.earned),
        const SizedBox(height: 14),
        Text(b.info.title, style: Txt.largeTitle.copyWith(fontSize: 24, height: 1.2)),
        const SizedBox(height: 8),
        Text(
          b.info.how,
          textAlign: TextAlign.center,
          style: Txt.body.copyWith(fontSize: 15, color: Paper.fg2),
        ),
        const SizedBox(height: 12),
        if (b.earned)
          Text(
            date == null ? 'Earned' : 'Earned ${date.day} ${months[date.month - 1]} ${date.year}',
            style: weight(Txt.footnote, 500).copyWith(color: Paper.accent),
          )
        else if (b.counts) ...[
          Meter(value: b.share, height: 8, width: 240),
          const SizedBox(height: 10),
          Text(progressWords(b), style: weight(Txt.footnote, 500)),
        ],
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: b.earned
              ? PillButton(
                  key: const Key('badge-share'),
                  label: 'Share',
                  height: 52,
                  onTap: () => _screen
                      .invokeMethod<void>('share', 'I earned the ${b.info.title} badge on Booktale.')
                      .catchError((_) {}),
                )
              : SoftButton(label: 'Done', onTap: () => Navigator.of(context).pop()),
        ),
      ],
    ),
  );
}

/// Badges, from See All: every family, then your records.
class BadgesPage extends StatefulWidget {
  const BadgesPage({super.key});

  @override
  State<BadgesPage> createState() => _BadgesPageState();
}

class _BadgesPageState extends State<BadgesPage> {
  BadgesView? _v;

  @override
  void initState() {
    super.initState();
    statsBadges(offsetMinutes: tzOffset).then((v) {
      if (mounted) setState(() => _v = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    final help = helpButton(context, 'About Badges', faq: badgesFaq);
    if (v == null) return TitlePage(key: const Key('badges-page'), action: help, children: [pageTitle('Badges')]);
    final families = <String, List<BadgeItem>>{};
    for (final b in v.badges) {
      (families[b.info.family] ??= []).add(b);
    }
    final cards = [
      for (final MapEntry(key: name, value: list) in families.entries) BadgeFamily(name, list),
      RecordsCard(v: v),
    ];
    final tablet = isTablet(context) && !SplitDetail.inside(context);
    return TitlePage(
      key: const Key('badges-page'),
      action: help,
      children: [
        pageTitle('Badges', '${v.badges.where((b) => b.earned).length} of ${v.badges.length} earned'),
        if (tablet)
          for (var i = 0; i < cards.length; i += 2)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: cards[i]),
                  const SizedBox(width: 18),
                  Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox()),
                ],
              ),
            )
        else
          for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 16), child: c),
      ],
    );
  }
}

/// One family: stamps three to a row, each with its goal and how far along it is.
class BadgeFamily extends StatelessWidget {
  const BadgeFamily(this.name, this.badges, {super.key});

  final String name;
  final List<BadgeItem> badges;

  @override
  Widget build(BuildContext context) => StatCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CardHead(name),
        for (var i = 0; i < badges.length; i += 3) ...[
          SizedBox(height: i == 0 ? 14 : 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var j = i; j < i + 3; j++) ...[
                if (j > i) const SizedBox(width: 8),
                Expanded(child: j < badges.length ? _cell(context, badges[j]) : const SizedBox()),
              ],
            ],
          ),
        ],
      ],
    ),
  );

  Widget _cell(BuildContext context, BadgeItem b) => Semantics(
    button: true,
    child: Pressable(
      key: Key('badge-${b.id}'),
      onTap: () => showBadgeSheet(context, b),
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, c) => BadgeStamp(b.id, size: min(102, c.maxWidth), earned: b.earned),
          ),
          const SizedBox(height: 8),
          Text(
            b.info.caption,
            textAlign: TextAlign.center,
            style: Txt.caption.copyWith(color: b.earned ? Paper.fg : Paper.fg2, height: 16 / 12),
          ),
          if (b.counts) ...[
            const SizedBox(height: 8),
            Meter(value: b.share, width: 64),
            const SizedBox(height: 4),
            Text(
              progressWords(b),
              textAlign: TextAlign.center,
              style: Txt.caption.copyWith(height: 16 / 12),
            ),
          ],
        ],
      ),
    ),
  );
}

/// Records: your bests over everything you read.
class RecordsCard extends StatelessWidget {
  const RecordsCard({super.key, required this.v});

  final BadgesView v;

  @override
  Widget build(BuildContext context) {
    Widget tile(String label, String? value, String sub, [List<BookItem> books = const []]) => Expanded(
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: StatTxt.small),
            const SizedBox(height: 3),
            Text(value ?? '–', style: StatTxt.head),
            const SizedBox(height: 3),
            Text(sub, style: StatTxt.small),
            if (books.isNotEmpty) ...[
              const SizedBox(height: 9),
              Row(
                children: [
                  for (final (i, b) in books.indexed) ...[
                    if (i > 0) const SizedBox(width: 4),
                    CoverThumb(b, width: 24),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
    Widget row(List<Widget> tiles) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [tiles[0], const SizedBox(width: 12), tiles[1]],
      ),
    );
    String count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
    final day = v.biggestDay, binge = v.binge, month = v.month;
    return StatCard(
      key: const Key('badges-records'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CardHead('Records'),
          const SizedBox(height: 14),
          row([
            tile(
              'Biggest day',
              day == null ? null : shortDay(day.day),
              day == null ? 'Nothing read yet' : '${hoursMinutes(day.seconds)} · ${count(day.chapters, 'chapter')}',
              day?.books ?? const [],
            ),
            tile(
              'Biggest binge',
              binge == null ? null : count(binge.chapters, 'chapter'),
              binge?.book.title ?? 'Of one novel in a day',
              binge == null ? const [] : [binge.book],
            ),
          ]),
          const SizedBox(height: 12),
          row([
            tile(
              'Longest streak',
              v.bestStreak == 0 ? null : count(v.bestStreak, 'day'),
              v.streakFrom == null ? 'Days in a row' : dayRange(v.streakFrom!, v.streakTo!),
            ),
            tile(
              'Most in a month',
              month == null ? null : count(month.novels, 'novel'),
              month == null ? 'Novels in a month' : '${months[month.month - 1]} ${month.year}',
              month?.books ?? const [],
            ),
          ]),
        ],
      ),
    );
  }
}
