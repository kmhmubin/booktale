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
});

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

final _numbered = RegExp(r'^\s*(?:chapter|chap\.?|ch\.?)\s*(\d+)\b\s*[:.\-–—·|]?\s*(.*)$', caseSensitive: false, dotAll: true);

List<_Page> _paginate(int chapter, List<_Item> items, (String?, String) heads, _PageSpec spec, {required bool last}) {
  final (kicker, title) = heads;
  final w = spec.size.width, h = spec.size.height - _slack;
  final pages = <_Page>[];
  var page = _Page(chapter, opening: true);
  var used = _openingTop + (kicker == null ? 0 : _measure(kicker.toUpperCase(), spec.kicker, w, spec) + 9) + 12;
  void next() {
    pages.add(page);
    page = _Page(chapter);
    used = 0;
  }

  final head = items.firstOrNull;
  if (head == null || !head.data.heading) {
    used += _measure(title, spec.heading, w, spec, center: true) + 40;
  }
  for (final it in items) {
    final b = it.data;
    final gap = b.heading ? 24.0 : 16.0;
    if (b.image != null) {
      final ih = min(h * 0.6, w * 0.75);
      if (used + ih > h && page.slices.isNotEmpty) next();
      page.slices.add(_Slice(it, 0, 0));
      used += ih + gap;
      continue;
    }
    final style = b.heading ? spec.heading : spec.body;
    final opening = identical(it, head) && b.heading;
    var start = 0;
    while (start < b.text.length) {
      final tp = TextPainter(
        text: TextSpan(text: b.text.substring(start), style: style),
        textDirection: TextDirection.ltr,
        textAlign: opening ? TextAlign.center : spec.align,
        textScaler: spec.scaler,
      )..layout(maxWidth: w);
      if (used + tp.height <= h) {
        page.slices.add(_Slice(it, start, b.text.length));
        used += tp.height + gap;
        tp.dispose();
        break;
      }
      // Lines that still fit on this page.
      var y = 0.0;
      for (final l in tp.computeLineMetrics()) {
        if (used + y + l.height > h) break;
        y += l.height;
      }
      if (y == 0) {
        tp.dispose();
        if (page.slices.isEmpty && used == 0) {
          page.slices.add(_Slice(it, start, b.text.length)); // one line taller than a page: give it the page
          break;
        }
        next();
        continue;
      }
      final cut = start + tp.getPositionForOffset(Offset(0, y + 1)).offset;
      tp.dispose();
      if (cut <= start) {
        next();
        continue;
      }
      page.slices.add(_Slice(it, start, cut));
      start = cut;
      next();
    }
  }
  if (used + _endHeight > h && page.slices.isNotEmpty) next();
  page.end = true;
  pages.add(page);
  return pages;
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
    required this.bg,
    required this.start,
    required this.slice,
    required this.onPage,
    required this.onTap,
    required this.onEdge,
  });

  /// Every loaded block, in reading order.
  final List<_Item> items;
  final String Function(int chapter) titleOf;
  final int total;
  final _PageSpec spec;
  final String turn;
  final Color bg;

  /// Open at the page holding this (chapter, block).
  final (int, int) start;
  final Widget Function(_Slice s, TextAlign align) slice;
  final void Function(_Item top, int page, int pages) onPage;

  /// A tap in the middle third, or anywhere while something is selected.
  final VoidCallback onTap;

  /// Turned past the loaded chapters: -1 before the first, 1 after the last.
  final ValueChanged<int> onEdge;

  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> with SingleTickerProviderStateMixin {
  final _cache = <int, List<_Page>>{};
  _PageSpec? _laidFor;
  late (int, int) _at; // (chapter, page in chapter)
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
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

  List<_Page> _chapter(int c) {
    if (_laidFor != widget.spec) {
      _cache.clear();
      _laidFor = widget.spec;
    }
    return _cache[c] ??= _paginate(
      c,
      [for (final i in widget.items) if (i.chapter == c) i],
      chapterHead(c, widget.titleOf(c)),
      widget.spec,
      last: c == widget.total - 1,
    );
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
  }

  _Page? get _page {
    if (!_loaded(_at.$1)) return null;
    final pages = _chapter(_at.$1);
    return pages[_at.$2.clamp(0, pages.length - 1)];
  }

  /// The page after (1) or before (-1) [at], or null at the edge of what is loaded.
  (int, int)? _step((int, int) at, int dir) {
    final (c, k) = at;
    final n = _chapter(c).length;
    if (k + dir >= 0 && k + dir < n) return (c, k + dir);
    final c2 = c + dir;
    if (c2 < 0 || c2 >= widget.total || !_loaded(c2)) return null;
    return (c2, dir > 0 ? 0 : _chapter(c2).length - 1);
  }

  void _goToBlock(int c, int block, [int char = 0]) {
    if (!mounted || !_loaded(c)) return;
    final pages = _chapter(c);
    var k = 0;
    for (var i = 0; i < pages.length; i++) {
      if (pages[i].slices.any((s) => s.item.block < block || (s.item.block == block && s.start <= char))) k = i;
    }
    setState(() => _at = (c, k));
    _report();
  }

  /// Bring the page with this block into view (Listen follows the voice; search jumps).
  void showBlock(int c, int block) {
    final p = _page;
    if (p != null && p.chapter == c && p.slices.any((s) => s.item.block == block)) return;
    _goToBlock(c, block);
  }

  void _report() {
    final p = _page;
    final top = p?.slices.firstOrNull?.item ??
        widget.items.where((i) => i.chapter == _at.$1).lastOrNull; // end page with no text
    if (p == null || top == null) return;
    widget.onPage(top, _at.$2, _chapter(_at.$1).length);
  }

  /// Reduce Motion: slide and curl become a cross-fade (E-ink's 'none' stays).
  String get _style => widget.turn != 'none' && MediaQuery.disableAnimationsOf(context) ? 'fade' : widget.turn;

  /// Animated turn (tap, volume key, end of a swipe).
  Future<void> turn(int dir, {double? y}) async {
    if (_a.isAnimating) return;
    if (_step(_at, dir) == null) return widget.onEdge(dir);
    _dir = dir;
    _restLift(y);
    await _a.forward(from: _a.value);
    _finish();
  }

  void _finish() {
    final to = _step(_at, _dir);
    setState(() {
      if (to != null) _at = to;
      _dir = 0;
      _a.value = 0;
    });
    HapticFeedback.selectionClick();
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
      await _a.animateBack(0, duration: const Duration(milliseconds: 150));
      widget.onEdge(_dir);
      return;
    }
    if (go) {
      await _a.forward();
      _finish();
    } else {
      await _a.animateBack(0, duration: const Duration(milliseconds: 200));
      setState(() => _dir = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    _a.duration = Duration(milliseconds: _style == 'curl' ? 560 : 320);
    final page = _page;
    if (page == null) return const SizedBox.expand();
    final other = _dir == 0 ? null : _step(_at, _dir);
    final otherPage = other == null ? null : _chapter(other.$1)[other.$2];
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
    final t = Curves.easeOut.transform(_a.value);
    Widget face(_Page p) => ColoredBox(color: widget.bg, child: _pageView(p));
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
        return PageCurl(
          top: face(_dir > 0 ? page : other),
          under: face(_dir > 0 ? other : page),
          progress: Curves.easeInOut.transform(_dir > 0 ? raw : 1 - raw),
          lift: _lift,
          fromTop: _fromTop,
          bg: widget.bg,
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

  Widget _pageView(_Page p) {
    final spec = widget.spec;
    final pal = Palette.of(context);
    final first = p.slices.firstOrNull;
    final headingBlock = first != null && first.item.block == 0 && first.item.data.heading;
    return Stack(
      children: [
        Positioned.fill(
          child: ClipRect(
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
                      SizedBox(height: s.item.data.heading ? 24 : 16),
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
