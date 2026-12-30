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
/// In the core's order, which is the page's order. A caption fits one line of a third of a small phone's card
/// (`stats_test.dart` measures it); the sheet has the full rule.
const badgeCatalog = [
  BadgeInfo('once-upon-a-time', 'Getting Started', 'Once Upon a Time', 'First chapter', 'Read your first chapter.'),
  BadgeInfo('first-find', 'Getting Started', 'First Find', 'Add a novel', 'Add a novel from one of your sources.'),
  BadgeInfo('new-shelf', 'Getting Started', 'New Shelf', 'First shelf', 'Make a shelf of your own.'),
  BadgeInfo('the-end', 'Getting Started', 'The End', 'Finish a novel', 'Finish your first novel.'),
  BadgeInfo('first-mark', 'Getting Started', 'First Mark', 'First highlight', 'Highlight a line you like.'),
  BadgeInfo('good-ears', 'Getting Started', 'Good Ears', 'Listen 10 min', 'Listen to novels for 10 minutes on this device.', 'minute', 'minutes'),
  BadgeInfo('first-page', 'Streaks', 'First Page', '3-day streak', 'Meet your goal 3 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('first-week', 'Streaks', 'First Week', '7-day streak', 'Meet your goal 7 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('page-turner', 'Streaks', 'Page Turner', '14-day streak', 'Meet your goal 14 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('month', 'Streaks', 'Month Strong', '30-day streak', 'Meet your goal 30 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('plot-twist', 'Streaks', 'Plot Twist', '50-day streak', 'Meet your goal 50 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('slow-burn', 'Streaks', 'Slow Burn', '75-day streak', 'Meet your goal 75 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('hundred-days', 'Streaks', 'Hundred Days', '100-day streak', 'Meet your goal 100 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('cliffhanger', 'Streaks', 'Cliffhanger', '150-day streak', 'Meet your goal 150 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('second-volume', 'Streaks', 'Second Volume', '200-day streak', 'Meet your goal 200 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('full-circle', 'Streaks', 'Full Circle', '365-day streak', 'Meet your goal 365 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('living-legend', 'Streaks', 'Living Legend', '500-day streak', 'Meet your goal 500 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('nights', 'Streaks', '1,001 Nights', '1,001-day streak', 'Meet your goal 1,001 days in a row. Rest days keep it going.', 'day', 'days'),
  BadgeInfo('tiny-nibble', 'Milestones', 'Tiny Nibble', '10k words', 'Read 10,000 words.', 'word', 'words'),
  BadgeInfo('snack-cat', 'Milestones', 'Snack Cat', '100k words', 'Read 100,000 words.', 'word', 'words'),
  BadgeInfo('fat-cat', 'Milestones', 'Fat Cat', '1 million words', 'Read 1 million words.', 'word', 'words'),
  BadgeInfo('chonky-cat', 'Milestones', 'Chonky Cat', '5 million words', 'Read 5 million words.', 'word', 'words'),
  BadgeInfo('mega-chonk', 'Milestones', 'Mega Chonk', '10 million words', 'Read 10 million words.', 'word', 'words'),
  BadgeInfo('absolute-unit', 'Milestones', 'Absolute Unit', '25 million words', 'Read 25 million words.', 'word', 'words'),
  BadgeInfo('bookworm', 'Milestones', 'Bookworm', '100 chapters', 'Read 100 chapters of any novels.', 'chapter', 'chapters'),
  BadgeInfo('library', 'Milestones', 'Library Card', '1,000 chapters', 'Read 1,000 chapters of any novels.', 'chapter', 'chapters'),
  BadgeInfo('deep-reader', 'Milestones', 'Deep Reader', '10,000 chapters', 'Read 10,000 chapters of any novels.', 'chapter', 'chapters'),
  BadgeInfo('finisher', 'Milestones', 'Finisher', 'Finish 10 novels', 'Finish 10 novels. Short ones count too.', 'novel', 'novels'),
  BadgeInfo('explorer', 'Milestones', 'Explorer', 'Start 25 novels', 'Read at least one chapter of 25 novels.', 'novel', 'novels'),
  BadgeInfo('grand-shelf', 'Milestones', 'Grand Shelf', 'Start 100 novels', 'Read at least one chapter of 100 novels.', 'novel', 'novels'),
  BadgeInfo('night-owl', 'Habits', 'Night Owl', '20 nights', 'Read after 11 pm on 20 nights.', 'night', 'nights'),
  BadgeInfo('early-bird', 'Habits', 'Early Bird', '20 mornings', 'Read between 4 and 7 am on 20 mornings.', 'morning', 'mornings'),
  BadgeInfo('weekender', 'Habits', 'Weekender', '8 full weekends', 'Read on both Saturday and Sunday, 8 times.', 'weekend', 'weekends'),
  BadgeInfo('cat-nap', 'Habits', 'Cat Nap', '10 afternoons', 'Read between 12 and 5 pm on 10 days.', 'afternoon', 'afternoons'),
  BadgeInfo('slow-sunday', 'Habits', 'Slow Sunday', '10 Sundays', 'Read on 10 Sundays.', 'Sunday', 'Sundays'),
  BadgeInfo('lap-cat', 'Habits', 'Lap Cat', '7 days, 1 novel', 'Read the same novel 7 days in a row.', 'day', 'days'),
  BadgeInfo('no-rush', 'Habits', 'No Rush', '90 days, 1 novel', 'Read the same novel on 90 different days.', 'day', 'days'),
  BadgeInfo('fresh-start', 'Habits', 'Fresh Start', 'Read on Jan 1', 'Read on the first day of a year.'),
  BadgeInfo('comeback', 'Habits', 'Comeback', '60 days away', 'Come back to reading after 60 days away.'),
  BadgeInfo.hours('marathon', 'Adventures', 'Marathon', '3 hours in a day', 'Read for 3 hours in one day.'),
  BadgeInfo('binge', 'Adventures', 'Binge', '50 in one day', 'Read 50 chapters in one day.', 'chapter', 'chapters'),
  BadgeInfo('world-hopper', 'Adventures', 'World Hopper', 'Read 5 genres', 'Read novels from 5 different genres.', 'genre', 'genres'),
  BadgeInfo.hours('true-fan', 'Adventures', 'True Fan', '100h, 1 genre', 'Spend 100 hours in one genre.'),
  BadgeInfo.hours('good-listener', 'Adventures', 'Good Listener', 'Listen 10 hours', 'Listen to novels for 10 hours on this device.'),
  BadgeInfo('curious-cat', 'Adventures', 'Curious Cat', '5 new in a week', 'Start 5 novels in one week, Monday to Sunday.', 'novel', 'novels'),
  BadgeInfo('nine-lives', 'Adventures', 'Nine Lives', 'Revive 9 novels', 'Go back to 9 novels you left for 30 days or more.', 'novel', 'novels'),
  BadgeInfo.hours('top-cat', 'Adventures', 'Top Cat', 'Best month yet', 'Read more in a month than in any month before it.'),
  BadgeInfo.hours('big-appetite', 'Adventures', 'Big Appetite', 'Read 100 hours', 'Read for 100 hours in all.'),
  BadgeInfo('speedy-bunny', 'Adventures', 'Speedy Bunny', 'Finish in a week', 'Finish a novel of 10 or more chapters within 7 days.'),
  BadgeInfo('loyal-friend', 'Adventures', 'Loyal Friend', '500 in 1 novel', 'Read 500 chapters of the same novel.', 'chapter', 'chapters'),
  BadgeInfo('long-road', 'Adventures', 'Long Road', 'Finish 1,000 ch.', 'Finish a novel of 1,000 chapters or more.'),
  BadgeInfo('zoomies', 'Secrets', '3 am Zoomies', 'Read at 3 am', 'Read between 3 and 4 in the morning.'),
  BadgeInfo('cat-loaf', 'Secrets', 'Cat Loaf', '6 hours in a day', 'Read for 6 hours in one day.'),
  BadgeInfo('touched-grass', 'Secrets', 'Touched Grass', '3 days off', 'Take 3 days off from reading, then come back.'),
];
// dart format on

final _info = {for (final b in badgeCatalog) b.id: b};

/// What a streak badge says when you open it.
const _lines = {
  'first-page': 'Every story starts here.',
  'first-week': 'A whole week of reading.',
  'page-turner': 'You can’t stop now.',
  'month': 'A whole month of reading.',
  'plot-twist': 'Nobody saw this coming.',
  'slow-burn': 'Worth every day.',
  'hundred-days': 'Three numbers long.',
  'cliffhanger': 'Hold on tight.',
  'second-volume': 'One book wasn’t enough.',
  'full-circle': 'A year of stories.',
  'living-legend': 'They tell stories about you.',
  'nights': 'The greatest reader of all.',
};

/// Badges that count the same thing, one after the other: only the next step shows a bar.
const _ladders = [
  [
    'first-page', 'first-week', 'page-turner', 'month', 'plot-twist', 'slow-burn', //
    'hundred-days', 'cliffhanger', 'second-volume', 'full-circle', 'living-legend', 'nights',
  ],
  ['tiny-nibble', 'snack-cat', 'fat-cat', 'chonky-cat', 'mega-chonk', 'absolute-unit'],
  ['bookworm', 'library', 'deep-reader'],
  ['explorer', 'grand-shelf'],
];

/// Badge id -> the step before it.
final _before = {
  for (final l in _ladders)
    for (var i = 1; i < l.length; i++) l[i]: l[i - 1],
};

extension on BadgeItem {
  BadgeInfo get info => _info[id]!;
  double get share => progress / max(1, target);

  /// Comeback and one-step badges show no bar: there is no half of them.
  bool get counts => !earned && info.one.isNotEmpty;

  /// Shown as a question mark until you find it.
  bool get secret => !earned && info.family == 'Secrets';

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
  final close = all.where((b) => !b.earned && !b.secret).toList()
    ..sort((a, b) => by(a, b, a.canBeNext ? a.share : -1, b.canBeNext ? b.share : -1));
  return [...earned, ...close].take(3).toList();
}

/// Three for a card on the Badges page: the two you earned last, then the closest one.
List<BadgeItem> firstThree(List<BadgeItem> all) {
  if (all.length <= 3) return all;
  final order = {for (final (i, b) in all.indexed) b.id: i};
  final earned = all.where((b) => b.earned).toList()
    ..sort(
      (a, b) =>
          (b.day ?? -1) != (a.day ?? -1) ? (b.day ?? -1).compareTo(a.day ?? -1) : order[b.id]!.compareTo(order[a.id]!),
    );
  final later = waiting(all);
  double near(BadgeItem b) => later.contains(b.id) ? -1 : (b.counts ? b.share : 0);
  final close = all.where((b) => !b.earned).toList()
    ..sort((a, b) => near(b) != near(a) ? near(b).compareTo(near(a)) : order[a.id]!.compareTo(order[b.id]!));
  final won = earned.take(max(2, 3 - close.length)).toList();
  return [...won.reversed, ...close.take(3 - won.length)];
}

/// Steps of a ladder that wait for the step before them.
Set<String> waiting(List<BadgeItem> all) {
  final open = {
    for (final b in all)
      if (!b.earned) b.id,
  };
  return open.where((id) => open.contains(_before[id])).toSet();
}

/// "3 more weekends to Weekender".
String toGo(BadgeItem b) {
  final left = b.target - b.progress;
  final n = b.info.hours ? (left / 60).ceil() : left;
  return '${_grouped(n)} more ${n == 1 ? b.info.one : b.info.many} to ${b.info.title}';
}

/// "850", "450k", "3.2M": rounded down, so a goal never looks reached early.
String _short(int n) => switch (n) {
  >= 1000000 => '${n ~/ 1000000}${n ~/ 100000 % 10 == 0 ? '' : '.${n ~/ 100000 % 10}'}M',
  >= 1000 => '${n ~/ 1000}k',
  _ => '$n',
};

/// "5 of 8", "38 of 100 hours", "3.2M of 5M".
String progressWords(BadgeItem b) => b.target >= 100000
    ? '${_short(b.progress)} of ${_short(b.target)}'
    : b.info.hours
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

  bool get _secret => !earned && _info[id]!.family == 'Secrets';

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: '${_secret ? 'Secret' : _info[id]!.title} badge${earned ? '' : ', not earned yet'}',
    child: SvgPicture.asset(
      'assets/badges/$id${_secret ? '-secret' : ''}.svg',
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
        Text(
          b.secret ? 'Secret Badge' : b.info.title,
          textAlign: TextAlign.center,
          style: Txt.largeTitle.copyWith(fontSize: 24, height: 1.2),
        ),
        const SizedBox(height: 8),
        if (_lines[b.id] case final line?) ...[
          Text(line, textAlign: TextAlign.center, style: weight(Txt.body, 500).copyWith(fontSize: 15)),
          const SizedBox(height: 4),
        ],
        Text(
          b.secret ? 'Keep reading to find out what it is.' : b.info.how,
          textAlign: TextAlign.center,
          style: Txt.body.copyWith(fontSize: 15, color: Paper.fg2),
        ),
        const SizedBox(height: 12),
        if (b.earned)
          Text(
            [
              date == null ? 'Earned' : 'Earned ${date.day} ${months[date.month - 1]} ${date.year}',
              if (b.times > 1) '${b.times} times',
            ].join(' · '),
            textAlign: TextAlign.center,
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
                  if (i + 1 < cards.length) ...[const SizedBox(width: 18), Expanded(child: cards[i + 1])],
                ],
              ),
            )
        else
          for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 16), child: c),
      ],
    );
  }
}

