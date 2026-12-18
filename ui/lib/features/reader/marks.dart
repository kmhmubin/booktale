import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show OverflowBoxFit, RenderParagraph;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// Highlight palette (Figma "Colours"): swatch fill and the underline drawn in the text (3.71).
const markFills = [Color(0xFFF2D98A), Color(0xFFE8B4A2), Color(0xFFB9D6A8), Color(0xFFA9C6E3)];
const markInks = [Color(0xFFC79929), Color(0xFFCC6B4D), Color(0xFF669454), Color(0xFF5B86B5)];

Color markInk(int c) => markInks[c.clamp(0, 3)];
Color markFill(int c) => markFills[c.clamp(0, 3)];

/// A paragraph with its marks (underlines + note glyphs, Figma 3.71), the live selection (3.76/3.77),
/// and the gestures that make them: swipe across words or long-press to select, drag a handle to adjust,
/// tap a mark to open it.
///
/// Notes reserve two en spaces after the mark for their glyph, so the shown text differs from the
/// source text; offsets in and out of this widget are always source offsets.
class MarkedParagraph extends StatefulWidget {
  const MarkedParagraph({
    super.key,
    required this.text,
    this.found = const [],
    this.current,
    required this.style,
    required this.align,
    required this.dir,
    required this.marks,
    required this.openMark,
    required this.selection,
    required this.onSelect,
    required this.onSelectEnd,
    required this.onMarkTap,
    required this.onTap,
  });

  final String text;

  /// Search matches (Figma 3.21): [current] accent and underlined, the rest secondary and underlined.
  final List<TextRange> found;
  final TextRange? current;
  final TextStyle style;
  final TextAlign align;
  final TextDirection dir;
  final List<MarkItem> marks;
  final int? openMark;
  final TextRange? selection;
  final ValueChanged<TextRange> onSelect;
  final VoidCallback onSelectEnd;
  final ValueChanged<MarkItem> onMarkTap;
  final VoidCallback onTap;

  @override
  State<MarkedParagraph> createState() => _MarkedParagraphState();
}

class _MarkedParagraphState extends State<MarkedParagraph> {
  final _key = GlobalKey();
  late List<int> _gaps; // source offsets followed by a note glyph
  late String _shown;
  int? _anchor; // fixed end of the selection while extending (source offset)

  @override
  void initState() {
    super.initState();
    _layoutText();
  }

