import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'paper.dart';

/// Golpo, Booktale's kitten, sitting on a soft circle and doing something that fits the screen. [pose]: Reading,
/// Celebrate, Rest, Search, Welcome, Moving, Caught Up, Offline, Notes, No Connection, Add Source, Backed Up, Notify.
///
/// It fades in the first time it is really on screen, then blinks, sways its tail and moves what it holds; a tap makes
/// it hop. With Reduce Motion it sits still.
class Golpo extends StatefulWidget {
  const Golpo(this.pose, {super.key, this.size = 150, this.circle = true});

  final String pose;
  final double size;

  /// The circle behind it, in the accent's tint.
  final bool circle;

  static const poses = [
    'Reading', 'Celebrate', 'Rest', 'Search', 'Welcome', 'Moving', 'Caught Up', 'Offline', 'Notes', 'No Connection',
    'Add Source', 'Backed Up', 'Notify', //
  ];

  /// Tests that wait for the screen to settle turn this off: Golpo never stops moving, so pumpAndSettle would wait out
  /// its 10 minute timeout.
  @visibleForTesting
  static bool animate = true;

  /// Reduce Motion, or a test that turned [animate] off.
  static bool stillIn(BuildContext context) => !animate || MediaQuery.disableAnimationsOf(context);

  @override
  State<Golpo> createState() => _GolpoState();
}

