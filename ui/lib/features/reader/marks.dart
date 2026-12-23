import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show OverflowBoxFit, RenderParagraph;
import 'package:flutter/gestures.dart' show GestureDisposition, PanGestureRecognizer;
import 'package:flutter/services.dart' show HapticFeedback, MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// Highlight palette (Figma "Colours"): swatch fill and the underline drawn in the text (3.71).
const markFills = [Color(0xFFF2D98A), Color(0xFFE8B4A2), Color(0xFFB9D6A8), Color(0xFFA9C6E3)];
const markInks = [Color(0xFFC79929), Color(0xFFCC6B4D), Color(0xFF669454), Color(0xFF5B86B5)];

Color markInk(int c) => markInks[c.clamp(0, 3)];
Color markFill(int c) => markFills[c.clamp(0, 3)];

/// One scribble stroke (Figma 3.82): points in the paragraph's coordinates when it was drawn.
class Stroke {
  Stroke(this.colour, {this.highlighter = false}) : points = [];
  Stroke._(this.colour, this.highlighter, this.points);

  final int colour;
  final bool highlighter;
  final List<Offset> points;

  Map<String, Object> toJson(Offset origin) => {
    'c': colour,
    if (highlighter) 'hl': 1,
    'p': [for (final o in points) ...[((o.dx - origin.dx) * 10).round() / 10, ((o.dy - origin.dy) * 10).round() / 10]],
  };

  static Stroke fromJson(Map<String, dynamic> j) {
    final p = (j['p'] as List).cast<num>();
    return Stroke._(j['c'] as int, j['hl'] == 1, [
      for (var i = 0; i + 1 < p.length; i += 2) Offset(p[i].toDouble(), p[i + 1].toDouble()),
    ]);
  }

  void paint(Canvas canvas, double scale) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = highlighter ? markFill(colour).withValues(alpha: 0.55) : markInk(colour)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (highlighter ? 14 : 2.5) * scale
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()..moveTo(points.first.dx * scale, points.first.dy * scale);
    for (final o in points.skip(1)) {
      path.lineTo(o.dx * scale, o.dy * scale);
    }
    if (points.length == 1) path.lineTo(points.first.dx * scale + 0.1, points.first.dy * scale);
    canvas.drawPath(path, paint);
  }
}

/// What a mark's `media` holds: a voice note (3.81) or a scribble (3.83). Parsed once per JSON string.
class MarkMedia {
  const MarkMedia({this.voice, this.seconds = 0, this.transcript = '', this.strokes = const [], this.width = 1});

  /// Voice file name in the app's voice folder.
  final String? voice;
  final int seconds;
  final String transcript;
  final List<Stroke> strokes;

  /// Paragraph width when the scribble was drawn: strokes scale with the column.
  final double width;

  bool get scribble => strokes.isNotEmpty;

  static final _cache = <String, MarkMedia>{};
  static const none = MarkMedia();

  static MarkMedia of(MarkItem m) {
    if (m.media.isEmpty) return none;
    return _cache[m.media] ??= () {
      try {
        final j = jsonDecode(m.media) as Map<String, dynamic>;
        return MarkMedia(
          voice: j['voice'] as String?,
          seconds: (j['secs'] as num?)?.toInt() ?? 0,
          transcript: j['text'] as String? ?? '',
          strokes: [for (final s in (j['strokes'] as List?) ?? const []) Stroke.fromJson(s as Map<String, dynamic>)],
          width: (j['w'] as num?)?.toDouble() ?? 1,
        );
      } catch (_) {
        return none;
      }
    }();
  }
}

/// Note and voice marks show a glyph after the passage (Figma "Reader/Mark Glyph").
bool hasGlyph(MarkItem m) => m.note.isNotEmpty || MarkMedia.of(m).voice != null;

