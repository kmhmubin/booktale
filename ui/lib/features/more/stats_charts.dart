import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/stats.dart';
import '../../theme/paper.dart';
import 'stats_page.dart';

/// Text in a chart, shrunk to [maxWidth]; [align] is the part of its width left of [at] (0 start, .5 middle, 1 end).
/// Returns its height.
double _text(
  Canvas canvas,
  String s,
  Offset at,
  TextStyle style, {
  double align = 0,
  double maxWidth = double.infinity,
  TextScaler scaler = TextScaler.noScaling,
}) {
  TextPainter lay(TextStyle st) => TextPainter(
    text: TextSpan(text: s, style: st),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  var p = lay(style);
  if (p.width > maxWidth) p = lay(style.copyWith(fontSize: style.fontSize! * maxWidth / p.width));
  p.paint(canvas, at - Offset(p.width * align, 0));
  return p.height;
}

/// Charts keep their shape, so their labels grow only a little with the phone's text size.
TextScaler _scaler(BuildContext context) => MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2);

// ── Where Your Hours Go ─────────────────────────────────────────────────────────────────────────────────────────────

/// Genres inside, their novels outside. Tapping a genre shows its novels.
class HoursCard extends StatefulWidget {
  const HoursCard({super.key, required this.v, required this.onAll});

  final StatsView v;
  final VoidCallback onAll;

  @override
  State<HoursCard> createState() => _HoursCardState();
}

const _shades = [1.0, .72, .5, .32];
bool _isOther(GenreGroupView g) => g.name == 'Other';
Color _shade(GenreGroupView g, int i, [double k = 1]) =>
    _isOther(g) ? Paper.fg2.withValues(alpha: .24 * k) : Paper.t.accent.withValues(alpha: _shades[i] * k);

class _HoursCardState extends State<HoursCard> {
  int? _at;

  /// Nothing in this period names a genre: the novels are the slices instead.
  bool get _byNovel => widget.v.genreGroups.every(_isOther);
  late List<GenreGroupView> _groups = _slices();

  List<GenreGroupView> _slices() {
    if (!_byNovel) return widget.v.genreGroups;
    final novels = [for (final g in widget.v.genreGroups) ...g.novels]; // most read first
    final rest = novels.skip(4).toList();
    return [
      for (final n in novels.take(4)) GenreGroupView(name: n.title, seconds: n.seconds, novels: [n]),
      if (rest.isNotEmpty) GenreGroupView(name: 'Other', seconds: rest.fold(0, (s, n) => s + n.seconds), novels: rest),
    ];
  }

  int get _total => max(1, _groups.fold(0, (n, g) => n + g.seconds));

  @override
  void didUpdateWidget(HoursCard old) {
    super.didUpdateWidget(old);
    if (identical(old.v, widget.v)) return;
    _at = null; // another period
    _groups = _slices();
  }

  void _pick(int? i) => setState(() => _at = i == _at ? null : i);

  /// What was tapped, `at` measured from the ring's middle in its 180-wide drawing.
  void _tapRing(Offset at) {
    if (at.distance < 41) return _pick(null);
    if (at.distance > 92) return;
    var turn = (atan2(at.dx, -at.dy) / (2 * pi) + 1) % 1 * _total;
    for (final (i, g) in _groups.indexed) {
      if ((turn -= g.seconds) < 0) return _pick(i);
    }
  }

  String _share(GenreGroupView g) {
    final n = (g.seconds * 100 / _total).round();
    return n == 0 ? '<1%' : '$n%';
  }

