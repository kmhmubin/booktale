import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show CustomPainterSemantics, SemanticsProperties;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show BookItem;
import '../../theme/components.dart';
import '../../theme/paper.dart';
import 'spines.dart';

/// Bookshelf layout (docs/superpowers/specs/2026-12-27-bookshelf-design.md): books stand on shelves showing their
/// spines, one per shelf turned to show its cover. Tap a spine to turn it, tap the cover to open it, slide along a
/// shelf to lift the books under the finger.

/// How far a turned book turns, in degrees: not quite flat, so it keeps its thickness.
const _open = 84.0;
const _gap = 3.0;
final _cos = math.cos(_open * math.pi / 180), _sin = math.sin(_open * math.pi / 180);

/// Room above the boards of the tallest book: the page tops, and the lift.
const _air = 30.0;
const _tallest = 176.0;
const _plankTop = 11.0, _plankFront = 11.0;

/// Books stand this far forward of the shelf's back edge.
const _inset = 7.0;

/// A turned book's width on the shelf.
double facingWidth(SpineShape s) => (s.coverW * _sin + s.w * _cos).roundToDouble() + 9;

/// Share read, 0 to 1, for the ribbon and the caption: everything read, or the chapters before the reading position.
double shareRead(BookItem b) {
  final at = b.currentChapterIndex;
  if (at == null || b.totalChapters == 0) return 0;
  if (b.unread == 0) return 1;
  return (at / b.totalChapters).clamp(0.01, 0.99);
}

/// "18% read", "All read".
String readShare(BookItem b) {
  final share = shareRead(b);
  return share == 1 ? 'All read' : '${(share * 100).round().clamp(1, 99)}% read';
}

/// "18% · Chapter 214 of 1,204 · 3 unread" under a shelf; "18% read" for a book file, whose parts aren't its chapters.
String shelfCaption(BuildContext context, BookItem b, {bool unread = true}) {
  final n = MaterialLocalizations.of(context).formatDecimal;
  final chapters = '${n(b.totalChapters)} ${b.totalChapters == 1 ? 'chapter' : 'chapters'}';
  final at = b.currentChapterIndex;
  if (at == null) return 'Not started · $chapters';
  if (b.sourceId == null) return readShare(b);
  final share = shareRead(b);
  if (share == 1) return 'All read · $chapters';
  // A long way to go already shows in the chapter numbers; a few new chapters are news.
  final news = unread && b.unread < 100 ? ' · ${b.unread} unread' : '';
  return '${(share * 100).round().clamp(1, 99)}% · Chapter ${n(at + 1)} of ${n(b.totalChapters)}$news';
}

/// Splits [books] into shelves of [width], keeping their order. Whichever book on a shelf is turned, it still fits.
List<List<BookItem>> packShelves(List<BookItem> books, double width) {
  final rows = <List<BookItem>>[];
  var (used, extra) = (0.0, 0.0);
  for (final b in books) {
    final s = SpineShape.of(b);
    final more = facingWidth(s) - s.w;
    final next = used + _gap + s.w;
    if (rows.isEmpty || next + math.max(extra, more) > width) {
      rows.add([b]);
      (used, extra) = (s.w, more);
    } else {
      rows.last.add(b);
      (used, extra) = (next, math.max(extra, more));
    }
  }
  return rows;
}

class Bookshelf extends StatefulWidget {
  const Bookshelf({
    super.key,
    required this.books,
    required this.side,
    required this.scale,
    required this.showUnread,
    required this.selected,
    required this.onOpen,
    required this.onRead,
    required this.onHold,
  });

  final List<BookItem> books;

  /// Page margin and the Cover Size scale.
  final double side, scale;
  final bool showUnread;

  /// Ids picked in select mode; null outside it.
  final Set<int>? selected;
  final ValueChanged<BookItem> onOpen, onRead;
  final void Function(BookItem, Rect) onHold;

