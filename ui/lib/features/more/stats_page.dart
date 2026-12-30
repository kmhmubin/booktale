import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show BookItem;
import '../../src/rust/api/stats.dart';
import '../../theme/components.dart';
import '../../theme/faq.dart' show helpButton;
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover, openBook;
import 'badges.dart';
import 'settings_help.dart' show statsFaq;
import 'stats_cards.dart';
import 'stats_charts.dart';
import 'stats_extras.dart' show RecapBanner, showDailyGoalSheet;
import 'stats_screens.dart';
import 'streak_page.dart';

extension StatsPrefsCopy on StatsPrefs {
  StatsPrefs copy({int? goalMinutes, int? streakGoal}) => StatsPrefs(
    goalMinutes: goalMinutes ?? this.goalMinutes,
    streakGoal: streakGoal ?? this.streakGoal,
    restNoticeDay: restNoticeDay,
  );
}

int get tzOffset => DateTime.now().timeZoneOffset.inMinutes;

/// "6h 12m", "45m".
String hoursMinutes(int seconds) {
  final m = seconds ~/ 60;
  return m < 60 ? '${m}m' : '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';
}

/// "9,860"; past 100k, "890k".
String commas(int n) {
  if (n >= 100000) return '${(n / 1000).round()}k';
  final s = '$n';
  return s.length <= 3 ? s : '${s.substring(0, s.length - 3)},${s.substring(s.length - 3)}';
}

/// "890k", "42".
String compact(int n) => n >= 1000000
    ? '${(n / 1000000).toStringAsFixed(1)}M'
    : n >= 1000
    ? '${(n / 1000).round()}k'
    : '$n';

const months = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];
const shortMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

DateTime dayDate(int day) => DateTime.utc(1970).add(Duration(days: day));

/// "Nov 14", "Jan 18, 2025" (other years).
String shortDay(int day, {bool year = false}) {
  final d = dayDate(day);
  return '${shortMonths[d.month - 1]} ${d.day}${year ? ', ${d.year}' : ''}';
}

/// "Oct 2 – 22", "Nov 30 – Dec 6".
String dayRange(int a, int b) {
  final x = dayDate(a), y = dayDate(b);
  return x.month == y.month && x.year == y.year
      ? '${shortMonths[x.month - 1]} ${x.day} – ${y.day}'
      : '${shortMonths[x.month - 1]} ${x.day} – ${shortMonths[y.month - 1]} ${y.day}';
}

/// "9\u00a0pm": a no-break space keeps it on one line.
String clock(int h) => h == 0
    ? '12\u00a0am'
    : h < 12
    ? '$h\u00a0am'
    : h == 12
    ? '12\u00a0pm'
    : '${h - 12}\u00a0pm';

/// "this week", "this month", "this year", "all time".
String rangeWords(StatsRange r) => switch (r) {
  StatsRange.week => 'this week',
  StatsRange.month => 'this month',
  StatsRange.year => 'this year',
  StatsRange.all => 'all time',
};

String cap(String s) => s[0].toUpperCase() + s.substring(1);

/// "This Week", "All Time".
String rangeTitle(StatsRange r) => r == StatsRange.all ? 'All Time' : 'This ${cap(rangeWords(r).substring(5))}';

TextStyle weight(TextStyle s, int w) =>
    s.copyWith(fontWeight: FontWeight.values[w ~/ 100 - 1], fontVariations: [FontVariation.weight(w.toDouble())]);

/// Figma text styles with "normal" leading, used across the Statistics cards.
abstract final class StatTxt {
  static TextStyle get head => Txt.headline.copyWith(height: 1.2); // 17 semibold
  static TextStyle get link => weight(Txt.button, 400).copyWith(color: Paper.accent, height: 1.2); // 15 regular accent
  static TextStyle get note => Txt.footnote.copyWith(height: 1.2); // 13 fg2
  static TextStyle get line => weight(Txt.button, 500).copyWith(height: 1.2); // 15 medium
  static TextStyle get row => weight(Txt.button, 400).copyWith(height: 1.2); // 15 regular
  static TextStyle get small => weight(Txt.caption, 400).copyWith(height: 1.2); // 12 regular fg2
  static TextStyle get tiny => Txt.caption.copyWith(fontSize: 11, height: 1.2); // 11 medium fg2
  static TextStyle get number => Txt.section.copyWith(height: 1.2, letterSpacing: 0); // 20 semibold
  static TextStyle get period => Txt.button; // period switch: 15 semibold
}