  @override
  void didUpdateWidget(MarkedParagraph old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || !listEquals(old.marks, widget.marks)) _layoutText();
  }

  void _layoutText() {
    _gaps = {
      for (final m in widget.marks)
        if (m.note.isNotEmpty) min(m.endOffset, widget.text.length),
    }.toList()..sort();
    final b = StringBuffer();
    var at = 0;
    for (final g in _gaps) {
      b
        ..write(widget.text.substring(at, g))
        ..write('  ');
      at = g;
    }
    b.write(widget.text.substring(at));
    _shown = b.toString();
  }

  int _toShown(int i, {bool end = false}) => i + 2 * _gaps.where((g) => end ? g < i : g <= i).length;

  int _toSource(int d) {
    var shift = 0;
    for (final g in _gaps) {
      final at = g + shift;
      if (d >= at + 2) {
        shift += 2;
      } else if (d > at) {
        return g;
      } else {
        break;
      }
    }
    return (d - shift).clamp(0, widget.text.length);
  }

  RenderParagraph? get _rp => _key.currentContext?.findRenderObject() as RenderParagraph?;

  int _sourceAt(Offset local) => _toSource(_rp!.getPositionForOffset(local).offset);

  TextRange _wordAt(Offset local) {
    final rp = _rp!;
    final w = rp.getWordBoundary(rp.getPositionForOffset(local));
    var (s, e) = (_toSource(w.start), _toSource(w.end));
    // Skip trailing spaces and punctuation-only "words" stay as they are.
    while (e > s && widget.text[e - 1].trim().isEmpty) {
      e--;
    }
    if (e <= s) e = min(s + 1, widget.text.length);
    return TextRange(start: s, end: e);
  }

  void _begin(Offset local) {
    final sel = widget.selection;
    if (sel != null && !sel.isCollapsed) {
      final rp = _rp!;
      final boxes = rp.getBoxesForSelection(
        TextSelection(baseOffset: _toShown(sel.start), extentOffset: _toShown(sel.end, end: true)),
      );
      if (boxes.isNotEmpty) {
        final s = Offset(boxes.first.left, boxes.first.top + boxes.first.toRect().height / 2);
        final e = Offset(boxes.last.right, boxes.last.top + boxes.last.toRect().height / 2);
        if ((local - s).distance < 28) {
          _anchor = sel.end; // dragging the start handle
          return;
        }
        if ((local - e).distance < 28) {
          _anchor = sel.start;
          return;
        }
      }
    }
    final w = _wordAt(local);
    _anchor = w.start;
    widget.onSelect(w);
  }

  void _extend(Offset local) {
    final a = _anchor;
    if (a == null) return;
    final w = _wordAt(local);
    final p = _sourceAt(local);
    widget.onSelect(
      p < a ? TextRange(start: w.start, end: max(a, w.start + 1)) : TextRange(start: min(a, w.end - 1), end: w.end),
    );
  }

  void _finish() {
    if (_anchor == null) return;
    _anchor = null;
    widget.onSelectEnd();
  }

  void _tap(Offset local) {
    final rp = _rp;
    if (rp == null) return widget.onTap();
    final src = _sourceAt(local);
    for (final m in widget.marks) {
      final inRange = src >= m.startOffset && src <= m.endOffset;
      if (!inRange) continue;
      final boxes = rp.getBoxesForSelection(
        TextSelection(
          baseOffset: _toShown(m.startOffset),
          extentOffset: _toShown(m.endOffset, end: true) + (m.note.isEmpty ? 0 : 2),
        ),
        boxHeightStyle: ui.BoxHeightStyle.max,
      );
      if (boxes.any((b) => b.toRect().inflate(4).contains(local))) return widget.onMarkTap(m);
    }
    widget.onTap();
  }

  InlineSpan _spans(Palette p) {
    if (widget.found.isEmpty) return TextSpan(text: _shown);
    final out = <InlineSpan>[];
    var at = 0;
    for (final r in widget.found) {
      final (s, e) = (_toShown(r.start), _toShown(r.end, end: true));
      if (s < at || e > _shown.length) continue;
      final on = r == widget.current;
      out
        ..add(TextSpan(text: _shown.substring(at, s)))
        ..add(
          TextSpan(
            text: _shown.substring(s, e),
            style: TextStyle(
              color: on ? p.accent : p.fg2,
              decoration: TextDecoration.underline,
              decorationColor: on ? p.accent : p.fg2,
            ),
          ),
        );
      at = e;
    }
    out.add(TextSpan(text: _shown.substring(at)));
    return TextSpan(children: out);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => _tap(d.localPosition),
      onHorizontalDragStart: (d) => _begin(d.localPosition),
      onHorizontalDragUpdate: (d) => _extend(d.localPosition),
      onHorizontalDragEnd: (_) => _finish(),
      onHorizontalDragCancel: _finish,
      onLongPressStart: (d) => _begin(d.localPosition),
      onLongPressMoveUpdate: (d) => _extend(d.localPosition),
      onLongPressEnd: (_) => _finish(),
      child: CustomPaint(
        painter: _SelectionPainter(this, widget.selection, p.accent),
        foregroundPainter: _MarkPainter(this, widget.marks, widget.openMark, widget.selection, p.accent),
        child: Text.rich(_spans(p), key: _key, textDirection: widget.dir, textAlign: widget.align, style: widget.style),
      ),
    );
  }
}

/// Selection tint behind the text (Figma 3.77 "Selection": accent tint, 28 pt per line, radius 3).
class _SelectionPainter extends CustomPainter {
  _SelectionPainter(this.s, this.sel, this.accent);

  final _MarkedParagraphState s;
  final TextRange? sel;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final r = sel;
    final rp = s._rp;
    if (r == null || r.isCollapsed || rp == null || !rp.hasSize) return;
    final paint = Paint()..color = accent.withValues(alpha: 0.12);
    for (final b in rp.getBoxesForSelection(
      TextSelection(baseOffset: s._toShown(r.start), extentOffset: s._toShown(r.end, end: true)),
      boxHeightStyle: ui.BoxHeightStyle.max,
    )) {
      final rect = b.toRect();
      final pad = max(0.0, (rect.height - 28) / 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(rect.left - 2, rect.top + pad, rect.right + 2, rect.bottom - pad),
          const Radius.circular(3),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SelectionPainter old) => true;
}

/// Underlines, note glyphs and selection handles over the text.
class _MarkPainter extends CustomPainter {
  _MarkPainter(this.s, this.marks, this.open, this.sel, this.accent);

