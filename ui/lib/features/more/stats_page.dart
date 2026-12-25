import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show BookItem;
import '../../src/rust/api/stats.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover, openBook;
import '../shell.dart' show HomeShell;
import 'stats_extras.dart';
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
          child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(link!, style: StatTxt.link)),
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

/// Most Read rows with 68-inset separators.
List<Widget> mostReadRows(List<MostRead> list) => [
  for (final (i, m) in list.indexed) ...[
    if (i > 0) Padding(padding: const EdgeInsets.only(left: 68), child: hairline()),
    MostReadRow(rank: i + 1, item: m, top: list.first.seconds),
  ],
];

/// Statistics (Figma 7.3 Week, 7.4 Month, 7.5 Year, 7.5b All Time, 7.6 scrolled, 7.10 empty; tablet T7.3–T7.10).
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  var _range = StatsRange.week;
  StatsView? _v;
  AchievementsView? _a;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (v, a) = await (statsView(range: _range, offsetMinutes: tzOffset), statsAchievements(offsetMinutes: tzOffset)).wait;
    if (mounted) {
      setState(() {
        _v = v;
        _a = a;
      });
    }
  }

  Future<void> _adjustGoal() async {
    if (await showDailyGoalSheet(context, _v!.goalMinutes)) _load();
  }

  void _push(Widget page) => SplitDetail.navigator(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final v = _v;
    final tablet = isTablet(context) && !SplitDetail.inside(context); // More's split detail is phone-wide
    const gap = SizedBox(height: 16);
    if (v == null) return TitlePage(key: const Key('stats-page'), children: [pageTitle('Statistics')]);
    final empty = v.seconds == 0 && v.chapters == 0;
    final today = _TodayCard(v: v, onAdjust: _adjustGoal, centered: tablet);
    final summary = _SummaryCard(
      v: v,
      range: _range,
      onRange: (r) {
        setState(() => _range = r);
        _load();
      },
    );
    final mostRead = v.mostRead.isEmpty
        ? null
        : StatCard(
            key: const Key('stats-most-read'),
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
                  child: CardHead(
                    'Most Read',
                    link: 'See All',
                    linkKey: const Key('stats-most-read-all'),
                    onLink: () => _push(MostReadPage(range: _range)),
                  ),
                ),
                ...mostReadRows(v.mostRead.take(3).toList()),
              ],
            ),
          );
    final highlights = _Highlights(v: v, range: _range, onAll: () => _push(InsightsPage(range: _range)));
    final activity = _ActivityCard(v: v);
    final a = _a;
    final achievements = a == null ? null : _AchievementsCard(a: a, onAll: () => _push(const AchievementsPage()));
    final library = _LibraryCard(counts: v.libraryCounts);
    final lifetime = Padding(
      padding: const EdgeInsets.only(top: 8, left: 4, bottom: 8),
      child: Text('Lifetime', style: StatTxt.note),
    );
    final footnote = Text(
      'Includes reading on all your synced devices.',
      textAlign: TextAlign.center,
      style: StatTxt.note,
    );
    Widget pair(Widget a, Widget? b, {bool stretch = false}) {
      final row = Row(
        crossAxisAlignment: stretch ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
        children: [
          Expanded(child: a),
          const SizedBox(width: 18),
          Expanded(child: b ?? const SizedBox()),
        ],
      );
      return stretch ? IntrinsicHeight(child: row) : row;
    }

    final children = tablet
        ? [
            const RecapBanner(),
            if (empty) ...[
              pair(today, summary),
            ] else ...[
              pair(today, highlights, stretch: true),
              const SizedBox(height: 18),
              pair(summary, mostRead),
              const SizedBox(height: 16),
              lifetime,
              pair(
                activity,
                Column(children: [?achievements, if (achievements != null) const SizedBox(height: 18), library]),
              ),
            ],
            const SizedBox(height: 18),
            footnote,
          ]
        : [
            const RecapBanner(),
            today,
            gap,
            summary,
            if (!empty) ...[
              if (mostRead != null) ...[gap, mostRead],
              if (highlights.shown) ...[gap, highlights],
              gap,
              lifetime,
              activity,
              if (achievements != null) ...[gap, achievements],
              gap,
              library,
            ],
            gap,
            footnote,
            const SizedBox(height: 8),
          ];
    return TitlePage(
      key: const Key('stats-page'),
      children: [
        pageTitle('Statistics'),
        for (final c in children) tablet ? Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: c) : c,
      ],
    );
  }
}

