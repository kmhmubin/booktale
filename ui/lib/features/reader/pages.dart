part of 'reader_page.dart';

/// Part of a block on one page: `start..end` of its text (the whole block for images).
class _Slice {
  const _Slice(this.item, this.start, this.end);

  final _Item item;
  final int start, end;
}

/// One page of a chapter. The first carries the chapter opening (Figma 3.65), the last the
/// "End of Chapter" note and what comes next (3.63).
class _Page {
  _Page(this.chapter, {this.opening = false});

  final int chapter;
  final bool opening;
  bool end = false;
  final slices = <_Slice>[];
}

/// What pagination depends on; a change re-lays every chapter.
typedef _PageSpec = ({
  Size size,
  TextStyle body,
  TextStyle heading,
  TextStyle kicker,
  TextAlign align,
  TextScaler scaler,
  double gap, // after a paragraph
  bool hideBloat, // leave out repeated titles and credits
  TextStyle? cap, // drop cap (paper themes)
});

/// A page's text, with room at the sides and top for the tint of the paragraph being read aloud ([_Spoken]).
class _PageClip extends CustomClipper<Rect> {
  const _PageClip();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-6, -4, size.width + 6, size.height);

  @override
  bool shouldReclip(_PageClip old) => false;
}

const _openingTop = 48.0; // Figma 3.65: the opening sits lower than running text
const _endHeight = 190.0; // 3.63 end-of-chapter note
const _slack = 6.0; // note glyphs widen a line a little; keep a hair of room

/// Lay a chapter out into pages: whole paragraphs while they fit, then the lines that fit, the rest on
/// the next page.
// ponytail: lays out the whole chapter at once (~1 ms per paragraph); fine for web-novel chapters, split the
// work across frames if very long chapters ever stutter.
/// A chapter's heading lines (Figma 3.1, 3.3): the number as the source gives it and the name.
/// "Chapter 12: The Storm" → ('Chapter 12', 'The Storm'); "Chapter 12" → (null, 'Chapter 12'), so the number isn't
/// said twice; a title with no number ("Prologue") keeps its place in the list as the number.
(String?, String) chapterHead(int index, String title) {
  final m = _numbered.firstMatch(title);
  if (m == null) return ('Chapter ${index + 1}', title);
  final name = m[2]!.trim();
  return name.isEmpty ? (null, 'Chapter ${m[1]}') : ('Chapter ${m[1]}', name);
}

/// A chapter in a few words, as its book names it: "Chapter 12" ("Chapter 12: The Storm"), "Prologue". Its place in the
/// list only when it has no title: a book file's list also counts its cover and copyright pages.
String chapterLabel(int index, String title) {
  final m = _numbered.firstMatch(title);
  if (m != null) return 'Chapter ${m[1]}';
  return title.trim().isEmpty ? 'Chapter ${index + 1}' : title.trim();
}

final _numbered = RegExp(r'^\s*(?:chapter|chap\.?|ch\.?)\s*(\d+)\b\s*[:.\-–—·|]?\s*(.*)$', caseSensitive: false, dotAll: true);