  @override
  State<Bookshelf> createState() => _BookshelfState();
}

class _BookshelfState extends State<Bookshelf> {
  /// Books the reader turned; on every other shelf one book faces out by itself.
  final _turned = <int>{};
  List<BookItem>? _packed;
  double _width = 0, _scale = 0;
  List<List<BookItem>> _rows = const [];

  // The sliver's constraints change on every scrolled frame: only a new width or new inputs may rebuild the shelves.
  Widget? _built;
  double _builtFor = 0;

  @override
  void didUpdateWidget(Bookshelf old) {
    super.didUpdateWidget(old);
    _built = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _built = null;
  }

  int _facing(int i) {
    final row = _rows[i];
    final turned = row.indexWhere((b) => _turned.contains(b.id));
    return turned >= 0 ? turned : (row.length - 1) * (i % 3) ~/ 2; // first, middle, last
  }

  Widget _shelves(double width) {
    // Drawn for a 390-wide phone; a narrower one gets smaller books, not fewer on a shelf.
    final scale = widget.scale * (width / 390).clamp(0.8, 1.0);
    if (!identical(_packed, widget.books) || _width != width || _scale != scale) {
      _packed = widget.books;
      _width = width;
      _scale = scale;
      _rows = packShelves(widget.books, (width - 2 * widget.side) / scale);
    }
    final caption = MediaQuery.textScalerOf(context).scale(40);
    return SliverFixedExtentList.builder(
      itemExtent: (_tallest + _air - _inset + _plankTop + _plankFront) * scale + 8 + math.max(44, caption) + 10,
      itemCount: _rows.length,
      itemBuilder: (context, i) => _Shelf(
        key: ValueKey(_rows[i].first.id),
        books: _rows[i],
        facing: _facing(i),
        page: widget,
        scale: scale,
        onTurn: (n) {
          _turned
            ..removeAll([for (final b in _rows[i]) b.id])
            ..add(_rows[i][n].id);
          setState(() => _built = null);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, c) {
      if (_built == null || _builtFor != c.crossAxisExtent) _built = _shelves(_builtFor = c.crossAxisExtent);
      return _built!;
    },
  );
}

class _Shelf extends StatefulWidget {
  const _Shelf({
    super.key,
    required this.books,
    required this.facing,
    required this.page,
    required this.scale,
    required this.onTurn,
  });

  final List<BookItem> books;

  /// Index of the book showing its cover.
  final int facing;
  final Bookshelf page;
  final double scale;
  final ValueChanged<int> onTurn;

  @override
  State<_Shelf> createState() => _ShelfState();
}

/// Swings a little past and settles, like a real book let go (approved in the prototype; the one place that does).
class _Settle extends Curve {
  const _Settle();

  @override
  double transformInternal(double t) => 1 - math.exp(-6.5 * t) * (math.cos(6 * t) + 6.5 / 6 * math.sin(6 * t));
}

class _ShelfState extends State<_Shelf> with TickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 680), value: 1);
  late final _lift = AnimationController(vsync: this, duration: const Duration(milliseconds: 160), value: 1);
  final _drawn = ValueNotifier(0); // a picture arrived

  /// Where each book was when the current movement began.
  late List<double> _turnFrom = _turnTo;
  late List<double> _liftFrom = List.filled(widget.books.length, 0);

  int? _held; // pressed, or under a sliding finger
  bool _sliding = false;
  double _px = 0;

  double get _scale => widget.scale;
  bool get _selecting => widget.page.selected != null;
  List<double> get _turnTo => [for (var i = 0; i < widget.books.length; i++) i == widget.facing ? 1.0 : 0.0];
  List<double> get _liftTo => [
    for (var i = 0; i < widget.books.length; i++) i != _held ? 0.0 : (_sliding ? 12.0 : 4.0),
  ];

  static List<double> _between(List<double> a, List<double> b, double t) => [
    for (var i = 0; i < a.length; i++) a[i] + (b[i] - a[i]) * t,
  ];

  /// How far each book has turned, and how far its room on the shelf has opened.
  List<double> get _turnNow => _between(_turnFrom, _turnTo, const _Settle().transform(_turn.value));
  List<double> get _roomNow =>
      _between(_turnFrom, _turnTo, Curves.easeOutCubic.transform((_turn.value * 680 / 560).clamp(0, 1)));
  List<double> get _liftNow => _between(_liftFrom, _liftTo, Motion.curve.transform(_lift.value));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final px = MediaQuery.devicePixelRatioOf(context) * _scale;
    if (px != _px) {
      _px = px;
      _load();
    }
  }

  @override
  void didUpdateWidget(_Shelf old) {
    super.didUpdateWidget(old);
    final px = MediaQuery.devicePixelRatioOf(context) * _scale;
    final same = listEquals([for (final b in old.books) b.id], [for (final b in widget.books) b.id]);
    if (!same) {
      _held = null;
      _turnFrom = _turnTo;
      _liftFrom = List.filled(widget.books.length, 0);
      _turn.value = _lift.value = 1;
    } else if (old.facing != widget.facing) {
      final to = [for (var i = 0; i < widget.books.length; i++) i == old.facing ? 1.0 : 0.0];
      _turnFrom = _between(_turnFrom, to, const _Settle().transform(_turn.value));
      MediaQuery.disableAnimationsOf(context) ? _turn.value = 1 : _turn.forward(from: 0);
    }
    if (px != _px || !listEquals(old.books, widget.books)) {
      _px = px;
      _load();
    }
    _drawn.value++;
  }

  @override
  void dispose() {
    _turn.dispose();
    _lift.dispose();
    _drawn.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) _drawn.value++;
  }

  Future<void> _load() async {
    // Flinging past: don't draw (or fetch covers for) shelves nobody sees, as Image does.
    while (mounted && Scrollable.recommendDeferredLoadingForContext(context)) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    if (!mounted) return;
    await Spines.ready();
    if (!mounted) return;
    final px = _px;
    _loadCover(widget.facing).ignore();
    for (final b in widget.books) {
      final ribbon = shareRead(b) > 0;
      if (Spines.spine(b, ribbon: ribbon, px: px) != null) continue;
      await Spines.slot();
      if (!mounted) return;
      Spines.loadSpine(b, ribbon: ribbon, px: px, onDrawn: _refresh).ignore();
    }
    _refresh();
  }

  Future<void> _loadCover(int i) async {
    final b = widget.books[i];
    if (Spines.cover(b, px: _px) != null) return;
    await Spines.loadCover(b, px: _px);
    _refresh();
  }

  void _hold(int? i, {bool sliding = false}) {
    if (i == _held && sliding == _sliding) return;
    _liftFrom = _liftNow;
    setState(() {
      _held = i;
      _sliding = sliding;
    });
    MediaQuery.disableAnimationsOf(context) ? _lift.value = 1 : _lift.forward(from: 0);
    if (i != null) _loadCover(i).ignore();
  }

  Future<void> _face(int i) async {
    // The cover has been loading since the finger came down. Give a slow one a moment, so it doesn't turn up blank.
    await _loadCover(i).timeout(const Duration(milliseconds: 350), onTimeout: () {}).catchError((_) {});
    if (mounted && i < widget.books.length) widget.onTurn(i);
  }

  void _tap(int i) {
    final b = widget.books[i];
    _selecting || i == widget.facing ? widget.page.onOpen(b) : _face(i);
  }

  /// Each book's place on the shelf, in page pixels.
  List<Rect> _places() {
    final room = _roomNow;
    var x = widget.page.side;
    final base = (_tallest + _air) * _scale;
    return [
      for (final (i, b) in widget.books.indexed)
        () {
          final s = SpineShape.of(b);
          final w = (s.w + (facingWidth(s) - s.w) * room[i]) * _scale;
          final r = Rect.fromLTWH(x, base - s.h * _scale, w, s.h * _scale);
          x += w + _gap * _scale;
          return r;
        }(),
    ];
  }

  int? _at(Offset p) {
    final places = _places();
    for (var i = 0; i < places.length; i++) {
      final r = places[i];
      if (p.dx >= r.left && p.dx < r.right + _gap * _scale && p.dy > r.top - 24 * _scale) return i;
    }
    return null;
  }

  void _slide(Offset p) {
    final i = _at(p);
    if (i == null || (i == _held && _sliding)) return;
    Haptic.tick();
    _hold(i, sliding: true);
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final shown = _sliding && _held != null ? _held! : widget.facing;
    final book = widget.books[shown];
    final height = (_tallest + _air - _inset + _plankTop + _plankFront) * _scale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true, // the painter names each book
          onTapDown: (d) => _hold(_at(d.localPosition)),
          onTapUp: (d) {
            final i = _at(d.localPosition);
            _hold(null);
            if (i != null) _tap(i);
          },
          onTapCancel: () {
            if (!_sliding) _hold(null);
          },
          onLongPressStart: (d) {
            final i = _at(d.localPosition);
            _hold(null);
            if (i == null) return;
            holdTap();
            final box = context.findRenderObject()! as RenderBox;
            page.onHold(widget.books[i], _places()[i].shift(box.localToGlobal(Offset.zero)));
          },
          onHorizontalDragStart: _selecting ? null : (d) => _slide(d.localPosition),
          onHorizontalDragUpdate: _selecting ? null : (d) => _slide(d.localPosition),
          onHorizontalDragEnd: _selecting
              ? null
              : (_) {
                  final i = _held;
                  _hold(null);
                  if (i != null && i != widget.facing) _face(i);
                },
          onHorizontalDragCancel: _selecting ? null : () => _hold(null),
          child: RepaintBoundary(
            child: SizedBox(
              height: height,
              child: CustomPaint(painter: _ShelfPainter(this, _Look.of(Paper.t))),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(page.side + 4, 8, page.side - 8, 0),
          child: Row(
            children: [
              Expanded(
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.novelTitleM),
                      Text(
                        shelfCaption(context, book, unread: page.showUnread),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Txt.footnote,
                      ),
                    ],
                  ),
                ),
              ),
              if (!_selecting)
                Pressable(
                  key: ValueKey('shelf-read-${book.id}'),
                  onTap: () => page.onRead(book),
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      book.currentChapterIndex == null ? 'Start' : (shareRead(book) == 1 ? 'Open' : 'Continue'),
                      style: Txt.button.copyWith(color: Paper.accent),
                    ),
                  ),
                )
              else
                const SizedBox(height: 44),
            ],
          ),
        ),
      ],
    );
  }
}

