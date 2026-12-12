import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/stats.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import 'stats_page.dart' show StatsPrefsCopy, tzOffset;

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

int _dayOf(DateTime d) => DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(1970)).inDays;

/// Streak (Figma 7.11): today's streak, the month calendar, streak goal, rest days and milestones.
class StreakPage extends StatefulWidget {
  const StreakPage({super.key});

  @override
  State<StreakPage> createState() => _StreakPageState();
}

class _StreakPageState extends State<StreakPage> {
  StatsView? _v;
  StatsPrefs? _p;
  Map<int, String> _marks = const {};
  late DateTime _month = DateTime.utc(DateTime.now().year, DateTime.now().month);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final v = await statsView(range: StatsRange.month, offsetMinutes: tzOffset);
    final p = await statsPrefs();
    final days = await streakDays(offsetMinutes: tzOffset);
    if (!mounted) return;
    setState(() {
      _v = v;
      _p = p;
      _marks = {for (final d in days) d.day.toInt(): d.mark};
    });
  }

  /// Days of the current streak: back from today (or yesterday, today still open) over read and rest days.
  Set<int> _run(int today) {
    final run = <int>{};
    var d = _marks[today] == 'done' ? today : today - 1;
    while (_marks[d] == 'done' || _marks[d] == 'rest') {
      run.add(d--);
    }
    return run;
  }

  @override
  Widget build(BuildContext context) {
    final v = _v, p = _p;
    if (v == null || p == null) return const TitlePage(key: Key('streak-page'), children: []);
    final today = v.today.toInt();
    final left = (v.goalMinutes * 60 - v.todaySeconds) ~/ 60;
    final run = _run(today);
    final first = _dayOf(_month), last = _dayOf(DateTime.utc(_month.year, _month.month + 1)) - 1;
    final read = [for (var d = first; d <= last; d++) d].where((d) => _marks[d] == 'done').length;
    final rested = [for (var d = first; d <= last; d++) d].where((d) => _marks[d] == 'rest').length;
    return TitlePage(
      key: const Key('streak-page'),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${v.streak}',
                    key: const Key('streak-number'),
                    style: Txt.largeTitle.copyWith(fontSize: 96, height: 1, color: Paper.accent, letterSpacing: -2),
                  ),
                  const SizedBox(height: 8),
                  Text('day streak', style: Txt.section.copyWith(color: Paper.accent)),
                  const SizedBox(height: 2),
                  Text('Best: ${v.bestStreak} days', style: Txt.footnote),
                ],
              ),
            ),
            Container(
              width: 96,
              height: 96,
              decoration: const BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
              padding: const EdgeInsets.all(14),
              child: SvgPicture.asset('assets/golpo/cat.svg'),
            ),
          ],
        ),
        if (left > 0) ...[
          const SizedBox(height: 18),
          Container(
            key: const Key('streak-left'),
            padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
            decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(16)),
            child: Row(
              children: [
                const BtIcon('clock', size: 18, color: Paper.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    v.streak > 0 || run.isNotEmpty
                        ? '$left more minute${left == 1 ? '' : 's'} keeps it going'
                        : '$left more minute${left == 1 ? '' : 's'} starts a streak',
                    style: Txt.subhead,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        _Calendar(month: _month, today: today, marks: _marks, run: run, onMonth: (m) => setState(() => _month = m)),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _Tile(
                icon: 'book-open',
                value: '$read',
                label: 'days read in ${_monthNames[_month.month - 1].substring(0, 3)}',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Tile(icon: 'moon', value: '$rested', label: 'rest day${rested == 1 ? '' : 's'} used'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        GestureDetector(
          key: const Key('streak-goal'),
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StreakGoalPage()));
            _load();
          },
          child: _box(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Streak goal', style: Txt.headline)),
                    Text('${v.streak.clamp(0, p.streakGoal)} of ${p.streakGoal} days', style: Txt.footnote),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: LinearProgressIndicator(
                    value: (v.streak / p.streakGoal).clamp(0, 1),
                    minHeight: 10,
                    backgroundColor: Paper.selected,
                    color: Paper.accent,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  v.streak >= p.streakGoal
                      ? 'Goal reached. Tap to pick a longer one.'
                      : '${p.streakGoal - v.streak} more day${p.streakGoal - v.streak == 1 ? '' : 's'} to reach your goal.',
                  style: Txt.footnote,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const BtIcon('moon', size: 18, color: Paper.accent),
                  const SizedBox(width: 10),
                  Text('Rest days', style: Txt.headline),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'You get 2 free rest days a month. If you miss a day, one is used automatically so your streak stays safe.',
                style: Txt.subhead.copyWith(color: Paper.fg2),
              ),
            ],
          ),
        ),
        pageLabel('Milestones'),
        Panel(
          indent: 56,
          children: [
            for (final days in const [7, 30, 100])
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: v.bestStreak >= days ? Paper.accent : Paper.selected,
                      ),
                      child: Center(
                        child: BtIcon(
                          v.bestStreak >= days ? 'tick' : 'star',
                          size: 15,
                          color: v.bestStreak >= days ? Paper.onInverse : Paper.fg2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text('$days days', style: Txt.body)),
                    Text(v.bestStreak >= days ? 'Reached' : '${days - v.bestStreak} to go', style: Txt.footnote),
                  ],
                ),
              ),
          ],
        ),
        pageNote('Just for fun. Nothing is ever taken away.'),
        const SizedBox(height: 24),
      ],
    );
  }
}

