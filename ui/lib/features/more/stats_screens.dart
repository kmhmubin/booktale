import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/stats.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import 'stats_extras.dart' show awardIcons, awardsEarned, showAwardSheet;
import 'stats_page.dart';

/// Insights, Most Read and Achievements share this frame: title, cards; on a tablet two columns (Figma T7.7–T7.9).
Widget _frame(
  BuildContext context,
  String title,
  Key key, {
  Widget? top,
  required List<Widget> left,
  List<Widget> right = const [],
  List<Widget>? phone, // phone order, when it isn't left then right
}) {
  final tablet = isTablet(context);
  List<Widget> spaced(List<Widget> l) => [
    for (final (i, w) in l.indexed) ...[if (i > 0) SizedBox(height: tablet ? 18 : 16), w],
  ];
  final body = tablet && right.isNotEmpty
      ? Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Column(children: spaced(left))),
            const SizedBox(width: 18),
            Expanded(child: Column(children: spaced(right))),
          ],
        )
      : Column(children: spaced(phone ?? [...left, ...right]));
  return TitlePage(
    key: key,
    children: [
      pageTitle(title),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: tablet ? 8 : 0),
        child: Column(children: [if (top != null) ...[top, const SizedBox(height: 16)], body]),
      ),
    ],
  );
}

/// A screen with its own period switch that reloads [StatsView].
abstract class _RangeState<T extends StatefulWidget> extends State<T> {
  late StatsRange range;
  StatsView? v;

  StatsRange get initial;

  @override
  void initState() {
    super.initState();
    range = initial;
    load();
  }

  Future<void> load() async {
    final r = await statsView(range: range, offsetMinutes: tzOffset);
    if (mounted) setState(() => v = r);
  }

  Widget get period => PeriodSwitch(
    range: range,
    onChanged: (r) {
      setState(() => range = r);
      load();
    },
  );
}

/// Insights (Figma 7.7): when you read, top genres and the reading numbers.
class InsightsPage extends StatefulWidget {
  const InsightsPage({super.key, required this.range});

  final StatsRange range;

  @override
  State<InsightsPage> createState() => _InsightsPageState();
}

class _InsightsPageState extends _RangeState<InsightsPage> {
  @override
  StatsRange get initial => widget.range;

