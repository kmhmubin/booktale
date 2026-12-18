import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// A paper page curl (Figma 3.64, Page Turn "Curl").
///
/// The turning corner sits on the right edge (bottom, or top with [fromTop]) and travels to the left as
/// [progress] goes 0 → 1, held off the edge by [lift] (positive is down). The fold is the perpendicular
/// bisector of the corner's rest spot and where it is now: [top] keeps the part before the fold, the
/// part past it flips over as the paper's back (a faint mirror of the page through thin paper), and
/// [under] shows where the page has lifted. Shadows fall on the page underneath and under the flap,
/// with a highlight where the paper bends.
class PageCurl extends StatelessWidget {
  const PageCurl({
    super.key,
    required this.top,
    required this.under,
    required this.progress,
    required this.bg,
    this.lift = 0,
    this.fromTop = false,
  });

  final Widget top, under;
  final double progress, lift;
  final bool fromTop;

  /// Paper colour, for the back of the page.
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        final fold = Fold.of(size, progress, lift, fromTop: fromTop);
        if (fold == null) return top;
        final dark = bg.computeLuminance() < 0.3;
        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              under,
              IgnorePointer(child: CustomPaint(painter: _UnderShade(fold, dark))),
              ClipPath(clipper: _PolyClip(fold.kept), child: top),
              IgnorePointer(child: CustomPaint(painter: _FlapShadow(fold, dark))),
              // The back of the page: the lifted part mirrored over the fold, seen through paper.
              Transform(
                transform: fold.mirror,
                child: ClipPath(
                  clipper: _PolyClip(fold.lifted),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [top, ColoredBox(color: bg.withValues(alpha: 0.9))],
                  ),
                ),
              ),
              IgnorePointer(child: CustomPaint(painter: _FlapShade(fold, dark))),
            ],
          ),
        );
      },
    );
  }
}

/// Where the page folds for a given turn.
class Fold {
  Fold._(this.corner, this.at, this.size);

  /// The corner's rest spot and where it has been pulled to.
  final Offset corner, at;
  final Size size;

  /// Midpoint of [corner]–[at]: on the fold line.
  Offset get mid => (corner + at) / 2;

  /// Unit normal of the fold line, pointing to the side that lifts.
  Offset get normal {
    final d = corner - at;
    return d / d.distance;
  }

  /// How far the corner moved; the flap is half of it at most.
  double get reach => (corner - at).distance;

  /// Signed distance from the fold line (positive on the lifted side).
  double side(Offset x) => (x - mid).dx * normal.dx + (x - mid).dy * normal.dy;

  late final List<Offset> _page = [
    Offset.zero,
    Offset(size.width, 0),
    Offset(size.width, size.height),
    Offset(0, size.height),
  ];

  /// The page still lying flat, and the part that has lifted off it.
  late final List<Offset> kept = _clip(_page, (x) => -side(x));
  late final List<Offset> lifted = _clip(_page, side);

  /// The lifted part after it flips over the fold.
  late final List<Offset> flap = [for (final p in lifted) reflect(p)];

  Offset reflect(Offset x) => x - normal * (2 * side(x));

  /// Reflection over the fold line as a transform.
  Matrix4 get mirror {
    final n = normal;
    final a = 1 - 2 * n.dx * n.dx, b = -2 * n.dx * n.dy, d = 1 - 2 * n.dy * n.dy;
    final m = mid;
    final tx = m.dx - (a * m.dx + b * m.dy), ty = m.dy - (b * m.dx + d * m.dy);
    return Matrix4(a, b, 0, 0, b, d, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1);
  }