/// Today's ring, streak against your best, this week's dots and Adjust Goal (Figma 7.3 top).
class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.v, required this.onAdjust, this.centered = false});

  final StatsView v;
  final VoidCallback onAdjust;

  /// Tablet: the card takes its row's height and centres its content.
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final minutes = v.todaySeconds ~/ 60;
    final (streak, best) = (v.streak, v.bestStreak);
    final line = streak == 0
        ? 'Read today to start one'
        : streak >= best
        ? 'Your best streak yet'
        : '${best - streak} day${best - streak == 1 ? '' : 's'} to beat your best of $best';
    return StatCard(
      key: const Key('stats-goal'),
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 104,
            child: CustomPaint(
              painter: _Ring(
                v.goalMinutes == 0 ? (v.todaySeconds > 0 ? 1 : 0) : min(1, v.todaySeconds / (v.goalMinutes * 60)),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('$minutes', key: const Key('stats-today'), style: Txt.largeTitle),
                    Text(v.goalMinutes == 0 ? 'min today' : 'of ${v.goalMinutes} min', style: Txt.footnote),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Today', style: Txt.footnote),
                const SizedBox(height: 4),
                GestureDetector(
                  key: const Key('stats-open-streak'),
                  onTap: () => SplitDetail.navigator(context).push(MaterialPageRoute<void>(builder: (_) => const StreakPage())),
                  child: Text(
                    streak == 0 ? 'No streak yet' : '$streak day${streak == 1 ? '' : 's'} in a row',
                    key: const Key('stats-streak'),
                    style: Txt.headline,
                  ),
                ),
                const SizedBox(height: 4),
                Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: StatTxt.note),
                const SizedBox(height: 5),
                Meter(value: best == 0 ? 0 : streak / best, width: 190, minFill: 4),
                const SizedBox(height: 12),
                Row(
                  children: [
                    for (final (i, d) in v.week.indexed) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Column(
                        children: [
                          _Dot(mark: d.mark, today: d.day == v.today),
                          const SizedBox(height: 4),
                          Text('MTWTFSS'[i], style: Txt.caption),
                        ],
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                GestureDetector(
                  key: const Key('stats-adjust-goal'),
                  onTap: onAdjust,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(16)),
                    child: Text('Adjust Goal', style: weight(Txt.footnote, 600).copyWith(color: Paper.accent)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.mark, required this.today});

  final String mark;
  final bool today;

  @override
  Widget build(BuildContext context) => Container(
    width: 18,
    height: 18,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: switch (mark) {
        'done' => Paper.t.accent,
        'rest' => Paper.inverse,
        'open' when today => null,
        _ => Paper.selected,
      },
      border: mark == 'open' && today ? Border.all(color: Paper.t.accent, width: 1.5) : null,
    ),
    child: mark == 'rest' ? Center(child: BtIcon('moon', size: 11, color: Paper.onInverse)) : null,
  );
}

class _Ring extends CustomPainter {
  _Ring(this.value);

  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(5, 5, size.width - 10, size.height - 10);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, 2 * pi, false, p..color = Paper.selected);
    if (value > 0) canvas.drawArc(r, -pi / 2, 2 * pi * value, false, p..color = Paper.t.accent);
  }

  @override
  bool shouldRepaint(_Ring old) => old.value != value;
}

