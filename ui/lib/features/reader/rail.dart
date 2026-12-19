import 'dart:math';
import '../../l10n/l10n.dart';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/components.dart';
import '../../theme/paper.dart';

/// A bookmark or note shown on the rail.
class RailMark {
  const RailMark({required this.block, required this.excerpt, this.note = false});

  /// Paragraph (block) in the open chapter.
  final int block;
  final String excerpt;

  /// A note (dot on the rail) rather than a bookmark (ribbon).
  final bool note;
}

/// Scroll-mode rail for the open chapter (Figma "Reader/Chapter Rail", 3.67–3.69, scoped to one chapter).
///
/// Idle: short ticks on the right edge, this chapter's bookmark ribbons and note dots, and the
/// current-position thumb. Touching it scrubs through the chapter: glass track, longer ticks, a bubble
/// with the percentage and the paragraph there, a haptic tick per step, snapping to a mark within 8 pt.
/// Release jumps to that paragraph.
class ChapterRail extends StatefulWidget {
  const ChapterRail({
    super.key,
    required this.chapter,
    required this.blocks,
    required this.position,
    required this.marks,
    required this.excerptOf,
    required this.onScrub,
    required this.onJump,
  });

  /// The open chapter (0-based), for the bubble.
  final int chapter;

  /// Paragraphs (blocks) in the open chapter.
  final int blocks;

  /// Reading position in blocks (block index + fraction).
  final double position;
  final List<RailMark> marks;
  final String Function(int block) excerptOf;
  final ValueChanged<bool> onScrub;

  /// Jump to a paragraph of the open chapter.
  final ValueChanged<int> onJump;

  static const width = 280.0, pad = 7.25;

  /// Ticks on the rail: one per 2.5 % of the chapter, a longer one every 25 %.
  static const ticks = 41;

  @override
  State<ChapterRail> createState() => _ChapterRailState();
}

class _ChapterRailState extends State<ChapterRail> {
  double? _y; // finger position while scrubbing
  RailMark? _snap;
  int? _block;
  int? _tick;

  int get _n => max(1, widget.blocks);

  double _yOf(double blocks, double h) =>
      ChapterRail.pad + (blocks / _n).clamp(0.0, 1.0) * (h - 2 * ChapterRail.pad);

  double _markY(RailMark m, double h) => _yOf(m.block + 0.5, h);

  double _fractionAt(double y, double h) => ((y - ChapterRail.pad) / (h - 2 * ChapterRail.pad)).clamp(0.0, 1.0);

  void _move(double y, double h) {
    final yc = y.clamp(0.0, h);
    RailMark? snap;
    var best = 8.0;
    for (final m in widget.marks) {
      final d = (_markY(m, h) - yc).abs();
      if (d <= best) (best, snap) = (d, m);
    }
    final f = _fractionAt(yc, h);
    final block = snap?.block ?? (f * _n).floor().clamp(0, _n - 1);
    // One click per tick passed (not per paragraph: a long chapter would buzz).
    final tick = (f * (ChapterRail.ticks - 1)).round();
    if (tick != _tick || snap != _snap) HapticFeedback.selectionClick();
    setState(() {
      _y = snap != null ? _markY(snap, h) : yc;
      _snap = snap;
      _block = block;
      _tick = tick;
    });
  }

  void _start(double y, double h) {
    widget.onScrub(true);
    _move(y, h);
  }