  /// The fold for [progress] 0–1 with the corner held [lift] off its edge; null before it starts.
  static Fold? of(Size size, double progress, double lift, {bool fromTop = false}) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0 || progress <= 0.002) return null;
    final s = progress.clamp(0.0, 1.0);
    final cy = fromTop ? 0.0 : h;
    // The lift fades in and out so the page starts and lands flat.
    var at = Offset(w - 2 * w * s, cy + lift * 4 * s * (1 - s));
    // The page is bound at its left edge: the corner can't get further from the spine than the paper is.
    final near = Offset(0, cy), far = Offset(0, h - cy);
    if ((at - near).distance > w) at = near + (at - near) / (at - near).distance * w;
    final diag = sqrt(w * w + h * h);
    if ((at - far).distance > diag) at = far + (at - far) / (at - far).distance * diag;
    final corner = Offset(w, cy);
    if ((corner - at).distance < 0.5) return null;
    return Fold._(corner, at, size);
  }

  /// Sutherland–Hodgman: the part of [poly] where `f >= 0`.
  static List<Offset> _clip(List<Offset> poly, double Function(Offset) f) {
    final out = <Offset>[];
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i], b = poly[(i + 1) % poly.length];
      final fa = f(a), fb = f(b);
      if (fa >= 0) out.add(a);
      if ((fa >= 0) != (fb >= 0)) out.add(Offset.lerp(a, b, fa / (fa - fb))!);
    }
    return out;
  }
}

Path _path(List<Offset> poly) => poly.length < 3 ? Path() : (Path()..addPolygon(poly, true));

class _PolyClip extends CustomClipper<Path> {
  _PolyClip(this.poly);

  final List<Offset> poly;

  @override
  Path getClip(Size size) => _path(poly);

  @override
  bool shouldReclip(_PolyClip old) => true;
}

/// Shadow the lifted paper casts on the page underneath, darkest at the fold.
class _UnderShade extends CustomPainter {
  _UnderShade(this.fold, this.dark);

  final Fold fold;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final path = _path(fold.lifted);
    final width = min(56.0, fold.reach * 0.45) + 6;
    final from = fold.mid, to = fold.mid + fold.normal * width;
    canvas.save();
    canvas.clipPath(path);
    canvas.drawPaint(
      Paint()
        ..shader = ui.Gradient.linear(from, to, [
          Colors.black.withValues(alpha: dark ? 0.55 : 0.32),
          Colors.black.withValues(alpha: 0),
        ]),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_UnderShade old) => true;
}

/// Soft shadow under the flap, on the page it lies over.
class _FlapShadow extends CustomPainter {
  _FlapShadow(this.fold, this.dark);

  final Fold fold;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final path = _path(fold.flap);
    // Higher off the page mid-turn.
    final lift = 4.0 + min(10.0, fold.reach / 40);
    canvas.drawShadow(path, Colors.black.withValues(alpha: dark ? 0.9 : 0.6), lift, false);
  }

  @override
  bool shouldRepaint(_FlapShadow old) => true;
}

/// Light on the flap: darker in the bend at the fold, a highlight just past it, a little shade at the
/// far edge.
class _FlapShade extends CustomPainter {
  _FlapShade(this.fold, this.dark);

  final Fold fold;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (fold.flap.length < 3) return;
    final depth = fold.flap.map((p) => -fold.side(p)).fold<double>(1, (a, b) => max(a, b));
    final from = fold.mid, to = fold.mid - fold.normal * depth;
    final hi = Colors.white.withValues(alpha: dark ? 0.06 : 0.22);
    canvas.drawPath(
      _path(fold.flap),
      Paint()
        ..shader = ui.Gradient.linear(
          from,
          to,
          [
            Colors.black.withValues(alpha: dark ? 0.35 : 0.18),
            hi,
            Colors.white.withValues(alpha: 0),
            Colors.black.withValues(alpha: dark ? 0.2 : 0.08),
          ],
          [0, min(0.18, 24 / depth), 0.55, 1],
        ),
    );
    // A thin edge line where the paper turns.
    canvas.drawLine(
      _edge(fold).$1,
      _edge(fold).$2,
      Paint()
        ..color = Colors.black.withValues(alpha: dark ? 0.4 : 0.12)
        ..strokeWidth = 0.8,
    );
  }

  /// The fold line's ends inside the page.
  (Offset, Offset) _edge(Fold f) {
    final pts = [for (final p in f.lifted) if (f.side(p).abs() < 0.01) p];
    return pts.length >= 2 ? (pts.first, pts.last) : (f.mid, f.mid);
  }

  @override
  bool shouldRepaint(_FlapShade old) => true;
}