/// The period switch, total, chart and the three numbers (Figma 7.3–7.5b); the empty state when nothing was read
/// (7.10).
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.v, required this.range, required this.onRange});

  final StatsView v;
  final StatsRange range;
  final ValueChanged<StatsRange> onRange;

  /// "your best week since October", "↑ 38% vs last week", "about 53 full days".
  String? _compare() {
    final noun = switch (range) {
      StatsRange.week => 'week',
      StatsRange.month => 'month',
      StatsRange.year => 'year',
      StatsRange.all => '',
    };
    if (range == StatsRange.all) {
      final days = v.seconds ~/ 86400;
      return days == 0 ? null : 'about $days full day${days == 1 ? '' : 's'}';
    }
    if (v.bestEver) return 'your best $noun yet';
    if (v.bestSince case final since?) {
      final d = dayDate(since.toInt());
      return 'your best $noun since ${range == StatsRange.year ? '${d.year}' : months[d.month - 1]}';
    }
    if (v.previousSeconds == 0) return null;
    final change = ((v.seconds - v.previousSeconds) * 100 / v.previousSeconds).round();
    final now = dayDate(v.today.toInt());
    final than = switch (range) {
      StatsRange.month => months[(now.month + 10) % 12],
      StatsRange.year => '${now.year - 1}',
      _ => 'last week',
    };
    return change == 0 ? null : '${change > 0 ? '↑' : '↓'} ${change.abs()}% vs $than';
  }

  @override
  Widget build(BuildContext context) {
    final empty = v.seconds == 0 && v.chapters == 0;
    final avgDay = v.seconds ~/ max(1, v.daysSoFar);
    final total = v.seconds >= 100 * 3600 ? '${commas(v.seconds ~/ 3600)}h' : hoursMinutes(v.seconds);
    final compare = _compare();
    return StatCard(
      key: const Key('stats-chart'),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PeriodSwitch(range: range, onChanged: onRange),
          const SizedBox(height: 6),
          Text(
            '${rangeTitle(range)} · ${_rangeLabel(v, range)}',
            key: const Key('stats-range'),
            style: Txt.footnote,
          ),
          if (empty)
            _Empty(range: range)
          else ...[
            const SizedBox(height: 6),
            Text(total, key: const Key('stats-total'), style: Txt.largeTitle),
            const SizedBox(height: 6),
            Text(['Avg ${avgDay ~/ 60} min a day', ?compare].join(' · '), style: Txt.footnote),
            const SizedBox(height: 6),
            _Chart(v: v, range: range),
            const SizedBox(height: 6),
            hairline(),
            const SizedBox(height: 6),
            Row(
              children: [
                _Number(commas(v.chapters), 'Chapters'),
                const SizedBox(width: 8),
                _Number(commas(v.novels), 'Novels'),
                const SizedBox(width: 8),
                _Number(commas(v.daysRead), 'Days read'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Number extends StatelessWidget {
  const _Number(this.value, this.label);

  final String value, label;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: StatTxt.number),
        const SizedBox(height: 2),
        Text(label, style: StatTxt.small),
      ],
    ),
  );
}

/// No reading in this period (Figma 7.10).
class _Empty extends StatelessWidget {
  const _Empty({required this.range});

  final StatsRange range;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 34, 8, 8),
    child: Column(
      key: const Key('stats-empty'),
      children: [
        Container(
          width: 62,
          height: 62,
          decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
          child: Center(child: BtIcon('book-open', size: 24, color: Paper.fg)),
        ),
        const SizedBox(height: 18),
        Text(range == StatsRange.all ? 'No reading yet' : 'No reading ${rangeWords(range)} yet', style: Txt.headline),
        const SizedBox(height: 6),
        Text(
          'Open a novel and your time, chapters and highlights show up here.',
          textAlign: TextAlign.center,
          style: Txt.subhead.copyWith(color: Paper.fg2, fontSize: 15, height: 1.2),
        ),
        const SizedBox(height: 14),
        GestureDetector(
          key: const Key('stats-go-library'),
          onTap: () {
            Navigator.of(context).popUntil((r) => r.isFirst);
            HomeShell.openTab('library');
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(19)),
            child: Text('Go to Library', style: StatTxt.line.copyWith(color: Paper.accent)),
          ),
        ),
      ],
    ),
  );
}