/// Shelf and ribbon colours for a theme.
@immutable
class _Look {
  const _Look({
    required this.top,
    required this.front,
    required this.edge,
    required this.cast,
    required this.ribbon,
    required this.other,
    required this.accent,
    required this.onAccent,
  });

  /// Wood in the page's own hue: a step darker than a light page, a step lighter than a dark one.
  factory _Look.of(Tokens t) {
    final bg = HSLColor.fromColor(t.bg);
    final s = (bg.saturation * (t.dark ? 0.5 : 0.8)).clamp(0.05, 0.5);
    Color wood(double l) => HSLColor.fromAHSL(1, bg.hue, s, l.clamp(0, 1)).toColor();
    return _Look(
      top: wood(t.dark ? bg.lightness + 0.18 : 0.8),
      front: wood(t.dark ? bg.lightness + 0.12 : 0.67),
      edge: t.dark ? const Color(0x29FFFFFF) : const Color(0x80FFFFFF),
      cast: t.dark ? const Color(0x99000000) : const Color(0x573A240C),
      ribbon: t.dark ? const Color(0xFFF5B54A) : const Color(0xFFC4502F),
      other: t.dark ? const Color(0xFFC4502F) : const Color(0xFFD9A640),
      accent: t.textAccent,
      onAccent: t.onInverse,
    );
  }