  void _end() {
    final b = _block;
    setState(() => _y = _block = _snap = _tick = null);
    widget.onScrub(false);
    if (b != null) widget.onJump(b);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final h = box.maxHeight;
        final scrubbing = _y != null;
        final thumbY = _y ?? _yOf(widget.position, h);
        final label = Txt.caption.copyWith(fontSize: 11, height: 1.2, color: p.fg2);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _RailPainter(
                    markYs: [for (final m in widget.marks) _markY(m, h)],
                    notes: [for (final m in widget.marks) m.note],
                    thumbY: thumbY,
                    scrubbing: scrubbing,
                    tick: p.fg2,
                    accent: p.accent,
                  ),
                ),
              ),
            ),
            if (scrubbing) ...[
              Positioned(top: 2, right: 39, child: Text('0%', style: label)),
              Positioned(bottom: 2, right: 39, child: Text('100%', style: label)),
              Positioned(
                top: thumbY,
                right: 44,
                child: FractionalTranslation(
                  translation: const Offset(0, -0.5),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: _Bubble(
                      key: const Key('rail-bubble'),
                      chapter: widget.chapter,
                      percent: (_fractionAt(thumbY, h) * 100).round(),
                      excerpt: widget.excerptOf(_block!),
                      snap: _snap,
                    ),
                  ),
                ),
              ),
            ],
            // Touch strip: the right edge only, so text near it still scrolls.
            Positioned(
              right: 0,
              top: -8,
              bottom: -8,
              width: 44,
              child: Semantics(
                label: l10n.chapterPosition,
                value: '${(widget.position / _n * 100).round()}%',
                slider: true,
                child: Listener(
                  key: const Key('chapter-rail'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) => _start(e.localPosition.dy - 8, h),
                  onPointerMove: (e) => _move(e.localPosition.dy - 8, h),
                  onPointerUp: (_) => _end(),
                  onPointerCancel: (_) => _end(),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({super.key, required this.chapter, required this.percent, required this.excerpt, required this.snap});

  final int chapter, percent;
  final String excerpt;
  final RailMark? snap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final head = Txt.footnote.copyWith(
      height: 1.25,
      color: p.accent,
      fontWeight: FontWeight.w600,
      fontVariations: const [FontVariation.weight(600)],
    );
    final body = Txt.footnote.copyWith(height: 1.25, color: p.fg);
    final meta = Txt.caption.copyWith(height: 1.25, color: p.fg2);
    final s = snap;
    return Glass(
      radius: 16,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (s != null) ...[
                  Container(
                    width: s.note ? 4 : 5,
                    height: s.note ? 4 : 7,
                    decoration: s.note
                        ? BoxDecoration(color: p.fg2, shape: BoxShape.circle)
                        : BoxDecoration(
                            color: p.accent,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(1)),
                          ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  s == null ? 'Chapter ${chapter + 1} · $percent%' : '${s.note ? l10n.note : l10n.bookmark} · $percent%',
                  style: head,
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              s == null ? excerpt : '“${s.excerpt}”',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: body,
            ),
            if (s != null) ...[SizedBox(height: 2), Text(l10n.releaseToJump, style: meta)],
          ],
        ),
      ),
    );
  }
}

class _RailPainter extends CustomPainter {
  _RailPainter({
    required this.markYs,
    required this.notes,
    required this.thumbY,
    required this.scrubbing,
    required this.tick,
    required this.accent,
  });

  final List<double> markYs;
  final List<bool> notes;
  final double thumbY;
  final bool scrubbing;
  final Color tick, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final right = size.width - 6; // ticks end 6 pt from the edge (Figma x 274 of 280)
    const n = ChapterRail.ticks;
    final span = size.height - 2 * ChapterRail.pad;
    final paint = Paint();
    for (var i = 0; i < n; i++) {
      final y = ChapterRail.pad + i * span / (n - 1);
      final major = i % 10 == 0; // 0, 25, 50, 75, 100 %
      final w = scrubbing ? (major ? 14.0 : 9.0) : (major ? 7.0 : 4.0);
      // The read part is darker.
      paint.color = tick.withValues(alpha: y <= thumbY ? 0.75 : 0.35);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(right - w, y, w, 1.5), const Radius.circular(1)), paint);
    }
    // Bookmark ribbons: 5×7, rounded top.
    final cx = scrubbing ? size.width - 26.5 : size.width - 17;
    paint.color = accent;
    for (var i = 0; i < markYs.length; i++) {
      final y = markYs[i];
      if (notes[i]) {
        // Note: 2 pt dot (Figma "Markers").
        canvas.drawCircle(Offset(cx, y), 2, Paint()..color = tick);
        continue;
      }
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(cx - 2.5, y - 3.5, 5, 7),
          topLeft: const Radius.circular(1),
          topRight: const Radius.circular(1),
        ),
        paint,
      );
    }
    final tw = scrubbing ? 22.0 : 12.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(right - tw, thumbY - 1.5, tw, 3), const Radius.circular(1.5)),
      paint,
    );
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.thumbY != thumbY ||
      old.scrubbing != scrubbing ||
      old.tick != tick ||
      old.accent != accent ||
      !listEquals(old.markYs, markYs);
}

/// A blur that grows toward the right edge, in steps narrow enough to read as one ramp, with the
/// paper colour fading in over it. [on] 0–1 scales both (idle rail ≈ 0.35, scrubbing 1).
class EdgeBlur extends StatelessWidget {
  const EdgeBlur({super.key, required this.on, required this.tint});

  final double on;
  final Color tint;

  static const _strips = 6;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth / _strips;
        return Stack(
          fit: StackFit.expand,
          children: [
            // Each strip reaches further in and blurs less; they stack, so the edge gets them all (σ ≈ 8.6).
            for (var i = 0; i < _strips; i++)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: w * (i + 1),
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: (_strips - i) * on * 0.9, sigmaY: (_strips - i) * on * 0.9),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [tint.withValues(alpha: 0), tint.withValues(alpha: 0.55 * on), tint.withValues(alpha: 0.8 * on)],
                  stops: const [0, 0.6, 1],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
