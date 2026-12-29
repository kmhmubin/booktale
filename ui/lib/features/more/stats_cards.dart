import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/stats.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../shell.dart' show HomeShell;
import 'stats_page.dart';

String _count(int n, String one) => '${commas(n)} $one${n == 1 ? '' : 's'}';

/// Beside today's ring: the headline and the line under it.
(String, String?) goalWords(StatsView v) {
  if (v.goalMinutes == 0) return ('No daily goal', 'Any reading keeps your streak.');
  final left = v.goalMinutes * 60 - v.todaySeconds;
  if (left <= 0) return ('Goal met', 'Your streak is safe for today.');
  final pace = v.paceSeconds;
  return (
    '${_count((left / 60).ceil(), 'minute')} to go',
    pace == null ? null : 'About ${_count((left / pace).ceil(), 'chapter')} at your pace.',
  );
}

/// "9 hours more than at this point in November": the same number of days of the period before.
String? compareWords(StatsView v, StatsRange r) {
  if (r == StatsRange.all || v.previousSeconds == 0) return null;
  final now = dayDate(v.today);
  final then = switch (r) {
    StatsRange.week => 'at this point last week',
    StatsRange.month => 'at this point in ${months[(now.month + 10) % 12]}',
    _ => 'at this point in ${now.year - 1}',
  };
  final diff = v.seconds - v.previousSeconds, n = diff.abs();
  if (n < 60) return 'The same as $then';
  final much = n < 3600 ? _count(n ~/ 60, 'minute') : _count((n / 3600).round(), 'hour');
  return '$much ${diff > 0 ? 'more' : 'less'} than $then';
}

/// "45m", "6h 12m", "46 hours".
String totalWords(int seconds) => seconds < 36000 ? hoursMinutes(seconds) : _count(seconds ~/ 3600, 'hour');

/// A label with a note at the far end; large text puts the note on its own line.
class _Ends extends StatelessWidget {
  const _Ends(this.start, this.note);

  final Widget start;
  final String note;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        start,
        Text(note, style: StatTxt.note),
      ],
    ),
  );
}

/// Today: the goal ring, the streak and the last seven days.
class TodayCard extends StatelessWidget {
  const TodayCard({super.key, required this.v, required this.onEdit, required this.onStreak});

  final StatsView v;
  final VoidCallback onEdit, onStreak;

  @override
  Widget build(BuildContext context) {
    final (headline, line) = goalWords(v);
    final streak = v.streak;
    final goal = v.goalMinutes * 60;
    final done = goal == 0 ? (v.todaySeconds > 0 ? 1.0 : 0.0) : min(1.0, v.todaySeconds / goal);
    return StatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CardHead('Today', link: 'Edit Goal', linkKey: const Key('stats-adjust-goal'), onLink: onEdit),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox.square(
                dimension: 96,
                child: CustomPaint(
                  painter: _Ring(done, Paper.t),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${v.todaySeconds ~/ 60}',
                            key: const Key('stats-today'),
                            style: Txt.largeTitle.copyWith(fontSize: 28, height: 32 / 28),
                          ),
                          Text(goal == 0 ? 'min today' : 'of ${v.goalMinutes} min', style: StatTxt.small),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(headline, style: Txt.section),
                    if (line != null) ...[
                      const SizedBox(height: 4),
                      Text(line, style: Txt.subhead.copyWith(color: Paper.fg2)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          hairline(),
          const SizedBox(height: 6),
          Semantics(
            button: true,
            child: GestureDetector(
              key: const Key('stats-open-streak'),
              behavior: HitTestBehavior.opaque,
              onTap: onStreak,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      BtIcon('flame', size: 20, color: Paper.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _Ends(
                          Text(
                            streak == 0 ? 'No streak yet' : '$streak-day streak',
                            key: const Key('stats-streak'),
                            style: Txt.headline,
                          ),
                          streak == 0
                              ? 'Read today to start one'
                              : streak >= v.bestStreak
                              ? 'Your best yet'
                              : 'Best: ${_count(v.bestStreak, 'day')}',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [for (final d in v.lastDays) Expanded(child: _Day(d, today: d.day == v.today))],
                  ),
                  if (v.lastDays.any((d) => d.mark == 'rest')) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        BtIcon('moon', size: 12, color: Paper.fg2),
                        const SizedBox(width: 6),
                        Expanded(child: Text('Rest day. Your streak stays safe.', style: StatTxt.note)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A day of the last seven: a tick when the goal was met, a moon on a rest day, an outline while today is open.
class _Day extends StatelessWidget {
  const _Day(this.day, {required this.today});

  final StreakDay day;
  final bool today;

  @override
  Widget build(BuildContext context) {
    final done = day.mark == 'done', rest = day.mark == 'rest';
    final weekday = (day.day + 3) % 7; // day 0 was a Thursday
    return Semantics(
      label:
          '${today ? 'Today' : weekdays[weekday]}, '
          '${done
              ? 'goal met'
              : rest
              ? 'rest day'
              : today
              ? 'goal not met yet'
              : 'goal not met'}',
      excludeSemantics: true,
      child: Column(
        children: [
          Container(
            width: 30,
            height: 30,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done
                  ? Paper.t.accent
                  : today
                  ? null
                  : Paper.selected,
              border: today && !done ? Border.all(color: Paper.t.accent, width: 2) : null,
            ),
            child: done
                ? BtIcon('tick', size: 15, color: Paper.panel)
                : rest
                ? BtIcon('moon', size: 14, color: Paper.fg2)
                : null,
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              today ? 'Today' : 'MTWTFSS'[weekday],
              style: weight(Txt.caption, today ? 600 : 500).copyWith(color: today ? Paper.fg : Paper.fg2),
            ),
          ),
        ],
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.value, this.theme);

  final double value;
  final Tokens theme;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (Offset.zero & size).deflate(6);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, 2 * pi, false, p..color = theme.selected);
    if (value > 0) canvas.drawArc(r, -pi / 2, 2 * pi * value, false, p..color = theme.accent);
  }

  @override
  bool shouldRepaint(_Ring old) => old.value != value || old.theme != theme;
}

/// Time Reading: the period's total, how it compares, a bar for each stretch and three numbers.
class TimeCard extends StatelessWidget {
  const TimeCard({super.key, required this.v, required this.range});

  final StatsView v;
  final StatsRange range;

  @override
  Widget build(BuildContext context) {
    if (v.seconds == 0 && v.chapters == 0) {
      return StatCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CardHead('Time Reading'),
            _Empty(range: range),
          ],
        ),
      );
    }
    final compare = compareWords(v, range);
    final unit = switch (range) {
      StatsRange.week => 'Day by day',
      StatsRange.month => 'Week by week',
      StatsRange.year => 'Month by month',
      StatsRange.all => 'Year by year',
    };
    return StatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CardHead('Time Reading'),
          const SizedBox(height: 8),
          Text(totalWords(v.seconds), key: const Key('stats-total'), style: Txt.largeTitle),
          if (compare != null) ...[
            const SizedBox(height: 4),
            Text(compare, style: Txt.subhead.copyWith(color: Paper.fg2)),
          ],
          const SizedBox(height: 18),
          _Ends(
            Text(unit, style: weight(StatTxt.note, 500).copyWith(color: Paper.fg)),
            'About ${hoursMinutes(v.seconds ~/ max(1, v.daysSoFar))} a day',
          ),
          const SizedBox(height: 10),
          _Bars(bars: v.bars, range: range, label: unit),
          const SizedBox(height: 16),
          hairline(),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Number(commas(v.chapters), v.chapters == 1 ? 'chapter read' : 'chapters read'),
              const SizedBox(width: 8),
              _Number(compact(v.words.toInt()), 'words read'),
              const SizedBox(width: 8),
              v.listened > 0
                  ? _Number(hoursMinutes(v.listened), 'listened')
                  : _Number(commas(v.daysRead), v.daysRead == 1 ? 'day read' : 'days read'),
            ],
          ),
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
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value, style: StatTxt.number),
        ),
        const SizedBox(height: 2),
        Text(label, style: StatTxt.small),
      ],
    ),
  );
}