  final Color top, front, edge, cast, ribbon, other, accent, onAccent;

  /// The ribbon that stands out against [spine].
  Color ribbonOn(Color spine) {
    double far(Color c) => (c.r - spine.r).abs() + (c.g - spine.g).abs() + (c.b - spine.b).abs();
    return far(ribbon) < 0.85 && far(other) > far(ribbon) ? other : ribbon;
  }

  @override
  bool operator ==(Object other) =>
      other is _Look && other.top == top && other.accent == accent && other.front == front;
  @override
  int get hashCode => Object.hash(top, accent, front);
}

/// A shelf board from the front, its top at [y]: used by the Bookshelf and the Cloud & Catalogues cards.
void paintPlank(
  Canvas c,
  double width,
  double y,
  double topHeight,
  double frontHeight, {
  required Color top,
  required Color front,
  required Color edge,
}) {
  final board = Rect.fromLTWH(0, y, width, topHeight),
      lip = Rect.fromLTWH(0, y + topHeight, width, frontHeight);
  c
    ..drawRect(board, Paint()..color = top)
    ..drawRect(lip, Paint()..color = front);
  final grain = Spines.grain; // mirrored, so wide shelves show no seam
  if (grain != null) {
    final shift = Float64List(16)
      ..[0] = 0.25
      ..[5] = 0.25
      ..[10] = 1
      ..[13] = y
      ..[15] = 1;
    final paint = Paint()
      ..shader = ui.ImageShader(
        grain,
        TileMode.mirror,
        TileMode.repeated,
        shift,
        filterQuality: FilterQuality.medium,
      );
    c.drawRect(board.expandToInclude(lip), paint);
  }
  Paint fall(Rect r, List<Color> colors) => Paint()..shader = ui.Gradient.linear(r.topLeft, r.bottomLeft, colors);
  c
    ..drawRect(board, fall(board, const [Color(0x571E1004), Color(0x001E1004)]))
    ..drawRect(lip, fall(lip, const [Color(0x0DFFFFFF), Color(0x331E1004)]))
    ..drawRect(Rect.fromLTWH(0, lip.top, width, 0.8), Paint()..color = edge);
}