/// A Statistics card: bg-raised, radius 20.
class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(18, 16, 18, 18)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
    child: child,
  );
}

/// Card title with a "See All" link or a grey note on the right.
class CardHead extends StatelessWidget {
  const CardHead(this.title, {super.key, this.note, this.link, this.onLink, this.linkKey});

  final String title;
  final String? note, link;
  final VoidCallback? onLink;
  final Key? linkKey;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(title, style: StatTxt.head)),
      if (note != null) Text(note!, style: StatTxt.note),
      if (link != null)
        GestureDetector(
          key: linkKey,
          behavior: HitTestBehavior.opaque,
          onTap: onLink,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(link!, style: StatTxt.link),
          ),
        ),
    ],
  );
}

/// Week · Month · Year · All Time (Figma 7.3 period switch).
class PeriodSwitch extends StatelessWidget {
  const PeriodSwitch({super.key, required this.range, required this.onChanged});

  final StatsRange range;
  final ValueChanged<StatsRange> onChanged;

  @override
  Widget build(BuildContext context) => Segments(
    labels: const ['Week', 'Month', 'Year', 'All Time'],
    index: range.index,
    style: StatTxt.period,
    onChanged: (i) => onChanged(StatsRange.values[i]),
  );
}

/// A cover at a fixed size; a grey box when there is none.
class CoverThumb extends StatelessWidget {
  const CoverThumb(this.book, {super.key, required this.width, this.radius = 4});

  final BookItem? book;
  final double width, radius;

  @override
  Widget build(BuildContext context) {
    final b = book;
    return SizedBox(
      width: width,
      height: width * 1.5,
      child: b == null
          ? DecoratedBox(
              decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(radius)),
            )
          : BookCover(title: b.title, path: b.coverPath, url: b.coverUrl, radius: radius),
    );
  }
}

/// A thin track with an accent fill (time against the most-read novel, streak against your best).
class Meter extends StatelessWidget {
  const Meter({super.key, required this.value, this.height = 4, this.width, this.minFill = 0});

  final double value, height;
  final double? width;

  /// Shown even at 0: the start dot in "Read today to start one" (Figma 7.10).
  final double minFill;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: LayoutBuilder(
      builder: (context, c) => Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(height / 2)),
            ),
          ),
          Container(
            width: max(minFill, c.maxWidth * value.clamp(0, 1)),
            height: height,
            decoration: BoxDecoration(color: Paper.t.accent, borderRadius: BorderRadius.circular(height / 2)),
          ),
        ],
      ),
    ),
  );
}

Widget hairline() => Container(height: 1, color: Paper.sep);

/// Ranked Most Read row (Figma 7.3, 7.9): rank, cover, title, author · time, time against #1.
class MostReadRow extends StatelessWidget {
  const MostReadRow({super.key, required this.rank, required this.item, required this.top});

  final int rank;
  final MostRead item;
  final int top;

  @override
  Widget build(BuildContext context) {
    final b = item.book;
    return GestureDetector(
      key: Key('most-read-${b.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => openBook(context, b),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              child: Text(
                '$rank',
                textAlign: TextAlign.center,
                style: Txt.button.copyWith(color: Paper.fg2, height: 1.2),
              ),
            ),
            const SizedBox(width: 12),
            CoverThumb(b, width: 40, radius: 6),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(b.title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Text(
                    [if (b.author case final a? when a.isNotEmpty) a, hoursMinutes(item.seconds)].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.footnote,
                  ),
                  const SizedBox(height: 4),
                  Meter(value: item.seconds / max(1, top)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            BtIcon('chev-right', size: 15, color: Paper.fg2),
          ],
        ),
      ),
    );
  }
}

