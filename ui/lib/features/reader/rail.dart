import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/components.dart';
import '../../theme/paper.dart';

/// A bookmark shown on the rail.
class RailMark {
  const RailMark({required this.chapter, required this.paragraph, required this.excerpt, this.note = false});

  final int chapter, paragraph;
  final String excerpt;

  /// A note (dot on the rail) rather than a bookmark (ribbon).
  final bool note;
}

/// Scroll-mode chapter rail (Figma "Reader/Chapter Rail", 3.67–3.69).
///
/// Idle: short ticks on the right edge (one per chapter, at most 60; major every 10), bookmark
/// ribbons and the current-position thumb. Touching it scrubs: glass track, longer ticks, a bubble
/// with the chapter, a haptic tick per chapter, snapping to a bookmark within 8 pt. Release jumps.
class ChapterRail extends StatefulWidget {
  const ChapterRail({
    super.key,
    required this.total,
    required this.position,
    required this.marks,
    required this.titleOf,
    required this.onScrub,
    required this.onJump,
  });

  /// Chapters in the book.
  final int total;

  /// Reading position in chapters (chapter index + fraction through it).
  final double position;
  final List<RailMark> marks;
  final String Function(int chapter) titleOf;
  final ValueChanged<bool> onScrub;

  /// Jump to a chapter; [paragraph] is set when released on a bookmark.
  final void Function(int chapter, int? paragraph) onJump;

  static const width = 280.0, pad = 7.25;

  @override
  State<ChapterRail> createState() => _ChapterRailState();
}

class _ChapterRailState extends State<ChapterRail> {
  double? _y; // finger position while scrubbing
  RailMark? _snap;
  int? _chapter;

  double _yOf(double chapters, double h) =>
      ChapterRail.pad + (chapters / widget.total).clamp(0.0, 1.0) * (h - 2 * ChapterRail.pad);

  /// Bookmarks sit mid-chapter on the rail.
  double _markY(RailMark m, double h) => _yOf(m.chapter + 0.5, h);

  void _move(double y, double h) {
    final yc = y.clamp(0.0, h);
    RailMark? snap;
    var best = 8.0;
    for (final m in widget.marks) {
      final d = (_markY(m, h) - yc).abs();
      if (d <= best) (best, snap) = (d, m);
    }
    final chapter =
        snap?.chapter ??
        (((yc - ChapterRail.pad) / (h - 2 * ChapterRail.pad)) * widget.total).floor().clamp(0, widget.total - 1);
    if (chapter != _chapter || snap != _snap) HapticFeedback.selectionClick();
    setState(() {
      _y = snap != null ? _markY(snap, h) : yc;
      _snap = snap;
      _chapter = chapter;
    });
  }

  void _start(double y, double h) {
    widget.onScrub(true);
    _move(y, h);
  }

  void _end() {
    final c = _chapter;
    final snap = _snap;
    setState(() => _y = _chapter = _snap = null);
    widget.onScrub(false);
    if (c != null) widget.onJump(c, snap?.paragraph);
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
            if (scrubbing)
              Positioned(
                right: 4,
                top: -8,
                bottom: -8,
                width: 30,
                child: Glass(radius: 15, child: const SizedBox.expand()),
              ),
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _RailPainter(
                    total: widget.total,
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
              Positioned(top: 2, right: 39, child: Text('1', style: label)),
              Positioned(bottom: 2, right: 39, child: Text('${widget.total}', style: label)),
              Positioned(
                top: thumbY,
                right: 44,
                child: FractionalTranslation(
                  translation: const Offset(0, -0.5),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: _Bubble(chapter: _chapter!, title: widget.titleOf(_chapter!), snap: _snap),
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
                label: 'Chapter rail',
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
  const _Bubble({required this.chapter, required this.title, required this.snap});

  final int chapter;
  final String title;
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
          children: s == null
              ? [
                  Text('Chapter ${chapter + 1}', style: head),
                  const SizedBox(height: 2),
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: body),
                ]
              : [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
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
                      Text('${s.note ? 'Note' : 'Bookmark'} · Chapter ${chapter + 1}', style: head),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text('“${s.excerpt}”', maxLines: 1, overflow: TextOverflow.ellipsis, style: body),
                  const SizedBox(height: 2),
                  Text('Release to jump', style: meta),
                ],
        ),
      ),
    );
  }
}

class _RailPainter extends CustomPainter {
  _RailPainter({
    required this.total,
    required this.markYs,
    required this.notes,
    required this.thumbY,
    required this.scrubbing,
    required this.tick,
    required this.accent,
  });

  final int total;
  final List<double> markYs;
  final List<bool> notes;
  final double thumbY;
  final bool scrubbing;
  final Color tick, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final right = size.width - 6; // ticks end 6 pt from the edge (Figma x 274 of 280)
    final n = total.clamp(2, 60);
    final span = size.height - 2 * ChapterRail.pad;
    final paint = Paint();
    for (var i = 0; i < n; i++) {
      final y = ChapterRail.pad + i * span / (n - 1);
      final major = i % 10 == 0;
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
      old.total != total ||
      old.tick != tick ||
      old.accent != accent ||
      !listEquals(old.markYs, markYs);
}