/// The text's top-left on screen and its width, for the paragraph holding [key] (scribbles are kept in
/// the paragraph's own coordinates).
(Offset, double)? paragraphBox(GlobalKey key) {
  final s = key.currentState;
  if (s is! _MarkedParagraphState) return null;
  final rp = s._rp;
  if (rp == null || !rp.attached || !rp.hasSize) return null;
  return (rp.localToGlobal(Offset.zero), rp.size.width);
}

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
    this.swipeSelect = true,
    this.names = const [],
    this.onName,
    this.before = '',
    this.cutAfter = false,
  });

  /// Pages mode: the paragraph's text on earlier pages, and whether it goes on past this page. Scribbles
  /// are kept from the paragraph's top, so a later page lifts them by that text's height and each page
  /// clips them at its cut.
  final String before;
  final bool cutAfter;

  /// Character names with a Who's Who entry (Figma 3.84): dotted underline; a tap opens their card.
  final List<TextRange> names;
  final ValueChanged<int>? onName;

  final String text;

  /// Swipe across words to select (scroll mode); Pages mode keeps swipes for turning and selects on hold.
  final bool swipeSelect;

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
        if (hasGlyph(m)) min(m.endOffset, widget.text.length),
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

  /// Touching a selection handle: the end that stays put (the other end of the selection), else null.
  int? _handleAt(Offset local) {
    final sel = widget.selection;
    final rp = _rp;
    if (sel == null || sel.isCollapsed || rp == null) return null;
    final boxes = rp.getBoxesForSelection(
      TextSelection(baseOffset: _toShown(sel.start), extentOffset: _toShown(sel.end, end: true)),
    );
    if (boxes.isEmpty) return null;
    final s = Offset(boxes.first.left, boxes.first.top + boxes.first.toRect().height / 2);
    final e = Offset(boxes.last.right, boxes.last.top + boxes.last.toRect().height / 2);
    // A 36 pt reach around each knob: fingers cover the 2 pt bar.
    if ((local - s).distance < 36) return sel.end;
    if ((local - e).distance < 36) return sel.start;
    return null;
  }

  void _begin(Offset local) {
    final h = _handleAt(local);
    if (h != null) {
      _anchor = h;
      return;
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
    final next = p < a
        ? TextRange(start: w.start, end: max(a, w.start + 1))
        : TextRange(start: min(a, w.end - 1), end: w.end);
    // A light tick per word taken in or let go.
    if (next != widget.selection) HapticFeedback.selectionClick();
    widget.onSelect(next);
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
    for (var i = 0; i < widget.names.length; i++) {
      final n = widget.names[i];
      if (src >= n.start && src <= n.end && widget.onName != null) return widget.onName!(i);
    }
    for (final m in widget.marks) {
      final inRange = src >= m.startOffset && src <= m.endOffset;
      if (!inRange) continue;
      final boxes = rp.getBoxesForSelection(
        TextSelection(
          baseOffset: _toShown(m.startOffset),
          extentOffset: _toShown(m.endOffset, end: true) + (hasGlyph(m) ? 2 : 0),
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
    // Handles answer at once in any direction, so dragging one down a line never scrolls the page.
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        _HandleDrag: GestureRecognizerFactoryWithHandlers<_HandleDrag>(
          () => _HandleDrag((at) => _handleAt(at) != null),
          (r) => r
            ..onStart = ((d) => _begin(d.localPosition))
            ..onUpdate = ((d) => _extend(d.localPosition))
            ..onEnd = ((_) => _finish())
            ..onCancel = _finish,
        ),
      },
      child: _gestures(p),
    );
  }

  Widget _gestures(Palette p) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => _tap(d.localPosition),
      onHorizontalDragStart: widget.swipeSelect ? (d) => _begin(d.localPosition) : null,
      onHorizontalDragUpdate: widget.swipeSelect ? (d) => _extend(d.localPosition) : null,
      onHorizontalDragEnd: widget.swipeSelect ? (_) => _finish() : null,
      onHorizontalDragCancel: widget.swipeSelect ? _finish : null,
      onLongPressStart: (d) => _begin(d.localPosition),
      onLongPressMoveUpdate: (d) => _extend(d.localPosition),
      onLongPressEnd: (_) => _finish(),
      child: CustomPaint(
        painter: _SelectionPainter(this, widget.selection, p.accent),
        foregroundPainter: _MarkPainter(this, widget.marks, widget.openMark, widget.selection, p.accent, widget.names, p.fg2),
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

/// A pan that wins straight away when it starts on a selection handle (and is not in the running
/// otherwise), ahead of the reader's vertical scroll.
class _HandleDrag extends PanGestureRecognizer {
  _HandleDrag(this.onHandle);

  final bool Function(Offset local) onHandle;

  @override
  bool isPointerAllowed(PointerEvent event) => onHandle(event.localPosition) && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolvePointer(event.pointer, GestureDisposition.accepted);
  }
}

/// Underlines, note glyphs and selection handles over the text.
class _MarkPainter extends CustomPainter {
  _MarkPainter(this.s, this.marks, this.open, this.sel, this.accent, this.names, this.dots);

  final List<TextRange> names;
  final Color dots;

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
    // Names: a dotted line under each (Figma 3.84).
    for (final n in names) {
      paint.color = dots;
      for (final b in rp.getBoxesForSelection(
        TextSelection(baseOffset: s._toShown(n.start), extentOffset: s._toShown(n.end, end: true)),
      )) {
        for (var x = b.left; x < b.right; x += 3.5) {
          canvas.drawCircle(Offset(x + 0.75, b.bottom + 0.5), 0.75, paint);
        }
      }
    }
    for (final m in marks) {
      paint.color = markInk(m.colour);
      final media = MarkMedia.of(m);
      if (media.scribble) {
        // Figma 3.83: the drawing alone, no underline.
        final scale = size.width / media.width;
        final w = s.widget;
        final lift = w.before.isEmpty
            ? 0.0
            : (TextPainter(
                text: TextSpan(text: w.before, style: w.style),
                textAlign: w.align,
                textDirection: w.dir,
                textScaler: rp.textScaler,
              )..layout(maxWidth: size.width)).height;
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(-1e4, w.before.isEmpty ? -1e4 : 0, 1e4, w.cutAfter ? size.height : 1e4));
        canvas.translate(0, -lift);
        for (final st in media.strokes) {
          st.paint(canvas, scale);
        }
        canvas.restore();
        continue;
      }
      final thick = m.id == open ? 3.0 : 2.0;
      final boxes = rp.getBoxesForSelection(
        TextSelection(baseOffset: s._toShown(m.startOffset), extentOffset: s._toShown(m.endOffset, end: true)),
      );
      for (final b in boxes) {
        // Figma: 2 pt underline 4 pt under the baseline, i.e. just under the glyph box.
        canvas.drawRect(Rect.fromLTWH(b.left, b.bottom - 1, b.right - b.left, thick), paint);
      }
      if (hasGlyph(m)) {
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
          final white = Paint()..color = const Color(0xFFFFFFFF);
          if (media.voice != null) {
            // Voice glyph: three bars of a wave.
            for (final (x, h) in [(4.0, 4.0), (7.0, 8.0), (10.0, 5.0)]) {
              canvas.drawRRect(
                RRect.fromRectAndRadius(Rect.fromLTWH(at.dx + x - 0.75, at.dy + 7 - h / 2, 1.5, h), const Radius.circular(1)),
                white,
              );
            }
          } else {
            canvas.drawPath(_bubble.shift(at), white);
          }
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

/// Scribble mode (Figma 3.82): the strokes being drawn over the page (screen coordinates), the tool and colour.
class Scribble extends ChangeNotifier {
  final strokes = <Stroke>[];
  String tool = 'pen'; // pen, highlighter, eraser
  int colour = 1; // rust, as in Figma

  void setTool(String t) {
    tool = t;
    notifyListeners();
  }

  void nextColour() {
    colour = (colour + 1) % markInks.length;
    notifyListeners();
  }

  void undo() {
    if (strokes.isNotEmpty) strokes.removeLast();
    notifyListeners();
  }

  void clear() {
    strokes.clear();
    notifyListeners();
  }

  void start(Offset at) {
    if (tool == 'eraser') return erase(at);
    strokes.add(Stroke(colour, highlighter: tool == 'highlighter')..points.add(at));
    notifyListeners();
  }

  void move(Offset at) {
    if (tool == 'eraser') return erase(at);
    if (strokes.isEmpty) return;
    strokes.last.points.add(at);
    notifyListeners();
  }

  void erase(Offset at) {
    final before = strokes.length;
    strokes.removeWhere((s) => s.points.any((p) => (p - at).distance < 16));
    if (strokes.length != before) notifyListeners();
  }
}

/// Figma "Reader/Mode Bar" (3.77/3.78, 3.79–3.82): tools for the current mode on top, a carousel of modes
/// below. Opens in the last used mode.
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
    required this.onVoice,
    required this.onLookUp,
    required this.onTranslate,
    required this.scribble,
    required this.onScribbleDone,
  });

  final int mode, colour;
  final ValueChanged<int> onMode, onColour;
  final ValueChanged<String> onNote;
  final VoidCallback onCopy, onShare, onLookUp, onTranslate, onScribbleDone;

  /// A voice note was recorded: the file and its length in seconds.
  final void Function(File file, int seconds, String transcript) onVoice;
  final Scribble scribble;

  static const modes = ['HIGHLIGHT', 'NOTE', 'VOICE', 'SCRIBBLE', 'LOOK UP', 'TRANSLATE', 'SHARE'];
  static const _labels = ['Highlight', 'Note', 'Voice', 'Scribble', 'Look Up', 'Translate', 'Share'];
  static const _icons = ['highlighter', 'note', 'mic', 'pen', 'search', 'globe', 'share'];
  static const scribbleMode = 3;

  @override
  State<ModeBar> createState() => _ModeBarState();
}

class _ModeBarState extends State<ModeBar> {
  final _note = TextEditingController();

  void _pick(int i) {
    if (i == widget.mode) return;
    HapticFeedback.selectionClick();
    widget.onMode(i);
  }

  /// Every mode on one row, each a full-height cell: tap one, or slide a finger along the row and the
  /// pill follows (like Pocket's and Fable's selection menus, which keep every action in reach).
  Widget _tabs(Palette p) => LayoutBuilder(
    builder: (context, box) {
      final n = ModeBar.modes.length;
      final w = box.maxWidth / n;
      int at(double x) => (x ~/ w).clamp(0, n - 1);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) => _pick(at(d.localPosition.dx)),
        onHorizontalDragUpdate: (d) => _pick(at(d.localPosition.dx)),
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: motion(240),
              curve: Curves.easeOutCubic,
              left: widget.mode * w,
              top: 0,
              bottom: 0,
              width: w,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(16)),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < n; i++)
                  SizedBox(
                    width: w,
                    child: Semantics(
                      button: true,
                      selected: i == widget.mode,
                      label: ModeBar._labels[i],
                      excludeSemantics: true,
                      child: GestureDetector(
                        key: Key('mark-mode-${ModeBar.modes[i].toLowerCase().replaceAll(' ', '-')}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _pick(i),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: i == widget.mode ? 1 : 0),
                          duration: motion(200),
                          builder: (context, on, _) => Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Transform.scale(
                                scale: 1 + 0.08 * on,
                                child: BtIcon(ModeBar._icons[i], size: 20, color: Color.lerp(p.fg2, p.accent, on)!),
                              ),
                              const SizedBox(height: 4),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    ModeBar._labels[i],
                                    maxLines: 1,
                                    style: Txt.caption.copyWith(
                                      fontSize: 10.5,
                                      height: 1.1,
                                      color: Color.lerp(p.fg2, p.fg, on),
                                      fontWeight: on > 0.5 ? FontWeight.w600 : FontWeight.w400,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Widget _pill(Palette p, String key, String icon, String label, VoidCallback onTap) => Semantics(
    button: true,
    child: GestureDetector(
      key: Key(key),
      onTap: onTap,
      child: Container(
        height: 40,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(20)),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            BtIcon(icon, size: 16, color: p.onAccent),
            const SizedBox(width: 8),
            Text(label, style: Txt.body.copyWith(fontSize: 15, color: p.onAccent)),
          ],
        ),
      ),
    ),
  );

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
      2 => _VoiceTool(onSaved: widget.onVoice),
      3 => ListenableBuilder(
        listenable: widget.scribble,
        builder: (context, _) {
          final sc = widget.scribble;
          Widget tool(String name, String label) => Semantics(
            button: true,
            selected: sc.tool == name,
            label: label,
            child: GestureDetector(
              key: Key('scribble-$name'),
              onTap: () => sc.setTool(name),
              child: Container(
                width: 40,
                height: 40,
                decoration: sc.tool == name ? BoxDecoration(color: sunken, shape: BoxShape.circle) : null,
                child: Center(child: BtIcon(name, size: 20, color: p.fg)),
              ),
            ),
          );
          return Row(
            children: [
              tool('pen', 'Pen'),
              tool('highlighter', 'Highlighter'),
              tool('eraser', 'Eraser'),
              Semantics(
                button: true,
                label: 'Undo',
                child: GestureDetector(
                  key: const Key('scribble-undo'),
                  onTap: sc.strokes.isEmpty ? null : sc.undo,
                  child: SizedBox.square(
                    dimension: 40,
                    child: Center(child: BtIcon('undo', size: 20, color: sc.strokes.isEmpty ? p.sep : p.fg)),
                  ),
                ),
              ),
              const Spacer(),
              Semantics(
                button: true,
                label: 'Colour',
                child: GestureDetector(
                  key: const Key('scribble-colour'),
                  onTap: sc.nextColour,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: markInk(sc.colour),
                      shape: BoxShape.circle,
                      border: Border.all(color: p.raised, width: 2),
                      boxShadow: [BoxShadow(color: p.sep, spreadRadius: 1)],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                key: const Key('scribble-done'),
                onTap: widget.onScribbleDone,
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(18)),
                  alignment: Alignment.center,
                  child: Text('Done', style: Txt.subhead.copyWith(color: p.onAccent)),
                ),
              ),
            ],
          );
        },
      ),
      4 => _pill(p, 'mark-look-up', 'search', 'Look Up', widget.onLookUp),
      5 => _pill(p, 'mark-translate', 'globe', 'Translate', widget.onTranslate),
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
            const SizedBox(height: 6),
            SizedBox(height: 52, child: _tabs(p)),
          ],
        ),
      ),
    );
  }
}