  @override
  Widget build(BuildContext context) {
    final top = widget.v.mostRead.firstOrNull?.book.title;
    final head = CardHead(
      'Where Your Hours Go',
      link: 'See All',
      linkKey: const Key('stats-most-read-all'),
      onLink: widget.onAll,
    );
    final at = _at == null ? null : _groups[_at!];
    final line = MediaQuery.textScalerOf(context).scale(StatTxt.line.fontSize!) * StatTxt.line.height!;
    final novels = _groups.fold(0, (n, g) => n + g.novels.length);
    final (mid, sub) = at == null
        ? ('$novels', novels == 1 ? 'novel' : 'novels')
        : (_time(at.seconds), _byNovel && !_isOther(at) ? 'read' : at.name);
    return StatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          head,
          const SizedBox(height: 3),
          // Always one line: a title is cut, a genre shrinks to fit.
          _fade(
            size: Text('', style: StatTxt.line),
            at == null
                ? Text(
                    top == null ? '' : 'Most read: $top',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: StatTxt.line,
                  )
                : _oneLine(
                    '${_share(at).replaceFirst('<', 'Less than ')} of your time went to '
                    '${_isOther(at) ? 'other novels' : at.name}.',
                    StatTxt.line,
                    height: line,
                  ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, c) {
              // A small tablet's detail pane: the list goes under the ring.
              final narrow = c.maxWidth < 240;
              final size = min(180.0, c.maxWidth * (narrow ? 1 : .5));
              final k = size / 180;
              final ring = Semantics(
                // Its slices are the list beside it, so all it needs is the way back.
                button: at != null,
                onTap: at == null ? null : () => _pick(null),
                label: at == null
                    ? 'Reading time by ${_byNovel ? 'novel' : 'genre'}: ${[for (final g in _groups) '${g.name} ${_share(g)}'].join(', ')}'
                    : 'Show every ${_byNovel ? 'novel' : 'genre'}',
                excludeSemantics: true,
                child: GestureDetector(
                  key: const Key('hours-ring'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => _tapRing((d.localPosition - Offset(size / 2, size / 2)) / k),
                  child: SizedBox.square(
                    dimension: size,
                    child: TweenAnimationBuilder<List<double>>(
                      tween: _ListTween([for (var i = 0; i < _groups.length; i++) _at == null || _at == i ? 1 : .22]),
                      duration: Motion.quick,
                      builder: (context, dim, child) =>
                          CustomPaint(painter: _GenreRing(_groups, _total, dim, Paper.t), child: child),
                      child: Center(
                        child: SizedBox(
                          width: 72 * k,
                          child: _fade(
                            alignment: Alignment.center,
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(mid, style: StatTxt.number),
                                  Text(sub, style: StatTxt.tiny),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              // As tall as the longest list, so picking a genre moves nothing below.
              final list = _fade(
                size: IndexedStack(index: null, children: [_list(null), for (final g in _groups) _list(g)]),
                _list(at),
              );
              return narrow
                  ? Column(children: [ring, const SizedBox(height: 12), list])
                  : Row(
                      children: [
                        ring,
                        const SizedBox(width: 14),
                        Expanded(child: list),
                      ],
                    );
            },
          ),
          const SizedBox(height: 14),
          Text(
            at == null
                ? (_byNovel ? 'Tap a novel to see its time.' : 'Tap a genre to see its novels.')
                : 'Tap the middle to see every ${_byNovel ? 'novel' : 'genre'}.',
            style: StatTxt.note,
          ),
        ],
      ),
    );
  }

  static String _time(int seconds) => seconds > 0 && seconds < 60 ? '<1m' : hoursMinutes(seconds);

  Widget _oneLine(String s, TextStyle style, {double? height}) => _byNovel
      ? Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)
      : SizedBox(
          height: height,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(s, maxLines: 1, style: style),
          ),
        );

  /// What a pick changes fades with the ring; [size] keeps its room.
  Widget _fade(Widget child, {Widget? size, Alignment alignment = Alignment.centerLeft}) => AnimatedSwitcher(
    duration: Motion.quick,
    layoutBuilder: (now, before) => Stack(alignment: alignment, children: [?size, ...before, ?now]),
    child: KeyedSubtree(key: ValueKey(_at), child: child),
  );

  /// Every genre, or the novels of one.
  Widget _list(GenreGroupView? g) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: g == null
        ? [for (final (i, g) in _groups.indexed) _legend(g, i)]
        : [
            for (final n in g.novels.take(3)) _novel(n.title, n.seconds),
            if (g.novels.length > 3)
              _novel('${g.novels.length - 3} more', g.novels.skip(3).fold(0, (n, x) => n + x.seconds)),
          ],
  );

  Widget _legend(GenreGroupView g, int i) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _pick(i),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(shape: BoxShape.circle, color: _shade(g, i, _isOther(g) ? 2 : 1)),
            ),
            const SizedBox(width: 8),
            Expanded(child: _oneLine(g.name, Txt.subhead)),
            const SizedBox(width: 4),
            Text(_share(g), style: Txt.subhead.copyWith(color: Paper.fg2)),
          ],
        ),
      ),
    ),
  );

  Widget _novel(String title, int seconds) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Txt.novelTitleS.copyWith(fontSize: 14, height: 17 / 14),
        ),
        const SizedBox(height: 2),
        Text(_time(seconds), style: StatTxt.small),
      ],
    ),
  );
}

