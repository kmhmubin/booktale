import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../src/rust/api/updates.dart' show ChapterPattern, chapterPattern, setNovelNotify;
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover, libraryChanged;
import '../library/shelves.dart' show showNewShelfDialog;
import '../more/downloads_page.dart' show startDownloads;
import '../../src/rust/api/downloads.dart' show downloadQueue;
import '../reader/marks.dart' show markInk;
import '../reader/reader_page.dart';
import 'browse.dart' show FailureView, NovelCell, failureText, openInBrowser;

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
  Object? _error; // a SourceFailure
  late int? _bookId = widget.book?.id;
  late var _inLibrary = widget.book != null;
  ChapterPattern? _pattern; // New Chapter Pattern (2.52), once a few checks have found chapters
  var _more = false; // synopsis expanded (2.9)
  var _loadingMore = false; // later chapter pages
  var _newestFirst = false; // 2.18 Sort
  var _show = 'all'; // 2.18 Show: all, unread, downloaded
  String? _query; // chapter search; null while closed
  var _downloading = 0; // chapters left in a running download (2.23)
  Set<int>? _sel; // selected chapter ids in select mode (2.20); null when off
  var _tab = 0; // Chapters, Notes, Similar (2.1, 2.16, 2.17)
  final _scroll = ScrollController(); // the backdrop scrolls away with the header
  List<MarkItem>? _marks; // Notes tab
  List<NovelCard>? _similar; // Similar tab
  String? _similarError;
  List<ShelfItem> _shelves = const []; // all shelves, for the Shelf Menu (2.10)
  Set<int> _onShelves = {}; // shelves this novel is on

  @override
  void dispose() {
    _watch?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _book = widget.book;
    if (_bookId != null) _refreshBook();
    _load();
    _watchDownloads();
  }

  /// While this novel is in the download queue (the Android worker fetches it), count down and refresh rows.
  Timer? _watch;
  void _watchDownloads() {
    _watch?.cancel();
    var lastDone = -1;
    _watch = Timer.periodic(const Duration(milliseconds: 1500), (t) async {
      final row = (await downloadQueue()).where((r) => r.bookId == _bookId).firstOrNull;
      if (!mounted) return;
      if (row == null) {
        t.cancel();
        if (_downloading > 0) {
          setState(() => _downloading = 0);
          await _refreshBook();
          libraryChanged.value++;
        }
        return;
      }
      setState(() => _downloading = row.total - row.done);
      if (row.done != lastDone) {
        lastDone = row.done;
        _refreshBook();
      }
    });
  }

  Future<void> _load() async {
    setState(() => _error = null);
    // Instant reopen (slice 6): the copy on the device first, then the site's fresh one replaces it.
    if (_info == null) {
      final saved = await sourceNovelSaved(sourceId: widget.source.id, url: widget.url).catchError((_) => null);
      if (saved != null && mounted && _info == null) {
        setState(() {
          _info = saved;
          _bookId = saved.bookId;
          _inLibrary = saved.inLibrary;
        });
        await _refreshBook();
      }
    }
    try {
      final info = await sourceNovel(sourceId: widget.source.id, url: widget.url);
      if (!mounted) return;
      _info = info;
      _bookId = info.bookId;
      _inLibrary = info.inLibrary;
      await _refreshBook();
      if (info.moreChapters) _loadRest(info.bookId, info.firstPage);
    } catch (e) {
      if (mounted) setState(() => _error = e); // a saved copy stays, under the "Couldn't reach" note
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
    final shelves = await libraryShelves();
    final on = await bookShelfIds(bookId: id);
    final pattern = await chapterPattern(
      bookId: id,
      tzOffset: DateTime.now().timeZoneOffset.inSeconds,
    ).catchError((_) => null);
    if (!mounted) return;
    setState(() {
      _pattern = pattern;
      _book = book;
      _chapters = chapters;
      _shelves = shelves;
      _onShelves = on.map((id) => id.toInt()).toSet();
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
          const MenuLabel('Sort'),
          choice('newest', 'Newest First', _newestFirst),
          choice('oldest', 'Oldest First', !_newestFirst),
          const MenuGap(),
          const MenuLabel('Show'),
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

  /// Download sheet (Figma 2.23). ponytail: sizes, Custom Amount and Choose Chapters come later.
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
          Text('Downloads keep going in the background. See them in More › Downloads.', style: Txt.footnote),
        ],
      ),
    );
    if (pick != null && mounted) _download(pick);
  }

  /// Queue the chapters; the download worker fetches them, also with the app closed (Figma 7.16).
  Future<void> _download(List<ChapterItem> chapters) async {
    if (chapters.isEmpty) return;
    await startDownloads(chapters.map((c) => c.id));
    if (!mounted) return;
    Toast.show(context, 'Downloading ${chapters.length} Chapter${chapters.length == 1 ? '' : 's'}', icon: 'download');
    setState(() => _downloading = chapters.length);
    _watchDownloads();
  }

  void _setTab(int i) {
    setState(() {
      _tab = i;
      _sel = null;
      _query = null;
    });
    if (i == 1) _loadMarks();
    if (i == 2 && _similar == null) _loadSimilar();
  }

  Future<void> _loadMarks() async {
    final id = _bookId;
    if (id == null) return;
    final marks = await bookMarks(bookId: id);
    if (mounted) setState(() => _marks = marks);
  }

  /// Similar (Figma 2.17 "From your sources"): the site's own related novels, from the novel page. `fresh` loads
  /// the page again (In Library badges change after opening one). ponytail: one source's suggestions; matching
  /// across sources comes with more sources.
  Future<void> _loadSimilar({bool fresh = false}) async {
    setState(() => _similarError = null);
    try {
      final info = fresh || _info == null ? await sourceNovel(sourceId: widget.source.id, url: widget.url) : _info!;
      if (mounted) setState(() => _similar = info.similar.take(12).toList());
    } catch (e) {
      if (mounted) setState(() => _similarError = failureText(e, widget.source.name));
    }
  }

  Future<void> _openSimilar(NovelCard n) async {
    Toast.hide();
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => NovelPage(source: widget.source, url: n.url, title: n.title, cover: n.cover),
      ),
    );
    if (mounted) _loadSimilar(fresh: true); // In Library badges may have changed
  }

  /// The library button's label: the novel's shelf, "Reading +1" for several, In Library for none (Figma 2.1).
  String get _shelfLabel {
    final names = [
      for (final s in _shelves)
        if (_onShelves.contains(s.id)) s.name,
    ];
    if (names.isEmpty) return 'In Library';
    return names.length == 1 ? names.first : '${names.first} +${names.length - 1}';
  }

  /// Shelf Menu (Figma 2.10): tick to put the novel on a shelf or take it off, New Shelf…, Remove from Library.
  Future<void> _shelfMenu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 250,
      items: (context) => [
        if (_shelves.isNotEmpty) ...[
          const MenuLabel('Shelves'),
          for (final s in _shelves)
            MenuRow(
              key: Key('shelf-${s.id}'),
              label: s.name,
              leading: SizedBox(width: 18, child: _onShelves.contains(s.id) ? const BtIcon('tick', size: 18) : null),
              onTap: () => Navigator.of(context).pop('${s.id}'),
            ),
        ],
        MenuRow(
          key: const Key('shelf-new'),
          label: 'New Shelf…',
          icon: 'add',
          color: Paper.accent,
          onTap: () => Navigator.of(context).pop('new'),
        ),
        const MenuGap(),
        MenuRow(
          key: const Key('shelf-remove'),
          label: 'Remove from Library',
          icon: 'delete',
          color: Paper.danger,
          onTap: () => Navigator.of(context).pop('remove'),
        ),
      ],
    );
    if (v == null || !mounted) return;
    final id = _bookId!;
    if (v == 'remove') return _setInLibrary(false);
    if (v == 'new') {
      await showNewShelfDialog(
        context,
        created: (shelf) => setBookShelves(bookId: id, shelfIds: Int64List.fromList([..._onShelves, shelf])),
      );
    } else {
      final shelf = int.parse(v);
      final on = {..._onShelves};
      on.contains(shelf) ? on.remove(shelf) : on.add(shelf);
      await setBookShelves(bookId: id, shelfIds: Int64List.fromList([...on]));
    }
    libraryChanged.value++;
    await _refreshBook();
  }

  /// Source Menu (Figma 2.11). ponytail: Move to New Source… and Find on Other Sources (2.12–2.14) need a second
  /// source to search; with FreeWebNovel the only one, the menu offers Open in Browser.
  Future<void> _sourceMenu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 260,
      items: (context) => [
        MenuLabel('Reading from ${widget.source.name}'),
        MenuRow(
          key: const Key('source-open'),
          label: 'Open in Browser',
          icon: 'globe',
          onTap: () => Navigator.of(context).pop('open'),
        ),
      ],
    );
    if (v == 'open') {
      await openInBrowser(widget.url);
    }
  }

  Future<void> _setInLibrary(bool on) async {
    final ids = Int64List.fromList([_bookId!]);
    on ? await restoreBooks(bookIds: ids) : await removeBooks(bookIds: ids);
    // The shelf keeps its cover on the device; the shelf updates again once it is saved.
    if (on) sourceKeepCover(bookId: _bookId!).then((_) => libraryChanged.value++, onError: (_) {});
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

  List<Widget> _similarSlivers(EdgeInsets pad) {
    final similar = _similar;
    final width = MediaQuery.sizeOf(context).width;
    final cell = (width - 32 - 2 * 12) / 3;
    if (similar == null || similar.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 40),
            child: Center(
              child: _similarError != null
                  ? Column(
                      children: [
                        Text('Couldn’t Load Similar Novels', style: Txt.headline),
                        const SizedBox(height: 14),
                        PillButton(label: 'Try Again', onTap: _loadSimilar),
                      ],
                    )
                  : similar == null
                  ? const CircularProgressIndicator(color: Paper.accent)
                  : Text('No Similar Novels Yet', style: Txt.footnote),
            ),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        sliver: SliverToBoxAdapter(child: Text('From your sources', style: Txt.headline)),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, pad.bottom + 40),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 12,
            mainAxisSpacing: 20,
            mainAxisExtent: cell * 1.5 + 66,
          ),
          itemCount: similar.length,
          itemBuilder: (context, i) => NovelCell(
            key: Key('similar-$i'),
            novel: similar[i],
            source: widget.source.name,
            onTap: () => _openSimilar(similar[i]),
          ),
        ),
      ),
    ];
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
            if (cover != null)
              ListenableBuilder(
                listenable: _scroll,
                builder: (_, _) => _Backdrop(
                  url: cover,
                  path: info?.coverPath ?? _book?.coverPath,
                  offset: _scroll.hasClients ? _scroll.offset : 0,
                ),
              ),
            CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, pad.top + 66, 16, 0),
                  sliver: SliverList.list(
                    children: [
                      _Header(
                        title: info?.title ?? widget.title,
                        cover: cover,
                        coverPath: info?.coverPath ?? _book?.coverPath,
                        author: info?.author ?? _book?.author,
                        status: _status(info?.status),
                        source: widget.source.name,
                        onSource: _sourceMenu,
                      ),
                      const SizedBox(height: 20),
                      if (_error != null && _book == null)
                        Padding(
                          padding: const EdgeInsets.only(top: 48),
                          child: FailureView(
                            error: _error!,
                            source: widget.source.name,
                            url: widget.url,
                            onRetry: _load,
                          ),
                        )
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
                            ConstrainedBox(
                              // Long shelf names ellipsize; Add to Library always fits.
                              constraints: const BoxConstraints(maxWidth: 200),
                              child: Builder(
                                builder: (b) => SoftButton(
                                  key: const Key('novel-library'),
                                  label: _inLibrary ? _shelfLabel : 'Add to Library',
                                  icon: _inLibrary ? 'tick' : 'add',
                                  on: _inLibrary,
                                  menu: _inLibrary,
                                  onTap: () => _inLibrary ? _shelfMenu(rectOf(b)) : _setInLibrary(true),
                                ),
                              ),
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
                          _Synopsis(text: info!.summary!, expanded: _more, onTap: () => setState(() => _more = !_more)),
                        ],
                        if (info != null && info.genres.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            clipBehavior: Clip.none,
                            child: Row(
                              children: [
                                for (final (i, g) in info.genres.indexed) ...[
                                  if (i > 0) const SizedBox(width: 8),
                                  _Tag(g),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        Segments(labels: const ['Chapters', 'Notes', 'Similar'], index: _tab, onChanged: _setTab),
                        const SizedBox(height: 8),
                        if (_tab == 0) ...[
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
                                        // The site's total shows at once; the list fills in behind it.
                                        switch (math.max(_chapters.length, _info?.chapterCount ?? 0)) {
                                          1 => '1 Chapter',
                                          final n => '$n Chapters',
                                        },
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
                                        icon: 'filter',
                                        label: 'Sort and Filter',
                                        on: _newestFirst || _show != 'all',
                                        onTap: _filterMenu,
                                      ),
                                    ],
                                  ),
                          ),
                          if (_pattern case final p? when _query == null)
                            GestureDetector(
                              key: const Key('novel-pattern'),
                              onTap: () =>
                                  showPattern(context, p, widget.source.name, _bookId!).then((_) => _refreshBook()),
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(patternLine(p), style: Txt.footnote.copyWith(color: Paper.accent)),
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
                    ],
                  ),
                ),
                if (_tab == 1 && _book != null)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, pad.bottom + 40),
                    sliver: SliverToBoxAdapter(
                      child: _Notes(marks: _marks, chapters: _chapters, onOpen: (i) => _read(i)),
                    ),
                  ),
                if (_tab == 2 && _book != null) ..._similarSlivers(pad),
                if (_tab == 0)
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
            const Positioned(top: 0, left: 0, right: 0, child: TopFade()),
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
/// "OnGoing" → "Ongoing": sources capitalise status words their own way.
String? _status(String? s) => s == null || s.isEmpty ? null : s[0].toUpperCase() + s.substring(1).toLowerCase();

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url, this.path, required this.offset});

  final String url;

  /// The cover kept on the device, used first so the backdrop shows offline too.
  final String? path;
  final double offset;

  @override
  Widget build(BuildContext context) => Positioned(
    top: -offset.clamp(0.0, 560.0),
    left: 0,
    right: 0,
    height: 560,
    child: IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRect(
            child: Opacity(
              opacity: 0.5,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 35, sigmaY: 35, tileMode: TileMode.clamp),
                child: Image(
                  image: ResizeImage(path != null ? FileImage(File(path!)) : NetworkImage(url), width: 120),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox(),
                ),
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x26F6F1E7), Color(0x99F6F1E7), Paper.bg],
                stops: [0, 0.45, 0.82],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.cover,
    this.coverPath,
    this.author,
    this.status,
    required this.source,
    required this.onSource,
  });

  final String title;
  final String? cover, coverPath, author, status;
  final String source;
  final void Function(Rect anchor) onSource;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: 120,
        height: 180,
        child: BookCover(title: title, path: coverPath, url: cover),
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
              Text(author!, style: Txt.footnote, maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
            if (status != null) ...[const SizedBox(height: 6), Text(status!, style: Txt.footnote)],
            const SizedBox(height: 10),
            Builder(
              builder: (b) => GestureDetector(
                key: const Key('novel-source'),
                onTap: () => onSource(rectOf(b)),
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.only(left: 10, right: 8),
                  decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(16)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const BtIcon('extension', size: 15),
                      const SizedBox(width: 5),
                      Text(
                        source,
                        style: Txt.caption.copyWith(color: Paper.fg, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 5),
                      const BtIcon('chev-down', size: 14),
                    ],
                  ),
                ),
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

class _Tag extends StatelessWidget {
  const _Tag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    height: 30,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      border: Border.all(color: Paper.sep),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [Text(label, style: Txt.caption.copyWith(color: Paper.fg))],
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
  Widget build(BuildContext context) {
    final card = current && checked == null; // the chapter being read: accent-tint card (Figma 2.1)
    final sub = current ? 'Reading' : (chapter.downloaded ? 'Downloaded' : null);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: () => onHold(rectOf(context)),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: card ? 12 : 0),
        decoration: BoxDecoration(
          color: card || checked == true ? Paper.accentTint : null,
          borderRadius: card ? BorderRadius.circular(14) : null,
          border: card ? null : const Border(bottom: BorderSide(color: Paper.sep)),
        ),
        child: Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(shape: BoxShape.circle, color: chapter.isRead ? null : Paper.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    chapter.title,
                    style: Txt.body.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: chapter.isRead && !current ? Paper.fg2 : Paper.fg,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (sub != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      sub,
                      style: current
                          ? Txt.caption.copyWith(color: Paper.accent, fontWeight: FontWeight.w600)
                          : Txt.caption.copyWith(fontWeight: FontWeight.w400),
                    ),
                  ],
                ],
              ),
            ),
            if (checked != null)
              // Figma 2.20 check: empty ring, or accent disc with a tick.
              Container(
                width: 24,
                height: 24,
                margin: const EdgeInsets.only(left: 12, right: 4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: checked! ? Paper.accent : null,
                  border: checked! ? null : Border.all(color: Paper.fg2, width: 1.5),
                ),
                child: checked! ? const Center(child: BtIcon('tick', size: 14, color: Color(0xFFFFFFFF))) : null,
              )
            else if (current)
              const SizedBox()
            else if (chapter.isRead)
              const Padding(
                padding: EdgeInsets.only(left: 12),
                child: BtIcon('tick', size: 20, color: Paper.fg2),
              )
            else if (!chapter.downloaded)
              const Padding(
                padding: EdgeInsets.only(left: 12),
                child: BtIcon('cloud-download', size: 20, color: Paper.fg2),
              ),
          ],
        ),
      ),
    );
  }
}