/// Most Read rows; the separators start where the titles do.
List<Widget> mostReadRows(List<MostRead> list) => [
  for (final (i, m) in list.indexed) ...[
    if (i > 0) Padding(padding: const EdgeInsets.only(left: 90), child: hairline()),
    MostReadRow(rank: i + 1, item: m, top: list.first.seconds),
  ],
];

/// Statistics: today, then the chosen period, then everything (docs/superpowers/specs/2026-12-29-stats-redesign-design.md).
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  var _range = StatsRange.week;
  StatsView? _v;
  OverallView? _o;
  BadgesView? _b;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (_, o, b) = await (
      _loadPeriod(),
      statsOverall(offsetMinutes: tzOffset),
      statsBadges(offsetMinutes: tzOffset),
    ).wait;
    if (mounted) {
      setState(() {
        _o = o;
        _b = b;
      });
    }
  }

  Future<void> _loadPeriod() async {
    final range = _range;
    final v = await statsView(range: range, offsetMinutes: tzOffset);
    if (mounted && range == _range) setState(() => _v = v); // a later tap wins
  }

  Future<void> _editGoal() async {
    if (await showDailyGoalSheet(context, _v!.goalMinutes)) _load();
  }

  Future<void> _push(Widget page) => SplitDetail.navigator(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final v = _v, o = _o, b = _b;
    final tablet = isTablet(context) && !SplitDetail.inside(context); // More's split detail is phone-wide
    final help = helpButton(context, 'About Statistics', faq: statsFaq);
    if (v == null || o == null || b == null) {
      return TitlePage(key: const Key('stats-page'), action: help, children: [pageTitle('Statistics')]);
    }
    final today = TodayCard(
      key: const Key('stats-goal'),
      v: v,
      onEdit: _editGoal,
      onStreak: () => _push(const StreakPage()).then((_) => _load()),
    );
    final period = PeriodSwitch(
      range: _range,
      onChanged: (r) {
        setState(() => _range = r);
        _loadPeriod();
      },
    );
    final time = TimeCard(key: const Key('stats-chart'), v: v, range: v.range);
    final hours = v.mostRead.isEmpty
        ? null
        : HoursCard(
            key: const Key('stats-hours'),
            v: v,
            onAll: () => _push(MostReadPage(range: _range)),
          );
    final badges = BadgesCard(
      key: const Key('stats-badges'),
      badges: b.badges,
      onAll: () => _push(const BadgesPage()).then((_) => _load()),
    );
    // Nothing ever read: no patterns to show yet.
    final read = b.biggestDay != null;
    final rhythm = RhythmCard(key: const Key('stats-rhythm'), o: o, goalMinutes: v.goalMinutes);
    final strength = StrengthCard(key: const Key('stats-strength'), o: o);
    final overall = Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
      child: Text('Overall', style: Txt.section),
    );
    final c = v.libraryCounts;
    final library = c[0] == 0
        ? null
        : '${commas(c[0])} in library · ${commas(c[1])} started · ${commas(c[2])} finished';
    Widget pair(Widget a, Widget? b) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: a),
        const SizedBox(width: 18),
        Expanded(child: b ?? const SizedBox()),
      ],
    );
    final cards = tablet
        ? [
            pair(today, badges),
            period,
            pair(time, hours),
            if (read) ...[overall, pair(rhythm, strength)],
          ]
        : [
            today,
            period,
            time,
            ?hours,
            if (read) ...[overall, rhythm, strength],
            badges,
          ];
    return TitlePage(
      key: const Key('stats-page'),
      action: help,
      children: [
        pageTitle('Statistics', library),
        for (final (i, c) in [const RecapBanner(), ...cards].indexed)
          Padding(
            // The banner brings its own gap, and only when it shows.
            padding: EdgeInsets.fromLTRB(tablet ? 8 : 0, i < 2 ? 0 : (tablet ? 18 : 16), tablet ? 8 : 0, 0),
            child: c,
          ),
      ],
    );
  }
}
