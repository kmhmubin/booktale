import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/paper.dart';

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
// evicts far chapters when long sessions need it. Themes/fonts (1e), Listen, Auto-Scroll later.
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
    super.dispose();
  }

  Future<void> _init() async {
    final chapters = await bookChapters(bookId: widget.book.id);
    final pos = await readingPosition(bookId: widget.book.id);
    if (!mounted || chapters.isEmpty) return;
    _chapters = chapters;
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
  _Item? _itemAtTop() {
    final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final result = BoxHitTestResult();
    // Probe where the anchor sits (just below the top bar), so restoring puts the same block back there.
    box.hitTest(result, position: Offset(box.size.width / 2, MediaQuery.paddingOf(context).top + 68));
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData is _Item) return target.metaData as _Item;
    }
    return null;
  }

  void _save() {
    final t = _top;
    if (t == null) return;
    final inChapter = [..._before, ..._after].where((i) => i.chapter == t.chapter).length;
    saveReadingPosition(
      bookId: widget.book.id,
      chapterId: _chapters[t.chapter].id,
      paragraphIndex: t.block,
      charOffset: t.data.start,
      fraction: inChapter == 0 ? 0 : t.block / inChapter,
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

  Widget _block(_Item it, TextStyle body) {
    final b = it.data;
    final dir = _rtl.hasMatch(b.text.substring(0, min(60, b.text.length))) ? TextDirection.rtl : TextDirection.ltr;
    final heading = TextStyle(
      fontFamily: 'serif',
      fontSize: 24,
      height: 1.3,
      fontWeight: FontWeight.w600,
      color: Paper.fg,
    );
    final chapterStart = it.block == 0 && it.chapter > 0;
    return MetaData(
      metaData: it,
      behavior: HitTestBehavior.translucent,
      child: Padding(
        padding: EdgeInsets.only(top: chapterStart ? 56 : 0, bottom: b.heading ? 24 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Chapters without a heading line ("Part 2") still get a visible start.
            if (chapterStart && !b.heading)
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: Text(_chapters[it.chapter].title, style: heading),
              ),
            Text(b.text, textDirection: dir, style: b.heading ? heading : body),
          ],
        ),
      ),
    );
  }

  void _showContents() {
    final current = _top?.chapter ?? _first;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Paper.panel,
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Contents', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ),
            Expanded(
              child: ListView.builder(
                controller: ScrollController(initialScrollOffset: max(0, (current - 3) * 52.0)),
                itemExtent: 52,
                itemCount: _chapters.length,
                itemBuilder: (context, i) => ListTile(
                  title: Text(_chapters[i].title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  selected: i == current,
                  trailing: i == current ? const Icon(Icons.bookmark, size: 18) : null,
                  onTap: () {
                    Navigator.of(context).pop();
                    _open(i, 0);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const body = TextStyle(fontFamily: 'serif', fontSize: 19, height: 1.6, color: Paper.fg);
    final width = MediaQuery.sizeOf(context).width;
    final side = max(20.0, (width - 680) / 2); // readable column on tablets
    final insets = MediaQuery.paddingOf(context);
    final current = _top?.chapter ?? _first;

    return Scaffold(
      backgroundColor: Paper.bg,
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : Stack(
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
                                return _block(_before[i], body);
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
                                return _block(_after[i], body);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                _Chrome(
                  visible: _chrome,
                  top: true,
                  child: Row(
                    children: [
                      IconButton(
                        key: const Key('reader-close'),
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.book.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              '${_chapters[current].title} · ${current + 1} of ${_chapters.length}',
                              key: const Key('reader-chapter'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: Paper.fg2),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                ),
                _Chrome(
                  visible: _chrome,
                  top: false,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Previous Chapter',
                        onPressed: current > 0 ? () => _open(current - 1, 0) : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      TextButton(
                        key: const Key('reader-contents'),
                        onPressed: _showContents,
                        child: const Text('Contents'),
                      ),
                      IconButton(
                        tooltip: 'Next Chapter',
                        onPressed: current < _chapters.length - 1 ? () => _open(current + 1, 0) : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

/// Top bar or bottom pill that fades away while reading.
class _Chrome extends StatelessWidget {
  const _Chrome({required this.visible, required this.top, required this.child});

  final bool visible;
  final bool top;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bar = DecoratedBox(
      decoration: BoxDecoration(
        color: Paper.panel.withValues(alpha: 0.94),
        borderRadius: top ? null : BorderRadius.circular(28),
        border: top ? const Border(bottom: BorderSide(color: Paper.sep)) : Border.all(color: Paper.sep),
      ),
      child: SafeArea(
        bottom: false,
        top: top,
        child: Padding(padding: const EdgeInsets.all(4), child: child),
      ),
    );
    return Positioned(
      top: top ? 0 : null,
      left: 0,
      right: 0,
      bottom: top ? null : MediaQuery.paddingOf(context).bottom + 16,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: top ? bar : Center(child: bar),
        ),
      ),
    );
  }
}
