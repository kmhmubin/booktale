import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'golpo.dart' show Kitten;
import 'paper.dart';

/// The loading animation: a black cat galloping after a ball of yarn. [width] sets the size; from [_yarnFrom] up
/// the yarn is there too, and below that just the cat. With a [color] the cat is a flat silhouette in it, for
/// small spots beside text where the sticker edge and eyes would only be noise.
class LoadingCat extends StatefulWidget {
  const LoadingCat({super.key, this.width = 104, this.color});

  /// Beside a line of text.
  const LoadingCat.small({super.key, this.width = 26, required Color this.color});

  final double width;
  final Color? color;

  @override
  State<LoadingCat> createState() => _LoadingCatState();
}

const _yarnFrom = 72.0;

class _LoadingCatState extends State<LoadingCat> with TickerProviderStateMixin {
  // One loop is [LoadingCatPainter.strides] strides, so a blink can come round less often than a stride.
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560 * LoadingCatPainter.strides),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduce Motion or E-ink: the cat holds a mid-leap pose.
    MediaQuery.disableAnimationsOf(context) ? (_c..stop()).value = LoadingCatPainter.stillAt : _c.repeat();
  }

  // The full-size cat waits a moment, then fades in: a load quicker than that shows no flash of it (only the
  // small one beside text, which answers a tap, shows at once).
  late final _seen = AnimationController(vsync: this, duration: Motion.quick, value: widget.color == null ? 0 : 1);
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    if (widget.color == null) _wait = Timer(motion(200), _seen.forward);
  }

  @override
  void dispose() {
    _wait?.cancel();
    _seen.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final yarn = widget.color == null && widget.width >= _yarnFrom;
    final cat = RepaintBoundary(
      child: CustomPaint(
        size: Size(widget.width, widget.width * LoadingCatPainter.box(yarn).aspectRatioInverse),
        painter: LoadingCatPainter(_c, yarn: yarn, color: widget.color),
      ),
    );
    return widget.color == null
        ? Semantics(label: 'Loading', child: FadeTransition(opacity: _seen, child: cat))
        : cat;
  }
}

extension on Size {
  double get aspectRatioInverse => height / width;
}

/// Draws one moment of the run. The gait is a cat's gallop: hind legs push while the body stretches, forelegs land
/// while it gathers, and all four feet are off the ground at both ends.
class LoadingCatPainter extends CustomPainter {
  LoadingCatPainter(this.t, {required this.yarn, this.color}) : super(repaint: t);

  /// 0–1 over [strides] strides.
  final Animation<double> t;
  final bool yarn;
  final Color? color;

  static const strides = 6;
  static const stillAt = 0.25 / strides; // fully stretched
  static Size box(bool yarn) => yarn ? const Size(134, 76) : const Size(98, 76);

  static const _ground = 70.0;
  static const _wool = Color(0xFFDDA92F), _woolLine = Color(0xFF9A6E12);

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / box(yarn).width;
    canvas.scale(k);
    final a = 2 * pi * strides * t.value;
    final stretch = sin(a), push = cos(a); // stretch: 1 long, -1 gathered; push: + hind legs drive, - forelegs land
    final air = stretch * stretch;
    final flat = color != null;

    // Spine: longer when stretched, arched when gathered; nose up on the push, down on the landing.
    final y = 51 - 4.5 * air;
    final hip = Offset(33 - 2.5 * stretch, y + 1.4 * push);
    final chest = Offset(52 + 2.5 * stretch, y - 1 - 2 * push);
    final arch = Offset((hip.dx + chest.dx) / 2, (hip.dy + chest.dy) / 2 - 2.5 + 4 * stretch);
    final body = Path()
      ..moveTo(hip.dx, hip.dy)
      ..quadraticBezierTo(arch.dx, arch.dy, chest.dx, chest.dy);

    // The head trails the body a little and moves less, as a cat's does.
    final late = a - 0.5;
    final headAt = Offset(69 + 2 * sin(late), 33.5 - 3 * sin(late) * sin(late) - 1.4 * cos(late));
    final tilt = 0.05 - 0.07 * cos(late);
    final ears = 0.14 + 0.13 * sin(2 * a - 0.9); // blown back, flopping against the bounce