/// A chapter's pages, one at a time: [_PagesState] takes only what it needs now and lays out the rest between
/// frames (a 15,000-word chapter took 220 ms in one go). Text is laid out at most [_chunk] characters at a time,
/// keeping only the lines that can't change when the text goes on, so a huge paragraph costs the same per page as
/// any other (it used to be laid out again from the cut on every page).
Iterable<_Page> _paginate(int chapter, List<_Item> items, (String?, String) heads, _PageSpec spec, {required bool last}) sync* {
  const chunk = 1200; // a page or two of text
  final (kicker, title) = heads;
  final w = spec.size.width, h = spec.size.height - _slack;
  var page = _Page(chapter, opening: true);
  var used = _openingTop + (kicker == null ? 0 : _measure(kicker.toUpperCase(), spec.kicker, w, spec) + 9) + 12;
  final done = <_Page>[];
  void next() {
    done.add(page);
    page = _Page(chapter);
    used = 0;
  }

  final head = items.firstOrNull, first = _capItem(items, spec.hideBloat);
  if (head == null || !head.data.heading) {
    used += _measure(title, spec.heading, w, spec, center: true) + 40;
  }
  for (final it in items) {
    final b = it.data;
    if (b.bloat && spec.hideBloat) continue;
    final gap = b.heading ? 24.0 : spec.gap;
    if (b.image != null) {
      final ih = min(h * 0.6, w * 0.75);
      if (used + ih > h && page.slices.isNotEmpty) next();
      page.slices.add(_Slice(it, 0, 0));
      used += ih + gap;
      yield* done;
      done.clear();
      continue;
    }
    final style = b.heading ? spec.heading : spec.body;
    final opening = identical(it, head) && b.heading;
    final len = b.text.length;
    var from = 0, start = 0; // this page's slice starts at [from]; text from [start] isn't measured yet
    var acc = 0.0; // height of from..start
    while (true) {
      final end = min(len, start + chunk), partial = end < len;
      final tp = TextPainter(
        text: capSpan(b.text.substring(start, end), start == 0 && identical(it, first) ? spec.cap : null, style),
        textDirection: TextDirection.ltr,
        textAlign: opening ? TextAlign.center : spec.align,
        textScaler: spec.scaler,
      )..layout(maxWidth: w);
      final lines = tp.computeLineMetrics();
      final usable = partial ? lines.length - 1 : lines.length; // a chunk's last line may break differently
      var y = 0.0, n = 0;
      while (n < usable && used + acc + y + lines[n].height <= h) {
        y += lines[n++].height;
      }
      if (n == usable && !partial) {
        tp.dispose();
        page.slices.add(_Slice(it, from, len));
        used += acc + y + gap;
        break;
      }
      final cut = n == 0 ? start : start + tp.getPositionForOffset(Offset(0, y + 1)).offset;
      tp.dispose();
      if (n == usable && cut > start) {
        // Every certain line fits: measure on from there, still on this page.
        acc += y;
        start = cut;
        continue;
      }
      if (cut <= from) {
        if (page.slices.isEmpty && used == 0) {
          page.slices.add(_Slice(it, from, len)); // one line taller than a page: give it the page
          break;
        }
        next();
        acc = 0;
        start = from;
        yield* done;
        done.clear();
        continue;
      }
      page.slices.add(_Slice(it, from, cut));
      from = start = cut;
      acc = 0;
      next();
      yield* done;
      done.clear();
    }
    yield* done;
    done.clear();
  }
  if (used + _endHeight > h && page.slices.isNotEmpty) next();
  page.end = true;
  done.add(page);
  yield* done;
}

/// The paragraph a chapter's drop cap goes on: its first running text.
_Item? _capItem(Iterable<_Item> chapter, bool hideBloat) => chapter
    .where((i) => !i.data.heading && i.data.image == null && !(i.data.bloat && hideBloat) && i.data.text.isNotEmpty)
    .firstOrNull;

/// One chapter's pages so far ([_paginate] runs on as they're asked for).
class _Laid {
  _Laid(Iterable<_Page> pages) : _it = pages.iterator;

  final Iterator<_Page> _it;
  final pages = <_Page>[];
  bool done = false;

  bool more() {
    if (done) return false;
    if (_it.moveNext()) {
      pages.add(_it.current);
      return true;
    }
    return !(done = true);
  }

  /// Page [k], laying out up to it; null past the end.
  _Page? at(int k) {
    while (pages.length <= k && more()) {}
    return k < pages.length ? pages[k] : null;
  }

  List<_Page> get all {
    while (more()) {}
    return pages;
  }
}

double _measure(String text, TextStyle style, double w, _PageSpec spec, {bool center = false}) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textAlign: center ? TextAlign.center : TextAlign.start,
    textScaler: spec.scaler,
  )..layout(maxWidth: w);
  final height = tp.height;
  tp.dispose();
  return height;
}

/// Pages mode (Figma 3.32, 3.33, 3.63–3.66): the loaded chapters as pages; swipe, tap an edge or press a
/// volume key to turn. Slide moves both pages, Curl lays the new page over the old with a shadow, Fade
/// cross-fades.
class _Pages extends StatefulWidget {
  const _Pages({
    super.key,
    required this.items,
    required this.titleOf,
    required this.total,
    required this.spec,
    required this.turn,
    required this.look,
    required this.insets,
    required this.book,
    required this.start,
    required this.slice,
    required this.onPage,
    required this.onTap,
    required this.onEdge,
    this.spread = false,
    this.numbers = true,
  });