const _voice = MethodChannel('booktale/voice');

/// Where voice notes live (app support/voice).
Future<Directory> voiceFolder() async =>
    Directory('${(await getApplicationSupportDirectory()).path}/voice')..createSync(recursive: true);

/// Figma 3.79 "Record a Voice Note" and 3.80 recording: timer, live waveform, stop.
class _VoiceTool extends StatefulWidget {
  const _VoiceTool({required this.onSaved});

  /// The file, its length and what the phone heard (empty when it heard nothing or can't listen).
  final void Function(File file, int seconds, String transcript) onSaved;

  @override
  State<_VoiceTool> createState() => _VoiceToolState();
}

class _VoiceToolState extends State<_VoiceTool> {
  File? _file;
  Timer? _poll;
  final _levels = <double>[];
  final _clock = Stopwatch();

  @override
  void dispose() {
    _poll?.cancel();
    if (_file != null) _voice.invokeMethod<void>('cancel').ignore(); // left the mode bar mid-recording
    super.dispose();
  }

  Future<void> _start() async {
    final f = File('${(await voiceFolder()).path}/${DateTime.now().millisecondsSinceEpoch}.m4a');
    final ok = await _voice.invokeMethod<bool>('record', f.path).catchError((_) => false) ?? false;
    if (!mounted) return;
    if (!ok) {
      Toast.show(context, 'Booktale needs the microphone to record a voice note', icon: 'mic', bottom: 28);
      return;
    }
    _clock
      ..reset()
      ..start();
    setState(() => _file = f);
    _poll = Timer.periodic(const Duration(milliseconds: 120), (_) async {
      final level = await _voice.invokeMethod<int>('level').catchError((_) => 0) ?? 0;
      if (!mounted) return;
      setState(() {
        _levels.add(min(1.0, sqrt(level / 32767)));
        if (_levels.length > 40) _levels.removeAt(0);
      });
    });
  }

