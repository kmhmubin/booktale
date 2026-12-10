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
  const _Item(this.chapter, this.block, this.data, {this.last = false});

  /// Position in the book's chapter list (not the chapter id).
  final int chapter;
  final int block;
  final Block data;

  /// Last block of its chapter: the gap before the next chapter goes after it.
  final bool last;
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
  bool _chrome = false; // opens immersive (Figma 3.1); a tap shows the controls (3.3)
  EdgeInsets _bars = EdgeInsets.zero; // largest system bar insets seen, so text never moves as bars hide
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
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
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
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await _open(c, pos?.paragraphIndex ?? 0);
    // Figma 3.2: say where reading resumed, with a way back to the chapter start.
    if (mounted && pos != null && pos.paragraphIndex > 0) {
      Toast.show(
        context,
        'Resumed at ${(pos.fraction * 100).round()}%',
        icon: 'history',
        action: 'Start of Chapter',
        undo: () => _open(c, 0),
        bottom: 28,
      );
    }
  }

  /// Show or hide the controls; the system bars go with them (Figma 3.1 has none).
  void _setChrome(bool on) {
    if (on == _chrome) return;
    setState(() => _chrome = on);
    SystemChrome.setEnabledSystemUIMode(on ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky);
  }

  List<_Item> _items(int c, List<Block> blocks) => [
    for (var i = 0; i < blocks.length; i++) _Item(c, i, blocks[i], last: i == blocks.length - 1),
  ];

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
  _Item? _itemAtTop() => _itemAt(_anchorY + 4);

  /// Where a chapter's first line (the kicker) sits from the top of the screen (Figma 3.1).
  static const _anchorY = 72.0;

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
      _setChrome(false);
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

  /// One block. A chapter's first block carries its opening (Figma 3.1): accent "CHAPTER n" kicker,
  /// then the title (the chapter's own heading line when it has one).
  Widget _block(_Item it, TextStyle body, TextStyle heading, TextStyle kicker, TextAlign align) {
    final b = it.data;
    final dir = _rtl.hasMatch(b.text.substring(0, min(60, b.text.length))) ? TextDirection.rtl : TextDirection.ltr;
    final start = it.block == 0;
    final text = Text(
      b.text,
      textDirection: dir,
      textAlign: b.heading ? TextAlign.start : align,
      style: b.heading ? heading : body,
    );
    return MetaData(
      metaData: it,
      behavior: HitTestBehavior.translucent,
      child: Padding(
        padding: EdgeInsets.only(bottom: (b.heading ? 24 : 16) + (it.last ? 56 : 0)),
        child: !start
            ? text
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('CHAPTER ${it.chapter + 1}', style: kicker),
                  const SizedBox(height: 9),
                  if (b.heading)
                    text
                  else ...[
                    Text(_chapters[it.chapter].title, style: heading),
                    const SizedBox(height: 24),
                    text,
                  ],
                ],
              ),
      ),
    );
  }

  /// Figma "9 min left in chapter": words after the top block at 230 words a minute.
  int get _minutesLeft {
    final t = _top;
    if (t == null) return 0;
    var words = 0;
    for (final i in [..._before, ..._after]) {
      if (i.chapter == t.chapter && i.block >= t.block) words += _words.allMatches(i.data.text).length;
    }
    return max(1, (words / 230).ceil());
  }

  static final _words = RegExp(r'\S+');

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
    final vp = MediaQuery.viewPaddingOf(context);
    final insets = _bars = EdgeInsets.only(top: max(_bars.top, vp.top), bottom: max(_bars.bottom, vp.bottom));
    final current = _top?.chapter ?? _first;
    final kicker = Txt.label.copyWith(letterSpacing: 1.32, color: p.accent);
    Widget block(_Item it) => _block(it, text.body, text.heading, kicker, text.align);
    final capsule = !_chrome && (_top?.block ?? 0) > 0; // Figma 3.60: the chapter opening is off screen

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
                onTap: () {
                  Toast.hide();
                  _setChrome(!_chrome);
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: LayoutBuilder(
                    builder: (context, box) => CustomScrollView(
                      key: _listKey,
                      center: ValueKey(_anchorGen),
                      // The anchor block starts at the Figma text top; blocks before it fill upwards with no gap.
                      anchor: (_anchorY / box.maxHeight).clamp(0.0, 0.5),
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
              // Scroll edges: text fades under the controls and the chapter capsule (Figma 3.3, 3.60).
              _Edge(top: true, color: look.bg, visible: _chrome || capsule),
              _Edge(top: false, color: look.bg, visible: true),
              Positioned(
                top: 56,
                left: 24,
                right: 24,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: capsule ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Center(
                      child: _ChapterCapsule(number: current + 1, title: _chapters[current].title),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 17,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _chrome ? 0 : 1,
                    duration: const Duration(milliseconds: 200),
                    child: Text(
                      '$_minutesLeft min left in chapter',
                      key: const Key('reader-time-left'),
                      textAlign: TextAlign.center,
                      style: Txt.caption.copyWith(color: p.fg2),
                    ),
                  ),
                ),
              ),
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
                              'Chapter ${current + 1}',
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
    _setChrome(false); // Figma 3.22: the sheet replaces the controls
    await showAppearanceSheet(context, _settings!);
    if (mounted) _setChrome(true);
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
  const _Edge({required this.top, required this.color, required this.visible});

  final bool top, visible;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      top: top ? 0 : null,
      bottom: top ? null : 0,
      height: top ? 140 : 150,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                end: top ? Alignment.bottomCenter : Alignment.topCenter,
                colors: [color, color, color.withValues(alpha: 0)],
                stops: [0, top ? 0.8 : 0.55, 1],
              ),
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

/// Figma "Chapter capsule" (3.60): glass pill with the chapter number in accent and its title.
class _ChapterCapsule extends StatelessWidget {
  const _ChapterCapsule({required this.number, required this.title});

  final int number;
  final String title;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final style = Txt.footnote.copyWith(height: 16 / 13);
    return Glass(
      radius: 22,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Chapter $number',
              style: style.copyWith(
                color: p.accent,
                fontWeight: FontWeight.w600,
                fontVariations: const [FontVariation.weight(600)],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.copyWith(color: p.fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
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