  final _MarkedParagraphState s;
  final List<MarkItem> marks;
  final int? open;
  final TextRange? sel;
  final Color accent;

  static final _bubble = Path()
    ..moveTo(4.2, 3.8)
    ..lineTo(9.8, 3.8)
    ..arcToPoint(const Offset(11, 5), radius: const Radius.circular(1.2))
    ..lineTo(11, 8.2)
    ..arcToPoint(const Offset(9.8, 9.4), radius: const Radius.circular(1.2))
    ..lineTo(7.2, 9.4)
    ..lineTo(5.2, 11)
    ..lineTo(5.2, 9.4)
    ..lineTo(4.2, 9.4)
    ..arcToPoint(const Offset(3, 8.2), radius: const Radius.circular(1.2))
    ..lineTo(3, 5)
    ..arcToPoint(const Offset(4.2, 3.8), radius: const Radius.circular(1.2))
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final rp = s._rp;
    if (rp == null || !rp.hasSize) return;
    final paint = Paint();
    for (final m in marks) {
      paint.color = markInk(m.colour);
      final thick = m.id == open ? 3.0 : 2.0;
      final boxes = rp.getBoxesForSelection(
        TextSelection(baseOffset: s._toShown(m.startOffset), extentOffset: s._toShown(m.endOffset, end: true)),
      );
      for (final b in boxes) {
        // Figma: 2 pt underline 4 pt under the baseline, i.e. just under the glyph box.
        canvas.drawRect(Rect.fromLTWH(b.left, b.bottom - 1, b.right - b.left, thick), paint);
      }
      if (m.note.isNotEmpty) {
        final gap = rp.getBoxesForSelection(
          TextSelection(
            baseOffset: s._toShown(m.endOffset, end: true),
            extentOffset: s._toShown(m.endOffset, end: true) + 1,
          ),
        );
        if (gap.isNotEmpty) {
          final g = gap.first;
          final at = Offset(g.left + 3, (g.top + g.bottom) / 2 - 7);
          canvas.drawRRect(RRect.fromRectAndRadius(at & const Size(14, 14), const Radius.circular(4)), paint);
          canvas.drawPath(_bubble.shift(at), Paint()..color = const Color(0xFFFFFFFF));
        }
      }
    }
    final r = sel;
    if (r == null || r.isCollapsed) return;
    final boxes = rp.getBoxesForSelection(
      TextSelection(baseOffset: s._toShown(r.start), extentOffset: s._toShown(r.end, end: true)),
      boxHeightStyle: ui.BoxHeightStyle.max,
    );
    if (boxes.isEmpty) return;
    // Handles (Figma 3.77): 2×28 accent bar; knob above the start, below the end.
    paint.color = accent;
    final a = boxes.first.toRect(), z = boxes.last.toRect();
    final pa = max(0.0, (a.height - 28) / 2), pz = max(0.0, (z.height - 28) / 2);
    canvas.drawRect(Rect.fromLTWH(a.left - 3, a.top + pa, 2, 28), paint);
    canvas.drawCircle(Offset(a.left - 2, a.top + pa - 2), 4, paint);
    canvas.drawRect(Rect.fromLTWH(z.right + 1, z.top + pz, 2, 28), paint);
    canvas.drawCircle(Offset(z.right + 2, z.top + pz + 30), 4, paint);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => true;
}

/// Figma "Reader/Mode Bar" (3.77/3.78): tools for the current mode on top, mode labels below.
/// Opens in the last used mode. Modes built so far: Highlight · Note · Share.
// ponytail: Voice, Scribble, Look Up and Translate join the carousel with their phases.
class ModeBar extends StatefulWidget {
  const ModeBar({
    super.key,
    required this.mode,
    required this.colour,
    required this.onMode,
    required this.onColour,
    required this.onNote,
    required this.onCopy,
    required this.onShare,
  });

  final int mode, colour;
  final ValueChanged<int> onMode, onColour;
  final ValueChanged<String> onNote;
  final VoidCallback onCopy, onShare;

  static const modes = ['HIGHLIGHT', 'NOTE', 'SHARE'];