  Future<void> _stop() async {
    _poll?.cancel();
    _clock.stop();
    final f = _file;
    _file = null;
    final ms = await _voice.invokeMethod<int>('stop').catchError((_) => null);
    if (f == null || ms == null || !f.existsSync()) return;
    // The speech service finishes the last words once the sound ends (3.80).
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final text = await _voice.invokeMethod<String>('transcript').catchError((_) => null) ?? '';
    widget.onSaved(f, max(1, (ms / 1000).round()), text);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    if (_file == null) {
      return Semantics(
        button: true,
        child: GestureDetector(
          key: const Key('voice-record'),
          onTap: _start,
          child: Container(
            height: 40,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(20)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                BtIcon('mic', size: 16, color: p.onAccent),
                const SizedBox(width: 8),
                Text('Record a Voice Note', style: Txt.body.copyWith(fontSize: 15, color: p.onAccent)),
              ],
            ),
          ),
        ),
      );
    }
    final s = _clock.elapsed.inSeconds;
    return Row(
      key: const Key('voice-recording'),
      children: [
        const SizedBox(width: 12),
        Container(width: 8, height: 8, decoration: BoxDecoration(color: Paper.danger, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Text('${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}', style: Txt.headline.copyWith(color: p.fg)),
        const SizedBox(width: 12),
        Expanded(child: Waveform(levels: _levels, colour: p.accent, rest: p.sep)),
        const SizedBox(width: 12),
        Semantics(
          button: true,
          label: 'Stop Recording',
          child: GestureDetector(
            key: const Key('voice-stop'),
            onTap: _stop,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
              child: Center(child: BtIcon('stop', size: 20, color: p.onAccent)),
            ),
          ),
        ),
      ],
    );
  }
}