/// Bars with gridlines at 0, half and the top, labelled on the right, and the average dashed (Figma 7.3–7.5b).
class _Chart extends StatelessWidget {
  const _Chart({required this.v, required this.range});

  final StatsView v;
  final StatsRange range;

  @override
  Widget build(BuildContext context) {
    final top = v.bars.map((b) => b.seconds).fold(0, max);
    final scale = _niceMinutes((top / 60).ceil()) * 60;
    final used = v.bars.where((b) => b.seconds > 0).length;
    final avgBar = used == 0 ? 0 : v.bars.fold(0, (n, b) => n + b.seconds) / used;
    const base = 112.0, h = 107.0, gutter = 36.0; // baseline at 112, top gridline at 5 (Figma 7.3)
    final label = Txt.caption.copyWith(fontSize: 11, height: 14 / 11, color: Paper.fg2);
    return SizedBox(
      height: 140,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final f in const [0.0, 0.5, 1.0]) ...[
            Positioned(left: 0, right: gutter, top: base - h * f, child: hairline()),
            Positioned(
              right: 0,
              width: 30,
              top: base - h * f - 7,
              child: Text(_axis((scale * f / 60).round()), textAlign: TextAlign.right, style: label),
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(right: gutter),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, b) in v.bars.indexed) ...[
                  if (i > 0) SizedBox(width: v.bars.length > 7 ? 6 : 12.5),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(
                          // A few year bars would stretch wide; keep them bar-shaped.
                          width: range == StatsRange.all ? 64 : null,
                          height: top == 0 ? 0 : max(4, h * b.seconds / scale),
                          decoration: BoxDecoration(
                            color: b.seconds == top && top > 0 ? Paper.t.accent : Paper.selected,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(b.label, maxLines: 1, style: Txt.caption),
                        const SizedBox(height: 4), // labels at 120–136, bars on the 112 baseline
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (top > 0 && avgBar > 0 && range != StatsRange.all) ...[
            Positioned(
              left: 0,
              right: gutter,
              top: base - h * avgBar / scale,
              child: CustomPaint(painter: _Dashes(), size: const Size(double.infinity, 1)),
            ),
            Positioned(left: 0, top: base - h * avgBar / scale - 17, child: Text('avg', style: Txt.caption)),
          ],
        ],
      ),
    );
  }
}

class _Dashes extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Paper.fg2
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 7) {
      canvas.drawLine(Offset(x, 0), Offset(min(x + 4, size.width), 0), p);
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => false;
}

/// Rounds a chart's top up to a value that reads well on the axis: 10m, 20m, 30m, 1h, 90m, 2h…
int _niceMinutes(int m) {
  const steps = [10, 20, 30, 60, 90, 120, 180, 240, 300, 360, 480, 600, 720, 900, 1200, 1800, 2400, 3000, 3600];
  for (final s in steps) {
    if (m <= s) return s;
  }
  // ponytail: past 60h, round up to the next 100 hours.
  return ((m / 6000).ceil()) * 6000;
}

/// "0", "45m", "90m", "2h", "2.5h", "400h".
String _axis(int minutes) => minutes == 0
    ? '0'
    : minutes <= 90
    ? '${minutes}m'
    : minutes % 60 == 0
    ? '${minutes ~/ 60}h'
    : '${(minutes / 60).toStringAsFixed(1)}h';

/// "Nov 23 – 29", "Nov 30 – Dec 6", "Nov 1 – 30", "Jan 1 – Dec 25", "since March 2024".
String _rangeLabel(StatsView v, StatsRange range) {
  final a = dayDate(v.from.toInt());
  // Week and Month show the whole stretch; Year runs to today.
  final b = range == StatsRange.year ? v.today.toInt() : v.to.toInt();
  return range == StatsRange.all ? 'since ${months[a.month - 1]} ${a.year}' : dayRange(v.from.toInt(), b);
}

/// Highlights (Figma 7.3): when you read and your top genre, each with a small picture. Show All opens Insights.
class _Highlights extends StatelessWidget {
  const _Highlights({required this.v, required this.range, required this.onAll});

  final StatsView v;
  final StatsRange range;
  final VoidCallback onAll;