/// Bars with their value on top, the highest in accent.
class _Bars extends StatelessWidget {
  const _Bars({required this.bars, required this.range, required this.label});

  final List<StatsBar> bars;
  final StatsRange range;
  final String label;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final hoursOnly = range == StatsRange.year || c.maxWidth / bars.length < 34;
      final top = bars.fold(0, (n, b) => max(n, b.seconds));
      String value(StatsBar b) => b.seconds < 60
          ? ''
          : range == StatsRange.month && b.now && b.seconds < top
          ? 'so far'
          // Twelve bars, or seven in a narrow pane, leave no room for minutes.
          : hoursOnly && b.seconds >= 3600
          ? '${b.seconds ~/ 3600}h'
          : hoursMinutes(b.seconds);
      return Semantics(
        label:
            '$label: ${[for (final b in bars)
              if (b.seconds >= 60) '${b.label}, ${hoursMinutes(b.seconds)}'].join('; ')}',
        excludeSemantics: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, b) in bars.indexed) ...[
              if (i > 0) SizedBox(width: bars.length > 7 ? 4 : 8),
              Expanded(
                child: Column(
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        value(b),
                        maxLines: 1,
                        style: weight(Txt.caption, 600).copyWith(color: b.seconds == top ? Paper.fg : Paper.fg2),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      width: 64, // a few year bars would stretch wide
                      height: top == 0 ? 4 : max(4, 96 * b.seconds / top),
                      decoration: BoxDecoration(
                        color: b.seconds == top && top > 0 ? Paper.t.accent : Paper.selected,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    const SizedBox(height: 6),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        b.label,
                        maxLines: 1,
                        style: weight(Txt.caption, b.now ? 600 : 500).copyWith(color: b.now ? Paper.fg : Paper.fg2),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// No reading in this period.
class _Empty extends StatelessWidget {
  const _Empty({required this.range});

  final StatsRange range;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 24, 8, 8),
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
        Text(
          range == StatsRange.all ? 'No reading yet' : 'No reading ${rangeWords(range)} yet',
          textAlign: TextAlign.center,
          style: Txt.headline,
        ),
        const SizedBox(height: 6),
        Text(
          'Open a novel and your time and chapters show up here.',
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
            width: 140,
            padding: const EdgeInsets.symmetric(vertical: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(19)),
            child: Text('Go to Library', style: StatTxt.line.copyWith(color: Paper.accent)),
          ),
        ),
      ],
    ),
  );
}