/// How strongly each genre shows; fades between picks.
class _ListTween extends Tween<List<double>> {
  _ListTween(List<double> end) : super(end: end);

  @override
  List<double> lerp(double t) => [
    // Another period may bring another number of genres.
    for (final (i, e) in end!.indexed) i < begin!.length ? begin![i] + (e - begin![i]) * t : e,
  ];
}

class _GenreRing extends CustomPainter {
  _GenreRing(this.groups, this.total, this.dim, this.theme);

  final List<GenreGroupView> groups;
  final int total;
  final List<double> dim;
  final Tokens theme;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate(size.width / 2, size.height / 2)
      ..scale(size.width / 180);
    final gap = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = theme.raised;
    void slice(double from, double sweep, double inner, double outer, Color color) {
      final a = Rect.fromCircle(center: Offset.zero, radius: outer),
          b = Rect.fromCircle(center: Offset.zero, radius: inner);
      if (sweep > 2 * pi - .001) {
        // A full turn has no edges.
        canvas.drawPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addOval(a)
            ..addOval(b),
          Paint()..color = color,
        );
        return;
      }
      final p = Path()
        ..arcTo(a, from, sweep, true)
        ..arcTo(b, from + sweep, -sweep, false)
        ..close();
      canvas
        ..drawPath(p, Paint()..color = color)
        ..drawPath(p, gap);
    }

    var at = -pi / 2;
    for (final (i, g) in groups.indexed) {
      final turn = 2 * pi / total;
      slice(at, g.seconds * turn, 42, 66, _shade(g, i, dim[i]));
      var from = at;
      // Most read first, so the slivers are the tail: together they make one slice.
      final big = g.novels.where((n) => n.seconds * turn >= pi / 90).toList();
      final rest = g.seconds - big.fold(0, (n, x) => n + x.seconds);
      for (final s in [for (final n in big) n.seconds, if (rest > 0) rest]) {
        slice(from, s * turn, 68, 89, _shade(g, i, dim[i] * (_isOther(g) ? .8 : .6)));
        from += s * turn;
      }
      at += g.seconds * turn;
    }
  }

  @override
  bool shouldRepaint(_GenreRing old) => old.groups != groups || old.dim != dim || old.theme != theme;
}

// ── Reading Rhythm ──────────────────────────────────────────────────────────────────────────────────────────────────

/// First of the two hours in a row you read most (11 pm runs into midnight); none without reading.
int? bestWindow(List<int> hours) {
  int two(int h) => hours[h] + hours[(h + 1) % 24];
  final best = [for (var h = 0; h < 24; h++) h].reduce((a, b) => two(b) > two(a) ? b : a);
  return two(best) == 0 ? null : best;
}

/// "9 to 11 pm", "11 pm to 1 am".
String windowWords(int from) {
  final a = clock(from), b = clock((from + 2) % 24);
  final same = a.substring(a.length - 2) == b.substring(b.length - 2);
  return '${same ? a.substring(0, a.length - 3) : a} to $b';
}

/// The parts of a day: name, first hour, first hour after (past midnight counts on).
const _parts = [('Morning', 5, 12), ('Afternoon', 12, 17), ('Evening', 17, 21), ('Night', 21, 29)];

/// Which days and what time of day you read, over the last 14 weeks.
class RhythmCard extends StatelessWidget {
  const RhythmCard({super.key, required this.o, required this.goalMinutes});

  final OverallView o;
  final int goalMinutes;