/// Synopsis (Figma 2.1, 2.9): four lines of Newsreader with an inline accent "More"; tap to expand.
class _Synopsis extends StatelessWidget {
  const _Synopsis({required this.text, required this.expanded, required this.onTap});

  final String text;
  final bool expanded;
  final VoidCallback onTap;

  static final _style = TextStyle(fontFamily: Txt.book, fontSize: 16, height: 1.5, color: Paper.fg2);
  static final _more = Txt.subhead.copyWith(color: Paper.accent, fontWeight: FontWeight.w600, height: 24 / 14);

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: const Key('novel-synopsis'),
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: LayoutBuilder(
      builder: (context, box) {
        if (expanded) return Text(text, style: _style);
        // The same span is measured and shown, so "More" never wraps onto a line of its own.
        TextSpan span(String t) => TextSpan(
          text: t.trimRight().replaceFirst(RegExp(r'[.…]+$'), ''), // no "Martial...… More"
          style: _style,
          children: [
            const TextSpan(text: '… '),
            TextSpan(text: 'More', style: _more),
          ],
        );
        bool fits(InlineSpan s) => !(TextPainter(
          text: s,
          maxLines: 4,
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth)).didExceedMaxLines;

        if (fits(TextSpan(text: text, style: _style))) return Text(text, style: _style);
        var lo = 0, hi = text.length; // longest prefix that still fits with "… More"
        while (lo < hi) {
          final mid = (lo + hi + 1) ~/ 2;
          fits(span(text.substring(0, mid))) ? lo = mid : hi = mid - 1;
        }
        // RichText, not Text.rich: no DefaultTextStyle merge, so it lays out exactly as measured.
        return RichText(text: span(text.substring(0, lo)), textScaler: MediaQuery.textScalerOf(context));
      },
    ),
  );
}

