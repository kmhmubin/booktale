import 'dart:ui' show ImageFilter;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover, libraryChanged;
import '../reader/reader_page.dart';

/// Novel page for an online novel (Figma 2.1, 2.2 Not in Library, 2.3 Loading). Pops with whether the novel
/// is in the library, so the source grid can update its badge.
// ponytail: Notes / Similar tabs (2.16, 2.17), chapter tools (2.18–2.23), tracking and AI come later.
class NovelPage extends StatefulWidget {
  const NovelPage({super.key, required this.source, required this.url, required this.title, this.cover, this.book});

  final SourceInfo source;
  final String url;

  /// Shown while the page loads (from the grid cell).
  final String title;
  final String? cover;

  /// Opened from the Library: the saved novel shows at once (and offline) while the source refreshes it.
  final BookItem? book;

  @override
  State<NovelPage> createState() => _NovelPageState();
}

class _NovelPageState extends State<NovelPage> {
  NovelInfo? _info;
  BookItem? _book;
  List<ChapterItem> _chapters = const [];
  String? _error;
  late int? _bookId = widget.book?.id;
  late var _inLibrary = widget.book != null;
  var _more = false; // synopsis expanded (2.9)
  var _loadingMore = false; // later chapter pages
  var _newestFirst = false; // 2.18 Sort
  var _show = 'all'; // 2.18 Show: all, unread, downloaded
  String? _query; // chapter search; null while closed
  var _downloading = 0; // chapters left in a running download (2.23)
  Set<int>? _sel; // selected chapter ids in select mode (2.20); null when off

  @override
  void initState() {
    super.initState();
    _book = widget.book;
    if (_bookId != null) _refreshBook();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final info = await sourceNovel(sourceId: widget.source.id, url: widget.url);
      if (!mounted) return;
      _info = info;
      _bookId = info.bookId;
      _inLibrary = info.inLibrary;
      await _refreshBook();
      if (info.moreChapters) _loadRest(info.bookId, info.firstPage);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// The rest of a long chapter list, a page at a time, while the page is open (spec §9.1 progressive TOC).
  Future<void> _loadRest(int bookId, int from) async {
    setState(() => _loadingMore = true);
    try {
      for (var page = 2; mounted; page++) {
        final more = await sourceChapterPage(
          sourceId: widget.source.id,
          bookId: bookId,
          url: widget.url,
          page: page,
          from: from,
        );
        from += more.added;
        await _refreshBook();
        if (!more.hasNext) break;
      }
    } catch (_) {
      // ponytail: the list stays partial; the next visit tries again. Inline retry comes with 2.4.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _refreshBook() async {
    final id = _bookId!;
    final book = await bookItem(bookId: id);
    final chapters = await bookChapters(bookId: id);
    if (!mounted) return;
    setState(() {
      _book = book;
      _chapters = chapters;
    });
  }

  Future<void> _read([int? chapter]) async {
    final book = _book;
    if (book == null || _chapters.isEmpty) return;
    Toast.hide();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(book: book, startChapter: chapter),
      ),
    );
    await _refreshBook();
  }

  /// Chapter indexes the list shows: Show filter and search, in the chosen order (Figma 2.18).
  List<int> _visible() {
    final q = _query?.trim().toLowerCase() ?? '';
    final out = [
      for (var i = 0; i < _chapters.length; i++)
        if (switch (_show) {
              'unread' => !_chapters[i].isRead,
              'downloaded' => _chapters[i].downloaded,
              _ => true,
            } &&
            (q.isEmpty || _chapters[i].title.toLowerCase().contains(q)))
          i,
    ];
    return _newestFirst ? out.reversed.toList() : out;
  }