    if (!flat) {
      final shade = Paint()..color = Color.fromRGBO(0, 0, 0, 0.16 - 0.06 * air);
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(48, _ground + 2.8), width: 58 - 8 * air, height: 4.4),
        shade,
      );
      if (yarn) _paintYarn(canvas, a, shade);
    }

    final tail = _tail(hip, a);
    final far = [_leg(hip, a + 0.55, hind: true, far: true), _leg(chest, a + 0.55, hind: false, far: true)];
    final near = [_leg(hip, a, hind: true), _leg(chest, a, hind: false)];
    final head = Kitten.head(headAt, tilt, ears);
    final neck = headAt + const Offset(-6, 13.2);

    for (final grow in [if (!flat) Kitten.grow, 0.0]) {
      final edge = grow > 0;
      final fur = color ?? (edge ? Kitten.edge : Kitten.fur);
      Paint line(double w, [Color? c]) => Kitten.line(c ?? fur, w + grow);
      for (final leg in far) {
        canvas.drawPath(leg, line(8, edge || flat ? null : Kitten.farFur));
      }
      canvas.drawPath(tail, line(6.4));
      for (final leg in near) {
        canvas.drawPath(leg, line(8.8));
      }
      canvas.drawPath(body, line(21));
      if (!edge && !flat) {
        canvas.drawPath(
          Path()
            ..moveTo(neck.dx - 9.5, neck.dy - 3.5)
            ..quadraticBezierTo(neck.dx - 1, neck.dy + 4.6, neck.dx + 9, neck.dy + 2.4),
          Kitten.line(Kitten.collar, 3.4),
        );
      }
      canvas.drawPath(head, Paint()..color = fur);
      canvas.drawPath(head, line(1.6));
    }
    if (flat) return;

    // Light along the back.
    canvas.drawPath(body.shift(const Offset(-1, -7.4)), Kitten.line(Kitten.sheen, 1.7));
    Kitten.bellAt(canvas, neck + const Offset(3.5, 3), 0.5 * sin(a - 1));
    final blink = (t.value - 0.7).abs() < 0.018;
    Kitten.face(canvas, headAt, tilt, ears, look: 3.4, open: blink ? 0 : 1);
  }

  /// Hip or shoulder to paw: short and round, as a kitten's. The paw stays down while its pair works and swings
  /// forward lifted.
  static Path _leg(Offset top, double a, {required bool hind, bool far = false}) {
    final s = sin(a), c = cos(a);
    final lift = max(0.0, hind ? -c : c), swing = lift * lift;
    final root = top + Offset(hind ? -1 : 2, 4);
    final reach = hind ? -12 * s + 1 : 12 * s + 1;
    final paw = Offset(root.dx + reach + (far ? 2 : 0), _ground - 4.4 - 6 * swing - 4.5 * s * s);
    // Hind knees bend forward, elbows back; a folded leg bends more.
    final bend = (hind ? 1 : -1) * (2 + 4 * swing);
    final knee = Offset.lerp(root, paw, 0.5)! + Offset(bend, 0);
    return Path()
      ..moveTo(root.dx, root.dy)
      ..quadraticBezierTo(knee.dx, knee.dy, paw.dx, paw.dy)
      ..relativeLineTo(2, 0.2); // toes
  }

  /// Held up behind, a wave running to the tip.
  static Path _tail(Offset hip, double a) {
    final path = Path()..moveTo(hip.dx - 5, hip.dy - 3);
    for (var i = 1; i <= 14; i++) {
      final u = i / 14;
      final wave = 4.5 * u * sin(a - 2.4 * u - 0.6);
      path.lineTo(hip.dx - 5 - 17 * u + 6 * u * u * u + 0.4 * wave, hip.dy - 3 - 25 * u * u - 1 * u + wave);
    }
    return path;
  }

  /// The ball rolls just out of reach, its loose end trailing along the ground under the cat.
  void _paintYarn(Canvas canvas, double a, Paint shade) {
    const r = 11.0;
    final hop = 2.6 * sin(a / 2).abs();
    final at = Offset(117 + 2 * sin(a / 3), _ground + 2 - r - hop);
    canvas.drawOval(Rect.fromCenter(center: Offset(at.dx, _ground + 2.6), width: 19 - hop, height: 3.4), shade);

    final end = Path()..moveTo(at.dx - 3, at.dy + r - 1);
    for (var x = 4.0; x <= 104; x += 4) {
      final u = x / 104;
      end.lineTo(at.dx - 3 - x, _ground + 1.6 - hop * max(0, 1 - 6 * u) + 1.5 * min(1, 4 * u) * sin(x / 7 - a));
    }
    canvas.drawPath(
      end,
      Paint()
        ..color = _wool
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.6,
    );

    canvas
      ..drawCircle(at, r + Kitten.grow / 2, Paint()..color = Kitten.edge)
      ..drawCircle(at, r, Paint()..color = _wool)
      ..save()
      ..translate(at.dx, at.dy)
      ..rotate(a / 2)
      ..clipPath(Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: r)));
    final strand = Paint()
      ..color = _woolLine
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    // Three windings, each a fan of arcs crossing the one before.
    for (var w = 0; w < 3; w++) {
      canvas
        ..save()
        ..rotate(w * 2 * pi / 3);
      for (var i = 0; i < 3; i++) {
        canvas.drawCircle(const Offset(0, -15), 7.0 + i * 3.4, strand);
      }
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LoadingCatPainter old) => old.yarn != yarn || old.color != color || old.t != t;
}