/// Notes tab (Figma 2.16): the book's highlights in one raised card, each with its colour bar, the quoted
/// text, the note, and "Chapter n · when". Tap opens the chapter.
class _Notes extends StatelessWidget {
  const _Notes({required this.marks, required this.chapters, required this.onOpen});

  final List<MarkItem>? marks;
  final List<ChapterItem> chapters;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) {
    final marks = this.marks;
    if (marks == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 40),
        child: Center(child: CircularProgressIndicator(color: Paper.accent)),
      );
    }
    if (marks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 32),
        child: Column(
          children: [
            Text('No Highlights Yet', key: const Key('notes-empty'), style: Txt.headline),
            const SizedBox(height: 6),
            Text(
              'Highlight a passage while reading and it shows up here.',
              textAlign: TextAlign.center,
              style: Txt.footnote,
            ),
          ],
        ),
      );
    }
    final index = {for (final (i, c) in chapters.indexed) c.id: i};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 44,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(marks.length == 1 ? '1 Highlight' : '${marks.length} Highlights', style: Txt.headline),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(22)),
          child: Column(
            children: [
              for (final (n, m) in marks.indexed) ...[
                if (n > 0) Container(height: 1, margin: const EdgeInsets.only(left: 16), color: Paper.sep),
                GestureDetector(
                  key: Key('note-$n'),
                  behavior: HitTestBehavior.opaque,
                  onTap: index[m.chapterId] == null ? null : () => onOpen(index[m.chapterId]!),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            width: 3,
                            decoration: BoxDecoration(color: markInk(m.colour), borderRadius: BorderRadius.circular(2)),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(m.text, style: Txt.reading.copyWith(fontSize: 16, height: 24 / 16)),
                                if (m.note.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(m.note, style: Txt.subhead.copyWith(color: Paper.accent)),
                                ],
                                const SizedBox(height: 4),
                                Text(
                                  [
                                    if (index[m.chapterId] != null) 'Chapter ${index[m.chapterId]! + 1}',
                                    dayLabel(m.createdAt),
                                  ].join(' · '),
                                  style: Txt.caption.copyWith(fontWeight: FontWeight.w400),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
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
        dimension: 36,
        child: Center(child: BtIcon(icon, size: 20, color: on ? Paper.accent : Paper.fg)),
      ),
    ),
  );
}

const _dayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _dayLong = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _month = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

DateTime _date(int day) => DateTime.utc(1970).add(Duration(days: day));

String _join(List<String> parts) =>
    parts.length < 2 ? parts.join() : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';

String _usually(ChapterPattern p, List<String> names) => p.weekdays.isEmpty
    ? 'About ${p.perWeek.round().clamp(1, 99)} chapter${p.perWeek.round() > 1 ? 's' : ''} a week'
    : 'Usually ${_join([for (final d in p.weekdays) names[d]])}';

String _inDays(ChapterPattern p) => switch ((p.next - p.today).toInt()) {
  <= 1 => 'tomorrow',
  final n => 'in about $n days',
};

/// "Usually Tue and Fri · next in about 2 days" (Figma 2.52, chapter list header).
String patternLine(ChapterPattern p) => '${_usually(p, _dayShort)} · next ${_inDays(p)}';

/// New Chapters sheet (Figma 2.52): usual days, last 8 weeks as bars, next expected, notify switch.
Future<void> showPattern(BuildContext context, ChapterPattern p, String source, int bookId) {
  var notify = p.notify;
  final top = p.weeks.fold(1, math.max);
  final next = _date(p.next.toInt());
  return showBtSheet<void>(
    context,
    title: 'New Chapters',
    builder: (context, setState) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_usually(p, _dayLong), style: Txt.section),
          const SizedBox(height: 8),
          Text(
            'About ${p.perWeek < 1 ? p.perWeek.toStringAsFixed(1) : p.perWeek.round()} chapter${p.perWeek >= 1.5 ? 's' : ''} a week on $source over the last 8 weeks.',
            style: Txt.subhead.copyWith(color: Paper.fg2),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 76,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < p.weeks.length; i++)
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 5),
                          height: 6 + 48 * p.weeks[i] / top,
                          decoration: BoxDecoration(
                            color: i == p.weeks.length - 1 ? Paper.accent : Paper.accentTint,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(switch (_date(p.firstWeek.toInt() + 7 * i)) {
                          final d when i == 0 || d.day <= 7 => '${d.day} ${_month[d.month - 1]}',
                          final d => '${d.day}',
                        }, style: Txt.caption.copyWith(fontWeight: FontWeight.w400)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Palette.of(context).fill, borderRadius: BorderRadius.circular(18)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Next expected', style: Txt.footnote),
                const SizedBox(height: 2),
                Text(
                  '${_dayLong[next.weekday - 1]} ${next.day} ${_month[next.month - 1]} · ${_inDays(p)}',
                  style: Txt.headline,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Group(
            children: [
              OptionRow(
                key: const Key('pattern-notify'),
                label: 'Notify me when it arrives',
                trailing: BtSwitch(on: notify),
                onTap: () {
                  setState(() => notify = !notify);
                  setNovelNotify(bookId: bookId, on_: notify);
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text('A guess from past updates. Sources can be late or skip a week.', style: Txt.footnote),
        ],
      ),
    ),
  );
}