class _GolpoState extends State<Golpo> with TickerProviderStateMixin {
  late final _life = AnimationController(vsync: this, duration: const Duration(seconds: 7));
  late final _hop = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), value: 1);
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = Golpo.stillIn(context);
    if (still) {
      _shown = true;
      (_life..stop()).value = GolpoPainter.stillAt;
    } else if (!_seen(context)) {
      // Here, not by a TickerMode below: that only reaches the widgets under it, and these tickers are this state's. A
      // kitten in a hidden tab kept the whole app drawing.
      _life.stop();
    } else {
      _play();
    }
    if (_shown || !Visibility.of(context)) return;
    // One frame unseen first, so there is something to fade in from.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  /// Not in a hidden tab, nor under a page pushed on top.
  static bool _seen(BuildContext context) => Visibility.of(context) && ModalRoute.isCurrentOf(context) != false;

  /// Three rounds, then it sits still, where it began: drawing 60 times a second for a page left open empties the
  /// battery. A tap, or coming back to the page, starts it again.
  void _play() {
    if (!_life.isAnimating) _life.repeat(count: 3);
  }

  @override
  void dispose() {
    _life.dispose();
    _hop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = Golpo.stillIn(context);
    final p = Palette.of(context);
    return ExcludeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: still
            ? null
            : () {
                _hop.forward(from: 0);
                _play();
              },
        child: AnimatedScale(
          scale: _shown ? 1 : 0.94,
          duration: Duration(milliseconds: still ? 0 : 320),
          curve: Motion.curve,
          child: AnimatedOpacity(
            opacity: _shown ? 1 : 0,
            duration: Duration(milliseconds: still ? 0 : 280),
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.square(widget.size),
                painter: GolpoPainter(
                  widget.pose,
                  _life,
                  _hop,
                  circle: widget.circle
                      ? p.accent.withValues(alpha: p.fg.computeLuminance() > 0.5 ? 0.16 : 0.12)
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The kitten itself, drawn as a sticker: black fur, a white edge, big amber eyes, a red collar with a bell.
/// Everything is painted twice, a little fatter in white first ([edge]), which makes the edge.
abstract final class Kitten {
  static const fur = Color(0xFF211C19), farFur = Color(0xFF3A322D), sheen = Color(0xFF4A413A);
  static const edge = Color(0xFFFFFFFF), amber = Color(0xFFF5B72E), amberDeep = Color(0xFFD98A12);
  static const pink = Color(0xFFF0948A),
      collar = Color(0xFFC4472D),
      bell = Color(0xFFF7C948),
      bellLine = Color(0xFF9A6E12);
  static const grow = 4.0;

  static Paint line(Color c, double w) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = w;

  /// Head and ears around (0, 0), about 36 wide and 27 tall under the ears. [ears]: how far they lean back; [droop]: how
  /// far they hang to the sides.
  static Path head(Offset at, double tilt, double ears, [double droop = 0]) {
    Path ear(double side) {
      final m = Matrix4.translationValues(9.6 * side, -7, 0)..rotateZ((0.2 + droop) * side - ears);
      return (Path()
            ..moveTo(-7, 4)
            ..quadraticBezierTo(-5.4, -7, -0.6, -14.2)
            ..quadraticBezierTo(0, -15, 0.6, -14.2)
            ..quadraticBezierTo(5.4, -7, 7, 4)
            ..close())
          .transform(m.storage);
    }

    final p = Path()
      ..moveTo(0, -12.4)
      ..cubicTo(10, -12.8, 17.2, -7.4, 17.8, 1.4)
      ..cubicTo(18.4, 10, 10.6, 14, 0, 14)
      ..cubicTo(-10.6, 14, -18.4, 10, -17.8, 1.4)
      ..cubicTo(-17.2, -7.4, -10, -12.8, 0, -12.4)
      ..close();
    // All three run clockwise, so they fill as one shape.
    p
      ..addPath(ear(-1), Offset.zero)
      ..addPath(ear(1), Offset.zero);
    return p.transform((Matrix4.translationValues(at.dx, at.dy, 0)..rotateZ(tilt)).storage);
  }

  /// Inner ears, eyes, cheeks, nose and mouth. [look]: how far the face turns to the right. [open]: 1 eyes wide, 0 shut
  /// and smiling. [wink]: only the left eye shuts.
  static void face(
    Canvas canvas,
    Offset at,
    double tilt,
    double ears, {
    double look = 0,
    double open = 1,
    bool wink = false,
    double droop = 0,
    bool sad = false,
  }) {
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..rotate(tilt);
    for (final side in const [-1.0, 1.0]) {
      canvas
        ..save()
        ..translate(9.6 * side + look * 0.25, -7)
        ..rotate((0.2 + droop) * side - ears)
        ..drawPath(
          Path()
            ..moveTo(-3.4, 1)
            ..quadraticBezierTo(-2.6, -5, 0, -9.4)
            ..quadraticBezierTo(2.6, -5, 3.4, 1)
            ..quadraticBezierTo(0, -1.2, -3.4, 1)
            ..close(),
          Paint()..color = pink,
        )
        ..restore();
    }
    // Light on the crown.
    canvas.drawArc(
      Rect.fromCenter(center: Offset(look * 0.5, 0.4), width: 21, height: 20),
      -2.25,
      0.42,
      false,
      line(sheen, 1.7),
    );

    canvas.translate(look, 0);
    final blush = Paint()..color = pink.withValues(alpha: 0.5);
    for (final side in const [-1.0, 1.0]) {
      // The eye on the far side of a turned head is narrower.
      final w = side > 0 ? 8.8 - look * 0.35 : 8.8;
      final x = 7.2 * side - (side > 0 ? look * 0.2 : 0);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x + 3.4 * side, 7.4), width: 5.2 - look * 0.2, height: 2.8),
        blush,
      );
      final o = wink && side < 0 ? 0.0 : open;
      if (o < 0.3) {
        canvas.drawArc(
          Rect.fromCenter(center: Offset(x, 2.6), width: w - 1.4, height: 5.4),
          pi + 0.35,
          pi - 0.7,
          false,
          line(amber, 1.8),
        );
        continue;
      }
      final eye = Rect.fromCenter(center: Offset(x, 1), width: w, height: 9.8 * o);
      canvas
        ..drawOval(
          eye,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [amberDeep, amber],
            ).createShader(eye),
        )
        ..drawOval(
          Rect.fromCenter(center: Offset(x + 0.3, 0.8), width: w - 2.7, height: 9.8 * o - 2.3),
          Paint()..color = const Color(0xFF120E0C),
        )
        ..drawCircle(Offset(x - 1.2, -1.2 * o), 1.6, Paint()..color = edge)
        ..drawCircle(Offset(x + 1.5, 3 * o), 0.8, Paint()..color = edge);
    }
    canvas
      ..drawPath(
        Path()
          ..moveTo(-1.7, 5.4)
          ..quadraticBezierTo(0, 4.7, 1.7, 5.4)
          ..quadraticBezierTo(1.2, 7.2, 0, 7.4)
          ..quadraticBezierTo(-1.2, 7.2, -1.7, 5.4)
          ..close(),
        Paint()..color = pink,
      )
      ..drawPath(
        sad
            ? (Path()
                ..moveTo(-2.4, 10.2)
                ..quadraticBezierTo(0, 7.9, 2.4, 10.2))
            : (Path()
                ..moveTo(-3.1, 8.2)
                ..quadraticBezierTo(-1.5, 10.3, 0, 8.2)
                ..quadraticBezierTo(1.5, 10.3, 3.1, 8.2)),
        line(const Color(0xFFCDBBAA), 1),
      )
      ..restore();
  }

  static void bellAt(Canvas canvas, Offset at, [double swing = 0]) {
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..rotate(swing)
      ..drawCircle(const Offset(0, 2.4), 3, Paint()..color = bell)
      ..drawLine(const Offset(-2.2, 2.3), const Offset(2.2, 2.3), line(bellLine, 0.8))
      ..drawCircle(const Offset(0, 3.8), 0.75, Paint()..color = bellLine)
      ..restore();
  }
}