/// Pull to refresh with the cat: it comes down with the finger, runs while [onRefresh] works, and leaves.
class CatRefresh extends StatefulWidget {
  const CatRefresh({super.key, required this.onRefresh, required this.enabled, required this.top, required this.child});

  final RefreshCallback onRefresh;

  /// Whether pulling does anything right now.
  final bool enabled;

  /// Where the cat rests, from the top of [child].
  final double top;
  final Widget child;

  @override
  State<CatRefresh> createState() => _CatRefreshState();
}

class _CatRefreshState extends State<CatRefresh> {
  RefreshIndicatorStatus? _status;
  var _drag = 0.0, _pull = 0.0; // px pulled, and 0–1 of the way to where it catches

  bool get _pulling => _status == RefreshIndicatorStatus.drag || _status == RefreshIndicatorStatus.armed;

  void _onStatus(RefreshIndicatorStatus? s) {
    if (!mounted) return;
    setState(() {
      _status = s;
      if (s == RefreshIndicatorStatus.drag) _drag = _pull = 0;
      if (s == RefreshIndicatorStatus.snap || s == RefreshIndicatorStatus.refresh) _pull = 1;
      if (s == null || s == RefreshIndicatorStatus.done || s == RefreshIndicatorStatus.canceled) _pull = 0;
    });
  }

  bool _onScroll(ScrollNotification n) {
    if (!_pulling || n.depth != 0) return false;
    final moved = switch (n) {
      ScrollUpdateNotification(:final scrollDelta?) => scrollDelta,
      OverscrollNotification(:final overscroll) => overscroll,
      _ => 0.0,
    };
    if (moved == 0) return false;
    _drag -= moved;
    // RefreshIndicator catches at a sixth of the list's height.
    setState(() => _pull = (_drag / (n.metrics.viewportDimension / 6)).clamp(0.0, 1.0));
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: _onScroll,
    child: Stack(
      children: [
        RefreshIndicator.noSpinner(
          notificationPredicate: (n) => widget.enabled && n.depth == 0,
          onStatusChange: _onStatus,
          onRefresh: widget.onRefresh,
          child: widget.child,
        ),
        TweenAnimationBuilder<double>(
          tween: Tween(end: _pull),
          duration: _pulling || MediaQuery.disableAnimationsOf(context) ? Duration.zero : Motion.page,
          curve: Motion.curve,
          builder: (context, v, cat) => v == 0
              ? const SizedBox.shrink()
              : Positioned(
                  top: widget.top - 48 * (1 - v),
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Opacity(opacity: v, child: cat),
                  ),
                ),
          child: Center(
            child: Container(
              key: const Key('refresh-cat'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              decoration: BoxDecoration(
                color: Paper.panel.withValues(alpha: 1),
                borderRadius: BorderRadius.circular(32),
                boxShadow: Paper.glassShadow,
              ),
              child: const LoadingCat(width: 88),
            ),
          ),
        ),
      ],
    ),
  );
}
