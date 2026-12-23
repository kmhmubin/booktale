import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/stats.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover;
import 'stats_extras.dart';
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

String _compact(int n) => n >= 1000000
    ? '${(n / 1000000).toStringAsFixed(1)}M'
    : n >= 1000
    ? '${(n / 1000).round()}k'
    : '$n';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];
const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

DateTime _date(int day) => DateTime.utc(1970).add(Duration(days: day));

/// Statistics (Figma 7.3 Week, 7.4 Month, 7.5 Year, 7.6 scrolled).
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  var _range = StatsRange.week;
  StatsView? _v;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final v = await statsView(range: _range, offsetMinutes: tzOffset);
    if (mounted) setState(() => _v = v);
  }

  Future<void> _adjustGoal(BuildContext _) async {
    if (await showDailyGoalSheet(context, _v!.goalMinutes)) _load();
  }

  String _insight(StatsView v) {
    final change = v.previousSeconds == 0 ? null : ((v.seconds - v.previousSeconds) * 100 / v.previousSeconds).round();
    final longest = v.bars.indexed.fold<(int, int)>((-1, 0), (b, e) => e.$2.seconds > b.$2 ? (e.$1, e.$2.seconds) : b);
    final than = switch (_range) {
      StatsRange.week => 'last week',
      StatsRange.month => 'last month',
      StatsRange.year => 'last year',
    };
    final parts = <String>[
      if (change != null && change != 0) 'You read ${change.abs()}% ${change > 0 ? 'more' : 'less'} than $than.',
      if (longest.$1 >= 0)
        switch (_range) {
          StatsRange.week => '${_weekdays[longest.$1]} was your longest day.',
          StatsRange.month => 'Week ${longest.$1 + 1} was your best week.',
          StatsRange.year => '${_months[longest.$1]} was your best month.',
        },
      if (_range != StatsRange.week && v.novels > 0) 'You read from ${v.novels} novel${v.novels == 1 ? '' : 's'}.',
    ];
    return parts.isEmpty ? 'Read a little each day and your week shows up here.' : parts.join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    return TitlePage(
      key: const Key('stats-page'),
      children: [
        pageTitle('Statistics'),
        if (v != null) ...[
          const RecapBanner(),
          _GoalCard(v: v, onAdjust: _adjustGoal),
          const SizedBox(height: 16),
          Container(
            key: const Key('stats-insight'),
            padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
            decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(16)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: BtIcon('star', size: 18, color: Paper.accent),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(_insight(v), style: Txt.subhead)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Segments(
            labels: const ['Week', 'Month', 'Year'],
            index: _range.index,
            onChanged: (i) {
              setState(() => _range = StatsRange.values[i]);
              _load();
            },
          ),
          const SizedBox(height: 16),
          _ChartCard(v: v, range: _range),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _Tile(
                  icon: 'book-open',
                  value: _compact(v.chapters),
                  label: 'Chapters',
                  sub: v.novels == 0 ? null : 'from ${v.novels} novel${v.novels == 1 ? '' : 's'}',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _Tile(
                  icon: 'note',
                  value: _compact(v.words.toInt()),
                  label: 'Words read',
                  // ponytail: a paperback taken as 90,000 words.
                  sub: v.words < BigInt.from(45000) ? null : 'about ${(v.words.toInt() / 90000).round()} paperbacks',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _WhenCard(v: v),
          if (v.genres.isNotEmpty) ...[const SizedBox(height: 16), TopGenresCard(genres: v.genres)],
          const SizedBox(height: 16),
          _AwardsCard(awards: v.awards, today: v.today.toInt()),
          if (v.mostRead.isNotEmpty) ...[
            pageLabel('Most Read'),
            Panel(
              indent: 76,
              children: [
                for (final m in v.mostRead)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 16, 10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 42,
                          height: 62,
                          child: BookCover(
                            title: m.book.title,
                            path: m.book.coverPath,
                            url: m.book.coverUrl,
                            radius: 4,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(m.book.title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 4),
                              Text(hoursMinutes(m.seconds), style: Txt.footnote),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 24),
        ],
      ],
    );
  }
}

Widget _card({required Widget child, Key? key}) => Container(
  key: key,
  padding: const EdgeInsets.all(18),
  decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
  child: child,
);

/// Today's ring, streak and this week's dots (top of 7.3).
class _GoalCard extends StatelessWidget {
  const _GoalCard({required this.v, required this.onAdjust});

  final StatsView v;
  final void Function(BuildContext) onAdjust;

  @override
  Widget build(BuildContext context) {
    final minutes = v.todaySeconds ~/ 60;
    return _card(
      key: const Key('stats-goal'),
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
              children: [
                Text('Today', style: Txt.footnote),
                const SizedBox(height: 4),
                GestureDetector(
                  key: const Key('stats-open-streak'),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StreakPage())),
                  child: Text(
                    v.streak == 0 ? 'Start a streak' : '${v.streak} day${v.streak == 1 ? '' : 's'} in a row',
                    key: const Key('stats-streak'),
                    style: Txt.headline,
                  ),
                ),
                const SizedBox(height: 4),
                Text('Best: ${v.bestStreak} day${v.bestStreak == 1 ? '' : 's'}', style: Txt.footnote),
                const SizedBox(height: 10),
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
                const SizedBox(height: 8),
                Builder(
                  builder: (anchor) => GestureDetector(
                    key: const Key('stats-adjust-goal'),
                    onTap: () => onAdjust(anchor),
                    child: Text('Adjust Goal', style: Txt.subhead.copyWith(color: Paper.accent)),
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
        'done' => Paper.accent,
        'rest' => Paper.inverse,
        _ => null,
      },
      border: switch (mark) {
        'open' when today => Border.all(color: Paper.accent, width: 1.5),
        'open' || 'missed' => Border.all(color: Paper.sep, width: 1.5),
        _ => null,
      },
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
    if (value > 0) canvas.drawArc(r, -pi / 2, 2 * pi * value, false, p..color = Paper.accent);
  }

  @override
  bool shouldRepaint(_Ring old) => old.value != value;
}

/// "This Week 6h 12m", average and change, bars with the average line (7.3–7.5).
class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.v, required this.range});

  final StatsView v;
  final StatsRange range;

  @override
  Widget build(BuildContext context) {
    final avgDay = v.seconds ~/ max(1, v.daysSoFar);
    final change = v.previousSeconds == 0 ? null : ((v.seconds - v.previousSeconds) * 100 / v.previousSeconds).round();
    final than = switch (range) {
      StatsRange.week => 'last week',
      StatsRange.month => _months[(_date(v.today).month + 10) % 12],
      StatsRange.year => '${_date(v.today).year - 1}',
    };
    final top = v.bars.map((b) => b.seconds).fold(0, max);
    final used = v.bars.where((b) => b.seconds > 0).length;
    final avgBar = used == 0 ? 0 : v.bars.fold(0, (n, b) => n + b.seconds) / used;
    return _card(
      key: const Key('stats-chart'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (range) {
            StatsRange.week => 'This Week',
            StatsRange.month => 'This Month',
            StatsRange.year => 'This Year',
          }, style: Txt.footnote),
          const SizedBox(height: 10),
          Text(hoursMinutes(v.seconds), key: const Key('stats-total'), style: Txt.largeTitle),
          const SizedBox(height: 10),
          Text(
            [
              'Avg ${avgDay ~/ 60} min a day',
              if (change != null && change != 0) '${change > 0 ? '↑' : '↓'} ${change.abs()}% vs $than',
            ].join(' · '),
            style: Txt.subhead.copyWith(color: Paper.accent),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 140,
            child: LayoutBuilder(
              builder: (context, c) {
                final h = c.maxHeight - 24;
                return Stack(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final (i, b) in v.bars.indexed) ...[
                          if (i > 0) SizedBox(width: v.bars.length > 7 ? 6 : 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Container(
                                  height: top == 0 ? 4 : max(4, h * b.seconds / top),
                                  decoration: BoxDecoration(
                                    color: b.seconds == top && top > 0 ? Paper.accent : Paper.selected,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(b.label, style: Txt.caption),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (top > 0 && avgBar > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 24 + h * avgBar / top,
                        child: Row(
                          children: [
                            Expanded(
                              child: CustomPaint(painter: _Dashes(), size: const Size(double.infinity, 1)),
                            ),
                            const SizedBox(width: 4),
                          ],
                        ),
                      ),
                    if (top > 0 && avgBar > 0)
                      Positioned(
                        right: 0,
                        bottom: 28 + h * avgBar / top,
                        child: Text('avg', style: Txt.caption),
                      ),
                  ],
                );
              },
            ),
          ),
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

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.value, required this.label, this.sub});

  final String icon, value, label;
  final String? sub;

  @override
  Widget build(BuildContext context) => _card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BtIcon(icon, size: 18, color: Paper.accent),
        const SizedBox(height: 10),
        Text(value, style: Txt.section),
        const SizedBox(height: 4),
        Text(label, style: Txt.footnote),
        Text(sub ?? ' ', style: Txt.footnote.copyWith(color: Paper.accent)),
      ],
    ),
  );
}

/// When You Read (7.6): morning, afternoon, evening and night shares, and your favourite hour.
class _WhenCard extends StatelessWidget {
  const _WhenCard({required this.v});

  final StatsView v;

  @override
  Widget build(BuildContext context) {
    const names = ['Morning', 'Afternoon', 'Evening', 'Night'];
    final total = v.partsOfDay.fold(0, (n, s) => n + s);
    final most = total == 0 ? -1 : v.partsOfDay.indexOf(v.partsOfDay.reduce(max));
    final hour = v.topHour;
    String clock(int h) => h == 0
        ? '12 am'
        : h < 12
        ? '$h am'
        : h == 12
        ? '12 pm'
        : '${h - 12} pm';
    return _card(
      key: const Key('stats-when'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('When You Read', style: Txt.headline),
          const SizedBox(height: 8),
          Text(
            total == 0
                ? 'Your reading hours show up here.'
                : 'Mostly ${names[most].toLowerCase()}s${hour == null ? '' : ' · your favourite hour is ${clock(hour)}'}',
            style: Txt.subhead.copyWith(color: Paper.fg2),
          ),
          const SizedBox(height: 12),
          for (final (i, n) in names.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  SizedBox(width: 90, child: Text(n, style: Txt.subhead)),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: total == 0 ? 0 : v.partsOfDay[i] / total,
                        minHeight: 6,
                        backgroundColor: Paper.selected,
                        color: i == most ? Paper.accent : Paper.fg2.withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 44,
                    child: Text(
                      '${total == 0 ? 0 : (v.partsOfDay[i] * 100 / total).round()}%',
                      textAlign: TextAlign.right,
                      style: Txt.footnote,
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

const _awardIcons = {
  'first-week': 'flame',
  'bookworm': 'book',
  'night-owl': 'moon',
  'finisher': 'check-circle',
  'early-bird': 'sun',
  'marathon': 'clock',
  'month': 'star',
  'library': 'library',
};

/// Awards (7.6): earned ones in accent, the rest with their progress.
class _AwardsCard extends StatelessWidget {
  const _AwardsCard({required this.awards, required this.today});

  final List<AwardItem> awards;
  final int today;

  @override
  Widget build(BuildContext context) {
    final earned = awards.where((a) => a.progress >= a.target).length;
    final order = [...awards.where((a) => a.progress >= a.target), ...awards.where((a) => a.progress < a.target)];
    final earnedOn = awardsEarned(awards, today);
    return _card(
      key: const Key('stats-awards'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Awards', style: Txt.headline)),
              Text('$earned of ${awards.length}', style: Txt.footnote),
            ],
          ),
          const SizedBox(height: 16),
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 4,
            childAspectRatio: 0.72,
            children: [
              for (final a in order)
                GestureDetector(
                  key: Key('award-${a.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => showAwardSheet(context, a, earnedOn[a.id]),
                  child: Column(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: a.progress >= a.target ? Paper.accentTint : Paper.selected,
                          border: a.progress >= a.target ? Border.all(color: Paper.accent, width: 1.5) : null,
                        ),
                        child: Center(
                          child: BtIcon(
                            _awardIcons[a.id] ?? 'star',
                            size: 22,
                            color: a.progress >= a.target ? Paper.accent : Paper.fg2,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        a.title,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: Txt.caption.copyWith(
                          color: a.progress >= a.target ? Paper.fg : Paper.fg2,
                          fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        a.progress >= a.target ? a.goal : '${a.progress} of ${a.target}',
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)], fontSize: 11),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text('Just for fun. Awards never expire.', style: Txt.footnote),
        ],
      ),
    );
  }
}