/// One family: how many you have, three badges, and Show All for the rest.
class BadgeFamily extends StatefulWidget {
  const BadgeFamily(this.name, this.badges, {super.key});

  final String name;
  final List<BadgeItem> badges;

  @override
  State<BadgeFamily> createState() => _BadgeFamilyState();
}

class _BadgeFamilyState extends State<BadgeFamily> with AutomaticKeepAliveClientMixin {
  var _open = false;

  /// An opened card stays open when you scroll away and back.
  @override
  bool get wantKeepAlive => _open;

  void _toggle() {
    setState(() => _open = !_open);
    updateKeepAlive();
    if (_open) return;
    // Show Less sits at the bottom of a tall card: bring the card's top back, or you land in the middle of the next ones.
    final top = (context.findRenderObject()! as RenderBox).localToGlobal(Offset.zero).dy;
    final header = MediaQuery.paddingOf(context).top + 60;
    final page = Scrollable.maybeOf(context)?.position;
    if (page == null || top >= header) return;
    final to = max(0.0, page.pixels + top - header);
    MediaQuery.disableAnimationsOf(context)
        ? page.jumpTo(to)
        : page.animateTo(to, duration: Motion.page, curve: Motion.curve);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final all = widget.badges;
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : Motion.page;
    return LayoutBuilder(
      builder: (context, c) => _card(all, time, c.maxWidth < 326 ? 12 : 18), // two on an upright tablet are narrow
    );
  }