  @override
  Widget build(BuildContext context) {
    final v = this.v;
    if (v == null) return _frame(context, 'Insights', const Key('stats-insights-page'), top: period, left: const []);
    final genres = v.genres.fold(0, (n, g) => n + g.seconds);
    final minutes = max(1, (v.seconds - v.listened) ~/ 60);
    final rows = [
      ('Words read', compact(v.words.toInt())),
      ('Words a minute', v.words == BigInt.zero ? '–' : '${(v.words.toInt() / minutes).round()}'),
      ('Time per reading day', hoursMinutes(v.seconds ~/ max(1, v.daysRead))),
      ('Listened (TTS)', hoursMinutes(v.listened)),
      ('Chapters per novel', v.novels == 0 ? '–' : '${(v.chapters / v.novels).round()} avg'),
    ];
    return _frame(
      context,
      'Insights',
      const Key('stats-insights-page'),
      top: period,
      left: [_WhenCard(v: v, range: range)],
      right: [
        if (genres > 0) _GenresCard(v: v, total: genres),
        StatCard(
          key: const Key('insights-reading'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Reading', style: StatTxt.head),
              for (final (i, (label, value)) in rows.indexed) ...[
                if (i > 0) ...[const SizedBox(height: 14), hairline()],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: Text(label, style: StatTxt.row)),
                    Text(value, style: weight(StatTxt.row, 600)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _WhenCard extends StatelessWidget {
  const _WhenCard({required this.v, required this.range});

  final StatsView v;
  final StatsRange range;

  @override
  Widget build(BuildContext context) {
    const parts = [
      ('Morning', '6 am – 12 pm'),
      ('Afternoon', '12 – 5 pm'),
      ('Evening', '5 – 10 pm'),
      ('Night', '10 pm – 6 am'),
    ];
    final total = v.partsOfDay.fold(0, (n, s) => n + s);
    final peak = max(1, v.partsOfDay.fold(0, max));
    final dayPeak = v.weekdays.fold(0, max);
    final biggest = dayPeak == 0 ? -1 : v.weekdays.indexOf(dayPeak);
    return StatCard(
      key: const Key('insights-when'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CardHead('When You Read', note: cap(rangeWords(range))),
          for (final (i, (name, hours)) in parts.indexed) ...[
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(name, style: StatTxt.line),
                const SizedBox(width: 6),
                Expanded(child: Text(hours, style: StatTxt.note)),
                Text(
                  '${total == 0 ? 0 : (v.partsOfDay[i] * 100 / total).round()}%',
                  style: StatTxt.row.copyWith(color: Paper.fg2),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Meter(value: v.partsOfDay[i] / peak, height: 6),
          ],
          const SizedBox(height: 14),
          hairline(),
          const SizedBox(height: 14),
          Text(
            biggest < 0 ? 'By weekday' : 'By weekday · ${weekdays[biggest]}s are your biggest day',
            style: StatTxt.note,
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var d = 0; d < 7; d++) ...[
                if (d > 0) const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    children: [
                      Container(
                        height: max(6, 56 * v.weekdays[d] / max(1, dayPeak)),
                        decoration: BoxDecoration(
                          color: d == biggest ? Paper.t.accent : Paper.selected,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text('MTWTFSS'[d], style: StatTxt.tiny),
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
}

class _GenresCard extends StatelessWidget {
  const _GenresCard({required this.v, required this.total});

  final StatsView v;
  final int total;

  @override
  Widget build(BuildContext context) {
    final top = v.genres.take(4).toList();
    final other = total - top.fold(0, (n, g) => n + g.seconds);
    final rows = [for (final g in top) (g.name, g.seconds, true), if (other > 0) ('Other', other, false)];
    return StatCard(
      key: const Key('insights-genres'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CardHead('Top Genres', note: '${v.novels} novel${v.novels == 1 ? '' : 's'}'),
          const SizedBox(height: 14),
          GenreStrip(genres: v.genres, height: 24, radius: 6),
          for (final (name, secs, accent) in rows) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: accent ? Paper.t.accent : Paper.selected),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(name, style: StatTxt.row)),
                Text('${(secs * 100 / total).round()}%', style: StatTxt.row.copyWith(color: Paper.fg2)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Most Read (Figma 7.9): every novel read in the period, ranked by time.
class MostReadPage extends StatefulWidget {
  const MostReadPage({super.key, required this.range});

  final StatsRange range;

  @override
  State<MostReadPage> createState() => _MostReadPageState();
}

class _MostReadPageState extends _RangeState<MostReadPage> {
  @override
  StatsRange get initial => widget.range;

  @override
  Widget build(BuildContext context) {
    final v = this.v;
    final list = v?.mostRead ?? const <MostRead>[];
    final secs = list.fold(0, (n, m) => n + m.seconds);
    return _frame(
      context,
      'Most Read',
      const Key('stats-most-read-page'),
      top: period,
      left: [
        if (v != null)
          StatCard(
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
                  child: CardHead(
                    cap(rangeWords(range)),
                    note: list.isEmpty ? null : '${list.length} novel${list.length == 1 ? '' : 's'} · ${hoursMinutes(secs)}',
                  ),
                ),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
                    child: Text(
                      range == StatsRange.all ? 'No reading yet.' : 'No reading ${rangeWords(range)} yet.',
                      style: StatTxt.note,
                    ),
                  ),
                ...mostReadRows(list),
              ],
            ),
          ),
      ],
    );
  }
}

/// Achievements (Figma 7.8): records, milestones and awards.
class AchievementsPage extends StatefulWidget {
  const AchievementsPage({super.key});

  @override
  State<AchievementsPage> createState() => _AchievementsPageState();
}

class _AchievementsPageState extends State<AchievementsPage> {
  AchievementsView? _a;

  @override
  void initState() {
    super.initState();
    statsAchievements(offsetMinutes: tzOffset).then((a) {
      if (mounted) setState(() => _a = a);
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = _a;
    if (a == null) return _frame(context, 'Achievements', const Key('stats-achievements-page'), left: const []);
    return _frame(
      context,
      'Achievements',
      const Key('stats-achievements-page'),
      left: [_Records(a: a), _Awards(awards: a.awards)],
      right: [_Milestones(milestones: a.milestones)],
      phone: [_Records(a: a), _Milestones(milestones: a.milestones), _Awards(awards: a.awards)],
    );
  }
}

class _Records extends StatelessWidget {
  const _Records({required this.a});

  final AchievementsView a;

  @override
  Widget build(BuildContext context) {
    Widget tile(String label, String? value, String sub, [List<dynamic> books = const []]) => Expanded(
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
                  for (final (i, b) in books.indexed) ...[if (i > 0) const SizedBox(width: 4), CoverThumb(b, width: 24)],
                ],
              ),
            ],
          ],
        ),
      ),
    );
    Widget row(List<Widget> tiles) => IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [tiles[0], const SizedBox(width: 12), tiles[1]]),
    );
    final day = a.biggestDay, binge = a.binge, month = a.month;
    return StatCard(
      key: const Key('achievements-records'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Records', style: StatTxt.head),
          const SizedBox(height: 14),
          row([
            tile(
              'Biggest day',
              day == null ? null : shortDay(day.day.toInt()),
              day == null ? 'Nothing read yet' : '${hoursMinutes(day.seconds)} · ${day.chapters} chapter${day.chapters == 1 ? '' : 's'}',
              day?.books ?? const [],
            ),
            tile(
              'Biggest binge',
              binge == null ? null : '${binge.chapters} chapter${binge.chapters == 1 ? '' : 's'}',
              binge?.book.title ?? 'Of one novel in a day',
              binge == null ? const [] : [binge.book],
            ),
          ]),
          const SizedBox(height: 12),
          row([
            tile(
              'Longest streak',
              a.bestStreak == 0 ? null : '${a.bestStreak} day${a.bestStreak == 1 ? '' : 's'}',
              a.streakFrom == null ? 'Days in a row' : dayRange(a.streakFrom!.toInt(), a.streakTo!.toInt()),
            ),
            tile(
              'Most in a month',
              month == null ? null : '${month.novels} novel${month.novels == 1 ? '' : 's'}',
              month == null ? 'Novels in a month' : '${months[month.month - 1]} ${month.year}',
              month?.books ?? const [],
            ),
          ]),
        ],
      ),
    );
  }
}

class _Milestones extends StatelessWidget {
  const _Milestones({required this.milestones});

  final List<MilestoneItem> milestones;

  @override
  Widget build(BuildContext context) {
    final order = milestoneOrder(milestones);
    final earned = milestones.where((m) => m.day != null).length;
    return StatCard(
      key: const Key('achievements-milestones'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CardHead('Milestones', note: '$earned of ${milestones.length}'),
          for (final (i, m) in order.indexed) ...[
            if (i > 0) ...[const SizedBox(height: 14), hairline()],
            const SizedBox(height: 14),
            Row(
              children: [
                CoverThumb(m.day == null ? null : m.book, width: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${ordinal(m.target)} ${m.novel ? 'novel' : 'chapter'}',
                        style: m.day == null ? StatTxt.row.copyWith(color: Paper.fg2) : StatTxt.line,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        m.day == null ? '${commas(m.target - m.count)} to go' : shortDay(m.day!.toInt(), year: true),
                        style: StatTxt.note,
                      ),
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

class _Awards extends StatelessWidget {
  const _Awards({required this.awards});

  final List<AwardItem> awards;

  @override
  Widget build(BuildContext context) {
    final done = [for (final a in awards) if (a.progress >= a.target) a];
    final order = [...done, for (final a in awards) if (a.progress < a.target) a];
    final earnedOn = awardsEarned(awards, (DateTime.now().millisecondsSinceEpoch ~/ 1000 + tzOffset * 60) ~/ 86400);
    final rows = [for (var i = 0; i < order.length; i += 3) order.sublist(i, min(i + 3, order.length))];
    return StatCard(
      key: const Key('stats-awards'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CardHead('Awards', note: '${done.length} of ${awards.length}'),
          for (final row in rows) ...[
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < 3; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: i < row.length ? _award(context, row[i], earnedOn[row[i].id]) : const SizedBox()),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _award(BuildContext context, AwardItem a, int? earnedDay) {
    final earned = a.progress >= a.target;
    return GestureDetector(
      key: Key('award-${a.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => showAwardSheet(context, a, earnedDay),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(shape: BoxShape.circle, color: earned ? Paper.accentTint : Paper.selected),
            child: Center(child: BtIcon(awardIcons[a.id] ?? 'star', size: 28, color: earned ? Paper.fg : Paper.fg2)),
          ),
          const SizedBox(height: 6),
          Text(
            a.title,
            maxLines: 1,
            textAlign: TextAlign.center,
            style: weight(Txt.footnote, 600).copyWith(color: earned ? Paper.fg : Paper.fg2, height: 1.2),
          ),
          const SizedBox(height: 6),
          Text(a.goal, textAlign: TextAlign.center, style: StatTxt.tiny.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)])),
        ],
      ),
    );
  }
}