  /// Sort & Filter (Figma 2.18). ponytail: Select Chapters (2.20) and Bookmarked come with chapter bookmarks.
  Future<void> _filterMenu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 240,
      items: (context) {
        Widget label(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 2),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(t, style: Txt.caption),
          ),
        );
        Widget choice(String value, String text, bool on) => MenuRow(
          key: Key('chapters-$value'),
          label: text,
          leading: SizedBox(width: 18, child: on ? const BtIcon('tick', size: 18) : null),
          onTap: () => Navigator.of(context).pop(value),
        );
        return [
          MenuRow(
            key: const Key('chapters-select'),
            label: 'Select Chapters',
            icon: 'check-circle',
            onTap: () => Navigator.of(context).pop('select'),
          ),
          const MenuGap(),
          label('Sort'),
          choice('newest', 'Newest First', _newestFirst),
          choice('oldest', 'Oldest First', !_newestFirst),
          const MenuGap(),
          label('Show'),
          choice('all', 'All Chapters', _show == 'all'),
          choice('unread', 'Unread', _show == 'unread'),
          choice('downloaded', 'Downloaded', _show == 'downloaded'),
        ];
      },
    );
    if (v == null || !mounted) return;
    setState(() {
      if (v == 'select') {
        _sel = {};
        _query = null;
      } else if (v == 'newest' || v == 'oldest') {
        _newestFirst = v == 'newest';
      } else {
        _show = v;
      }
    });
  }

  /// ••• menu (Figma 2.19). ponytail: Edit Novel, Novel Settings, Export as EPUB and Share come later.
  Future<void> _moreMenu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 240,
      items: (context) => [
        MenuRow(
          key: const Key('novel-menu-download'),
          label: 'Download…',
          icon: 'download',
          onTap: () => Navigator.of(context).pop('download'),
        ),
        MenuRow(
          key: const Key('novel-menu-read'),
          label: 'Mark All as Read',
          icon: 'tick-double',
          onTap: () => Navigator.of(context).pop('read'),
        ),
      ],
    );
    if (!mounted) return;
    if (v == 'download') await _downloadSheet();
    if (v == 'read') await _mark(_chapters, true);
  }

  /// Mark as Read / Unread with Undo; only chapters whose state changes are touched, so Undo restores exactly.
  Future<void> _mark(Iterable<ChapterItem> chapters, bool read) async {
    final ids = Int64List.fromList([
      for (final c in chapters)
        if (c.isRead != read) c.id,
    ]);
    Future<void> set(bool to) async {
      await setChaptersRead(chapterIds: ids, read: to);
      libraryChanged.value++;
      await _refreshBook();
    }

    if (ids.isEmpty) return;
    await set(read);
    if (!mounted) return;
    Toast.show(
      context,
      read ? 'Marked as Read' : 'Marked as Unread',
      icon: read ? 'tick' : 'check-circle',
      undo: () => set(!read),
    );
  }

  /// Chapters before the latest of [chapters] (Mark Previous as Read).
  Iterable<ChapterItem> _before(Iterable<ChapterItem> chapters) {
    final last = chapters.map((c) => c.index).fold(0, (a, b) => a > b ? a : b);
    return _chapters.where((c) => c.index < last);
  }

  Future<void> _deleteDownloads(Iterable<ChapterItem> chapters) async {
    final ids = [
      for (final c in chapters)
        if (c.downloaded) c.id,
    ];
    if (ids.isEmpty) return;
    await deleteChapterDownloads(chapterIds: Int64List.fromList(ids));
    libraryChanged.value++;
    await _refreshBook();
    if (!mounted) return;
    Toast.show(context, ids.length == 1 ? 'Deleted Download' : 'Deleted ${ids.length} Downloads', icon: 'delete');
  }

  /// Touch and hold a chapter (Figma 2.21). ponytail: Share waits for chapter links to be worth sharing.
  Future<void> _chapterMenu(ChapterItem c, Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 260,
      dim: true,
      items: (context) => [
        if (c.downloaded)
          MenuRow(
            key: const Key('chapter-menu-delete'),
            label: 'Delete Download',
            icon: 'delete',
            onTap: () => Navigator.of(context).pop('delete'),
          ),
        MenuRow(
          key: const Key('chapter-menu-read'),
          label: c.isRead ? 'Mark as Unread' : 'Mark as Read',
          icon: c.isRead ? 'check-circle' : 'tick',
          onTap: () => Navigator.of(context).pop('read'),
        ),
        if (c.index > 0)
          MenuRow(
            key: const Key('chapter-menu-previous'),
            label: 'Mark Previous as Read',
            icon: 'tick-double',
            onTap: () => Navigator.of(context).pop('previous'),
          ),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'delete':
        await _deleteDownloads([c]);
      case 'read':
        await _mark([c], !c.isRead);
      case 'previous':
        await _mark(_before([c]), true);
    }
  }

  List<ChapterItem> get _selected => [
    for (final c in _chapters)
      if (_sel!.contains(c.id)) c,
  ];

  void _toggle(ChapterItem c) => setState(() => _sel!.contains(c.id) ? _sel!.remove(c.id) : _sel!.add(c.id));

  /// Select-mode bar actions (Figma 2.20); each ends select mode.
  Future<void> _act(String id) async {
    final chosen = _selected;
    setState(() => _sel = null);
    switch (id) {
      case 'download':
        _download(chosen.where((c) => !c.downloaded).toList());
      case 'read':
        await _mark(chosen, true);
      case 'unread':
        await _mark(chosen, false);
    }
  }

  /// Select-mode More (Figma 2.20b). ponytail: Bookmark comes with chapter bookmarks.
  Future<void> _selectMore(BuildContext button) async {
    final chosen = _selected;
    final v = await showPopover<String>(
      context,
      anchor: rectOf(button),
      above: true,
      width: 260,
      items: (context) => [
        MenuRow(
          key: const Key('select-menu-previous'),
          label: 'Mark Previous as Read',
          icon: 'tick-double',
          onTap: () => Navigator.of(context).pop('previous'),
        ),
        if (chosen.any((c) => c.downloaded))
          MenuRow(
            key: const Key('select-menu-delete'),
            label: 'Delete Download',
            icon: 'delete',
            onTap: () => Navigator.of(context).pop('delete'),
          ),
      ],
    );
    if (v == null || !mounted) return;
    setState(() => _sel = null);
    if (v == 'previous') await _mark(_before(chosen), true);
    if (v == 'delete') await _deleteDownloads(chosen);
  }

  /// Download sheet (Figma 2.23). ponytail: sizes, Custom Amount and Choose Chapters wait for a download manager.
  Future<void> _downloadSheet() async {
    final from = _book?.currentChapterIndex ?? 0;
    List<ChapterItem> missing(Iterable<ChapterItem> cs) => cs.where((c) => !c.downloaded).toList();
    final ahead = missing(_chapters.skip(from));
    final options = [
      ('Next 5 Chapters', ahead.take(5).toList()),
      ('Next 10 Chapters', ahead.take(10).toList()),
      ('All Unread', missing(_chapters.where((c) => !c.isRead))),
      ('All Chapters', missing(_chapters)),
    ];
    final title = _info?.title ?? widget.title;
    final pick = await showBtSheet<List<ChapterItem>>(
      context,
      title: 'Download',
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Text(title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 10),
          Group(
            children: [
              for (final (i, (label, chapters)) in options.indexed)
                MenuRow(
                  key: Key('download-$i'),
                  label: label,
                  color: chapters.isEmpty ? Paper.fg2 : null,
                  trailing: Text(
                    chapters.isEmpty
                        ? 'Downloaded'
                        : i < 2 && chapters.length == (i + 1) * 5
                        ? ''
                        : '${chapters.length} chapter${chapters.length == 1 ? '' : 's'}',
                    style: Txt.body.copyWith(color: Paper.fg2),
                  ),
                  onTap: chapters.isEmpty ? null : () => Navigator.of(context).pop(chapters),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text('Downloads keep going while Booktale is open.', style: Txt.footnote),
        ],
      ),
    );
    if (pick != null && mounted) _download(pick);
  }

  /// Fetch chapters one at a time; stops at the first failure (likely offline or blocked).
  Future<void> _download(List<ChapterItem> chapters) async {
    setState(() => _downloading += chapters.length);
    Toast.show(context, 'Downloading ${chapters.length} Chapters', icon: 'download');
    String? error;
    var done = 0;
    for (final c in chapters) {
      try {
        await downloadChapter(chapterId: c.id);
      } catch (e) {
        error = '$e';
        break;
      }
      done++;
      if (mounted) setState(() => _downloading--);
      if (mounted && (done % 5 == 0 || done == chapters.length)) await _refreshBook();
    }
    libraryChanged.value++;
    if (!mounted) return;
    setState(() => _downloading -= chapters.length - done);
    await _refreshBook();
    if (!mounted) return;
    Toast.show(
      context,
      error == null ? 'Downloaded $done Chapters' : 'Download stopped: couldn’t reach ${widget.source.name}',
      icon: error == null ? 'tick' : 'close',
    );
  }

  Future<void> _setInLibrary(bool on) async {
    final ids = Int64List.fromList([_bookId!]);
    on ? await restoreBooks(bookIds: ids) : await removeBooks(bookIds: ids);
    libraryChanged.value++;
    if (!mounted) return;
    setState(() => _inLibrary = on);
    Toast.show(
      context,
      on ? 'Added to Library' : 'Removed from Library',
      icon: on ? 'tick' : 'delete',
      undo: () => _setInLibrary(!on),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final info = _info;
    final cover = info?.cover ?? widget.cover;
    final reading = _book?.currentChapterIndex;
    final visible = _visible();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (did) return;
        _sel != null ? setState(() => _sel = null) : Navigator.of(context).pop(_inLibrary);
      },
      child: Scaffold(
        backgroundColor: Paper.bg,
        body: Stack(
          children: [
            if (cover != null) _Backdrop(url: cover),
            CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, pad.top + 66, 16, 0),
                  sliver: SliverList.list(
                    children: [
                      _Header(
                        title: info?.title ?? widget.title,
                        cover: cover,
                        author: info?.author ?? _book?.author,
                        status: info?.status,
                        source: widget.source.name,
                      ),
                      const SizedBox(height: 20),
                      if (_error != null && _book == null)
                        _Failed(error: _error!, onRetry: _load)
                      else if (info == null && _book == null)
                        const Padding(
                          padding: EdgeInsets.only(top: 40),
                          child: Center(child: CircularProgressIndicator(color: Paper.accent)),
                        )
                      else ...[
                        Row(
                          children: [
                            Expanded(
                              child: _Primary(
                                key: const Key('novel-read'),
                                label: reading == null ? 'Start Reading' : 'Continue Chapter ${reading + 1}',
                                onTap: _chapters.isEmpty ? null : _read,
                              ),
                            ),
                            const SizedBox(width: 10),
                            _LibraryButton(
                              key: const Key('novel-library'),
                              inLibrary: _inLibrary,
                              onTap: () => _setInLibrary(!_inLibrary),
                            ),
                          ],
                        ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Couldn’t reach ${widget.source.name}. Showing saved chapters.',
                                    key: const Key('novel-offline'),
                                    style: Txt.footnote,
                                  ),
                                ),
                                LinkButton(label: 'Try Again', onTap: _load),
                              ],
                            ),
                          ),
                        if ((info?.summary ?? '').isNotEmpty) ...[
                          const SizedBox(height: 16),
                          GestureDetector(
                            onTap: () => setState(() => _more = !_more),
                            child: Text(
                              info!.summary!,
                              style: TextStyle(fontFamily: Txt.book, fontSize: 16, height: 1.5, color: Paper.fg),
                              maxLines: _more ? null : 4,
                              overflow: _more ? null : TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        if (info != null && info.genres.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Wrap(spacing: 8, runSpacing: 8, children: [for (final g in info.genres) _Tag(g)]),
                        ],
                        const SizedBox(height: 24),
                        SizedBox(
                          height: 44,
                          child: _sel != null
                              ? Row(
                                  children: [
                                    LinkButton(
                                      label: visible.every((i) => _sel!.contains(_chapters[i].id))
                                          ? 'Deselect All'
                                          : 'Select All',
                                      onTap: () => setState(() {
                                        final ids = visible.map((i) => _chapters[i].id);
                                        ids.every(_sel!.contains) ? _sel!.removeAll(ids) : _sel!.addAll(ids);
                                      }),
                                    ),
                                    Expanded(
                                      child: Text(
                                        '${_sel!.length} Selected',
                                        key: const Key('chapters-selected'),
                                        textAlign: TextAlign.center,
                                        style: Txt.headline,
                                      ),
                                    ),
                                    LinkButton(label: 'Done', onTap: () => setState(() => _sel = null)),
                                  ],
                                )
                              : _query != null
                              ? Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        key: const Key('chapter-search-field'),
                                        autofocus: true,
                                        style: Txt.body,
                                        cursorColor: Paper.accent,
                                        decoration: InputDecoration(
                                          hintText: 'Search Chapters',
                                          hintStyle: Txt.body.copyWith(color: Paper.fg2),
                                          border: InputBorder.none,
                                          isDense: true,
                                        ),
                                        onChanged: (q) => setState(() => _query = q),
                                      ),
                                    ),
                                    LinkButton(label: 'Cancel', onTap: () => setState(() => _query = null)),
                                  ],
                                )
                              : Row(
                                  children: [
                                    Text(
                                      _chapters.length == 1 ? '1 Chapter' : '${_chapters.length} Chapters',
                                      key: const Key('novel-chapter-count'),
                                      style: Txt.headline,
                                    ),
                                    if (_downloading > 0) ...[
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          '· $_downloading left',
                                          style: Txt.footnote,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                    if (_loadingMore || _downloading > 0) ...[
                                      const SizedBox(width: 10),
                                      const SizedBox.square(
                                        dimension: 14,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Paper.fg2),
                                      ),
                                    ],
                                    const Spacer(),
                                    _IconTap(
                                      key: const Key('chapter-search'),
                                      icon: 'search',
                                      label: 'Search Chapters',
                                      onTap: (_) => setState(() => _query = ''),
                                    ),
                                    _IconTap(
                                      key: const Key('chapter-filter'),
                                      icon: 'list',
                                      label: 'Sort and Filter',
                                      on: _newestFirst || _show != 'all',
                                      onTap: _filterMenu,
                                    ),
                                  ],
                                ),
                        ),
                        if (visible.isEmpty && _chapters.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Text(
                              'No Chapters Match',
                              key: const Key('chapters-none'),
                              textAlign: TextAlign.center,
                              style: Txt.footnote,
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, pad.bottom + (_sel != null ? 120 : 40)),
                  sliver: SliverFixedExtentList.builder(
                    itemCount: visible.length,
                    itemExtent: 60,
                    itemBuilder: (context, n) {
                      final i = visible[n];
                      final c = _chapters[i];
                      return _ChapterRow(
                        key: Key('chapter-$i'),
                        chapter: c,
                        current: i == reading,
                        checked: _sel?.contains(c.id),
                        onTap: () => _sel != null ? _toggle(c) : _read(i),
                        onHold: (r) => _sel != null ? _toggle(c) : _chapterMenu(c, r),
                      );
                    },
                  ),
                ),
              ],
            ),
            Positioned(
              top: pad.top + 6,
              left: 16,
              child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).pop(_inLibrary)),
            ),
            if (_sel != null)
              Positioned(left: 0, right: 0, bottom: 0, height: 150 + pad.bottom, child: const BottomFade()),
            if (_sel != null)
              Positioned(
                left: 16,
                right: 16,
                bottom: pad.bottom + 16,
                child: SelectBar(
                  count: _sel!.length,
                  onAction: _act,
                  onMore: _selectMore,
                  items: [
                    ('download', 'Download', 'download', _selected.any((c) => !c.downloaded), null),
                    ('read', 'Mark as Read', 'tick', true, null),
                    ('unread', 'Mark as Unread', 'check-circle', true, null),
                    ('more', 'More', 'more', true, null),
                  ],
                ),
              ),
            if (_bookId != null && _chapters.isNotEmpty)
              Positioned(
                top: pad.top + 6,
                right: 16,
                child: Builder(
                  builder: (b) => GlassButton(
                    key: const Key('novel-more'),
                    icon: 'more',
                    label: 'More',
                    onTap: () => _moreMenu(rectOf(b)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Blurred cover behind the header, fading into the page (Figma 2.1 "Cover backdrop").
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: 0,
    right: 0,
    height: 420,
    child: IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRect(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40, tileMode: TileMode.clamp),
              child: Image.network(
                url,
                fit: BoxFit.cover,
                cacheWidth: 120,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x80F6F1E7), Paper.bg],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.cover, this.author, this.status, required this.source});

  final String title;
  final String? cover, author, status;
  final String source;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: 120,
        height: 180,
        child: BookCover(title: title, url: cover),
      ),
      const SizedBox(width: 16),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              key: const Key('novel-title'),
              style: Txt.novelTitleL,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            if (author != null) ...[
              const SizedBox(height: 6),
              Text(
                author!,
                style: Txt.subhead.copyWith(color: Paper.fg2),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (status != null) ...[const SizedBox(height: 4), Text(status!, style: Txt.footnote)],
            const SizedBox(height: 10),
            Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(14)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    source,
                    style: Txt.footnote.copyWith(color: Paper.fg, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _Primary extends StatelessWidget {
  const _Primary({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: Paper.inverse, borderRadius: BorderRadius.circular(24)),
      child: Text(
        label,
        style: Txt.button.copyWith(color: Paper.onInverse),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
  );
}

/// Add to Library, or In Library once added (Figma "Library Status Button").
class _LibraryButton extends StatelessWidget {
  const _LibraryButton({super.key, required this.inLibrary, required this.onTap});

  final bool inLibrary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: inLibrary ? Paper.accentTint : Paper.selected,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BtIcon(inLibrary ? 'tick' : 'add', size: 16, color: inLibrary ? Paper.accent : Paper.fg),
          const SizedBox(width: 6),
          Text(
            inLibrary ? 'In Library' : 'Add to Library',
            style: Txt.button.copyWith(color: inLibrary ? Paper.accent : Paper.fg),
          ),
        ],
      ),
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    height: 30,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(16)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [Text(label, style: Txt.footnote.copyWith(color: Paper.fg))],
    ),
  );
}