  @override
  State<ModeBar> createState() => _ModeBarState();
}

class _ModeBarState extends State<ModeBar> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final sunken = p == Palette.light ? const Color(0xFFEFE8DA) : p.fill;
    final tools = switch (widget.mode) {
      0 => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < 4; i++) ...[
            if (i > 0) const SizedBox(width: 18),
            Semantics(
              button: true,
              label: const ['Gold', 'Rust', 'Green', 'Blue'][i],
              child: GestureDetector(
                key: Key('mark-colour-$i'),
                onTap: () => widget.onColour(i),
                child: Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: i == widget.colour
                      ? BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: p.fg, width: 2),
                        )
                      : null,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(color: markFills[i], shape: BoxShape.circle),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
      1 => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Container(
          height: 40,
          padding: const EdgeInsets.only(left: 14, right: 14),
          decoration: BoxDecoration(color: sunken, borderRadius: BorderRadius.circular(20)),
          alignment: Alignment.centerLeft,
          child: TextField(
            key: const Key('mark-note-field'),
            controller: _note,
            autofocus: true,
            textInputAction: TextInputAction.done,
            textCapitalization: TextCapitalization.sentences,
            style: Txt.body.copyWith(fontSize: 15, color: p.fg),
            cursorColor: p.accent,
            decoration: InputDecoration.collapsed(
              hintText: 'Add a note…',
              hintStyle: Txt.body.copyWith(fontSize: 15, color: p.fg2),
            ),
            onSubmitted: (t) {
              if (t.trim().isNotEmpty) widget.onNote(t);
            },
          ),
        ),
      ),
      _ => Row(
        children: [
          for (final (i, label) in [(0, 'Copy'), (1, 'Share…')]) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: GestureDetector(
                key: Key('mark-${label == 'Copy' ? 'copy' : 'share'}'),
                onTap: i == 0 ? widget.onCopy : widget.onShare,
                child: Container(
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: sunken, borderRadius: BorderRadius.circular(20)),
                  child: Text(label, style: Txt.body.copyWith(fontSize: 15, color: p.fg)),
                ),
              ),
            ),
          ],
        ],
      ),
    };
    return Glass(
      radius: 28,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: 44, child: Center(child: tools)),
            const SizedBox(height: 4),
            SizedBox(
              height: 28,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < ModeBar.modes.length; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    GestureDetector(
                      key: Key('mark-mode-${ModeBar.modes[i].toLowerCase()}'),
                      onTap: () => widget.onMode(i),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: i == widget.mode
                            ? BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(14))
                            : null,
                        child: Opacity(
                          opacity: i == widget.mode ? 1 : 0.7,
                          child: Text(
                            ModeBar.modes[i],
                            style: Txt.label.copyWith(
                              letterSpacing: 0.66,
                              height: 1.2,
                              color: i == widget.mode ? p.fg : p.fg2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Raised inline card under a paragraph (Figma 3.72/3.73).
class _Inline extends StatelessWidget {
  const _Inline({required this.child, required this.padding});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    // Figma draws the card on the text column; phones narrower than 412 pt let it reach 12 pt past each
    // side so the actions still fit at their design size.
    return LayoutBuilder(
      builder: (context, box) => OverflowBox(
        fit: OverflowBoxFit.deferToChild,
        maxWidth: box.maxWidth + (box.maxWidth < 364 ? 24 : 0),
        child: _card(p),
      ),
    );
  }

  Widget _card(Palette p) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: p == Palette.light ? const Color(0xFFFFFDF8) : p.raised,
        border: Border.all(color: p.sep, width: 0.5),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [BoxShadow(color: Color(0x144F3D1F), offset: Offset(0, 4), blurRadius: 16)],
      ),
      child: child,
    );
  }
}

TextStyle _action(Color c) =>
    Txt.subhead.copyWith(color: c, fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)]);

Widget _link(String label, Color c, VoidCallback onTap) => GestureDetector(
  key: Key('mark-${label.toLowerCase()}'),
  behavior: HitTestBehavior.opaque,
  onTap: onTap,
  child: Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(label, style: _action(c)),
  ),
);

/// Figma 3.73 "Inline highlight actions": colours, Note, Copy, Share, Remove.
class MarkActions extends StatelessWidget {
  const MarkActions({
    super.key,
    required this.mark,
    required this.onColour,
    required this.onNote,
    required this.onCopy,
    required this.onShare,
    required this.onRemove,
  });