  int get _parts => v.partsOfDay.fold(0, (n, s) => n + s);
  int get _genres => v.genres.fold(0, (n, g) => n + g.seconds);
  bool get shown => _parts > 0 || _genres > 0;

  @override
  Widget build(BuildContext context) {
    const names = ['Morning', 'Afternoon', 'Evening', 'Night'];
    final parts = _parts, genres = _genres;
    final most = parts == 0 ? -1 : v.partsOfDay.indexOf(v.partsOfDay.reduce(max));
    final peak = parts == 0 ? 1 : v.partsOfDay.reduce(max);
    final when = most < 0
        ? ''
        : 'You read most ${most == 3 ? 'at night' : 'in the ${names[most].toLowerCase()}'}'
              '${v.topHour == null ? '' : ', around ${clock(v.topHour!)}'}.';
    return StatCard(
      key: const Key('stats-highlights'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          CardHead('Highlights', link: 'Show All', linkKey: const Key('stats-insights'), onLink: onAll),
          if (parts > 0) ...[
            const SizedBox(height: 14),
            Text('When You Read', style: StatTxt.note),
            const SizedBox(height: 6),
            Text(when, style: StatTxt.line),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, n) in names.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      children: [
                        Container(
                          height: max(6, 40 * v.partsOfDay[i] / peak),
                          decoration: BoxDecoration(
                            color: i == most ? Paper.t.accent : Paper.selected,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(n, maxLines: 1, style: StatTxt.tiny),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ],
          if (parts > 0 && genres > 0) ...[const SizedBox(height: 14), hairline()],
          if (genres > 0) ...[
            const SizedBox(height: 14),
            Text('Top Genre', style: StatTxt.note),
            const SizedBox(height: 6),
            Text(
              '${v.genres.first.name} is ${(v.genres.first.seconds * 100 / genres).round()}% of your reading '
              '${range == StatsRange.all ? 'overall' : rangeWords(range)}.',
              style: StatTxt.line,
            ),
            const SizedBox(height: 6),
            GenreStrip(genres: v.genres, height: 20, radius: 8),
          ],
        ],
      ),
    );
  }
}

/// Top four genres in accent and Other in grey, as shares of reading time (Figma 7.3, 7.7).
class GenreStrip extends StatelessWidget {
  const GenreStrip({super.key, required this.genres, required this.height, required this.radius});

  final List<GenreShare> genres;
  final double height, radius;