class _ChapterRow extends StatelessWidget {
  const _ChapterRow({
    super.key,
    required this.chapter,
    required this.current,
    required this.checked,
    required this.onTap,
    required this.onHold,
  });

  final ChapterItem chapter;
  final bool current;

  /// Select mode: whether the row is selected; null outside select mode.
  final bool? checked;
  final VoidCallback onTap;
  final void Function(Rect row) onHold;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    onLongPress: () => onHold(rectOf(context)),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: checked == true ? Paper.accent.withValues(alpha: 0.12) : null,
        border: const Border(bottom: BorderSide(color: Paper.sep)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              chapter.title,
              style: Txt.body.copyWith(
                color: chapter.isRead ? Paper.fg2 : Paper.fg,
                fontWeight: current ? FontWeight.w600 : null,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (checked != null)
            // Figma 2.20 check: empty ring, or accent disc with a tick.
            Container(
              width: 24,
              height: 24,
              margin: const EdgeInsets.only(right: 4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: checked! ? Paper.accent : null,
                border: checked! ? null : Border.all(color: Paper.fg2, width: 1.5),
              ),
              child: checked! ? const Center(child: BtIcon('tick', size: 14, color: Color(0xFFFFFFFF))) : null,
            )
          else if (current)
            Text('Reading', style: Txt.caption.copyWith(color: Paper.accent))
          else if (chapter.isRead)
            const BtIcon('tick', size: 16, color: Paper.fg2)
          else if (!chapter.downloaded)
            const BtIcon('download', size: 18, color: Paper.fg2),
        ],
      ),
    ),
  );
}

/// Small icon button in the chapter list header; [onTap] gets the button's rect to anchor a popover.
class _IconTap extends StatelessWidget {
  const _IconTap({super.key, required this.icon, required this.label, required this.onTap, this.on = false});

  final String icon, label;
  final bool on;
  final void Function(Rect anchor) onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(rectOf(context)),
      child: SizedBox.square(
        dimension: 44,
        child: Center(child: BtIcon(icon, size: 20, color: on ? Paper.accent : Paper.fg)),
      ),
    ),
  );
}

class _Failed extends StatelessWidget {
  const _Failed({required this.error, required this.onRetry});

  final String error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: Column(
      children: [
        Text('Couldn’t Load This Novel', style: Txt.headline),
        const SizedBox(height: 6),
        Text(error, textAlign: TextAlign.center, style: Txt.footnote, maxLines: 4, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 14),
        PillButton(key: const Key('novel-retry'), label: 'Try Again', height: 44, onTap: onRetry),
      ],
    ),
  );
}