Widget _box(Widget child) => Container(
  width: double.infinity,
  padding: const EdgeInsets.all(18),
  decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
  child: child,
);

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.value, required this.label});

  final String icon, value, label;

  @override
  Widget build(BuildContext context) => _box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BtIcon(icon, size: 18, color: Paper.accent),
        const SizedBox(height: 10),
        Text(value, style: Txt.section),
        const SizedBox(height: 2),
        Text(label, style: Txt.footnote),
      ],
    ),
  );
}

/// Month calendar (7.11): a dot under days read, a moon on rest days, the current streak as a tinted band.
class _Calendar extends StatelessWidget {
  const _Calendar({
    required this.month,
    required this.today,
    required this.marks,
    required this.run,
    required this.onMonth,
  });

  final DateTime month;
  final int today;
  final Map<int, String> marks;
  final Set<int> run;
  final ValueChanged<DateTime> onMonth;

  @override
  Widget build(BuildContext context) {
    final first = _dayOf(month);
    final lead = month.weekday % 7; // Sunday first, as in Figma
    final count = DateTime.utc(month.year, month.month + 1, 0).day;
    final cells = [for (var i = 0; i < lead; i++) null, for (var i = 0; i < count; i++) first + i];
    Widget arrow(String icon, int delta, Key key) => GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: () => onMonth(DateTime.utc(month.year, month.month + delta)),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: RotatedBox(quarterTurns: delta < 0 ? 2 : 0, child: BtIcon(icon, size: 15)),
      ),
    );
    return _box(
      Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_monthNames[month.month - 1]} ${month.year}',
                  key: const Key('streak-month'),
                  style: Txt.headline,
                ),
              ),
              arrow('chev-right', -1, const Key('streak-prev')),
              const SizedBox(width: 8),
              arrow('chev-right', 1, const Key('streak-next')),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              for (final d in 'SMTWTFS'.split(''))
                Expanded(
                  child: Center(child: Text(d, style: Txt.caption)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (var r = 0; r * 7 < cells.length; r++)
            Row(
              children: [
                for (var c = 0; c < 7; c++)
                  Expanded(child: _cell(r * 7 + c < cells.length ? cells[r * 7 + c] : null, c)),
              ],
            ),
        ],
      ),
    );
  }

  Widget _cell(int? day, int col) {
    if (day == null) return const SizedBox(height: 40);
    final mark = marks[day];
    final inRun = run.contains(day);
    final isToday = day == today;
    final future = day > today;
    final label = '${DateTime.utc(1970).add(Duration(days: day)).day}';
    return SizedBox(
      height: 40,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (inRun)
            Positioned.fill(
              top: 6,
              bottom: 6,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Paper.accentTint,
                  borderRadius: BorderRadius.horizontal(
                    left: Radius.circular(!run.contains(day - 1) || col == 0 ? 14 : 0),
                    right: Radius.circular(!run.contains(day + 1) && !isToday || col == 6 ? 14 : 0),
                  ),
                ),
              ),
            ),
          if (isToday)
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: mark == 'done' ? Paper.accent : null,
                border: mark == 'done' ? null : Border.all(color: Paper.accent, width: 1.5),
              ),
            ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (mark == 'rest')
                const BtIcon('moon', size: 13, color: Paper.fg2)
              else
                Text(
                  label,
                  style: Txt.subhead.copyWith(
                    color: isToday && mark == 'done'
                        ? Paper.onInverse
                        : inRun
                        ? Paper.accent
                        : future
                        ? Paper.fg2.withValues(alpha: 0.5)
                        : Paper.fg,
                    fontWeight: isToday ? FontWeight.w600 : null,
                  ),
                ),
              if (mark == 'done' && !inRun && !isToday)
                Container(
                  width: 4,
                  height: 4,
                  margin: const EdgeInsets.only(top: 2),
                  decoration: const BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Pick a streak goal (Figma 7.12).
class StreakGoalPage extends StatefulWidget {
  const StreakGoalPage({super.key});

  @override
  State<StreakGoalPage> createState() => _StreakGoalPageState();
}

class _StreakGoalPageState extends State<StreakGoalPage> {
  int? _pick;

  @override
  void initState() {
    super.initState();
    statsPrefs().then((p) {
      if (mounted) setState(() => _pick = p.streakGoal);
    });
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Stack(
      children: [
        TitlePage(
          key: const Key('streak-goal-page'),
          children: [
            const SizedBox(height: 8),
            Center(
              child: Container(
                width: 110,
                height: 110,
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
                child: SvgPicture.asset('assets/golpo/cat.svg'),
              ),
            ),
            const SizedBox(height: 28),
            Text('Pick a streak goal', textAlign: TextAlign.center, style: Txt.largeTitle.copyWith(fontSize: 28)),
            const SizedBox(height: 10),
            Text(
              'Read a little every day. Even one minute counts.',
              textAlign: TextAlign.center,
              style: Txt.subhead.copyWith(color: Paper.fg2),
            ),
            const SizedBox(height: 20),
            for (final (days, note) in const [(7, 'A good start'), (14, 'Becoming a habit'), (30, 'Committed reader')])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GestureDetector(
                  key: Key('streak-goal-$days'),
                  onTap: () => setState(() => _pick = days),
                  child: Container(
                    height: 56,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    decoration: BoxDecoration(
                      color: _pick == days ? Paper.accentTint : Paper.panel,
                      borderRadius: BorderRadius.circular(16),
                      border: _pick == days ? Border.all(color: Paper.accent, width: 1.5) : null,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$days days',
                            style: Txt.headline.copyWith(color: _pick == days ? Paper.accent : null),
                          ),
                        ),
                        Text(note, style: Txt.footnote.copyWith(color: _pick == days ? Paper.accent : null)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: pad.bottom + 20,
          child: PillButton(
            key: const Key('streak-goal-set'),
            label: 'Set Goal',
            height: 52,
            onTap: _pick == null
                ? null
                : () async {
                    await setStatsPrefs(prefs: (await statsPrefs()).copy(streakGoal: _pick));
                    if (context.mounted) Navigator.of(context).pop();
                  },
          ),
        ),
      ],
    );
  }
}

/// Day Complete (Figma 7.13): the reader shows this once, when today's goal is met.
class DayCompletePage extends StatelessWidget {
  const DayCompletePage({super.key, required this.streak, required this.week});

  final int streak;

  /// This week's marks, Monday first.
  final List<StreakDay> week;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final full = 7 - streak % 7;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        key: const Key('day-complete'),
        color: Paper.accent,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, pad.top + 60, 16, pad.bottom + 20),
          child: Column(
            children: [
              SizedBox(
                height: 140,
                child: SvgPicture.asset(
                  'assets/golpo/cat.svg',
                  colorFilter: const ColorFilter.mode(Paper.onInverse, BlendMode.srcIn),
                ),
              ),
              const Spacer(),
              Text('$streak', style: Txt.largeTitle.copyWith(fontSize: 120, height: 1, color: Paper.onInverse)),
              const SizedBox(height: 16),
              Text('day streak', style: Txt.section.copyWith(color: Paper.onInverse)),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final (i, d) in week.indexed) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Column(
                      children: [
                        Text('MTWTFSS'[i], style: Txt.caption.copyWith(color: Paper.onInverse)),
                        const SizedBox(height: 6),
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: d.mark == 'done' || d.mark == 'rest' ? Paper.onInverse.withValues(alpha: 0.9) : null,
                            border: d.mark == 'done' || d.mark == 'rest'
                                ? null
                                : Border.all(color: Paper.onInverse.withValues(alpha: 0.6), width: 1.5),
                          ),
                          child: d.mark == 'done'
                              ? const Center(child: BtIcon('tick', size: 16, color: Paper.accent))
                              : d.mark == 'rest'
                              ? const Center(child: BtIcon('moon', size: 14, color: Paper.accent))
                              : null,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              Text(
                full == 7
                    ? 'A full week. Keep it going.'
                    : full == 1
                    ? 'Tomorrow makes a full week.'
                    : '$full more days make a full week.',
                style: Txt.subhead.copyWith(color: Paper.onInverse),
              ),
              const Spacer(flex: 2),
              GestureDetector(
                key: const Key('day-complete-keep'),
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  height: 52,
                  decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(26)),
                  child: Center(child: Text('Keep Reading', style: Txt.button)),
                ),
              ),
              const SizedBox(height: 18),
              GestureDetector(
                onTap: () =>
                    const MethodChannel('booktale/screen')
                        .invokeMethod<void>('share', 'I’ve read $streak days in a row on Booktale.')
                        .catchError((_) {}),
                child: Text('Share', style: Txt.button.copyWith(color: Paper.onInverse)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Yesterday was a rest day" (Figma 7.15): once, on the first open of the day after a rest day.
Future<void> showRestDayNotice(BuildContext context) async {
  final n = await restDayNotice(offsetMinutes: tzOffset).catchError((_) => null);
  if (n == null || !context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Paper.panel,
    barrierColor: Paper.dim,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (context) => Padding(
      key: const Key('rest-day-sheet'),
      padding: EdgeInsets.fromLTRB(20, 24, 20, MediaQuery.paddingOf(context).bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SvgPicture.asset('assets/golpo/rest.svg', width: 110, height: 110),
          const SizedBox(height: 12),
          Text('Yesterday was a rest day', style: Txt.headline),
          const SizedBox(height: 8),
          Text(
            'Your ${n.streak}-day streak is safe. You have ${n.restLeft} rest day${n.restLeft == 1 ? '' : 's'} left this month.',
            textAlign: TextAlign.center,
            style: Txt.subhead.copyWith(color: Paper.fg2),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: PillButton(label: 'Keep Reading', height: 52, onTap: () => Navigator.of(context).pop()),
          ),
        ],
      ),
    ),
  );
}