  @override
  Widget build(BuildContext context) {
    final read = o.days.where((s) => s > 0).length;
    final known = read >= 7;
    final byDay = [
      for (var d = 0; d < 7; d++) [for (var i = d; i < o.days.length; i += 7) o.days[i]].fold(0, (a, b) => a + b),
    ];
    final top = known ? byDay.indexOf(byDay.reduce(max)) : null;
    final total = max(1, o.hours.fold(0, (a, b) => a + b));
    final shares = [
      for (final (_, a, b) in _parts)
        ([for (var h = a; h < b; h++) o.hours[h % 24]].fold(0, (x, y) => x + y) * 100 / total).round(),
    ];
    final window = bestWindow(o.hours);
    final scaler = _scaler(context);
    final k = scaler.scale(12) / 12;
    Widget square(double a) => Container(
      width: 10,
      height: 10,
      margin: const EdgeInsets.only(left: 4),
      decoration: BoxDecoration(color: _heat(a), borderRadius: BorderRadius.circular(2)),
    );
    return StatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CardHead('Reading Rhythm', note: 'Last 14 weeks'),
          const SizedBox(height: 6),
          Text(
            top == null ? 'Your pattern shows after 7 days of reading.' : 'You read most on ${weekdays[top]}s.',
            style: weight(StatTxt.small, 500).copyWith(color: Paper.fg),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, c) {
              final pitch = min(26.0, (c.maxWidth - 34 * k + 3.7) / 14);
              return Semantics(
                label: 'Reading on each day of the last 14 weeks',
                child: CustomPaint(
                  size: Size(c.maxWidth, 20 * k + 7 * pitch - 3.7),
                  painter: _Squares(o, goalMinutes * 60, top, pitch, scaler, k, Paper.t),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: Text('$read day${read == 1 ? '' : 's'} with reading', style: StatTxt.small)),
              Text('Less', style: StatTxt.small),
              for (final a in const [0.0, .35, .65, 1.0]) square(a),
              const SizedBox(width: 4),
              Text('More', style: StatTxt.small),
            ],
          ),
          if (known && window != null) ...[
            const SizedBox(height: 16),
            hairline(),
            const SizedBox(height: 18),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('Time of day', style: StatTxt.line),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Most often ${windowWords(window)}', textAlign: TextAlign.end, style: StatTxt.note),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Semantics(
              label:
                  'Share of reading: ${[for (final (i, p) in _parts.indexed) '${p.$1.toLowerCase()} ${shares[i]}%'].join(', ')}',
              child: CustomPaint(
                key: const Key('rhythm-curve'),
                size: Size(double.infinity, 96 + 38 * k),
                painter: _Curve(o.hours, shares, scaler, Paper.t),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A day's square: nothing read, some, half the goal, the goal.
Color _heat(double a) => a == 0 ? Paper.selected : Paper.t.accent.withValues(alpha: a);

class _Squares extends CustomPainter {
  _Squares(this.o, this.goal, this.top, this.pitch, this.scaler, this.k, this.theme);

  final OverallView o;
  final int goal;

  /// The weekday read most, in bold.
  final int? top;
  final double pitch, k;
  final TextScaler scaler;
  final Tokens theme;

  @override
  void paint(Canvas canvas, Size size) {
    final left = 34 * k, head = 20 * k, side = pitch - 3.7;
    final label = weight(Txt.caption, 500).copyWith(color: theme.fg2, height: 1);
    // A month's name sits over the week holding its first day.
    int month(int week) => dayDate(min(o.from + week * 7 + 6, o.today)).month;
    for (var w = 0; w < 14; w++) {
      if (w == 0 ? month(0) == month(1) : month(w) != month(w - 1)) {
        final last = w == 13; // wider than its week: ends with it instead
        _text(
          canvas,
          shortMonths[month(w) - 1],
          Offset(left + w * pitch + (last ? side : 0), 1),
          label,
          align: last ? 1 : 0,
          scaler: scaler,
        );
      }
    }
    for (var d = 0; d < 7; d++) {
      _text(
        canvas,
        weekdays[d].substring(0, 3),
        Offset(0, head + d * pitch + side / 2 - 6 * k),
        d == top ? weight(label, 600).copyWith(color: theme.fg) : label,
        scaler: scaler,
      );
    }
    for (final (i, s) in o.days.indexed) {
      if (o.from + i > o.today) break;
      final a = s == 0
          ? 0.0
          : s >= goal
          ? 1.0
          : s * 2 >= goal
          ? .65
          : .35;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left + i ~/ 7 * pitch, head + i % 7 * pitch, side, side),
          const Radius.circular(4),
        ),
        Paint()..color = _heat(a),
      );
    }
  }

  @override
  bool shouldRepaint(_Squares old) =>
      old.o != o || old.goal != goal || old.pitch != pitch || old.k != k || old.theme != theme;
}

/// Reading by hour from 5 am to 5 am, split into the parts of the day, the largest in accent.
class _Curve extends CustomPainter {
  _Curve(this.hours, this.shares, this.scaler, this.theme);

