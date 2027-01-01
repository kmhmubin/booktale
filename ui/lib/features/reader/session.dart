import 'dart:math' show max, min;

import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../theme/components.dart';
import '../../theme/liquid.dart' show LiquidScope;
import '../../theme/paper.dart';

/// This sitting's reading (Readwise-style session): words read, active seconds and a focus timeline.
/// The reader calls [tick] once a second.
class ReadingSession extends ChangeNotifier {
  int words = 0, seconds = 0;

  /// One entry per minute since the book opened: (active seconds, words read).
  final minutes = <(int, int)>[];

  int _ticks = 0, _credit = 0;

  /// Most words a second of reading can earn (1,200 a minute): jumps by the rail, the chapter list or a fling
  /// move the top paragraph without anyone reading what they skipped.
  // ponytail: a rate cap, not per-paragraph dwell times; good enough to keep skimming from counting.
  static const _perSecond = 20;

  /// [active]: app in front and someone reading. [passed]: words in the paragraphs the top of the page moved
  /// forward over since the last tick.
  void tick({required bool active, int passed = 0}) {
    if (_ticks++ % 60 == 0) minutes.add((0, 0));
    var (a, w) = minutes.last;
    if (active) {
      seconds++;
      a++;
      _credit = min(_credit + _perSecond, _perSecond * 120); // a long page in Pages mode still counts in full
    }
    final got = min(passed, _credit);
    if (got > 0) {
      words += got;
      w += got;
      _credit -= got;
      notifyListeners();
    }
    minutes[minutes.length - 1] = (a, w);
  }

  /// 0 until there's enough to go on.
  int get wpm => seconds < 10 ? 0 : (words * 60 / seconds).round();

  /// Words a minute to judge what is left by: the reader's own once there's enough to go on, else a usual one.
  int get pace => words >= 100 && seconds >= 60 ? wpm.clamp(100, 600) : 230;

  /// "6 min".
  String get time => seconds < 60 ? '< 1 min' : '${(seconds / 60).round()} min';

  /// Worth a card when the book closes.
  bool get worthShowing => words >= 100 && seconds >= minSeconds;

  /// Tests shorten it.
  static int minSeconds = 60;

  /// 0 (away or interrupted) to 1 (immersed) for each minute: time on the page times a steady pace.
  List<double> get focus {
    final pace = max(1.0, wpm * 0.5);
    return [for (final (a, w) in minutes) (a / 60) * min(1.0, w / pace)];
  }
}