class GolpoPainter extends CustomPainter {
  GolpoPainter(this.pose, this.life, this.hop, {this.circle}) : super(repaint: Listenable.merge([life, hop]));

  final String pose;

  /// 0-1, again and again; and one hop, at rest at 1.
  final Animation<double> life, hop;
  final Color? circle;

  static const stillAt = 0.9;
  static const _paper = Color(0xFFFFF6E3),
      _line = Color(0xFFC9B79A),
      _teal = Color(0xFF3F8C8C),
      _sky = Color(0xFFDDEAF0);
  static const _card = Color(0xFFDDA66B), _cardDark = Color(0xFFBE8548), _grey = Color(0xFF8B8F94);

  /// A thing the kitten holds: a sticker too, so with the white edge.
  static void _thing(Canvas c, Path p, Color color) => c
    ..drawPath(p, Kitten.line(Kitten.edge, Kitten.grow))
    ..drawPath(p, Paint()..color = color);

  static Path _box(double x, double y, double w, double h, [double r = 2]) =>
      Path()..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)));

  static Path _poly(List<double> xy) =>
      Path()..addPolygon([for (var i = 0; i < xy.length; i += 2) Offset(xy[i], xy[i + 1])], true);

  static Path _stroke(List<double> xy) =>
      Path()..addPolygon([for (var i = 0; i < xy.length; i += 2) Offset(xy[i], xy[i + 1])], false);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    if (circle != null) canvas.drawCircle(const Offset(50, 50), 48, Paint()..color = circle!);
    final v = life.value;
    double beat(int times) => sin(v * times * 2 * pi);
    final up = 7 * sin(hop.value * pi);
    // The shadow stays on the floor.
    if (pose != 'Backed Up') {
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(52, 90.5), width: 56 - up, height: 5),
        Paint()..color = const Color(0x26000000),
      );
    }
    canvas.translate(18, 11.5 - up);
    if (pose == 'Rest') return _asleep(canvas, v);
    if (pose == 'Celebrate') _confetti(canvas, v);
    if (pose == 'Backed Up') _cloud(canvas, beat(2));
    if (pose == 'Moving') {
      // The box's far side and its open flaps.
      _thing(canvas, _poly([4, 52, 60, 52, 58, 60, 6, 60]), _cardDark);
    }

    final waving = v < 0.34 ? sin(v / 0.34 * pi) : 0.0;
    final wave = waving * sin(v / 0.34 * 6 * pi);
    final sad = pose == 'No Connection';
    final happy = pose == 'Celebrate' || pose == 'Caught Up' || pose == 'Backed Up';
    final reading = pose == 'Reading';
    final blink = const [0.52, 0.56, 0.8].any((b) => (v - b).abs() < 0.012);
    // Searching, it looks from side to side; reading, along the lines.
    final look = switch (pose) {
      'Search' => 2.4 * beat(2),
      'Reading' => 1.6 * beat(3),
      'Notes' => 1.8 + 0.4 * beat(4),
      _ => 0.0,
    };
    final headAt = Offset(32, 31.5 - 0.5 * beat(3) + (reading ? 1.5 : 0));
    final tilt = switch (pose) {
      'Search' => 0.06 * beat(2),
      'Notes' => 0.07,
      'No Connection' => -0.06,
      'Celebrate' => 0.05 * beat(6),
      _ => 0.05 * waving,
    };
    final droop = sad ? 0.42 : 0.0;
    final head = Kitten.head(headAt, tilt, 0, droop);
    final sway = beat(2) * (happy ? 1.6 : 1);

    // One paw up, both, or none (they hold something in front).
    final raised = const {'Welcome', 'Search', 'Notify', 'Notes', 'Add Source', 'No Connection'}.contains(pose);
    final paw = switch (pose) {
      'Welcome' => Offset(57 + 3.4 * wave, 35.5 - 0.6 * wave.abs()),
      'Notes' => Offset(54.5 + 1.2 * beat(8), 52 + 0.8 * beat(12)),
      'Search' => Offset(56 + 1.6 * beat(2), 42),
      'Notify' => const Offset(57, 38),
      'No Connection' => const Offset(56, 50),
      _ => Offset(57, 40 + 0.8 * beat(3)),
    };
    final cheer = 2.4 * beat(6);
    final arms = [
      if (raised)
        Path()
          ..moveTo(43, 55)
          ..quadraticBezierTo(54 + 0.6 * wave, max(50, paw.dy + 4), paw.dx, paw.dy),
      if (pose == 'Celebrate') ...[
        Path()
          ..moveTo(43, 54)
          ..quadraticBezierTo(54, 50, 58, 33 + cheer),
        Path()
          ..moveTo(21, 54)
          ..quadraticBezierTo(10, 50, 6, 33 - cheer),
      ],
    ];
    final paws = [
      if (raised) paw,
      if (pose == 'Celebrate') ...[Offset(58, 33 + cheer), Offset(6, 33 - cheer)],
    ];

    final body = Path()
      ..moveTo(24, 40)
      ..cubicTo(16, 50, 11.5, 60, 12, 68)
      ..cubicTo(12.4, 75, 17, 77, 23, 77)
      ..lineTo(43, 77)
      ..cubicTo(50, 77, 53, 73, 52, 66)
      ..cubicTo(51, 57, 46, 49, 40, 40)
      ..close();
    final tail = Path()
      ..moveTo(46, 73)
      ..cubicTo(56, 75.5, 65, 72, 65.5 + sway, 64)
      ..quadraticBezierTo(66 + 1.5 * sway, 58, 62.5 + 3 * sway, 54.5);

    for (final grow in const [Kitten.grow, 0.0]) {
      final fur = grow > 0 ? Kitten.edge : Kitten.fur;
      if (pose != 'Moving') canvas.drawPath(tail, Kitten.line(fur, 6.6 + grow));
      for (final a in arms) {
        canvas.drawPath(a, Kitten.line(fur, 9.4 + grow));
      }
      for (final p in paws) {
        canvas.drawCircle(p, 5.6 + grow / 2, Paint()..color = fur);
      }
      canvas
        ..drawPath(body, Paint()..color = fur)
        ..drawPath(body, Kitten.line(fur, 1.6 + grow));
      if (grow == 0) {
        // Front legs and haunch, only as light on the fur; then the collar, which goes under the chin.
        canvas
          ..drawPath(
            Path()
              ..moveTo(24.5, 62)
              ..quadraticBezierTo(23.6, 69, 24, 74.5)
              ..moveTo(36.5, 62)
              ..quadraticBezierTo(37.4, 69, 37, 74.5)
              ..moveTo(44, 74)
              ..quadraticBezierTo(41.6, 65, 47, 62),
            Kitten.line(Kitten.sheen, 1.5),
          )
          ..drawPath(
            Path()
              ..moveTo(21.4, 43.6)
              ..quadraticBezierTo(32, 51.4, 42.6, 43.6),
            Kitten.line(Kitten.collar, 3.6),
          );
      }
      canvas
        ..drawPath(head, Paint()..color = fur)
        ..drawPath(head, Kitten.line(fur, 1.6 + grow));
    }
    Kitten.bellAt(canvas, const Offset(32, 47.6), 0.25 * wave);
    Kitten.face(
      canvas,
      headAt,
      tilt,
      0,
      look: look,
      open: happy || blink ? 0 : (reading ? 0.82 : 1),
      wink: pose == 'Welcome' && v > 0.36 && v < 0.42,
      droop: droop,
      sad: sad,
    );
    _held(canvas, v, beat, paw);
    if (pose == 'Welcome' || pose == 'Celebrate') {
      for (final p in paws) {
        _beans(canvas, p, 0.12 + 0.12 * wave);
      }
    }
  }

  static void _beans(Canvas canvas, Offset at, double turn) {
    final bean = Paint()..color = Kitten.pink;
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..rotate(turn)
      ..drawOval(Rect.fromCenter(center: const Offset(0, 1.5), width: 4.6, height: 3.6), bean);
    for (final x in const [-2.7, 0.0, 2.7]) {
      canvas.drawCircle(Offset(x, x == 0 ? -2.7 : -1.9), 1.05, bean);
    }
    canvas.restore();
  }

  /// Paws on the near side of what it holds, a light line apart from the body behind.
  static void _paws(Canvas canvas, Offset a, Offset b) {
    for (final p in [a, b]) {
      canvas
        ..drawOval(Rect.fromCenter(center: p, width: 11.4, height: 9.4), Paint()..color = Kitten.sheen)
        ..drawOval(Rect.fromCenter(center: p, width: 10, height: 8), Paint()..color = Kitten.fur);
    }
  }

  void _held(Canvas canvas, double v, double Function(int) beat, Offset paw) {
    Paint line(Color c, [double w = 1.6]) => Kitten.line(c, w);
    void grip() => canvas.drawCircle(paw, 5.2, Paint()..color = Kitten.fur);
    switch (pose) {
      case 'Reading':
        // The cover's back is to us, open in the middle.
        canvas.save();
        canvas.translate(32, 63 + 0.4 * beat(3));
        _thing(canvas, _poly([0, -6, 21, -10.5, 21, 9, 0, 13, -21, 9, -21, -10.5]), Kitten.collar);
        canvas
          ..drawPath(_poly([0, -8, 18.6, -12, 18.6, -9.6, 0, -5.4, -18.6, -9.6, -18.6, -12]), Paint()..color = _paper)
          ..drawPath(_stroke([0, -5, 0, 12]), line(const Color(0xFF9C3420), 1.8))
          ..drawPath(_stroke([6, -1, 15, -3]), line(Kitten.bell, 1.5))
          ..drawPath(_stroke([-6, -1, -15, -3]), line(Kitten.bell, 1.5))
          ..restore();
        _paws(canvas, const Offset(12.5, 66), const Offset(51.5, 66));
      case 'Caught Up':
        // A mug of something warm.
        for (final (i, x) in const [27.0, 32.0, 37.0].indexed) {
          final rise = (v * 3 + i / 3) % 1;
          canvas.drawPath(
            Path()
              ..moveTo(x, 53 - 5 * rise)
              ..quadraticBezierTo(x + 2, 50 - 5 * rise, x, 47 - 5 * rise),
            line(Colors.white.withValues(alpha: 0.75 * sin(rise * pi)), 1.6),
          );
        }
        canvas
          ..drawArc(const Rect.fromLTWH(38, 58, 12, 11), -1.6, 3.2, false, line(Kitten.edge, 6.4))
          ..drawArc(const Rect.fromLTWH(38, 58, 12, 11), -1.6, 3.2, false, line(_teal, 2.8));
        _thing(canvas, _box(22, 55, 20, 18, 4), _teal);
        canvas
          ..drawOval(const Rect.fromLTWH(23.4, 53.6, 17.2, 4.4), Paint()..color = const Color(0xFF6B3F22))
          ..drawPath(
            Path()
              ..moveTo(32, 69)
              ..cubicTo(24.5, 64, 28, 59.6, 32, 62.6)
              ..cubicTo(36, 59.6, 39.5, 64, 32, 69),
            Paint()..color = _paper,
          );
        _paws(canvas, const Offset(20.5, 66), const Offset(43.5, 68));
      case 'Offline':
        // A parcel with an arrow that comes down.
        _thing(canvas, _box(17, 55, 30, 21, 2.5), _card);
        final drop = 1.4 * beat(4);
        canvas
          ..drawRect(const Rect.fromLTWH(17, 55, 30, 4.6), Paint()..color = _cardDark)
          ..drawPath(_stroke([32, 62 + drop, 32, 70 + drop]), line(_paper, 2.4))
          ..drawPath(_stroke([28.4, 67 + drop, 32, 70.6 + drop, 35.6, 67 + drop]), line(_paper, 2.4));
        _paws(canvas, const Offset(16, 66), const Offset(48, 66));
      case 'Backed Up':
        _thing(
          canvas,
          Path()..addOval(Rect.fromCircle(center: const Offset(32, 63), radius: 9.5)),
          const Color(0xFF4F9A5B),
        );
        canvas.drawPath(_stroke([27.6, 63.4, 30.8, 66.6, 36.8, 59.8]), line(Colors.white, 2.6));
        _paws(canvas, const Offset(21.5, 65), const Offset(42.5, 65));
      case 'Moving':
        _thing(canvas, _poly([6, 58, 58, 58, 56, 78, 8, 78]), _card);
        _thing(canvas, _poly([6, 58, -5, 64, -3, 68, 7, 63]), _cardDark);
        _thing(canvas, _poly([58, 58, 69, 64, 67, 68, 57, 63]), _cardDark);
        canvas
          ..drawRect(const Rect.fromLTWH(28, 58, 8, 7), Paint()..color = const Color(0xFFF0CE9C))
          ..drawPath(
            Path()
              ..moveTo(50, 75)
              ..cubicTo(45.4, 72, 47.4, 69, 50, 71)
              ..cubicTo(52.6, 69, 54.6, 72, 50, 75),
            Paint()..color = Kitten.collar,
          );
        _paws(canvas, const Offset(19, 58), const Offset(45, 58));
      case 'Search':
        final glass = paw + const Offset(6, -13);
        canvas
          ..drawLine(paw + const Offset(-0.6, 2), glass, line(Kitten.edge, 7.6))
          ..drawLine(paw + const Offset(-0.6, 2), glass, line(Kitten.collar, 3.8))
          ..drawCircle(glass, 10.6, Paint()..color = Kitten.edge)
          ..drawCircle(glass, 8.8, Paint()..color = Kitten.bell)
          ..drawCircle(glass, 6.6, Paint()..color = _sky)
          ..drawArc(Rect.fromCircle(center: glass, radius: 4.4), 3.5, 1.2, false, line(Colors.white, 1.7));
        grip();
      case 'Notify':
        canvas
          ..save()
          ..translate(paw.dx + 1, paw.dy - 3)
          ..rotate(0.3 * beat(14) * (v % 0.5 < 0.25 ? 1 : 0.1));
        _thing(
          canvas,
          Path()
            ..moveTo(-10, -4)
            ..quadraticBezierTo(-6.6, -7, -6.4, -12)
            ..cubicTo(-6, -21, 6, -21, 6.4, -12)
            ..quadraticBezierTo(6.6, -7, 10, -4)
            ..close(),
          Kitten.bell,
        );
        canvas
          ..drawCircle(const Offset(0, -2.6), 2.4, Paint()..color = Kitten.bellLine)
          ..drawPath(_stroke([-9, -4.4, 9, -4.4]), line(Kitten.bellLine, 1.6))
          ..drawArc(const Rect.fromLTWH(-4, -16.6, 8, 10), 3.3, 1, false, line(Colors.white, 1.5))
          ..restore();
        grip();
      case 'Notes':
        // A sheet leaning on its knee, a line growing on it.
        canvas
          ..save()
          ..translate(38, 65)
          ..rotate(0.08);
        _thing(canvas, _box(-12, -11, 24, 21, 1.6), _paper);
        final written = min(1.0, v * 1.3);
        canvas
          ..drawPath(_stroke([-8, -6, 8, -6]), line(_line))
          ..drawPath(_stroke([-8, -1, 6, -1]), line(_line))
          ..drawPath(_stroke([-8, 4, -8 + 13 * written, 4]), line(Kitten.collar))
          ..restore()
          ..drawLine(paw + const Offset(-6, 8), paw + const Offset(8, -11), line(Kitten.edge, 8))
          ..drawLine(paw + const Offset(-4, 5.2), paw + const Offset(8, -11), line(Kitten.bell, 4))
          ..drawLine(paw + const Offset(6.8, -9.4), paw + const Offset(8, -11), line(Kitten.pink, 4))
          ..drawLine(paw + const Offset(-6, 8), paw + const Offset(-5, 6.6), line(Kitten.fur, 1.8));
        grip();
        _paws(canvas, const Offset(25, 69), const Offset(25, 69));
      case 'No Connection':
        // A plug pulled out, its cable on the floor.
        final cable = Path()
          ..moveTo(paw.dx, paw.dy + 2)
          ..cubicTo(paw.dx + 14, paw.dy + 20, 30, 74, 20, 79)
          ..quadraticBezierTo(8, 84, -4, 77);
        canvas
          ..drawPath(cable, line(Kitten.edge, 5.6))
          ..drawPath(cable, line(_grey, 2.4))
          ..save()
          ..translate(paw.dx + 1, paw.dy - 6)
          ..rotate(0.16 + 0.05 * beat(3));
        for (final x in const [-3.0, 3.0]) {
          canvas
            ..drawLine(Offset(x, -9), Offset(x, -14), line(Kitten.edge, 5.6))
            ..drawLine(Offset(x, -9), Offset(x, -14), line(_grey, 2.2));
        }
        _thing(canvas, _box(-6.6, -10, 13.2, 12, 3.4), Kitten.collar);
        canvas.restore();
        grip();
      case 'Add Source':
        // A little sign with a plus.
        canvas
          ..drawLine(paw + const Offset(0, 6), paw + const Offset(1.4, -14), line(Kitten.edge, 6.4))
          ..drawLine(paw + const Offset(0, 6), paw + const Offset(1.4, -14), line(_cardDark, 2.8))
          ..save()
          ..translate(paw.dx + 1.8, paw.dy - 18)
          ..rotate(0.08 + 0.05 * beat(3));
        _thing(canvas, _box(-10.5, -9.5, 21, 19, 4.6), Kitten.collar);
        canvas
          ..drawPath(_stroke([-5, 0, 5, 0]), line(_paper, 2.8))
          ..drawPath(_stroke([0, -5, 0, 5]), line(_paper, 2.8))
          ..restore();
        grip();
    }
  }

  static void _confetti(Canvas canvas, double v) {
    const colours = [Kitten.collar, Kitten.bell, _teal, Kitten.pink];
    for (var i = 0; i < 14; i++) {
      final fall = (v * 2 + i * 0.37) % 1;
      final x = -12 + 88 * ((i * 0.618) % 1) + 2 * sin(fall * 7 + i);
      canvas
        ..save()
        ..translate(x, -6 + 62 * fall)
        ..rotate(fall * 6 + i)
        ..drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset.zero, width: 4.4, height: 2.6),
            const Radius.circular(1),
          ),
          Paint()..color = colours[i % 4].withValues(alpha: min(1, 4 * min(fall, 1 - fall))),
        )
        ..restore();
    }
  }

  /// What it sits on when the books are safe.
  static void _cloud(Canvas canvas, double drift) {
    final x = 32 + drift;
    final p = Path()
      ..addOval(Rect.fromCircle(center: Offset(x - 22, 74), radius: 9))
      ..addOval(Rect.fromCircle(center: Offset(x + 24, 73), radius: 10))
      ..addOval(Rect.fromCircle(center: Offset(x - 8, 78), radius: 8))
      ..addOval(Rect.fromCircle(center: Offset(x + 9, 78), radius: 8))
      ..addRect(Rect.fromLTRB(x - 22, 70, x + 24, 83));
    _thing(canvas, p, _sky);
  }

  /// Curled up, breathing slowly.
  static void _asleep(Canvas canvas, double v) {
    final breath = sin(v * 4 * pi);
    final body = Path()
      ..moveTo(12, 77)
      ..cubicTo(1, 77, -1, 68, 4, 60)
      ..cubicTo(10, 50 - breath, 22, 45 - breath, 36, 45 - breath)
      ..cubicTo(56, 45 - breath, 68, 57, 66, 68)
      ..cubicTo(65, 75, 60, 77, 54, 77)
      ..close();
    final headAt = Offset(19, 61 - 0.3 * breath);
    final head = Kitten.head(headAt, -0.1, 0, 0.06);
    final tail = Path()
      ..moveTo(61, 70)
      ..cubicTo(57, 76, 44, 75, 34, 73.5);
    for (final grow in const [Kitten.grow, 0.0]) {
      final fur = grow > 0 ? Kitten.edge : Kitten.fur;
      canvas
        ..drawPath(body, Paint()..color = fur)
        ..drawPath(body, Kitten.line(fur, 2 + grow))
        ..drawPath(tail, Kitten.line(fur, 7 + grow));
      if (grow == 0) {
        canvas
          ..drawPath(
            Path()
              ..moveTo(60, 64)
              ..cubicTo(56, 70.5, 44, 70.5, 38, 68.6),
            Kitten.line(Kitten.sheen, 1.5),
          )
          ..drawArc(Rect.fromLTWH(20, 48 - breath, 40, 40), -1.3, 0.8, false, Kitten.line(Kitten.sheen, 1.7));
      }
      canvas
        ..drawPath(head, Paint()..color = fur)
        ..drawPath(head, Kitten.line(fur, 1.6 + grow));
    }
    Kitten.face(canvas, headAt, -0.1, 0, open: 0, droop: 0.06);
    for (var i = 0; i < 3; i++) {
      final rise = (v * 2 + i / 3) % 1, s = 2.4 + 3 * rise;
      final at = Offset(36 + 13 * rise + 2 * sin(rise * 6), 38 - 26 * rise);
      canvas.drawPath(
        _stroke([at.dx, at.dy, at.dx + s, at.dy, at.dx, at.dy + s, at.dx + s, at.dy + s]),
        Kitten.line(_grey.withValues(alpha: sin(rise * pi)), 1.7),
      );
    }
  }

  @override
  bool shouldRepaint(GolpoPainter old) =>
      old.pose != pose || old.circle != circle || old.life != life || old.hop != hop;
}