  final List<int> hours;
  final List<int> shares;
  final TextScaler scaler;
  final Tokens theme;

  @override
  void paint(Canvas canvas, Size size) {
    const base = 88.0;
    final hw = size.width / 24, peak = hours.reduce(max);
    final edge = (hours[4] + hours[5]) / 2;
    Offset at(double x, num v) => Offset(x, base - 76 * v / peak);
    final p = [at(0, edge), for (var i = 0; i < 24; i++) at((i + .5) * hw, hours[(i + 5) % 24]), at(size.width, edge)];
    // Monotone cubic: never dips under zero or rises above a real hour.
    final d = [for (var i = 0; i + 1 < p.length; i++) (p[i + 1].dy - p[i].dy) / (p[i + 1].dx - p[i].dx)];
    final m = [
      d.first,
      for (var i = 1; i < d.length; i++) d[i - 1] * d[i] <= 0 ? 0.0 : 2 * d[i - 1] * d[i] / (d[i - 1] + d[i]),
      d.last,
    ];
    final line = Path()..moveTo(p.first.dx, p.first.dy);
    for (var i = 0; i < d.length; i++) {
      final w = (p[i + 1].dx - p[i].dx) / 3;
      line.cubicTo(
        p[i].dx + w,
        p[i].dy + m[i] * w,
        p[i + 1].dx - w,
        p[i + 1].dy - m[i + 1] * w,
        p[i + 1].dx,
        p[i + 1].dy,
      );
    }
    final area = Path.from(line)
      ..lineTo(size.width, base)
      ..lineTo(0, base)
      ..close();
    final best = shares.indexOf(shares.reduce(max));
    double x(int hour) => (hour - 5) * hw;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = theme.fg2.withValues(alpha: .5);
    canvas
      ..drawPath(area, Paint()..color = theme.selected)
      ..drawPath(line, stroke)
      ..save()
      ..clipRect(Rect.fromLTRB(x(_parts[best].$2), 0, x(_parts[best].$3), base + 2))
      ..drawPath(area, Paint()..color = theme.accent.withValues(alpha: .22))
      ..drawPath(
        line,
        stroke
          ..strokeWidth = 2.5
          ..color = theme.accent,
      )
      ..restore();
    final dash = Paint()
      ..strokeWidth = 1
      ..color = theme.fg2.withValues(alpha: .28);
    // One size for all four names: the largest at which each fits its part.
    final bold = weight(Txt.caption, 600);
    final fit = [
      for (final (name, a, b) in _parts)
        (x(b) - x(a) - 8) /
            (TextPainter(
              text: TextSpan(text: name, style: bold),
              textDirection: TextDirection.ltr,
              textScaler: scaler,
            )..layout()).width,
    ].reduce(min);
    final label = bold.copyWith(fontSize: bold.fontSize! * min(1, fit));
    for (final (i, (name, a, b)) in _parts.indexed) {
      for (var y = 8.0; i > 0 && y < base; y += 6) {
        canvas.drawLine(Offset(x(a), y), Offset(x(a), y + 2), dash);
      }
      final color = i == best ? theme.fg : theme.fg2;
      final mid = (x(a) + x(b)) / 2, room = x(b) - x(a) - 8;
      final h = _text(
        canvas,
        name,
        Offset(mid, 96),
        weight(label, i == best ? 600 : 500).copyWith(color: color),
        align: .5,
        scaler: scaler,
      );
      _text(
        canvas,
        '${shares[i]}%',
        Offset(mid, 98 + h),
        Txt.button.copyWith(color: color, height: 1.2),
        align: .5,
        maxWidth: room,
        scaler: scaler,
      );
    }
  }