/// 12480 → "12,480".
String groupedCount(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

/// Top-right capsule (replaces the chapter % ring): words read this session, counting up like a step counter. A tap
/// drops a small card out of it.
class WordCounter extends StatelessWidget {
  const WordCounter({super.key, required this.session, required this.minutesLeft});

  final ReadingSession session;

  /// In the chapter, at [ReadingSession.pace].
  final int Function() minutesLeft;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      label: l10n.wordsReadThisSession,
      child: Pressable(
        key: const Key('reader-session'),
        onTap: () => showPopover<void>(
          context,
          anchor: rectOf(context),
          items: (_) => [_SessionMenu(session: session, minutesLeft: minutesLeft())],
        ),
        glass: LiquidScope.isOn(context),
        child: Glass(
          radius: 22,
          color: p.raised,
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(size: const Size.square(11), painter: _Asterisk(p.accent)),
                  const SizedBox(width: 6),
                  ListenableBuilder(
                    listenable: session,
                    builder: (context, _) => TweenAnimationBuilder<double>(
                      tween: Tween(end: session.words.toDouble()),
                      duration: Motion.page,
                      curve: Motion.curve,
                      builder: (context, v, _) => Text(
                        groupedCount(v.round()),
                        key: const Key('reader-words'),
                        style: Txt.label.copyWith(color: p.fg, fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What drops out of the [WordCounter]: this session so far, and when the chapter ends at this pace.
class _SessionMenu extends StatelessWidget {
  const _SessionMenu({required this.session, required this.minutesLeft});

  final ReadingSession session;
  final int minutesLeft;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget row(String icon, String label, String value) => Container(
      constraints: const BoxConstraints(minHeight: 46),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.sep))),
      child: Row(
        children: [
          BtIcon(icon, size: 19, color: p.fg2),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: Txt.subhead.copyWith(color: p.fg2))),
          const SizedBox(width: 12),
          Text(value, style: Txt.button.copyWith(color: p.fg, fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      ),
    );
    return SizedBox(
      key: const Key('session-menu'),
      width: 264,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 2),
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.thisSession, style: Txt.footnote.copyWith(color: p.fg2)),
              const SizedBox(height: 4),
              MergeSemantics(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      CustomPaint(size: const Size.square(20), painter: _Asterisk(p.accent)),
                      const SizedBox(width: 9),
                      Text(
                        groupedCount(session.words),
                        style: Txt.largeTitle.copyWith(color: p.fg, fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 9),
                        child: Text(session.words == 1 ? 'word' : 'words', style: Txt.body.copyWith(color: p.fg2)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              row('clock', l10n.readingTime, session.time),
              row('timer', 'Pace', session.wpm == 0 ? '–' : '${groupedCount(session.wpm)} words/min'),
              row('book-open', 'Chapter Ends', 'in $minutesLeft min'),
            ],
          ),
        ),
      ),
    );
  }
}

class _Asterisk extends CustomPainter {
  _Asterisk(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final pen = Paint()
      ..color = colour
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      final a = i * 3.14159265 / 3 + 3.14159265 / 2;
      final d = Offset.fromDirection(a, r - 1);
      canvas.drawLine(c - d, c + d, pen);
    }
  }

  @override
  bool shouldRepaint(_Asterisk old) => old.colour != colour;
}

/// The card when the book closes: words, time, average speed and the focus timeline.
Future<void> showSessionCard(BuildContext context, ReadingSession s) => showBtSheet<void>(
  context,
  title: l10n.thisSession,
  builder: (context, _) => SessionCard(session: s),
);

class SessionCard extends StatelessWidget {
  const SessionCard({super.key, required this.session});

  final ReadingSession session;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final s = session;
    Widget stat(String value, String label) => Expanded(
      child: Column(
        children: [
          Text(value, style: Txt.headline.copyWith(color: p.fg)),
          const SizedBox(height: 2),
          Text(label, style: Txt.caption.copyWith(color: p.fg2)),
        ],
      ),
    );
    return Padding(
      key: const Key('session-card'),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CustomPaint(size: const Size.square(22), painter: _Asterisk(p.accent)),
              const SizedBox(width: 10),
              Text(groupedCount(s.words), style: Txt.largeTitle.copyWith(color: p.fg)),
            ],
          ),
          Text(l10n.wordsRead, style: Txt.subhead.copyWith(color: p.fg2)),
          const SizedBox(height: 20),
          Row(children: [stat(s.time, l10n.readingTime), stat(s.wpm == 0 ? '–' : groupedCount(s.wpm), l10n.wordsAMinute)]),
          const SizedBox(height: 24),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(l10n.focus, style: Txt.footnote.copyWith(color: p.fg2)),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            width: double.infinity,
            child: CustomPaint(painter: FocusTimeline(s.focus, p.sep, p.accent)),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(l10n.interrupted, style: Txt.caption.copyWith(color: p.fg2)),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(2),
                    gradient: LinearGradient(colors: [p.sep, p.accent]),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(l10n.immersed, style: Txt.caption.copyWith(color: p.fg2)),
            ],
          ),
        ],
      ),
    );
  }
}

/// One bar a minute (grouped down to 40 bars for long sittings): taller and more accent the more immersed.
class FocusTimeline extends CustomPainter {
  FocusTimeline(this.focus, this.low, this.high);

  final List<double> focus;
  final Color low, high;

  @override
  void paint(Canvas canvas, Size size) {
    if (focus.isEmpty) return;
    const most = 40;
    final per = (focus.length / most).ceil();
    final bars = [
      for (var i = 0; i < focus.length; i += per)
        focus.sublist(i, min(i + per, focus.length)).reduce((a, b) => a + b) / min(per, focus.length - i),
    ];
    final slot = size.width / max(bars.length, 12);
    final w = max(3.0, slot - 3);
    for (var i = 0; i < bars.length; i++) {
      final f = bars[i].clamp(0.0, 1.0);
      final h = 6 + (size.height - 6) * f;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(i * slot, size.height - h, w, h), Radius.circular(w / 2)),
        Paint()..color = Color.lerp(low, high, f)!,
      );
    }
  }

  @override
  bool shouldRepaint(FocusTimeline old) => old.focus != focus;
}