class _ShelfPainter extends CustomPainter {
  _ShelfPainter(this.s, this.look)
    : books = s.widget.books,
      selected = s.widget.page.selected == null ? null : {...s.widget.page.selected!},
      super(repaint: Listenable.merge([s._turn, s._lift, s._drawn]));

  final _ShelfState s;
  final _Look look;
  final List<BookItem> books;
  final Set<int>? selected;

  @override
  void paint(Canvas canvas, Size size) {
    final k = s._scale;
    final places = s._places(), turn = s._turnNow, room = s._roomNow, lift = s._liftNow;
    canvas
      ..save()
      ..scale(k);
    _plank(canvas, size / k);
    final order = [for (var i = 0; i < books.length; i++) i]..sort((a, b) => room[a].compareTo(room[b]));
    // All the shadows first: none falls on a book's face.
    for (final i in order) {
      _shadow(canvas, _down(places[i], k), room[i], lift[i]);
    }
    for (final i in order) {
      canvas
        ..save()
        ..translate(places[i].left / k, places[i].top / k - lift[i]);
      _book(canvas, books[i], places[i].width / k, turn[i], room[i]);
      if (selected != null) {
        // On the foot of a spine, in the corner of a cover.
        final (w, h) = (places[i].width / k, places[i].height / k);
        _check(
          canvas,
          Offset.lerp(Offset(w / 2, h - 22), Offset(w - 27, 20), room[i])!,
          selected!.contains(books[i].id),
        );
      }
      canvas.restore();
    }
    canvas.restore();
  }