  @override
  Widget build(BuildContext context) {
    final total = genres.fold(0, (n, g) => n + g.seconds);
    final top = genres.take(4).toList();
    final other = total - top.fold(0, (n, g) => n + g.seconds);
    final parts = [for (final g in top) (g.seconds, true), if (other > 0) (other, false)];
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, (secs, accent)) in parts.indexed) ...[
              if (i > 0) const SizedBox(width: 2),
              Expanded(
                flex: max(1, secs * 1000 ~/ max(1, total)),
                child: ColoredBox(color: accent ? Paper.t.accent : Paper.selected),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Reading Activity (Figma 7.6): a day a square, Monday at the top, as many weeks as fit, shaded against the goal.
class _ActivityCard extends StatelessWidget {
  const _ActivityCard({required this.v});

  final StatsView v;

  @override
  Widget build(BuildContext context) {
    final goal = max(1, v.goalMinutes) * 60;
    final today = v.today.toInt(), from = v.activityFrom.toInt();
    return StatCard(
      key: const Key('stats-activity'),
      padding: const EdgeInsets.all(18),
      child: LayoutBuilder(
        builder: (context, c) {
          final weeks = ((c.maxWidth + 3) / 16).floor().clamp(1, v.activity.length ~/ 7);
          final first = v.activity.length ~/ 7 - weeks; // first week shown
          Color? cell(int i) {
            final day = from + i;
            if (day > today) return null;
            final s = v.activity[i];
            if (s == 0) return Paper.selected;
            final a = s >= goal
                ? 1.0
                : s >= goal / 2
                ? 0.65
                : 0.35;
            return Paper.t.accent.withValues(alpha: a);
          }

          Widget square(Color? c, double size, double r) => Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(r)),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: Text('Reading Activity', style: Txt.headline)),
                  Text('Last $weeks weeks', style: Txt.footnote),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (var w = first; w < first + weeks; w++) ...[
                    if (w > first) const SizedBox(width: 3),
                    Column(
                      children: [
                        for (var d = 0; d < 7; d++) ...[
                          if (d > 0) const SizedBox(height: 3),
                          square(cell(w * 7 + d), 13, 3),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      dayRange(from + first * 7, v.activityFrom.toInt() + v.activity.length - 1),
                      style: Txt.caption.copyWith(height: 1.2),
                    ),
                  ),
                  Text('Less', style: Txt.caption),
                  for (final a in const [0.0, 0.35, 0.65, 1.0]) ...[
                    const SizedBox(width: 4),
                    square(a == 0 ? Paper.selected : Paper.t.accent.withValues(alpha: a), 10, 2),
                  ],
                  const SizedBox(width: 4),
                  Text('More', style: Txt.caption),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// "10th", "1,000th".
String ordinal(int n) {
  final t = n % 100;
  final suffix = t >= 11 && t <= 13
      ? 'th'
      : switch (n % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return '${commas(n)}$suffix';
}

/// Milestones in the order you reached them, then the next of each kind.
List<MilestoneItem> milestoneOrder(List<MilestoneItem> all) {
  final earned = all.where((m) => m.day != null).toList()..sort((a, b) => a.day!.compareTo(b.day!));
  final next = [
    for (final novel in [true, false]) ?all.where((m) => m.novel == novel && m.day == null).firstOrNull,
  ];
  return [...earned, ...next];
}

/// Achievements (Figma 7.3): the latest milestones reached, with covers. See All opens Achievements.
class _AchievementsCard extends StatelessWidget {
  const _AchievementsCard({required this.a, required this.onAll});

  final AchievementsView a;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) {
    final order = milestoneOrder(a.milestones);
    return StatCard(
      key: const Key('stats-achievements'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CardHead('Achievements', link: 'See All', linkKey: const Key('stats-achievements-all'), onLink: onAll),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, c) {
              final fit = max(1, ((c.maxWidth + 12) / 104).floor());
              final earned = order.where((m) => m.day != null).toList();
              // The latest that fit, oldest first; with room to spare, what's next.
              final shown = [...earned.skip(max(0, earned.length - fit)), ...order.where((m) => m.day == null)].take(fit);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, m) in shown.indexed) ...[
                    if (i > 0) const SizedBox(width: 12),
                    SizedBox(
                      width: 92,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ordinal(m.target),
                            style: Txt.section.copyWith(
                              height: 1.2,
                              letterSpacing: 0,
                              fontWeight: FontWeight.w700,
                              fontVariations: const [FontVariation.weight(700)],
                              color: m.day == null ? Paper.fg2 : Paper.t.accent,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(m.novel ? 'novel' : 'chapter', style: StatTxt.small),
                          const SizedBox(height: 4),
                          CoverThumb(m.day == null ? null : m.book, width: 92, radius: 8),
                          const SizedBox(height: 4),
                          Text(
                            m.day == null ? '${commas(m.target - m.count)} to go' : shortDay(m.day!.toInt(), year: true),
                            style: StatTxt.small,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Your Library (Figma 7.3): four counts in a row.
class _LibraryCard extends StatelessWidget {
  const _LibraryCard({required this.counts});

  final List<int> counts;

  @override
  Widget build(BuildContext context) => StatCard(
    key: const Key('stats-library'),
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Your Library', style: StatTxt.head),
        const SizedBox(height: 14),
        Row(
          children: [
            for (final (i, l) in const ['In library', 'Started', 'Finished', 'Tracked'].indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(commas(counts[i]), style: StatTxt.number),
                    const SizedBox(height: 2),
                    Text(l, style: StatTxt.note),
                  ],
                ),
              ),
            ],
          ],
        ),
      ],
    ),
  );
}