  final MarkItem mark;
  final ValueChanged<int> onColour;
  final VoidCallback onNote, onCopy, onShare, onRemove;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return _Inline(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          for (var i = 0; i < 4; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            GestureDetector(
              onTap: () => onColour(i),
              child: Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: i == mark.colour
                    ? BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: p.fg, width: 2),
                      )
                    : null,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(color: markFills[i], shape: BoxShape.circle),
                ),
              ),
            ),
          ],
          // Figma spaces the actions 18 pt apart on a 364 pt column; narrower phones share what is left.
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _link('Note', p.accent, onNote),
                  _link('Copy', p.accent, onCopy),
                  _link('Share', p.accent, onShare),
                  _link('Remove', Paper.danger, onRemove),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Figma 3.72 "Inline note": the note, "Your note · 2 Dec", Edit / Delete.
class NoteCard extends StatelessWidget {
  const NoteCard({super.key, required this.mark, required this.onEdit, required this.onDelete});

  final MarkItem mark;
  final VoidCallback onEdit, onDelete;

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = DateTime.fromMillisecondsSinceEpoch(mark.createdAt * 1000);
    return _Inline(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            mark.note,
            style: Txt.body.copyWith(fontSize: 15, height: 21 / 15, color: p.fg),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text('Your note · ${d.day} ${_months[d.month - 1]}', style: Txt.caption.copyWith(color: p.fg2)),
              ),
              _link('Edit', p.accent, onEdit),
              const SizedBox(width: 18),
              _link('Delete', Paper.danger, onDelete),
            ],
          ),
        ],
      ),
    );
  }
}

/// Figma 3.48 Add Note / 3.50 Edit Note: a top sheet with the quote, the note field and (editing)
/// Delete Note. Returns the new note ('' deletes it), or null when closed.
Future<String?> showNoteSheet(
  BuildContext context, {
  required String quote,
  required int colour,
  required String caption,
  String note = '',
}) {
  final palette = Palette.of(context);
  final ctl = TextEditingController(text: note);
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x33000000),
    transitionDuration: const Duration(milliseconds: 220),
    transitionBuilder: (context, a, _, child) => FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, -0.06),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
        child: child,
      ),
    ),
    pageBuilder: (context, _, _) {
      final p = palette;
      final editing = note.isNotEmpty;
      return PaletteScope(
        palette: p,
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(8, MediaQuery.paddingOf(context).top + 62, 8, 0),
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                decoration: BoxDecoration(
                  color: p.raised,
                  borderRadius: BorderRadius.circular(36),
                  boxShadow: const [BoxShadow(color: Color(0x244F3D1F), offset: Offset(0, 8), blurRadius: 26)],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: 44,
                      child: Row(
                        children: [
                          SizedBox(
                            width: 88,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: GestureDetector(
                                onTap: () => Navigator.of(context).pop(),
                                child: Glass(
                                  radius: 20,
                                  child: const SizedBox.square(
                                    dimension: 40,
                                    child: Center(child: BtIcon('close', size: 18)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              editing ? 'Edit Note' : 'Note',
                              textAlign: TextAlign.center,
                              style: Txt.headline.copyWith(color: p.fg),
                            ),
                          ),
                          SizedBox(
                            width: 88,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Semantics(
                                button: true,
                                label: 'Save',
                                child: GestureDetector(
                                  key: const Key('note-save'),
                                  onTap: () => Navigator.of(context).pop(ctl.text.trim()),
                                  child: Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: p.accent,
                                      shape: BoxShape.circle,
                                      boxShadow: Paper.glassShadow,
                                    ),
                                    child: Center(child: BtIcon('tick', size: 18, color: p.onAccent)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            width: 3,
                            decoration: BoxDecoration(color: markFill(colour), borderRadius: BorderRadius.circular(2)),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              quote,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: Txt.reading.copyWith(fontSize: 16, height: 24 / 16, color: p.fg2),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      height: 96,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(16)),
                      child: TextField(
                        key: const Key('note-field'),
                        controller: ctl,
                        autofocus: true,
                        maxLines: null,
                        expands: true,
                        textCapitalization: TextCapitalization.sentences,
                        style: Txt.body.copyWith(color: p.fg),
                        cursorColor: p.accent,
                        decoration: InputDecoration.collapsed(
                          hintText: 'Add a note…',
                          hintStyle: Txt.body.copyWith(color: p.fg2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Txt.caption.copyWith(color: p.fg2),
                    ),
                    if (editing) ...[
                      const SizedBox(height: 16),
                      GestureDetector(
                        key: const Key('note-delete'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => Navigator.of(context).pop(''),
                        child: SizedBox(
                          height: 44,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              BtIcon('delete', size: 18, color: Paper.danger),
                              const SizedBox(width: 8),
                              Text('Delete Note', style: Txt.body.copyWith(color: Paper.danger)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