/// Bars for a voice note: recorded [levels] (0–1) in [colour], the rest dots in [rest].
class Waveform extends StatelessWidget {
  const Waveform({super.key, required this.levels, required this.colour, required this.rest, this.played = 1});

  final List<double> levels;
  final Color colour, rest;

  /// Share of the bars drawn in [colour] (playback progress).
  final double played;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 24,
    child: CustomPaint(painter: _Wave(levels, colour, rest, played), size: Size.infinite),
  );
}

class _Wave extends CustomPainter {
  _Wave(this.levels, this.colour, this.rest, this.played);

  final List<double> levels;
  final Color colour, rest;
  final double played;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 5.0;
    final n = (size.width / step).floor();
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < n; i++) {
      final l = i < levels.length ? levels[i] : null;
      final x = i * step + 1.5;
      if (l == null) {
        canvas.drawCircle(Offset(x, size.height / 2), 1.2, paint..color = rest);
        continue;
      }
      final h = max(3.0, l * size.height);
      paint
        ..color = i / max(1, levels.length) <= played ? colour : rest
        ..strokeWidth = 2.5;
      canvas.drawLine(Offset(x, (size.height - h) / 2), Offset(x, (size.height + h) / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_Wave old) => true;
}

/// Figma 3.81 "Voice Note — Opens Inline": play, waveform, length, transcript, Delete.
class VoiceCard extends StatefulWidget {
  const VoiceCard({super.key, required this.mark, required this.onDelete});

  final MarkItem mark;
  final VoidCallback onDelete;

  @override
  State<VoiceCard> createState() => _VoiceCardState();
}

class _VoiceCardState extends State<VoiceCard> {
  bool _playing = false;
  double _at = 0;
  Timer? _poll;

  /// A steady made-up wave: the file's real levels aren't kept, the bars only show it's audio.
  late final _bars = [
    for (var i = 0; i < 28; i++) 0.3 + 0.6 * ((sin(i * 1.7 + widget.mark.id) + 1) / 2),
  ];

  @override
  void dispose() {
    _poll?.cancel();
    if (_playing) _voice.invokeMethod<void>('pause').ignore();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_playing) {
      _poll?.cancel();
      await _voice.invokeMethod<void>('pause').catchError((_) {});
      return setState(() => _playing = false);
    }
    final m = MarkMedia.of(widget.mark);
    final f = File('${(await voiceFolder()).path}/${m.voice}');
    final total = await _voice.invokeMethod<int>('play', f.path).catchError((_) => null);
    if (!mounted) return;
    if (total == null) {
      Toast.show(context, 'Couldn’t play this voice note', icon: 'alert', bottom: 28);
      return;
    }
    setState(() => _playing = true);
    _poll = Timer.periodic(const Duration(milliseconds: 150), (_) async {
      final pos = await _voice.invokeMethod<int>('position').catchError((_) => null);
      if (!mounted) return;
      setState(() {
        if (pos == null || pos >= total) {
          _playing = false;
          _at = 0;
          _poll?.cancel();
        } else {
          _at = pos / max(1, total);
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final m = MarkMedia.of(widget.mark);
    final d = DateTime.fromMillisecondsSinceEpoch(widget.mark.createdAt * 1000);
    final ago = DateTime.now().difference(d).inMinutes < 2
        ? 'just now'
        : '${d.day} ${NoteCard._months[d.month - 1]}';
    return InlineCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 14, 8),
      child: Column(
        key: const Key('voice-card'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Semantics(
                button: true,
                label: _playing ? 'Pause' : 'Play',
                child: GestureDetector(
                  key: const Key('voice-play'),
                  onTap: _toggle,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
                    child: Center(child: BtIcon(_playing ? 'pause' : 'play', size: 16, color: p.onAccent)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Waveform(levels: _bars, colour: p.fg2, rest: p.sep, played: _playing ? _at : 1)),
              const SizedBox(width: 12),
              Text(
                '${m.seconds ~/ 60}:${(m.seconds % 60).toString().padLeft(2, '0')}',
                style: Txt.footnote.copyWith(color: p.fg2),
              ),
            ],
          ),
          if (m.transcript.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '“${m.transcript}”',
              style: Txt.reading.copyWith(fontSize: 15, height: 1.45, fontStyle: FontStyle.italic, color: p.fg),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(child: Text('Your voice note · $ago', style: Txt.caption.copyWith(color: p.fg2))),
              inlineLink('Delete', Paper.danger, widget.onDelete),
            ],
          ),
        ],
      ),
    );
  }
}

/// A scribble's card when tapped: when it was made, Delete.
class ScribbleCard extends StatelessWidget {
  const ScribbleCard({super.key, required this.mark, required this.onDelete});

  final MarkItem mark;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = DateTime.fromMillisecondsSinceEpoch(mark.createdAt * 1000);
    return InlineCard(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: Row(
        key: const Key('scribble-card'),
        children: [
          BtIcon('pen', size: 16, color: p.fg2),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Your scribble · ${d.day} ${NoteCard._months[d.month - 1]}',
              style: Txt.caption.copyWith(color: p.fg2),
            ),
          ),
          inlineLink('Delete', Paper.danger, onDelete),
        ],
      ),
    );
  }
}