  /// Page numbers under a spread's pages (Show Progress).
  final bool numbers;

  /// Every loaded block, in reading order.
  final List<_Item> items;
  final String Function(int chapter) titleOf;
  final int total;
  final _PageSpec spec;
  final String turn;
  final ReaderLook look;

  /// From a sheet's edges to its text.
  final EdgeInsets insets;

  /// The novel's title, printed over the left page of a spread.
  final String book;

  /// Open at the page holding this (chapter, block).
  final (int, int) start;
  final Widget Function(_Slice s, TextAlign align) slice;
  /// [pages] is null while the chapter is still being laid out.
  /// [right] is the right-hand page of a spread.
  final void Function(_Item top, int page, int? pages, int? right) onPage;

  /// A tap in the middle third, or anywhere while something is selected.
  final VoidCallback onTap;

  /// Turned past the loaded chapters: -1 before the first, 1 after the last.
  final ValueChanged<int> onEdge;

  /// Landscape tablet: an open book, two sheets side by side; turns move a whole spread.
  final bool spread;

  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> with SingleTickerProviderStateMixin {
  final _cache = <int, _Laid>{};
  _PageSpec? _laidFor;
  late (int, int) _at; // (chapter, page in chapter)
  late final _a = AnimationController(vsync: this, duration: Motion.page);
  int _dir = 0; // turn in progress: 1 next, -1 back
  double _dragged = 0;

  // Curl: which corner turns and how far the finger holds it off the edge.
  bool _fromTop = false;
  double _lift = 0;
  double get _h => context.size?.height ?? 700;

  /// A turn without a finger (tap, volume key) lifts the corner a little into the page.
  void _restLift(double? y) {
    _fromTop = y != null && y < _h * 0.4;
    _lift = (_fromTop ? 1 : -1) * _h * 0.1;
  }

  @override
  void initState() {
    super.initState();
    _at = (widget.start.$1, 0);
    WidgetsBinding.instance.addPostFrameCallback((_) => _goToBlock(widget.start.$1, widget.start.$2));
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  _Laid _chapter(int c) {
    if (_laidFor != widget.spec) {
      _cache.clear();
      _laidFor = widget.spec;
    }
    return _cache[c] ??= _Laid(
      _paginate(
        c,
        [for (final i in widget.items) if (i.chapter == c) i],
        chapterHead(c, widget.titleOf(c)),
        widget.spec,
        last: c == widget.total - 1,
      ),
    );
  }

  bool _filling = false;

  /// Lay out the rest of this chapter and its neighbours between frames, ~6 ms at a time.
  void _fill() {
    if (_filling || !mounted) return;
    _filling = true;
    void step() {
      if (!mounted) return;
      if (_seeking) {
        Timer(const Duration(milliseconds: 16), step); // the seek goes first
        return;
      }
      final sw = Stopwatch()..start();
      final c = _at.$1;
      final wasDone = _loaded(c) && _chapter(c).done;
      for (final t in [c, c + 1, c - 1]) {
        if (t < 0 || t >= widget.total || !_loaded(t)) continue;
        final l = _chapter(t);
        while (sw.elapsedMicroseconds < 6000 && l.more()) {}
      }
      if (!wasDone && _loaded(c) && _chapter(c).done) _report(); // the page count is known now
      final all = [c, c + 1, c - 1].every((t) => t < 0 || t >= widget.total || !_loaded(t) || _chapter(t).done);
      if (all) {
        _filling = false;
      } else {
        Timer(const Duration(milliseconds: 2), step); // let a frame in between
      }
    }

    Timer(const Duration(milliseconds: 2), step);
  }

  bool _loaded(int c) => widget.items.any((i) => i.chapter == c);

  @override
  void didUpdateWidget(_Pages old) {
    super.didUpdateWidget(old);
    // More chapters arrived: keep the same page. A new spec (text size, font) keeps the same paragraph.
    if (old.spec != widget.spec) {
      final top = _page?.slices.firstOrNull;
      if (top != null) WidgetsBinding.instance.addPostFrameCallback((_) => _goToBlock(top.item.chapter, top.item.block, top.start));
    }
    _fill();
  }

  _Page? get _page {
    if (!_loaded(_at.$1)) return null;
    final l = _chapter(_at.$1);
    return l.at(max(_at.$2, 0)) ?? l.pages.last;
  }

  /// The page after (1) or before (-1) [at], or null at the edge of what is loaded.
  (int, int)? _step((int, int) at, int dir) {
    final (c, k) = at;
    final n = _n;
    if (k + dir * n >= 0 && _chapter(c).at(k + dir * n) != null) return (c, k + dir * n);
    final c2 = c + dir;
    if (c2 < 0 || c2 >= widget.total || !_loaded(c2)) return null;
    if (dir > 0) return (c2, 0);
    final last = _chapter(c2).all.length - 1;
    return (c2, last - last % n);
  }

  /// Pages a turn moves: a spread starts on an even page, so a chapter always opens on the left.
  int get _n => widget.spread ? 2 : 1;

  /// The right-hand page of the spread starting at [p], if any.
  _Page? _beside(_Page p) {
    if (!widget.spread) return null;
    final l = _chapter(p.chapter);
    return l.at(l.pages.indexOf(p) + 1);
  }

  bool _seeking = true; // laying out the pages before the one to open at: a blank page meanwhile
  int _seekGen = 0;

  /// Open the page holding this block. Pages up to it qualify and none after it, so only that far is laid out:
  /// ~6 ms a frame, since deep in a long chapter that took 100 ms or more in one go.
  void _goToBlock(int c, int block, [int char = 0]) {
    if (!mounted) return;
    if (!_loaded(c)) {
      if (_seeking) setState(() => _seeking = false);
      return;
    }
    final l = _chapter(c), gen = ++_seekGen;
    bool before(_Page p) => p.slices.any((s) => s.item.block < block || (s.item.block == block && s.start <= char));
    void step() {
      if (!mounted || gen != _seekGen) return;
      final sw = Stopwatch()..start();
      while (sw.elapsedMicroseconds < 6000 && (l.pages.isEmpty || before(l.pages.last)) && l.more()) {}
      if (!l.done && (l.pages.isEmpty || before(l.pages.last))) {
        if (!_seeking) setState(() => _seeking = true);
        Timer(const Duration(milliseconds: 2), step);
        return;
      }
      var k = 0;
      while (k + 1 < l.pages.length && before(l.pages[k + 1])) {
        k++;
      }
      k -= k % _n;
      setState(() {
        _at = (c, k);
        _seeking = false;
      });
      _report();
    }

    step();
  }

  /// Whether character [char] of this block is on the page (or spread) shown.
  bool shows(int c, int block, int char) {
    final p = _page;
    bool has(_Page? q) =>
        q != null &&
        q.chapter == c &&
        q.slices.any((s) => s.item.block == block && s.start <= char && (char < s.end || s.end == s.item.data.text.length));
    return has(p) || (p != null && has(_beside(p)));
  }

  /// Listen follows the voice: bring the page with this character into view.
  void showBlock(int c, int block, int char) {
    if (!shows(c, block, char)) _goToBlock(c, block, char);
  }

  void _report() {
    if (_seeking) return; // page 1 isn't where the reader is
    final p = _page;
    final top = p?.slices.firstOrNull?.item ??
        widget.items.where((i) => i.chapter == _at.$1).lastOrNull; // end page with no text
    if (p == null || top == null) return;
    final l = _chapter(_at.$1);
    widget.onPage(top, _at.$2, l.done ? l.pages.length : null, _beside(p) == null ? null : _at.$2 + 1);
    _fill();
  }

  /// Reduce Motion: slide and curl become a cross-fade (E-ink's 'none' stays).
  String get _style => widget.turn != 'none' && MediaQuery.disableAnimationsOf(context) ? 'fade' : widget.turn;

  /// Animated turn (tap, volume key, end of a swipe).
  Future<void> turn(int dir, {double? y}) async {
    if (_seeking) return;
    if (_a.isAnimating) {
      if (_a.status != AnimationStatus.forward) return;
      _a.stop(); // a quick tapper: this turn is done, on to the next
      _finish();
      if (_seeking) return;
    }
    if (_step(_at, dir) == null) return widget.onEdge(dir);
    setState(() => _dir = dir); // brings in the page it turns to
    _restLift(y);
    await _go();
    _finish();
  }

  /// Turns the page the rest of the way. The curl shapes its own progress; the others follow a finger as it is and
  /// ease from where it let go.
  TickerFuture _go() {
    if (Paper.eink) return _a.forward();
    final from = _a.value;
    return _a.animateWith(
      _style == 'curl'
          ? EvenSteps(from, 1, _a.duration! * (1 - from))
          : EvenSteps(from, 1, from > 0.5 ? Motion.quick : Motion.page, curve: Motion.curve),
    );
  }

  void _finish() {
    final to = _step(_at, _dir);
    setState(() {
      if (to != null) _at = to;
      _dir = 0;
      _a.value = 0;
    });
    Haptic.tick();
    _report();
  }

  void _dragStart(DragStartDetails d) {
    _dragged = 0;
    _a.stop();
    _fromTop = d.localPosition.dy < _h * 0.4;
  }

  void _dragUpdate(DragUpdateDetails d) {
    _dragged += d.delta.dx;
    final dir = _dragged < 0 ? 1 : -1;
    if (_dir != dir) _dir = dir;
    final can = _step(_at, dir) != null;
    final w = context.size?.width ?? 400;
    final t = (_dragged.abs() / w).clamp(0.0, can ? 1.0 : 0.08);
    // Curl: the corner follows the finger up and down (the fold's lift curve is 4s(1-s)).
    final s = Curves.easeInOut.transform(dir > 0 ? t : 1 - t);
    final want = d.localPosition.dy - (_fromTop ? 0 : _h);
    _lift = (want / max(4 * s * (1 - s), 0.3)).clamp(-_h * 0.6, _h * 0.6);
    setState(() => _a.value = t);
  }

  Future<void> _dragEnd(DragEndDetails d) async {
    final v = d.primaryVelocity ?? 0;
    final can = _dir != 0 && _step(_at, _dir) != null;
    final go = can && (_a.value > 0.3 || (v.abs() > 400 && v.sign == -_dir));
    if (!can && _dir != 0 && _a.value > 0.05) {
      await _a.animateBack(0, duration: Motion.quick, curve: Motion.curve);
      widget.onEdge(_dir);
      return;
    }
    if (go) {
      await _go();
      _finish();
    } else {
      await _a.animateBack(0, duration: Motion.quick, curve: Motion.curve);
      setState(() => _dir = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    _a.duration = _style == 'curl' ? motion(560) : Motion.page; // ponytail: curl keeps its own length, paper needs it
    final page = _seeking ? null : _page;
    if (page == null) return _face(null);
    final other = _dir == 0 ? null : _step(_at, _dir);
    final otherPage = other == null ? null : _chapter(other.$1).at(other.$2);
    return LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: _dragStart,
        onHorizontalDragUpdate: _dragUpdate,
        onHorizontalDragEnd: _dragEnd,
        onTapUp: (d) {
          final x = d.localPosition.dx / box.maxWidth;
          // Figma 3.33 Tap Zones: left third back, right third on, middle shows the controls.
          if (x < 1 / 3) return turn(-1, y: d.localPosition.dy).ignore();
          if (x > 2 / 3) return turn(1, y: d.localPosition.dy).ignore();
          widget.onTap();
        },
        child: AnimatedBuilder(
          animation: _a,
          builder: (context, _) => _turning(box.biggest, page, otherPage),
        ),
      ),
    );
  }

  Widget _turning(Size size, _Page page, _Page? other) {
    final t = _a.value;
    final face = _face;
    if (other == null || t == 0) return face(page);
    if (_style == 'none') return face(other); // E-ink (Figma 7.47): no animation
    final w = size.width;
    switch (_style) {
      case 'fade':
        return Stack(
          fit: StackFit.expand,
          children: [face(page), Opacity(opacity: t, child: face(other))],
        );
      case 'curl':
        // Turning on, the current page curls away from its right-hand corner over the next one; turning
        // back, the previous page uncurls over the current one (Figma 3.64).
        final raw = _a.value;
        if (widget.spread) return _spreadCurl(size.width / 2, page, other, Curves.easeInOut.transform(_dir > 0 ? raw : 1 - raw));
        return PageCurl(
          top: face(_dir > 0 ? page : other),
          under: face(_dir > 0 ? other : page),
          progress: Curves.easeInOut.transform(_dir > 0 ? raw : 1 - raw),
          lift: _lift,
          fromTop: _fromTop,
          bg: widget.look.bg,
        );
      default: // slide
        return Stack(
          fit: StackFit.expand,
          children: [
            Transform.translate(offset: Offset(-_dir * t * w, 0), child: face(page)),
            Transform.translate(offset: Offset(_dir * (1 - t) * w, 0), child: face(other)),
          ],
        );
    }
  }

  /// Curl on a spread: only the right-hand page curls, its fold stopping at the spine, as in a book. The new
  /// left-hand page is uncovered as the turned leaf would land: from the spine in the second half of a turn on,
  /// from the outer edge in the first half of a turn back.
  // ponytail: the flap's back is drawn plain, not as the new left page; a two-sided leaf needs PageCurl to draw a back face.
  Widget _spreadCurl(double w, _Page page, _Page other, double progress) {
    final on = _dir > 0;
    final shown = (on ? (progress - 0.5) * 2 : (1 - progress) * 2).clamp(0.0, 1.0);
    return Row(
        children: [
          SizedBox(
            width: w,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _sheet(page, Spine.right),
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: on ? null : 0,
                  right: on ? 0 : null,
                  width: w * shown,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: on ? Alignment.centerRight : Alignment.centerLeft,
                      minWidth: w,
                      maxWidth: w,
                      child: _sheet(other, Spine.right),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: w,
            child: PageCurl(
              top: _sheet(_beside(on ? page : other), Spine.left),
              under: _sheet(_beside(on ? other : page), Spine.left),
              progress: progress,
              lift: _lift,
              fromTop: _fromTop,
              bg: widget.look.bg,
            ),
          ),
        ],
    );
  }

  /// What a turn moves: a sheet, or both sheets of the open book. Blank while the place is being found.
  Widget _face(_Page? p) => widget.spread
      ? Row(
          children: [
            Expanded(child: _sheet(p, Spine.right)),
            Expanded(child: _sheet(p == null ? null : _beside(p), Spine.left)),
          ],
        )
      : _sheet(p, Spine.none);

  /// One sheet of paper with its text; in a book also the line over the text and the page number under it.
  Widget _sheet(_Page? p, Spine spine) => CustomPaint(
    painter: PaperPainter(widget.look, spine: spine),
    child: p == null
        ? const SizedBox.expand()
        : Stack(
            fit: StackFit.expand,
            children: [
              Padding(padding: widget.insets, child: _pageView(p)),
              if (spine != Spine.none) ..._printed(p, spine),
            ],
          ),
  );

  List<Widget> _printed(_Page p, Spine spine) {
    final n = _chapter(p.chapter).pages.indexOf(p) + 1;
    final style = Txt.reading.copyWith(
      fontSize: 9,
      height: 1.3,
      letterSpacing: 0.8,
      fontWeight: FontWeight.w600,
      color: widget.look.palette.fg2,
    );
    final (kicker, name) = chapterHead(p.chapter, widget.titleOf(p.chapter));
    final page = Text('PAGE $n', style: style, textScaler: TextScaler.noScaling);
    Widget label(String t, TextAlign align) => Expanded(
      child: Text(
        t.toUpperCase(),
        style: style,
        textAlign: align,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textScaler: TextScaler.noScaling,
      ),
    );
    return [
      Positioned(
        // Clear of the close button and the word count on the outer sides.
        left: spine == Spine.right ? 72 : 64,
        right: spine == Spine.right ? 64 : 112,
        top: 30,
        child: Row(
          children: spine == Spine.right
              ? [label(widget.book, TextAlign.start), const SizedBox(width: 16), page]
              : [page, const SizedBox(width: 16), label(kicker ?? name, TextAlign.end)],
        ),
      ),
      if (widget.numbers)
        Positioned(
          left: 0,
          right: 0,
          bottom: 28,
          child: Text(
            '– $n –',
            key: Key('page-number-${spine.name}'),
            textAlign: TextAlign.center,
            style: style.copyWith(fontSize: 11),
            textScaler: TextScaler.noScaling,
          ),
        ),
    ];
  }

  Widget _pageView(_Page p) {
    final spec = widget.spec;
    final pal = Palette.of(context);
    final first = p.slices.firstOrNull;
    final headingBlock = first != null && first.item.block == 0 && first.item.data.heading;
    return Stack(
      children: [
        Positioned.fill(
          child: ClipRect(
            clipper: const _PageClip(),
            child: OverflowBox(
              alignment: Alignment.topCenter,
              maxHeight: double.infinity,
              child: SizedBox(
                width: spec.size.width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (p.opening) ...[
                      const SizedBox(height: _openingTop),
                      if (chapterHead(p.chapter, widget.titleOf(p.chapter)) case (final kicker, final name)) ...[
                        if (kicker != null) ...[
                          Text(kicker.toUpperCase(), textAlign: TextAlign.center, style: spec.kicker),
                          const SizedBox(height: 9),
                        ],
                        if (!headingBlock) Text(name, textAlign: TextAlign.center, style: spec.heading),
                      ],
                    ],
                    for (final s in p.slices) ...[
                      if (p.opening && identical(s, first) && headingBlock)
                        widget.slice(s, TextAlign.center)
                      else if (s.item.data.image != null)
                        SizedBox(height: min(spec.size.height * 0.6, spec.size.width * 0.75), child: widget.slice(s, spec.align))
                      else
                        widget.slice(s, spec.align),
                      if (p.opening && identical(s, first) && headingBlock) ...[const SizedBox(height: 12), _rule(pal)],
                      SizedBox(height: s.item.data.heading ? 24 : spec.gap),
                    ],
                    if (p.opening && !headingBlock && p.slices.isEmpty) ...[const SizedBox(height: 12), _rule(pal)],
                    if (p.end) _endNote(pal, p.chapter),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _rule(Palette p) => Center(child: Container(width: 24, height: 2, color: p.accent));

  /// Figma 3.63: End of Chapter, Marked as read, and the next chapter's title.
  Widget _endNote(Palette p, int c) {
    final next = c + 1 < widget.total ? c + 1 : null;
    return Padding(
      padding: const EdgeInsets.only(top: 40),
      child: Column(
        key: Key('pages-end-$c'),
        children: [
          Container(width: 40, height: 2, color: p.sep),
          const SizedBox(height: 14),
          Text('End of Chapter ${c + 1}', style: Txt.footnote.copyWith(color: p.fg2)),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BtIcon('tick', size: 14, color: p.accent),
              const SizedBox(width: 4),
              Text(l10n.markedAsRead, style: Txt.caption.copyWith(color: p.accent)),
            ],
          ),
          const SizedBox(height: 30),
          if (next == null)
            Text(l10n.youveReachedTheLastChapter, style: Txt.subhead.copyWith(color: p.fg2))
          else if (chapterHead(next, widget.titleOf(next)) case (final kicker, final name)) ...[
            Text(
              kicker == null ? 'NEXT' : 'NEXT · ${kicker.toUpperCase()}',
              style: Txt.label.copyWith(letterSpacing: 1.32, color: p.accent),
            ),
            const SizedBox(height: 6),
            Text(
              name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Txt.novelTitleS.copyWith(fontSize: 19, color: p.fg),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.turnThePageToKeepReading, style: Txt.footnote.copyWith(color: p.fg2)),
                const SizedBox(width: 4),
                BtIcon('chev-right', size: 13, color: p.fg2),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Figma 3.33 Tap Zones coach: shown the first time Pages mode opens.
class _TapZones extends StatelessWidget {
  const _TapZones({required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final white = Txt.footnote.copyWith(color: const Color(0xFFFFFFFF));
    Widget zone(String icon, String label) => Expanded(
      child: Container(
        margin: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0x99FFFFFF), width: 1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            BtIcon(icon, size: 22, color: const Color(0xFFFFFFFF)),
            const SizedBox(height: 6),
            Text(label, textAlign: TextAlign.center, style: white),
          ],
        ),
      ),
    );
    return GestureDetector(
      key: const Key('tap-zones'),
      behavior: HitTestBehavior.opaque,
      onTap: onDone,
      child: ColoredBox(
        color: const Color(0x8C2A2622),
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 120),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    zone('back', l10n.previousPage),
                    zone('list', l10n.showControls),
                    zone('chev-right', l10n.nextPage),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(l10n.swipeAlsoTurnsPages, style: white),
              const SizedBox(height: 12),
              PillButton(key: const Key('tap-zones-done'), label: 'Got It', onTap: onDone),
              const SizedBox(height: 60),
            ],
          ),
        ),
      ),
    );
  }
}
