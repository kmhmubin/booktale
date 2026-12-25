import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';

import '../../theme/paper.dart';
import 'appearance.dart';

/// The desk an open book lies on (two-page view), and how much of it shows around the book.
const deskColor = Color(0xFF090910);
const deskEdge = 10.0;

/// Paper grain: one tile of light and dark specks, made once off the UI thread. Null until it's ready.
final ValueNotifier<ui.Image?> grain = ValueNotifier(null);
bool _making = false;

const _tile = 384;

void loadGrain() {
  if (_making) return;
  _making = true;
  compute(grainPixels, _tile).then((px) {
    ui.decodeImageFromPixels(px, _tile, _tile, ui.PixelFormat.rgba8888, (i) => grain.value = i);
  }).ignore(); // no grain is still a page
}

/// [n]×[n] premultiplied RGBA that repeats without a seam: fine specks over soft blotches, as in pulp paper.
Uint8List grainPixels(int n) {
  final r = Random(7);
  // Blotches: random values on a coarse grid that wraps, smoothed in between.
  double Function(int, int) blotch(int cells) {
    final g = [for (var i = 0; i < cells * cells; i++) r.nextDouble() * 2 - 1];
    double at(int x, int y) => g[(y % cells) * cells + x % cells];
    double ease(double t) => t * t * (3 - 2 * t);
    return (x, y) {
      final fx = x * cells / n, fy = y * cells / n;
      final (ix, iy) = (fx.floor(), fy.floor());
      final (tx, ty) = (ease(fx - ix), ease(fy - iy));
      final top = at(ix, iy) * (1 - tx) + at(ix + 1, iy) * tx;
      final low = at(ix, iy + 1) * (1 - tx) + at(ix + 1, iy + 1) * tx;
      return top * (1 - ty) + low * ty;
    };
  }

  final soft = blotch(n ~/ 48), fibre = blotch(n ~/ 2);
  final out = Uint8List(n * n * 4);
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final speck = r.nextDouble() + r.nextDouble() - 1;
      final v = speck * 0.7 + fibre(x, y) * 0.35 + soft(x, y) * 0.12;
      final a = (v.abs() * 26).round().clamp(0, 40);
      final c = v > 0 ? a : 0; // white or black, premultiplied
      out.setAll((y * n + x) * 4, [c, c, c, a]);
    }
  }
  return out;
}

/// Which side of the sheet the book is bound on: none for a single page.
enum Spine { none, left, right }

/// One sheet of paper: the theme's colours, light falling off to the edges, grain, and for a page of an open book
/// the shadow at the spine and the printed frame.
class PaperPainter extends CustomPainter {
  PaperPainter(this.look, {this.spine = Spine.none}) : super(repaint: grain);

  final ReaderLook look;
  final Spine spine;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size, paper = look.paper;
    final book = spine != Spine.none;
    canvas.drawRect(rect, Paint()..color = look.bg);
    if (Paper.eink) {
      if (book) _frame(canvas, rect);
      return;
    }
    if (paper != null) {
      final m = Matrix4.diagonal3Values(size.width / sqrt2, size.height / sqrt2, 1)
        ..setTranslationRaw(size.width / 2, size.height / 2, 0);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            1,
            [paper.inner, look.bg, paper.outer],
            const [0, 0.75, 1],
            TileMode.clamp,
            m.storage,
          ),
      );
      final d = min(72.0, size.shortestSide * 0.14);
      // Half the colour at the very edge, as an inset shadow falls.
      final edge = paper.edge.withValues(alpha: paper.edge.a * 0.5);
      _fade(canvas, Rect.fromLTWH(0, 0, d, size.height), Alignment.centerLeft, edge);
      _fade(canvas, Rect.fromLTWH(size.width - d, 0, d, size.height), Alignment.centerRight, edge);
      _fade(canvas, Rect.fromLTWH(0, 0, size.width, d), Alignment.topCenter, edge);
      _fade(canvas, Rect.fromLTWH(0, size.height - d, size.width, d), Alignment.bottomCenter, edge);
    }
    if (book) {
      final w = size.width * 0.1, left = spine == Spine.left;
      _fade(
        canvas,
        Rect.fromLTWH(left ? 0 : size.width - w, 0, w, size.height),
        left ? Alignment.centerLeft : Alignment.centerRight,
        look.id == 'clean' ? const Color(0x1F000000) : const Color(0x731E1206),
      );
    }
    final g = grain.value;
    if (g != null && look.id != 'black') {
      final s = 1 / (ui.PlatformDispatcher.instance.views.firstOrNull?.devicePixelRatio ?? 1);
      canvas.drawRect(
        rect,
        Paint()
          ..color = Color.fromRGBO(0, 0, 0, look.dark ? 0.6 : 1)
          ..shader = ui.ImageShader(g, TileMode.repeated, TileMode.repeated, Matrix4.diagonal3Values(s, s, 1).storage),
      );
    }
    if (book) _frame(canvas, rect);
  }

  /// [c] at [from]'s side of [r], easing out to nothing across it.
  void _fade(Canvas canvas, Rect r, Alignment from, Color c) => canvas.drawRect(
    r,
    Paint()
      ..shader = LinearGradient(
        begin: from,
        end: -from,
        colors: [c, c.withValues(alpha: c.a * 0.4), c.withValues(alpha: 0)],
        stops: const [0, 0.4, 1],
      ).createShader(r),
  );

  /// The printed border: two fine lines, and in each corner nested angles around a small ring.
  void _frame(Canvas canvas, Rect rect) {
    final line = Paint()
      ..color = look.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    canvas
      ..drawRRect(RRect.fromRectAndRadius(rect.deflate(12), const Radius.circular(3)), line)
      ..drawRect(rect.deflate(16), line);
    final dot = Paint()..color = look.border;
    for (final (x, y) in const [(0, 0), (1, 0), (0, 1), (1, 1)]) {
      canvas
        ..save()
        ..translate(x * rect.width, y * rect.height)
        ..scale(x == 0 ? 1 : -1, y == 0 ? 1 : -1);
      for (final d in const [20.0, 23.0, 26.0]) {
        canvas.drawPath(
          Path()
            ..moveTo(d, 58)
            ..lineTo(d, d)
            ..lineTo(58, d),
          line,
        );
      }
      canvas
        ..drawCircle(const Offset(36, 36), 5.5, line)
        ..drawCircle(const Offset(36, 36), 2, dot)
        ..restore();
    }
  }

  @override
  bool shouldRepaint(PaperPainter old) => old.look != look || old.spine != spine;
}

/// What lies under scrolling text: one sheet, still while the text moves.
class ReaderBackdrop extends StatelessWidget {
  const ReaderBackdrop({super.key, required this.look});

  final ReaderLook look;

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(painter: PaperPainter(look), size: Size.infinite));
}

/// Drop cap: how much of [text] is its first letter, with an opening quote before it. None for scripts without
/// capitals, where a big first letter isn't a custom.
int capLength(String text) => _cap.firstMatch(text)?.end ?? 0;
final _cap = RegExp(r'^["“‘«\x27]?\p{Lu}', unicode: true);

/// [text] with its first letter in [cap]. Same characters, so places in the text don't move.
// ponytail: a raised initial on the first line; text can't flow around a sunken one without splitting the paragraph.
TextSpan capSpan(String text, TextStyle? cap, [TextStyle? style]) {
  final n = cap == null ? 0 : capLength(text);
  if (n == 0) return TextSpan(text: text, style: style);
  return TextSpan(
    style: style,
    children: [
      TextSpan(text: text.substring(0, n), style: cap),
      TextSpan(text: text.substring(n)),
    ],
  );
}