/// Paints the strokes being drawn in Scribble mode, over the page.
class ScribblePainter extends CustomPainter {
  ScribblePainter(this.scribble) : super(repaint: scribble);

  final Scribble scribble;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in scribble.strokes) {
      s.paint(canvas, 1);
    }
  }

  @override
  bool shouldRepaint(ScribblePainter old) => false;
}

/// Raised inline card under a paragraph (Figma 3.72/3.73).
class InlineCard extends StatelessWidget {
  const InlineCard({super.key, required this.child, required this.padding});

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

TextStyle inlineAction(Color c) =>
    Txt.subhead.copyWith(color: c, fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)]);

Widget inlineLink(String label, Color c, VoidCallback onTap) => GestureDetector(
  key: Key('mark-${label.toLowerCase()}'),
  behavior: HitTestBehavior.opaque,
  onTap: onTap,
  child: Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(label, style: inlineAction(c)),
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
    return InlineCard(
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
                  inlineLink('Note', p.accent, onNote),
                  inlineLink('Copy', p.accent, onCopy),
                  inlineLink('Share', p.accent, onShare),
                  inlineLink('Remove', Paper.danger, onRemove),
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
    return InlineCard(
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
              inlineLink('Edit', p.accent, onEdit),
              const SizedBox(width: 18),
              inlineLink('Delete', Paper.danger, onDelete),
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
    transitionDuration: motion(220),
    transitionBuilder: (context, a, _, child) => calm(
      context,
      a,
      child,
      () => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, -0.06),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: child,
        ),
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