  static Rect _down(Rect r, double k) => Rect.fromLTRB(r.left / k, r.top / k, r.right / k, r.bottom / k);

  void _plank(Canvas c, Size size) => paintPlank(
    c,
    size.width,
    _tallest + _air - _inset,
    _plankTop,
    _plankFront,
    top: look.top,
    front: look.front,
    edge: look.edge,
  );

  void _shadow(Canvas c, Rect r, double out, double lift) {
    Paint soft(Color color, double sigma) => Paint()
      ..color = color
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);
    c
      // On the wall, to the right of the book.
      ..drawRect(
        Rect.fromLTRB(r.left + 8, r.top + 14 - lift, r.right + 3 - 4 * out, r.bottom - 3),
        soft(look.cast, 3.5),
      )
      // Where it stands.
      ..drawRect(
        Rect.fromLTRB(r.left + 1, r.bottom - 1.5, r.right + 2 - 7 * out, r.bottom + 2.2),
        soft(Color.fromRGBO(20, 11, 3, 0.72 - 0.03 * lift), 1.3),
      );
  }

  /// One book in its room [width] wide, its top left at zero. Four flat faces, placed in space by one matrix.
  void _book(Canvas c, BookItem b, double width, double turn, double room) {
    final shape = SpineShape.of(b);
    final (w, h, d) = (shape.w, shape.h, shape.coverW);
    const far = 1100.0;
    // Seen from above the middle of its room.
    final eye = Offset(width / 2, -0.7 * h);
    final box = Matrix4.identity()
      ..translateByDouble(eye.dx, eye.dy, 0, 1)
      ..multiply(Matrix4.identity()..setEntry(3, 2, -1 / far))
      ..translateByDouble(-eye.dx, -eye.dy, 0, 1)
      ..translateByDouble(w + (w * _cos + 2 - w) * room, 0, 14 * room, 1)
      ..rotateY(-_open * math.pi / 180 * turn);
    void face(Matrix4 at, VoidCallback draw) {
      c
        ..save()
        ..transform((box * at as Matrix4).storage);
      draw();
      c.restore();
    }

    final board = Spines.board(b);
    final share = shareRead(b);
    final ribbon = look.ribbonOn(board);
    final gone = (room * 4).clamp(0.0, 1.0); // the ribbon belongs to a standing book
    final fine = Paint()..filterQuality = FilterQuality.medium;
    Rect whole(ui.Image i) => Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble());

    face(Matrix4.rotationX(-math.pi / 2), () {
      c.drawRect(Rect.fromLTWH(-w, 0, w, d), Paint()..color = board);
      final pages = Spines.pages;
      if (pages != null) c.drawImageRect(pages, whole(pages), Rect.fromLTWH(2.5 - w, 0, w - 5, d - 3), fine);
      if (share > 0 && gone < 1) {
        final r = Rect.fromLTWH(-10.5, 0, 6, d - 3);
        c
          ..drawRect(r.inflate(0.8), Paint()..color = const Color(0xFF321C08).withValues(alpha: 0.28 * (1 - gone)))
          ..drawRect(
            r,
            Paint()
              ..shader = ui.Gradient.linear(
                r.topCenter,
                r.bottomCenter,
                [
                  for (final k in [0.05, 0.2, 0.36])
                    Color.lerp(ribbon, const Color(0xFF000000), k)!.withValues(alpha: 1 - gone),
                ],
                const [0, 0.12, 1],
              ),
          );
      }
    });

    if (turn < 0.99) {
      face(Matrix4.identity(), () {
        final at = Rect.fromLTWH(-w, 0, w, h);
        final spine = Spines.spine(b, ribbon: share > 0, px: s._px);
        spine == null ? c.drawRect(at, Paint()..color = look.front) : c.drawImageRect(spine, whole(spine), at, fine);
        // Edge on, squeezed lettering would only be specks.
        final plain = ((room - 0.45) / 0.35).clamp(0.0, 1.0);
        if (plain > 0) c.drawRect(at, Paint()..color = board.withValues(alpha: plain));
        if (share > 0 && gone < 1) _ribbon(c, ribbon, math.max(12, share * (h - 2)), 1 - gone);
      });
    } else {
      face(Matrix4.identity(), () => c.drawRect(Rect.fromLTWH(-w, 0, w, h), Paint()..color = board));
    }

    if (turn > 0.01) {
      face(Matrix4.rotationY(math.pi / 2), () {
        final at = Rect.fromLTWH(0, 0, d, h);
        final cover = Spines.cover(b, px: s._px);
        cover == null ? c.drawRect(at, Paint()..color = board) : c.drawImageRect(cover, whole(cover), at, fine);
      });
    }
  }

  void _ribbon(Canvas c, Color color, double length, double alpha) {
    final shape = Path()
      ..addPolygon([
        const Offset(-10.5, 0),
        const Offset(-4.5, 0),
        Offset(-4.5, length),
        Offset(-7.5, length - 4),
        Offset(-10.5, length),
      ], true);
    Color a(Color v) => v.withValues(alpha: v.a * alpha);
    c
      ..drawPath(
        shape.shift(const Offset(0.8, 1)),
        Paint()
          ..color = a(const Color(0x73000000))
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.7),
      )
      ..drawPath(shape, Paint()..color = a(color))
      // Satin: lit left of the middle, and where it bends over the head.
      ..drawPath(
        shape,
        Paint()
          ..shader = ui.Gradient.linear(
            const Offset(-10.5, 0),
            const Offset(-4.5, 0),
            [
              for (final v in const [Color(0x3D000000), Color(0x33FFFFFF), Color(0x00FFFFFF), Color(0x3D000000)]) a(v),
            ],
            const [0, 0.3, 0.6, 1],
          ),
      )
      ..drawPath(
        shape,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            const Offset(0, 9),
            [
              for (final v in const [Color(0x1FFFFFFF), Color(0x57FFFFFF), Color(0x00FFFFFF)]) a(v),
            ],
            const [0, 0.33, 1],
          ),
      );
  }

  /// Select mode: the same check circle as on covers.
  void _check(Canvas c, Offset at, bool on) {
    c
      ..drawCircle(at, 12, Paint()..color = on ? look.accent : const Color(0x66000000))
      ..drawCircle(
        at,
        12,
        Paint()
          ..color = const Color(0xFFFFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    if (!on) return;
    c.drawPath(
      Path()
        ..addPolygon([at + const Offset(-4.6, 0.3), at + const Offset(-1.4, 3.6), at + const Offset(4.8, -3.4)], false),
      Paint()
        ..color = look.onAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ShelfPainter old) =>
      old.look != look || !identical(old.books, books) || !setEquals(old.selected, selected) || old.s != s;

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    final places = s._places();
    return [
      for (final (i, b) in books.indexed)
        CustomPainterSemantics(
          key: ValueKey(b.id),
          rect: places[i],
          properties: SemanticsProperties(
            button: true,
            textDirection: TextDirection.ltr,
            selected: selected?.contains(b.id),
            label: '${b.title}. ${shelfCaption(s.context, b)}',
            hint: selected != null ? null : (i == s.widget.facing ? 'Opens the book' : 'Turns the book to its cover'),
            onTap: () => s._tap(i),
            onLongPress: () {
              final box = s.context.findRenderObject()! as RenderBox;
              s.widget.page.onHold(b, places[i].shift(box.localToGlobal(Offset.zero)));
            },
          ),
        ),
    ];
  };

  @override
  bool shouldRebuildSemantics(_ShelfPainter old) => true;
}
