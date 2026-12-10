import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import 'appearance.dart';

/// A block in the reader list, tagged with where it came from.
class _Item {
  const _Item(this.chapter, this.block, this.data);

  /// Position in the book's chapter list (not the chapter id).
  final int chapter;
  final int block;
  final Block data;
}

final _rtl = RegExp(r'[֐-ࣿיִ-﷿ﹰ-﻿]');

/// Continuous-scroll reader across chapters (Figma reader "F5", text only).
///
/// The list is anchored at a block (centre sliver): blocks before it grow upwards, so
/// opening at a saved position or a chapter never lays out the text in between, and
/// loading the previous chapter never moves what is on screen (spec §9.2, Phase 0.5 finding 4).
// ponytail: loaded chapters stay in memory for the session (~10 KB each); StreamWindowPlanner
// evicts far chapters when long sessions need it. The pill's Listen and Auto-Scroll buttons and the
// More menu's other rows (Figma 3.3, 3.5) are left out until those features exist.
class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, required this.book});

  final BookItem book;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  List<ChapterItem> _chapters = const [];

  /// Items above the anchor, nearest first.
  final _before = <_Item>[];

  /// The anchor and everything after it.
  final _after = <_Item>[];
  int _first = 0, _last = 0; // loaded chapter range
  int _gen = 0; // bumped on every jump; stale loads are dropped
  int _anchorGen = 0; // key of the anchor sliver; changes only when a jump's blocks arrive
  bool _loadingPrev = false, _loadingNext = false, _ready = false;
  bool _chrome = true;
  _Item? _top;
  ValueNotifier<ReaderSettings>? _settings;
  List<BookmarkItem> _marks = const [];
  final _listKey = GlobalKey();

  static const _prefetch = 8; // load the next chapter when this many blocks are left

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _save();
    _settings?.dispose();
    resetBrightness();
    super.dispose();
  }

  Future<void> _init() async {
    final chapters = await bookChapters(bookId: widget.book.id);
    final pos = await readingPosition(bookId: widget.book.id);
    final settings = await readerSettings();
    if (!mounted || chapters.isEmpty) return;
    _chapters = chapters;
    _settings = ValueNotifier(settings)..addListener(() => setState(() {}));
    _loadMarks();
    final c = pos == null ? 0 : max(0, chapters.indexWhere((ch) => ch.id == pos.chapterId));
    await _open(c, pos?.paragraphIndex ?? 0);
  }

  List<_Item> _items(int c, List<Block> blocks) => [for (var i = 0; i < blocks.length; i++) _Item(c, i, blocks[i])];

  /// Jump: rebuild the list anchored at block [block] of chapter [c].
  Future<void> _open(int c, int block) async {
    final gen = ++_gen;
    final items = _items(c, await chapterBlocks(chapterId: _chapters[c].id));
    if (gen != _gen || !mounted) return;
    final at = min(max(block, 0), max(0, items.length - 1));
    setState(() {
      _before
        ..clear()
        ..addAll(items.take(at).toList().reversed);
      _after
        ..clear()
        ..addAll(items.skip(at));
      _first = _last = c;
      _loadingPrev = _loadingNext = false;
      _top = _after.firstOrNull;
      _ready = true;
      _anchorGen = gen;
    });
    _save();
    _wantNext();
    _wantPrev();
  }

  void _wantNext() {
    if (_loadingNext || _last >= _chapters.length - 1) return;
    _loadingNext = true;
    final gen = _gen;
    Future(() async {
      final c = _last + 1;
      final items = _items(c, await chapterBlocks(chapterId: _chapters[c].id));
      if (gen != _gen || !mounted) return;
      setState(() {
        _after.addAll(items);
        _last = c;
        _loadingNext = false;
      });
      if (items.length < _prefetch) _wantNext();
    });
  }

  void _wantPrev() {
    if (_loadingPrev || _first <= 0) return;
    _loadingPrev = true;
    final gen = _gen;
    Future(() async {
      final c = _first - 1;
      final items = _items(c, await chapterBlocks(chapterId: _chapters[c].id));
      if (gen != _gen || !mounted) return;
      setState(() {
        _before.addAll(items.reversed);
        _first = c;
        _loadingPrev = false;
      });
      if (items.length < _prefetch) _wantPrev();
    });
  }

  /// The block at the top of the screen, found by hit-testing the list.
  // Probe where the anchor sits (just below the top bar), so restoring puts the same block back there.
  _Item? _itemAtTop() => _itemAt(MediaQuery.paddingOf(context).top + 68);

  /// The last block above the bottom pill.
  _Item? _itemAtBottom() {
    final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
    return box == null || !box.hasSize ? null : _itemAt(box.size.height - MediaQuery.paddingOf(context).bottom - 100);
  }

  _Item? _itemAt(double dy) {
    final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final result = BoxHitTestResult();
    box.hitTest(result, position: Offset(box.size.width / 2, dy));
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData is _Item) return target.metaData as _Item;
    }
    return null;
  }

  /// How far into the current chapter the top block is, 0–1.
  double get _fraction {
    final t = _top;
    if (t == null) return 0;
    final inChapter = [..._before, ..._after].where((i) => i.chapter == t.chapter).length;
    return inChapter == 0 ? 0 : t.block / inChapter;
  }

  void _save() {
    final t = _top;
    if (t == null) return;
    saveReadingPosition(
      bookId: widget.book.id,
      chapterId: _chapters[t.chapter].id,
      paragraphIndex: t.block,
      charOffset: t.data.start,
      fraction: _fraction,
    );
  }

  bool _onScroll(ScrollNotification n) {
    if (n is ScrollUpdateNotification && n.dragDetails != null && _chrome) {
      setState(() => _chrome = false);
    } else if (n is ScrollEndNotification) {
      // After the frame: Scrollable still ignores pointers (and hit tests) while the scroll settles.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final top = mounted ? _itemAtTop() : null;
        if (top != null && (top.chapter != _top?.chapter || top.block != _top?.block)) {
          setState(() => _top = top);
          _save();
        }
      });
    }
    return false;
  }

  Widget _block(_Item it, TextStyle body, TextStyle heading, TextAlign align) {
    final b = it.data;
    final dir = _rtl.hasMatch(b.text.substring(0, min(60, b.text.length))) ? TextDirection.rtl : TextDirection.ltr;
    final chapterStart = it.block == 0 && it.chapter > 0;
    return MetaData(
      metaData: it,
      behavior: HitTestBehavior.translucent,
      child: Padding(
        padding: EdgeInsets.only(top: chapterStart ? 56 : 0, bottom: b.heading ? 22 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Chapters without a heading line ("Part 2") still get a visible start.
            if (chapterStart && !b.heading)
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: Text(_chapters[it.chapter].title, style: heading),
              ),
            Text(
              b.text,
              textDirection: dir,
              textAlign: b.heading ? TextAlign.start : align,
              style: b.heading ? heading : body,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _loadMarks() async {
    final marks = await bookBookmarks(bookId: widget.book.id);
    if (mounted) setState(() => _marks = marks);
  }

  /// The bookmark on the page on screen: one in the current chapter between the top and bottom blocks.
  BookmarkItem? _pageMark() {
    final top = _top;
    if (top == null) return null;
    final bottom = _itemAtBottom();
    final chapterId = _chapters[top.chapter].id;
    final last = bottom != null && bottom.chapter == top.chapter ? bottom.block : 1 << 30;
    return _marks
        .where((m) => m.chapterId == chapterId && m.paragraphIndex >= top.block && m.paragraphIndex <= last)
        .firstOrNull;
  }

  /// More › Bookmark Page (Figma 3.6) / Remove Bookmark (3.7), with Undo.
  Future<void> _toggleMark(BookmarkItem? mark) async {
    final t = _top;
    if (t == null) return;
    if (mark == null) {
      final id = await addBookmark(
        bookId: widget.book.id,
        chapterId: _chapters[t.chapter].id,
        paragraphIndex: t.block,
        charOffset: t.data.start,
        text: t.data.text,
      );
      await _loadMarks();
      if (!mounted) return;
      Toast.show(
        context,
        'Page bookmarked',
        icon: 'bookmark',
        undo: () async {
          await deleteBookmark(id: id);
          _loadMarks();
        },
      );
    } else {
      await deleteBookmark(id: mark.id);
      await _loadMarks();
      if (!mounted) return;
      Toast.show(
        context,
        'Bookmark removed',
        icon: 'bookmark',
        undo: () async {
          await restoreBookmark(id: mark.id);
          _loadMarks();
        },
      );
    }
  }

  /// Contents (Figma 3.15, 3.16): Chapters (numbered, current tinted) and Bookmarks (newest first,
  /// swipe left to delete).
  // ponytail: the Notes segment and chapter search come with highlights and notes.
  /// [context] must be under the reader's PaletteScope, so dark themes get a dark sheet.
  void _showContents(BuildContext context) {
    final current = _top?.chapter ?? _first;
    final pct = (_fraction * 100).round();
    final p = Palette.of(context);
    var tab = 0;
    showBtSheet<void>(
      context,
      title: 'Contents',
      builder: (context, setSheet) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Tabs(labels: const ['Chapters', 'Bookmarks'], index: tab, onChanged: (i) => setSheet(() => tab = i)),
            const SizedBox(height: 14),
            Expanded(
              child: tab == 1
                  ? _bookmarkList(context, setSheet)
                  : ListView.builder(
                      controller: ScrollController(initialScrollOffset: max(0, (current - 3) * 51.0)),
                      itemExtent: 51,
                      itemCount: _chapters.length,
                      itemBuilder: (context, i) {
                        final on = i == current;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            Navigator.of(context).pop();
                            _open(i, 0);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: on
                                ? BoxDecoration(
                                    color: p.accent.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(14),
                                  )
                                : null,
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 40,
                                  child: Text('${i + 1}', style: Txt.footnote.copyWith(color: on ? p.accent : p.fg2)),
                                ),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _chapters[i].title,
                                        style: Txt.body.copyWith(color: p.fg),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (on) Text('$pct%', style: Txt.caption.copyWith(color: p.accent)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bookmarkList(BuildContext context, StateSetter setSheet) {
    final p = Palette.of(context);
    final hint = Text(
      'Choose Bookmark Page in the More menu to add one. Swipe left on a bookmark to delete it.',
      style: Txt.caption.copyWith(color: p.fg2),
    );
    final marks = [
      for (final m in _marks)
        if (_chapters.indexWhere((c) => c.id == m.chapterId) case final c when c >= 0) (m, c),
    ];
    return ListView(
      key: const Key('bookmark-list'),
      children: [
        for (final (m, c) in marks) ...[
          Dismissible(
            key: ValueKey(m.id),
            direction: DismissDirection.endToStart,
            background: Container(
              color: Paper.danger,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BtIcon('delete', size: 18, color: Color(0xFFFFFFFF)),
                  const SizedBox(height: 4),
                  Text('Delete', style: Txt.caption.copyWith(color: const Color(0xFFFFFFFF))),
                ],
              ),
            ),
            onDismissed: (_) async {
              setSheet(() => _marks = [..._marks]..removeWhere((x) => x.id == m.id));
              await deleteBookmark(id: m.id);
              _loadMarks();
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Navigator.of(context).pop();
                _open(c, m.paragraphIndex);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: BtIcon('bookmark', size: 18, color: p.accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Chapter ${c + 1}', style: Txt.subhead.copyWith(color: p.fg)),
                          const SizedBox(height: 3),
                          Text(
                            m.excerpt,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Txt.reading.copyWith(fontSize: 16, height: 24 / 16, color: p.fg2),
                          ),
                          const SizedBox(height: 3),
                          Text(_when(m.createdAt), style: Txt.caption.copyWith(color: p.fg2)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Container(height: 1, margin: const EdgeInsets.only(left: 34), color: p.sep),
        ],
        const SizedBox(height: 14),
        hint,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings?.value;
    if (!_ready || settings == null) {
      return const Scaffold(
        backgroundColor: Paper.bg,
        body: Center(child: CircularProgressIndicator(color: Paper.accent)),
      );
    }
    final look = ReaderLook.of(settings, MediaQuery.platformBrightnessOf(context));
    final p = look.palette;
    final text = readerText(settings, look);
    final width = MediaQuery.sizeOf(context).width;
    final side = max(text.side, (width - 600) / 2); // readable column on tablets (Figma T3: 600)
    final insets = MediaQuery.paddingOf(context);
    final current = _top?.chapter ?? _first;
    Widget block(_Item it) => _block(it, text.body, text.heading, text.align);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Not the .light/.dark presets: they paint the navigation bar black.
      value: SystemUiOverlayStyle(
        statusBarColor: const Color(0x00000000),
        statusBarIconBrightness: look.dark ? Brightness.light : Brightness.dark,
        systemNavigationBarColor: const Color(0x00000000),
        systemNavigationBarIconBrightness: look.dark ? Brightness.light : Brightness.dark,
        systemNavigationBarContrastEnforced: false,
      ),
      child: PaletteScope(
        palette: p,
        child: Scaffold(
          backgroundColor: look.bg,
          body: Stack(
            children: [
              GestureDetector(
                onTap: () => setState(() => _chrome = !_chrome),
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: LayoutBuilder(
                    builder: (context, box) => CustomScrollView(
                      key: _listKey,
                      center: ValueKey(_anchorGen),
                      // The anchor block starts just below the top bar; blocks before it fill upwards with no gap.
                      anchor: ((insets.top + 64) / box.maxHeight).clamp(0.0, 0.5),
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.symmetric(horizontal: side),
                          sliver: SliverList.builder(
                            itemCount: _before.length,
                            itemBuilder: (context, i) {
                              if (i >= _before.length - _prefetch) _wantPrev();
                              return block(_before[i]);
                            },
                          ),
                        ),
                        SliverPadding(
                          key: ValueKey(_anchorGen),
                          padding: EdgeInsets.fromLTRB(side, 0, side, insets.bottom + 96),
                          sliver: SliverList.builder(
                            itemCount: _after.length,
                            itemBuilder: (context, i) {
                              if (i >= _after.length - _prefetch) _wantNext();
                              return block(_after[i]);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Scroll edges: text fades under the controls (Figma 3.3).
              _Edge(top: true, color: look.bg),
              _Edge(top: false, color: look.bg),
              _Chrome(
                visible: _chrome,
                top: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                  child: Row(
                    children: [
                      GlassButton(
                        key: const Key('reader-close'),
                        icon: 'close',
                        iconSize: 22,
                        label: 'Close',
                        onTap: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Chapter ${current + 1} of ${_chapters.length}',
                              key: const Key('reader-chapter'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Txt.caption.copyWith(color: p.fg2),
                            ),
                            Text(
                              _chapters[current].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Txt.subhead.copyWith(color: p.fg),
                            ),
                          ],
                        ),
                      ),
                      _ProgressRing(fraction: _fraction),
                    ],
                  ),
                ),
              ),
              _Chrome(
                visible: _chrome,
                top: false,
                child: Glass(
                  radius: 26,
                  color: p.raised,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PillButton(
                          icon: 'back',
                          size: 18,
                          label: 'Previous Chapter',
                          onTap: current > 0 ? () => _open(current - 1, 0) : null,
                        ),
                        const _Divider(),
                        Builder(
                          builder: (context) => _PillButton(
                            key: const Key('reader-contents'),
                            icon: 'list',
                            label: 'Contents',
                            onTap: () => _showContents(context),
                          ),
                        ),
                        Builder(
                          builder: (context) => _PillButton(
                            key: const Key('reader-more'),
                            icon: 'more',
                            label: 'More',
                            onTap: () => _more(context),
                          ),
                        ),
                        const _Divider(),
                        _PillButton(
                          icon: 'chev-right',
                          size: 18,
                          label: 'Next Chapter',
                          onTap: current < _chapters.length - 1 ? () => _open(current + 1, 0) : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// More menu (Figma 3.5), above the pill.
  Future<void> _more(BuildContext anchor) async {
    final mark = _pageMark();
    final pick = await showPopover<String>(
      anchor,
      anchor: rectOf(anchor),
      width: 218,
      above: true,
      items: (context) => [
        MenuRow(
          key: const Key('menu-bookmark'),
          label: mark == null ? 'Bookmark Page' : 'Remove Bookmark',
          trailing: BtIcon('bookmark', color: mark == null ? null : Palette.of(context).accent),
          onTap: () => Navigator.of(context).pop('bookmark'),
        ),
        const MenuGap(),
        MenuRow(
          key: const Key('menu-themes'),
          label: 'Themes & Text',
          icon: 'text-font',
          onTap: () => Navigator.of(context).pop('themes'),
        ),
      ],
    );
    if (pick == 'bookmark') return _toggleMark(mark);
    if (pick != 'themes' || !mounted) return;
    setState(() => _chrome = false); // Figma 3.22: the sheet replaces the controls
    await showAppearanceSheet(context, _settings!);
    if (mounted) setState(() => _chrome = true);
  }
}

/// Top controls or bottom pill; fades away while reading.
class _Chrome extends StatelessWidget {
  const _Chrome({required this.visible, required this.top, required this.child});

  final bool visible;
  final bool top;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Positioned(
      top: top ? pad.top : null,
      left: 0,
      right: 0,
      bottom: top ? null : pad.bottom + 28,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: top ? child : Center(child: child),
        ),
      ),
    );
  }
}

class _Edge extends StatelessWidget {
  const _Edge({required this.top, required this.color});

  final bool top;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Positioned(
      left: 0,
      right: 0,
      top: top ? 0 : null,
      bottom: top ? null : 0,
      height: top ? pad.top + 90 : pad.bottom + 120,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: top ? Alignment.topCenter : Alignment.bottomCenter,
              end: top ? Alignment.bottomCenter : Alignment.topCenter,
              colors: [color, color, color.withValues(alpha: 0)],
              stops: const [0, 0.55, 1],
            ),
          ),
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({super.key, required this.icon, required this.label, required this.onTap, this.size = 20});

  final String icon, label;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: BtIcon(icon, size: size, color: onTap == null ? Palette.of(context).sep : null),
        ),
      ),
    ),
  );
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Container(width: 1, height: 20, color: Palette.of(context).sep);
}

/// Figma "Reading progress": glass circle with an accent ring and the chapter percentage.
class _ProgressRing extends StatelessWidget {
  const _ProgressRing({required this.fraction});

  final double fraction;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Glass(
      radius: 22,
      color: p.raised,
      child: SizedBox.square(
        dimension: 44,
        child: CustomPaint(
          painter: _Ring(fraction, p.sep, p.accent),
          child: Center(
            child: Text('${(fraction * 100).round()}%', style: Txt.label.copyWith(fontSize: 10, color: p.fg)),
          ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.fraction, this.track, this.fill);

  final double fraction;
  final Color track, fill;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: 17);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * pi, false, p..color = track);
    if (fraction > 0) canvas.drawArc(rect, -pi / 2, 2 * pi * fraction, false, p..color = fill);
  }

  @override
  bool shouldRepaint(_Ring old) => old.fraction != fraction || old.track != track || old.fill != fill;
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Today", "Yesterday", "3 days ago", "Oct 2", "Oct 2, 2025" (Figma 3.16).
String _when(int unixSeconds, [DateTime? now]) {
  final t = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
  final n = now ?? DateTime.now();
  final days = DateTime(n.year, n.month, n.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return '$days days ago';
  return '${_months[t.month - 1]} ${t.day}${t.year == n.year ? '' : ', ${t.year}'}';
}

/// Contents segmented control (Figma 3.16): full-width pill track, raised white segment.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.labels, required this.index, required this.onChanged});

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == index,
                child: GestureDetector(
                  key: Key('tab-${labels[i].toLowerCase()}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    alignment: Alignment.center,
                    decoration: i == index
                        ? BoxDecoration(
                            color: p.segmentOn,
                            borderRadius: BorderRadius.circular(15),
                            boxShadow: const [BoxShadow(color: Color(0x1F000000), offset: Offset(0, 2), blurRadius: 6)],
                          )
                        : null,
                    child: Text(labels[i], style: Txt.footnote.copyWith(color: i == index ? p.fg : p.fg2)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