  @override
  bool shouldRepaint(_Curve old) => old.hours != hours || old.scaler != scaler || old.theme != theme;
}

// ── Genre Strength ──────────────────────────────────────────────────────────────────────────────────────────────────

/// How often you stay with a genre: the share of its novels you read past chapter 25.
class StrengthCard extends StatelessWidget {
  const StrengthCard({super.key, required this.o});

  final OverallView o;

  @override
  Widget build(BuildContext context) {
    final list = o.strength;
    if (list.length < 3) {
      return StatCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CardHead('Genre Strength'),
            const SizedBox(height: 6),
            Text(
              'Start a few more novels to see which genres hold you.',
              style: Txt.subhead.copyWith(color: Paper.fg2),
            ),
          ],
        ),
      );
    }
    // The core lists genres by novels started, so a tie goes to the one with more.
    final best = list.reduce((a, b) => b.kept * a.started > a.kept * b.started ? b : a);
    final scaler = _scaler(context);
    return StatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CardHead('Genre Strength'),
          const SizedBox(height: 6),
          Text(
            best.kept == 0 ? 'No novel past chapter 25 yet.' : 'You stick with ${best.name} the most.',
            style: StatTxt.line,
          ),
          const SizedBox(height: 14),
          Semantics(
            label: [for (final g in list) '${g.name} ${_percent(g)}%'].join(', '),
            child: CustomPaint(
              size: Size(double.infinity, 188 + 80 * scaler.scale(13) / 13),
              painter: _Radar(list, best.kept == 0 ? null : best, scaler, Paper.t),
            ),
          ),
          const SizedBox(height: 10),
          Text('Share of novels you read past chapter 25.', style: StatTxt.note),
        ],
      ),
    );
  }
}

int _percent(GenreKeptView g) => (g.kept * 100 / g.started).round();

class _Radar extends CustomPainter {
  _Radar(this.list, this.best, this.scaler, this.theme);

  final List<GenreKeptView> list;
  final GenreKeptView? best;
  final TextScaler scaler;
  final Tokens theme;

  @override
  void paint(Canvas canvas, Size size) {
    final line = scaler.scale(16);
    final mid = Offset(size.width / 2, size.height / 2);
    final r = min(94.0, size.width * .3);
    Offset at(int i, double radius) => mid + Offset.fromDirection(2 * pi * i / list.length - pi / 2, radius);
    Path shape(double Function(int i) radius) =>
        Path()..addPolygon([for (var i = 0; i < list.length; i++) at(i, radius(i))], true);
    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..color = theme.sep;
    for (var k = 1; k <= 4; k++) {
      canvas.drawPath(shape((_) => r * k / 4), grid);
    }
    double share(int i) => r * list[i].kept / list[i].started;
    for (var i = 0; i < list.length; i++) {
      canvas.drawLine(mid, at(i, r), grid);
    }
    canvas
      ..drawPath(shape(share), Paint()..color = theme.accent.withValues(alpha: .2))
      ..drawPath(
        shape(share),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round
          ..color = theme.accent,
      );
    for (final (i, g) in list.indexed) {
      final top = g == best;
      canvas.drawCircle(at(i, share(i)), top ? 5.5 : 3.5, Paint()..color = theme.accent);
      final p = at(i, r + 10), side = p.dx - mid.dx;
      final align = side.abs() < 2
          ? .5
          : side > 0
          ? 0.0
          : 1.0;
      // Two lines: above the top corner, below a bottom one, beside the rest.
      final down = (p.dy - mid.dy) / (r + 10);
      final y = p.dy - line * (1 - down);
      final room = align == .5 ? size.width : size.width / 2 - side.abs();
      _text(
        canvas,
        g.name,
        Offset(p.dx, y),
        weight(Txt.footnote, top ? 600 : 500).copyWith(color: top ? theme.textAccent : theme.fg, height: 16 / 13),
        align: align,
        maxWidth: room,
        scaler: scaler,
      );
      _text(
        canvas,
        '${_percent(g)}%',
        Offset(p.dx, y + line),
        Txt.footnote.copyWith(color: theme.fg2, height: 16 / 13),
        align: align,
        maxWidth: room,
        scaler: scaler,
      );
    }
  }

  @override
  bool shouldRepaint(_Radar old) => old.list != list || old.scaler != scaler || old.theme != theme;
}