  Widget _card(List<BadgeItem> all, Duration time, double side) {
    return StatCard(
      padding: EdgeInsets.fromLTRB(side, 16, side, all.length > 3 ? 4 : 18), // Show All brings its own space
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardHead(widget.name, note: '${all.where((b) => b.earned).length} of ${all.length}'),
          const SizedBox(height: 14),
          ClipRect(
            child: animatedSize(
              duration: time,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: time,
                switchInCurve: const Threshold(0), // the new badges stand; the old ones fade off them
                switchOutCurve: const Interval(0.5, 1), // in half the time, or their words overlap for long
                layoutBuilder: (now, old) => Stack(
                  clipBehavior: Clip.none, // the ClipRect cuts them as the card closes, not the shorter grid
                  children: [
                    ?now,
                    for (final o in old) Positioned(top: 0, left: 0, right: 0, child: ExcludeSemantics(child: o)),
                  ],
                ),
                child: BadgeGrid(_open ? all : firstThree(all), key: ValueKey(_open), later: waiting(all)),
              ),
            ),
          ),
          if (all.length > 3) ...[
            const SizedBox(height: 14),
            hairline(),
            Semantics(
              button: true,
              expanded: _open,
              child: Pressable(
                key: Key('badges-more-${widget.name}'),
                onTap: _toggle,
                child: SizedBox(
                  height: 48,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(_open ? 'Show Less' : 'Show All', style: StatTxt.link),
                      const SizedBox(width: 4),
                      BtIcon(_open ? 'chev-up' : 'chev-down', size: 16, color: Paper.accent),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Stamps three to a row, each with its goal and how far along it is.
/// Every badge has the same lines, and a line that wraps moves its whole row, so nothing in a row sits off its neighbours.
class BadgeGrid extends StatelessWidget {
  const BadgeGrid(this.badges, {super.key, this.later = const {}});

  static const _gap = 4.0;

  final List<BadgeItem> badges;

  /// Badges that wait for the one before them: no bar yet.
  final Set<String> later;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final stamp = min(102.0, (c.maxWidth - 16) / 3);
      final font = c.maxWidth < 290 ? 11.0 : 12.0; // or half the captions in a narrow card wrap
      return Column(
        children: [
          for (var i = 0; i < badges.length; i += 3) ...[
            if (i > 0) const SizedBox(height: 18),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = i; j < i + 3; j++) ...[
                    if (j > i) const SizedBox(width: _gap),
                    Expanded(child: j < badges.length ? _cell(context, badges[j], stamp, font) : const SizedBox()),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget _cell(BuildContext context, BadgeItem b, double stamp, double font) {
    final bar = b.counts && !later.contains(b.id);
    return Semantics(
      button: true,
      child: Pressable(
        key: Key('badge-${b.id}'),
        onTap: () => showBadgeSheet(context, b),
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                BadgeStamp(b.id, size: stamp, earned: b.earned),
                if (b.times > 1) Positioned(top: 0, right: -4, child: _Times(b.times)),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Text(
                b.secret ? '???' : b.info.caption,
                textAlign: TextAlign.center,
                style: Txt.caption.copyWith(fontSize: font, color: b.earned ? Paper.fg : Paper.fg2),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              b.earned
                  ? (b.day == null ? 'Earned' : shortDay(b.day!, year: true))
                  : bar
                  ? progressWords(b).replaceFirst(' hours', 'h')
                  : b.secret
                  ? 'Keep reading'
                  : 'Not yet',
              textAlign: TextAlign.center,
              style: weight(Txt.caption, 400).copyWith(fontSize: font),
            ),
            const SizedBox(height: 8),
            // Its space stays when there is no bar, so every card is the same height.
            bar
                ? Meter(value: b.share, width: 64, minFill: b.progress > 0 ? 4 : 0) // a dot, not a sliver
                : const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

/// "×2" on a badge you earned again.
class _Times extends StatelessWidget {
  const _Times(this.times);

  final int times;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: Paper.accent,
      borderRadius: BorderRadius.circular(11),
      border: Border.all(color: Paper.panel, width: 2),
    ),
    child: Text(
      '×$times',
      semanticsLabel: '$times times',
      style: weight(Txt.caption, 700).copyWith(color: Paper.panel),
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
            // One line, so a long title doesn't make its row taller than the other.
            Text(
              sub,
              style: StatTxt.small.copyWith(height: 16 / 12), // a cut line clips its tails at 1.2
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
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
              day == null ? 'Nothing read yet' : '${hoursMinutes(day.seconds)} · ${day.chapters} ch',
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
