import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter/rendering.dart' show RenderSliver;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../src/rust/api/updates.dart'
    show ChapterPattern, NovelSettings, chapterPattern, novelSettings, setNovelNotify;
import '../../theme/liquid.dart' show Leaving;
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover, libraryChanged;
import '../library/shelves.dart' show showNewShelfDialog;
import '../more/downloads_page.dart' show startDownloads;
import '../../src/rust/api/downloads.dart' show DownloadedChapter, bookDownloads, downloadQueue;
import '../reader/marks.dart' show markInk;
import '../reader/reader_page.dart';
import 'move_source.dart';
import 'novel_settings.dart';
import '../onboarding/onboarding.dart' show askAfterFirstAdd;
import 'novel_extras.dart';
import '../ai/ai.dart';
import '../search/search_page.dart' show SearchPage;
import '../../src/rust/api/trackers.dart' show trackedServices, trackerUndo;
import '../trackers/trackers.dart';
import '../trackers/tracking_sheet.dart';
import 'browse.dart' show FailureView, NovelCell, SourcePage, failureText, openInBrowser, solving;

/// Novel page for an online novel (Figma 2.1, 2.2 Not in Library, 2.3 Loading). Pops with whether the novel
/// is in the library, so the source grid can update its badge.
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
  var _restFailed = false; // a later chapter page failed (Try Again)
  var _missing = 0; // "· 3 missing" (2.1)
  var _newestFirst = false; // 2.18 Sort
  var _show = 'all'; // 2.18 Show: all, unread, downloaded
  String? _query; // chapter search; null while closed
  var _downloading = 0; // chapters left in a running download (2.23)
  Set<int>? _sel; // selected chapter ids in select mode (2.20); null when off
  _RangeDrag? _drag; // a range being dragged out (2.53, 2.54)
  double? _dragY; // the finger, in global coordinates, for the count bubble and auto-scroll
  Timer? _autoScroll;
  final _fingers = <int, Offset>{}; // pointers down on the list, for the two-finger drag (2.53)
  final _downAt = <int, DateTime>{};
  Offset? _twoFrom; // where a two-finger touch began (their midpoint)
  var _lockScroll = false; // two fingers down: they select, so the list doesn't scroll
  final _listKey = GlobalKey();
  var _tab = 0; // Chapters, Notes, Similar (2.1, 2.16, 2.17)

  /// Side padding of the chapter list: 16 on phones, 20 inside the tablet panel (Figma T2.1).
  double _hp = 16;

  /// Width the chapter list is laid out in: the screen on phones, the panel on tablets.
  double get _listWidth =>
      (_listKey.currentContext?.findRenderObject() as RenderBox?)?.size.width ??
      (wideTablet(context) ? MediaQuery.sizeOf(context).width - 472 - 24 : MediaQuery.sizeOf(context).width);
  final _scroll = ScrollController(); // the backdrop scrolls away with the header
  List<MarkItem>? _marks; // Notes tab
  List<NovelCard>? _similar; // Similar tab
  String? _similarError;
  List<ShelfItem> _shelves = const []; // all shelves, for the Shelf Menu (2.10)
  Set<int> _onShelves = {}; // shelves this novel is on

  /// The page's slide in. Data that lands while it runs (the saved copy, chapters, settings: two or three loads)
  /// changes the fields at once but rebuilds once the slide ends: those mid-slide rebuilds cost the open a frame.
  Animation<double>? _slide;
  var _held = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _slide = ModalRoute.of(context)?.animation;
  }

  @override
  void setState(VoidCallback fn) {
    final a = _slide;
    if (a == null || a.isCompleted || a.isDismissed) return super.setState(fn);
    fn();
    if (_held) return;
    _held = true;
    void settled(AnimationStatus s) {
      if (s.isAnimating) return;
      a.removeStatusListener(settled);
      // After the slide's last frame, not in it: the page has stopped when the rebuild lands.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _held = false;
        if (mounted) super.setState(() {});
      });
    }

    a.addStatusListener(settled);
  }

  @override
  void dispose() {
    _autoScroll?.cancel();
    _watch?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _book = widget.book;
    if (_bookId != null) {
      _refreshBook();
      _loadSettings();
    }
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
      final info = await solving(() => sourceNovel(sourceId: widget.source.id, url: widget.url), source: widget.source.name);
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
  int _restFrom = 0;
  Future<void> _loadRest(int bookId, int from) async {
    _restFrom = from;
    if (!mounted) return;
    setState(() {
      _loadingMore = true;
      _restFailed = false;
    });
    try {
      for (var page = 2; mounted; page++) {
        final more = await solving(
          () => sourceChapterPage(sourceId: widget.source.id, bookId: bookId, url: widget.url, page: page, from: from),
          source: widget.source.name,
        );
        from += more.added;
        _restFrom = from;
        await _refreshBook();
        if (!more.hasNext) break;
      }
      if (mounted) setState(() => _restFailed = false);
    } catch (_) {
      if (mounted) setState(() => _restFailed = true); // the list stays partial; Try Again under it
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// Linked trackers, for the chips beside the source (2.24).
  var _tracked = const <String>[];

  /// Tracking (2.24).
  Future<void> _tracking() async {
    if (_bookId == null) return;
    await showTrackingSheet(context, bookId: _bookId!, title: _info?.title ?? widget.title, onChanged: _refreshBook);
    if (mounted) await _refreshBook();
  }

  Future<void> _refreshBook() async {
    final id = _bookId!;
    final book = await bookItem(bookId: id);
    final chapters = await bookChapters(bookId: id);
    final shelves = await libraryShelves();
    final on = await bookShelfIds(bookId: id);
    final missing = await missingChapters(bookId: id).catchError((_) => 0);
    final tracked = await trackedServices(bookId: id).catchError((_) => <String>[]);
    final pattern = await chapterPattern(
      bookId: id,
      tzOffset: DateTime.now().timeZoneOffset.inSeconds,
    ).catchError((_) => null);
    if (!mounted) return;
    setState(() {
      _pattern = pattern;
      _missing = missing;
      _tracked = tracked;
      _book = book;
      _chapters = chapters;
      _shelves = shelves;
      _onShelves = on.map((id) => id.toInt()).toSet();
    });
    if (tracked.isNotEmpty) unawaited(_syncTrackers(id));
  }

  /// Two-way tracker sync on opening (rests 10 minutes per novel): a list further ahead marks chapters read here.
  Future<void> _syncTrackers(int id) async {
    final to = await Trackers.sync(id);
    if (to == 0 || !mounted || _bookId != id) return;
    await _refreshBook();
    if (mounted) Toast.show(context, 'Marked read through chapter $to from your tracking', icon: 'tick');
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
              'bookmarked' => _chapters[i].bookmarked,
              _ => true,
            } &&
            (q.isEmpty || _chapters[i].title.toLowerCase().contains(q)))
          i,
    ];
    return _newestFirst ? out.reversed.toList() : out;
  }

  /// Sort & Filter (Figma 2.18).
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
          choice('bookmarked', 'Bookmarked', _show == 'bookmarked'),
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

  /// Export as EPUB (Figma 2.48); Choose chapters… opens select mode, whose More menu exports the selection.
  Future<void> _export([List<ChapterItem>? selected]) => showExportEpub(
    context,
    bookId: _bookId!,
    chapters: _chapters,
    readUpTo: _book?.currentChapterIndex ?? 0,
    selected: selected,
    onChoose: selected != null
        ? null
        : () {
            setState(() {
              _sel = {};
              _query = null;
            });
            Toast.show(context, 'Select chapters, then More › Export as EPUB', icon: 'check-circle');
          },
  );

  /// Title and author touch and hold (Figma 2.6, 2.7): the line lifts, a menu opens under it.
  Future<void> _holdMenu(Rect anchor, {required bool author}) async {
    final title = _info?.title ?? widget.title;
    final authors = _info?.author ?? _book?.author ?? '';
    final first = authors.split(RegExp(r'\s*[,;]\s*')).first.trim();
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 246,
      dim: true,
      lifted: Container(
        // The anchor is the text's rect grown by exactly this padding (see _Header), so the text lays out the same.
        padding: author ? const EdgeInsets.fromLTRB(8, 5, 10, 5) : const EdgeInsets.all(8),
        decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(author ? 16 : 14)),
        child: author
            ? Row(
                children: [
                  const BtIcon('user', size: 14),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(authors, style: Txt.footnote.copyWith(color: Paper.fg), maxLines: 2),
                  ),
                ],
              )
            : Text(title, style: Txt.novelTitleL, maxLines: 4, overflow: TextOverflow.ellipsis),
      ),
      items: (context) => [
        MenuRow(
          key: Key(author ? 'author-copy' : 'title-copy'),
          label: author ? 'Copy Authors' : 'Copy Title',
          icon: 'note',
          onTap: () => Navigator.of(context).pop('copy'),
        ),
        if (author && first.isNotEmpty)
          MenuRow(
            key: const Key('author-more'),
            label: 'More by $first',
            icon: 'user',
            onTap: () => Navigator.of(context).pop('more'),
          ),
        const MenuGap(),
        MenuRow(
          key: Key(author ? 'author-search' : 'title-search'),
          label: author ? 'Search Authors' : 'Search This Title',
          icon: 'search',
          onTap: () => Navigator.of(context).pop('search'),
        ),
      ],
    );
    if (v == null || !mounted) return;
    if (v == 'copy') {
      await Clipboard.setData(ClipboardData(text: author ? authors : title));
      if (mounted) Toast.show(context, author ? 'Copied Authors' : 'Copied Title', icon: 'tick');
      return;
    }
    if (v == 'more' && widget.source.byAuthor) {
      await Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: (_) => SourcePage(source: widget.source, author: first)));
      return;
    }
    // Other sources have no author list: search every source for the name.
    final q = v == 'more' ? first : (author ? authors : title);
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => SearchPage(query: q)));
  }

  /// ✦ (Figma 2.27): Recap · Characters · Images; hidden while every AI helper is off (2.1b).
  void _ai() {
    final reading = _book?.currentChapterIndex;
    showAiSheet(
      context,
      bookId: _bookId!,
      title: _info?.title ?? widget.title,
      chaptersRead: reading ?? 0,
      data: AiBook.of(_bookId!),
      continueLabel: reading == null ? 'Start Reading' : 'Continue Chapter ${reading + 1}',
      onContinue: _chapters.isEmpty ? null : _read,
    );
  }

  /// ••• menu (Figma 2.19).
  Future<void> _moreMenu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 240,
      items: (context) => [
        MenuRow(
          key: const Key('novel-menu-download'),
          label: 'Download',
          icon: 'download',
          onTap: () => Navigator.of(context).pop('download'),
        ),
        MenuRow(
          key: const Key('novel-menu-read'),
          label: 'Mark All as Read',
          icon: 'tick-double',
          onTap: () => Navigator.of(context).pop('read'),
        ),
        const MenuGap(),
        if (_info != null)
          MenuRow(
            key: const Key('novel-menu-edit'),
            label: 'Edit Novel',
            icon: 'text-font',
            onTap: () => Navigator.of(context).pop('edit'),
          ),
        if (_bookId != null)
          MenuRow(
            key: const Key('novel-menu-tracking'),
            label: 'Tracking',
            icon: 'sparkle',
            onTap: () => Navigator.of(context).pop('tracking'),
          ),
        if (_bookId != null)
          MenuRow(
            key: const Key('novel-menu-settings'),
            label: 'Novel Settings',
            icon: 'settings',
            onTap: () => Navigator.of(context).pop('settings'),
          ),
        if (_chapters.any((c) => c.downloaded))
          MenuRow(
            key: const Key('novel-menu-export'),
            label: 'Export as EPUB',
            icon: 'book',
            onTap: () => Navigator.of(context).pop('export'),
          ),
        MenuRow(
          key: const Key('novel-menu-share'),
          label: 'Share',
          icon: 'share',
          onTap: () => Navigator.of(context).pop('share'),
        ),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'export':
        await _export();
      case 'download':
        await _downloadSheet();
      case 'tracking':
        await _tracking();
      case 'read':
        await _mark(_chapters, true);
      case 'share':
        const MethodChannel('booktale/screen')
            .invokeMethod<void>('share', '${_info?.title ?? widget.title}\n${widget.url}')
            .catchError((_) {});
      case 'edit':
        final changed = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => EditNovelPage(
              bookId: _info!.bookId,
              title: _info!.title,
              author: _info!.author,
              synopsis: _info!.summary,
              genres: _info!.genres,
              coverPath: _info!.coverPath,
              coverUrl: _info!.cover,
              sourceName: widget.source.name,
            ),
          ),
        );
        if (changed == true && mounted) {
          _info = null; // the saved copy first (offline too), then the source's
          _load();
        }
      case 'settings':
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => NovelSettingsPage(
              bookId: _bookId!,
              title: _info?.title ?? widget.title,
              sourceName: widget.source.name,
              onSource: () {
                Navigator.of(context).pop();
                _move();
              },
            ),
          ),
        );
        await _loadSettings();
    }
  }

  /// Novel Settings that shape the list (2.51): numbers only, and the order it opens in.
  var _numbersOnly = false;
  Future<void> _loadSettings() async {
    if (_bookId == null) return;
    final NovelSettings s;
    try {
      s = await novelSettings(bookId: _bookId!);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _numbersOnly = s.numbersOnly;
      _newestFirst = s.newestFirst;
    });
  }

  /// Go to Chapter (2.43): open it, or scroll the list to it.
  Future<void> _goTo() async {
    if (_chapters.isEmpty) return;
    final r = await showGoToChapter(context, chapters: _chapters, current: _book?.currentChapterIndex ?? 0);
    if (r == null || !mounted) return;
    final (i, open) = r;
    if (open) return _read(i);
    setState(() {
      _show = 'all';
      _query = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final row = _visible().indexOf(i);
    final list = _listTop.currentContext?.findRenderObject() as RenderSliver?;
    if (row < 0 || list == null || !_scroll.hasClients) return;
    final top = list.constraints.precedingScrollExtent;
    final to = (top + row * 60.0 - 160).clamp(0.0, _scroll.position.maxScrollExtent);
    Paper.eink
        ? _scroll.jumpTo(to)
        : _scroll.animateTo(to, duration: Motion.page, curve: Motion.curve);
  }

  final _listTop = GlobalKey();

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
    final last = chapters.where((c) => c.isRead != read).map((c) => c.index).fold(-1, math.max);
    if (read && ids.length > 1) {
      // Figma 2.56: one toast for the range and the trackers; Undo takes both back.
      final book = _bookId;
      final moved = book != null && _tracked.isNotEmpty
          ? await Trackers.chapterRead(context, book, last + 1, marked: true, toast: false).catchError((_) => false)
          : false;
      if (!mounted) return;
      // ponytail: trackers send after bt-core's 6 s undo window; Undo later than that only unmarks the chapters.
      Toast.show(
        context,
        '${ids.length} marked as read${moved ? ' · Trackers at ${last + 1}' : ''}',
        key: const Key('range-toast'),
        icon: 'history',
        undo: () {
          set(false);
          if (moved) trackerUndo(bookId: book).ignore();
        },
      );
      return;
    }
    Toast.show(
      context,
      read ? 'Marked as Read' : 'Marked as Unread',
      icon: read ? 'tick' : 'check-circle',
      undo: () => set(!read),
    );
    // Figma 2.44, 2.45: linked trackers follow the furthest chapter marked read (after the Marked toast).
    if (read && _bookId != null && _tracked.isNotEmpty) {
      if (last >= 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        if (mounted) await Trackers.chapterRead(context, _bookId!, last + 1, marked: true);
      }
    }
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

  /// Bookmark chapters (2.21, 2.22, 2.20b); Bookmarked in Sort & Filter lists them.
  Future<void> _bookmark(Iterable<ChapterItem> chapters, bool on) async {
    final ids = [for (final c in chapters) c.id];
    if (ids.isEmpty) return;
    await setChaptersBookmarked(chapterIds: Int64List.fromList(ids), on_: on);
    await _refreshBook();
    if (!mounted) return;
    Toast.show(context, on ? 'Bookmarked' : 'Removed Bookmark', icon: 'bookmark');
  }

  void _share(ChapterItem c) {
    final title = _info?.title ?? widget.title;
    const MethodChannel('booktale/screen')
        .invokeMethod<void>('share', '$title · ${c.title}${c.url == null ? '' : '\n${c.url}'}')
        .catchError((_) {});
  }

  /// Touch and hold a chapter (Figma 2.21).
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
        MenuRow(
          key: const Key('chapter-menu-bookmark'),
          label: c.bookmarked ? 'Remove Bookmark' : 'Bookmark',
          icon: 'bookmark',
          onTap: () => Navigator.of(context).pop('bookmark'),
        ),
        MenuRow(
          key: const Key('chapter-menu-share'),
          label: 'Share',
          icon: 'share',
          onTap: () => Navigator.of(context).pop('share'),
        ),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'bookmark':
        await _bookmark([c], !c.bookmarked);
      case 'share':
        _share(c);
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

  /// "514–523": the lowest and highest chapter numbers among [cs].
  static String _span(Iterable<ChapterItem> cs) {
    final n = cs.map((c) => c.index + 1);
    final (lo, hi) = (n.reduce(math.min), n.reduce(math.max));
    return lo == hi ? '$lo' : '$lo–$hi';
  }

  /// The chapter-list row under a global y, clamped to the list; null when the list isn't laid out.
  int? _rowAt(double y, int count) {
    final top = _listY();
    return top == null || count == 0 ? null : ((y - top) / 60).floor().clamp(0, count - 1);
  }

  /// Global y of the chapter list's first row (it may be scrolled off the top).
  double? _listY() {
    final list = _listTop.currentContext?.findRenderObject() as RenderSliver?;
    final view = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (list == null || view == null || !_scroll.hasClients) return null;
    return view.localToGlobal(Offset.zero).dy + list.constraints.precedingScrollExtent - _scroll.offset;
  }

  /// Start a range at [row]: [add] selects it, otherwise the drag clears what it passes over (2.54).
  void _rangeStart(int row, double y, {required bool add}) {
    final visible = _visible();
    Haptic.tick();
    setState(() {
      _sel ??= {};
      _drag = _RangeDrag(visible, row, add, {..._sel!});
      _dragY = y;
      _applyDrag(row);
    });
  }

  void _applyDrag(int to) {
    final d = _drag!;
    d.to = to;
    final ids = [for (var k = math.min(d.from, to); k <= math.max(d.from, to); k++) _chapters[d.visible[k]].id];
    _sel = {...d.base};
    d.add ? _sel!.addAll(ids) : _sel!.removeAll(ids);
  }

  void _rangeMove(double y) {
    final d = _drag;
    if (d == null) return;
    _dragY = y;
    final row = _rowAt(y, d.visible.length);
    if (row != null && row != d.to) Haptic.tick();
    setState(() => row != null ? _applyDrag(row) : null);
    // Near the top or bottom the list scrolls on by itself, faster the closer the finger (2.54).
    final h = MediaQuery.sizeOf(context).height;
    final pad = MediaQuery.paddingOf(context);
    final up = pad.top + 140 - y, down = y - (h - pad.bottom - 170);
    final speed = up > 0 ? -up : (down > 0 ? down : 0.0);
    _autoScroll?.cancel();
    if (speed == 0) return;
    _autoScroll = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_scroll.hasClients || _drag == null) return _autoScroll?.cancel();
      final p = _scroll.position;
      final to = (p.pixels + speed.clamp(-120, 120) / 6).clamp(p.minScrollExtent, p.maxScrollExtent);
      if (to == p.pixels) return;
      _scroll.jumpTo(to);
      final row = _rowAt(_dragY!, _drag!.visible.length);
      if (row != null && row != _drag!.to) setState(() => _applyDrag(row));
    });
  }

  void _rangeEnd() {
    _autoScroll?.cancel();
    if (_drag != null) setState(() => _drag = null);
  }

  /// Two-finger drag down the list (2.53): enters select mode and selects the rows the fingers pass.
  var _scrub = false; // a finger is on the fast-scroll bar

  void _fingerDown(PointerDownEvent e) {
    // Two fingers land together; a finger down longer than that isn't half of this touch (and a lost lift can't
    // leave the list locked).
    final now = DateTime.now(); // not e.timeStamp: synthesized events (tests) carry none
    _downAt.removeWhere((_, t) => now.difference(t) > const Duration(milliseconds: 400));
    _fingers.removeWhere((p, _) => !_downAt.containsKey(p));
    _downAt[e.pointer] = now;
    _fingers[e.pointer] = e.position;
    // On the fast-scroll bar (2.50): each frame of the drag brings a screenful of new rows, so build only those on
    // screen, without their tap, hold and swipe, until the finger lifts.
    if (_sel == null &&
        _tab == 0 &&
        e.localPosition.dx > (_listKey.currentContext?.size?.width ?? MediaQuery.sizeOf(context).width) - 24) {
      setState(() => _scrub = true);
    }
    if (_fingers.length == 2 && _tab == 0 && _chapters.isNotEmpty) {
      _twoFrom = _mid();
      setState(() => _lockScroll = true);
    }
  }

  Offset _mid() => _fingers.values.reduce((a, b) => a + b) / _fingers.length.toDouble();

  void _fingerMove(PointerMoveEvent e) {
    if (!_fingers.containsKey(e.pointer)) return;
    _fingers[e.pointer] = e.position;
    final from = _twoFrom;
    if (_fingers.length != 2 || from == null) return;
    final y = _mid().dy;
    if (_drag != null) return _rangeMove(y);
    if ((y - from.dy).abs() < 16) return;
    final top = _listY(); // only on the rows, not the header above them
    final row = _rowAt(from.dy, _visible().length);
    if (top == null || row == null || from.dy < top) return;
    _rangeStart(row, y, add: true);
    _drag!.two = true;
    _rangeMove(y);
  }

  void _fingerUp(PointerEvent e) {
    _fingers.remove(e.pointer);
    _downAt.remove(e.pointer);
    if (_fingers.length < 2) {
      _twoFrom = null;
      if (_drag?.two ?? false) _rangeEnd();
    }
    if (_fingers.isEmpty && _lockScroll) setState(() => _lockScroll = false);
    if (_fingers.isEmpty && _scrub) setState(() => _scrub = false);
  }

  /// Touch and hold a row in select mode (2.57).
  Future<void> _selectMenu(int n, List<int> visible, Rect anchor) async {
    // Up to Here: from the nearest selected row above (or the top) down to this one.
    var from = n - 1;
    while (from > 0 && !_sel!.contains(_chapters[visible[from]].id)) {
      from--;
    }
    from = math.max(from, 0);
    final upTo = [for (var k = from; k <= n; k++) _chapters[visible[k]]];
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 236,
      items: (context) => [
        MenuRow(
          key: const Key('select-up-to-here'),
          label: 'Select Up to Here',
          detail: 'Selects ${_span(upTo)}',
          color: Paper.accent,
          onTap: () => Navigator.of(context).pop('up'),
        ),
        MenuRow(
          key: const Key('select-all-below'),
          label: 'Select All Below',
          onTap: () => Navigator.of(context).pop('below'),
        ),
        MenuRow(
          key: const Key('select-all-unread'),
          label: 'Select All Unread',
          onTap: () => Navigator.of(context).pop('unread'),
        ),
      ],
    );
    if (v == null || !mounted || _sel == null) return;
    setState(
      () => _sel!.addAll(switch (v) {
        'up' => upTo.map((c) => c.id),
        'below' => [for (var k = n; k < visible.length; k++) _chapters[visible[k]].id],
        _ => [
          for (final i in visible)
            if (!_chapters[i].isRead) _chapters[i].id,
        ],
      }),
    );
  }

  /// Range bar (Novel/Range Bar): its pill is the last action used on a range, kept per novel.
  String get _rangeKey => 'novel.range.${_bookId ?? 0}';
  String get _lastRange => appPref(key: _rangeKey) ?? 'read';

  /// Select-mode bar actions (Figma 2.20); each ends select mode.
  Future<void> _act(String id) async {
    final chosen = _selected;
    setState(() => _sel = null);
    if (chosen.length > 1 && const {'read', 'download', 'bookmark'}.contains(id) && id != _lastRange) {
      setAppPref(key: _rangeKey, value: id).ignore();
    }
    switch (id) {
      case 'bookmark':
        await _bookmark(chosen, !chosen.every((c) => c.bookmarked));
      case 'download':
        _download(chosen.where((c) => !c.downloaded).toList());
      case 'read':
        await _mark(chosen, true);
      case 'unread':
        await _mark(chosen, false);
    }
  }

  /// Select-mode More (Figma 2.20b).
  Future<void> _selectMore(BuildContext button) async {
    final chosen = _selected;
    final v = await showPopover<String>(
      context,
      anchor: rectOf(button),
      above: true,
      width: 260,
      items: (context) => [
        if (chosen.length > 1)
          MenuRow(
            key: const Key('select-menu-unread'),
            label: 'Mark as Unread',
            icon: 'check-circle',
            onTap: () => Navigator.of(context).pop('unread'),
          ),
        MenuRow(
          key: const Key('select-menu-previous'),
          label: 'Mark Previous as Read',
          icon: 'tick-double',
          onTap: () => Navigator.of(context).pop('previous'),
        ),
        MenuRow(
          key: const Key('select-menu-bookmark'),
          label: chosen.every((c) => c.bookmarked) ? 'Remove Bookmark' : 'Bookmark',
          icon: 'bookmark',
          onTap: () => Navigator.of(context).pop('bookmark'),
        ),
        if (chosen.any((c) => c.downloaded))
          MenuRow(
            key: const Key('select-menu-export'),
            label: 'Export as EPUB',
            icon: 'book',
            onTap: () => Navigator.of(context).pop('export'),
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
    if (v == 'unread') await _mark(chosen, false);
    if (v == 'previous') await _mark(_before(chosen), true);
    if (v == 'delete') await _deleteDownloads(chosen);
    if (v == 'bookmark') await _bookmark(chosen, !chosen.every((c) => c.bookmarked));
    if (v == 'export') await _export(chosen.toList());
  }

  /// Download sheet (Figma 2.23): sizes from this novel's downloaded chapters, Custom Amount (2.47), Choose
  /// Chapters (select mode, 2.20).
  Future<void> _downloadSheet() async {
    final from = _book?.currentChapterIndex ?? 0;
    List<ChapterItem> missing(Iterable<ChapterItem> cs) => cs.where((c) => !c.downloaded).toList();
    final ahead = missing(_chapters.skip(from));
    final have = _bookId == null
        ? const <DownloadedChapter>[]
        : await bookDownloads(bookId: _bookId!).catchError((_) => <DownloadedChapter>[]);
    final avg = have.isEmpty ? null : have.fold<int>(0, (a, d) => a + d.bytes.toInt()) / have.length;
    String size(int n) {
      if (avg == null) return '';
      final mb = avg * n / 1e6;
      return mb < 1 ? '${(avg * n / 1e3).round()} KB' : '${mb.round()} MB';
    }

    final options = [
      ('Next 5 Chapters', ahead.take(5).toList()),
      ('Next 10 Chapters', ahead.take(10).toList()),
      ('Custom Amount', null),
      ('All Unread', missing(_chapters.where((c) => !c.isRead))),
      ('All Chapters', missing(_chapters)),
      ('Choose Chapters', null),
    ];
    if (!mounted) return;
    final title = _info?.title ?? widget.title;
    final pick = await showBtSheet<Object>(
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
                  color: chapters != null && chapters.isEmpty ? Paper.fg2 : null,
                  trailing: chapters == null
                      ? null
                      : Text(
                          chapters.isEmpty
                              ? 'Downloaded'
                              : [
                                  if (i > 2) '${chapters.length} chapter${chapters.length == 1 ? '' : 's'}',
                                  if (size(chapters.length).isNotEmpty) size(chapters.length),
                                ].join(' · '),
                          style: Txt.body.copyWith(color: Paper.fg2),
                        ),
                  onTap: chapters != null && chapters.isEmpty
                      ? null
                      : () => Navigator.of(context).pop(chapters ?? (i == 2 ? 'custom' : 'choose')),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text('Downloads continue in the background.', style: Txt.footnote),
        ],
      ),
    );
    if (!mounted) return;
    if (pick is List<ChapterItem>) _download(pick);
    if (pick == 'choose') setState(() => _sel = {});
    if (pick == 'custom') await _customAmount(ahead, size);
  }

  /// Download Custom Amount (Figma 2.47): a count from where you are, with quick picks.
  Future<void> _customAmount(List<ChapterItem> ahead, String Function(int) size) async {
    if (ahead.isEmpty) return;
    var n = math.min(50, ahead.length);
    final unread = ahead.where((c) => !c.isRead).length;
    final ok = await showBtSheet<bool>(
      context,
      title: 'Download',
      confirmKey: const Key('custom-download'),
      onConfirm: (context) async => Navigator.of(context).pop(true),
      builder: (context, setState) {
        Widget round(String t, int by, Key key) => GestureDetector(
          key: key,
          onTap: () => setState(() => n = (n + by).clamp(1, ahead.length)),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: Paper.selected, shape: BoxShape.circle),
            child: Center(child: Text(t, style: Txt.section)),
          ),
        );
        Widget chip(String label, int value) => GestureDetector(
          onTap: () => setState(() => n = value.clamp(1, ahead.length)),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: n == value ? Paper.inverse : Paper.panel,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Center(
              child: Text(label, style: Txt.subhead.copyWith(color: n == value ? Paper.onInverse : Paper.fg)),
            ),
          ),
        );
        final first = ahead.first.index + 1, last = ahead[n - 1].index + 1;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                round('–', -5, const Key('custom-less')),
                const SizedBox(width: 28),
                Column(
                  children: [
                    Text('$n', key: const Key('custom-count'), style: Txt.largeTitle.copyWith(fontSize: 40)),
                    Text('chapters', style: Txt.footnote),
                  ],
                ),
                const SizedBox(width: 28),
                round('+', 5, const Key('custom-more')),
              ],
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final v in const [25, 50, 100])
                  if (v < ahead.length) chip('$v', v),
                if (unread > 0) chip('All $unread unread', unread),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Chapters $first – $last, starting after where you are.${size(n).isEmpty ? '' : ' About ${size(n)}.'}',
              textAlign: TextAlign.center,
              style: Txt.footnote,
            ),
          ],
        );
      },
    );
    if (ok == true && mounted) _download(ahead.take(n).toList());
  }

  /// Queue the chapters; the download worker fetches them, also with the app closed (Figma 7.16).
  Future<void> _download(List<ChapterItem> chapters) async {
    if (chapters.isEmpty) return;
    await startDownloads(chapters.map((c) => c.id));
    if (!mounted) return;
    Toast.show(context, 'Downloading ${chapters.length} chapter${chapters.length == 1 ? '' : 's'}', icon: 'download');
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
      ZoomRoute(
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
          label: 'New Shelf',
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
  /// source to search; with only one, the menu offers Open in Browser.
  Future<void> _sourceMenu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 260,
      items: (context) => [
        MenuLabel('Reading from ${widget.source.name}'),
        if (_bookId != null)
          MenuRow(
            key: const Key('source-move'),
            label: 'Move to New Source',
            icon: 'sort',
            onTap: () => Navigator.of(context).pop('move'),
          ),
        MenuRow(
          key: const Key('source-find'),
          label: 'Find on Other Sources',
          icon: 'search',
          onTap: () => Navigator.of(context).pop('find'),
        ),
        MenuRow(
          key: const Key('source-open'),
          label: 'Open in Browser',
          icon: 'globe',
          onTap: () => Navigator.of(context).pop('open'),
        ),
      ],
    );
    if (v == 'open') await openInBrowser(widget.url);
    if (v == 'move') await _move();
    if (v == 'find' && mounted) {
      await Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: (_) => SearchPage(query: _info?.title ?? widget.title)));
    }
  }

  /// Move to New Source (2.12–2.14); on success the page reopens on the new source.
  Future<void> _move() async {
    final to = await showMoveSource(
      context,
      bookId: _bookId!,
      title: _info?.title ?? widget.title,
      current: widget.source,
      chapters: math.max(_chapters.length, _info?.chapterCount ?? 0),
      reading: _book?.currentChapterIndex ?? 0,
    );
    if (to == null || !mounted) return;
    final (source, url) = to;
    Navigator.of(context).pushReplacement(
      ZoomRoute<bool>(
        builder: (_) => NovelPage(source: source, url: url, title: _info?.title ?? widget.title),
      ),
    );
  }

  Future<void> _setInLibrary(bool on) async {
    if (on &&
        !await checkAlreadyInLibrary(
          context,
          source: widget.source,
          url: widget.url,
          title: _info?.title ?? widget.title,
          cover: _info?.cover ?? widget.cover,
        )) {
      final saved = await sourceNovelSaved(sourceId: widget.source.id, url: widget.url).catchError((_) => null);
      if (mounted && saved != null) setState(() => _inLibrary = saved.inLibrary);
      return;
    }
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
      done: on,
    );
    // Settings › Tracking › Show tracking when I add a novel.
    if (on && (appPref(key: 'track.onadd') ?? 'off') == 'on' && trackers.any((t) => Trackers.login(t.id) != null)) {
      await _tracking();
      return;
    }
    // Figma 0.20, 0.21: once, after the first novel is added; the Added toast shows first.
    if (on) Future<void>.delayed(const Duration(milliseconds: 1200), () => mounted ? askAfterFirstAdd(context) : null);
  }

  List<Widget> _similarSlivers(EdgeInsets pad) {
    final similar = _similar;
    final width = _listWidth;
    final cols = isTablet(context) ? 5 : 3;
    final cell = (width - 2 * _hp - (cols - 1) * 12) / cols;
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
                  ? const LoadingCat()
                  : Text('No Similar Novels Yet', style: Txt.footnote),
            ),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(_hp, 12, _hp, 12),
        sliver: SliverToBoxAdapter(child: Text('From your sources', style: Txt.headline)),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(_hp, 0, _hp, pad.bottom + 40),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 12,
            mainAxisSpacing: 20,
            mainAxisExtent: NovelCell.heightFor(context, cell, source: true),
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
    final tablet = wideTablet(context); // the split needs landscape room; a portrait tablet reads like a phone
    _hp = tablet ? 20 : 16;
    final loaded = !(_error != null && _book == null) && !(info == null && _book == null);
    // Cover, title, actions, synopsis, tags: above the chapters on phones, the left column on tablets (Figma T2.1).
    final header = <Widget>[
      _Header(
        title: info?.title ?? widget.title,
        cover: cover,
        coverPath: info?.coverPath ?? _book?.coverPath,
        author: info?.author ?? _book?.author,
        status: _status(info?.status),
        rating: info?.rating,
        source: widget.source.name,
        onSource: _sourceMenu,
        tracked: _tracked,
        onTracking: _tracking,
        onCover: () => Navigator.of(context).push(
          PageRouteBuilder<void>(
            opaque: false,
            transitionDuration: Motion.page,
            reverseTransitionDuration: Motion.page,
            pageBuilder: (_, _, _) =>
                CoverViewer(title: info?.title ?? widget.title, path: info?.coverPath ?? _book?.coverPath, url: cover),
            transitionsBuilder: (_, a, _, child) => fadeIn(a, child),
          ),
        ),
        onRating: info?.rating == null
            ? null
            : () => showRatings(context, rating: info!.rating!, count: info.ratingCount, source: widget.source.name),
        onTitleHold: (r) => _holdMenu(r, author: false),
        onAuthorHold: (r) => _holdMenu(r, author: true),
      ),
      const SizedBox(height: 20),
      if (_error != null && _book == null)
        Padding(
          padding: const EdgeInsets.only(top: 48),
          child: FailureView(error: _error!, source: widget.source.name, url: widget.url, onRetry: _load),
        )
      else if (info == null && _book == null)
        Padding(
          padding: EdgeInsets.only(top: 40),
          child: Center(child: LoadingCat()),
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
          Synopsis(text: info!.summary!, expanded: _more, onTap: () => setState(() => _more = !_more)),
        ],
        if (info != null && info.genres.isNotEmpty) ...[
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: [
                for (final (i, g) in info.genres.indexed) ...[if (i > 0) const SizedBox(width: 8), _Tag(g)],
              ],
            ),
          ),
        ],
      ],
    ];
    // Chapters / Notes / Similar and the chapter tools.
    final tools = <Widget>[
      if (loaded) ...[
        Segments(
          labels: [
            'Chapters',
            'Notes',
            if (appPref(key: 'novel.similar') == 'on') 'Similar',
          ],
          index: _tab,
          onChanged: _setTab,
        ),
        const SizedBox(height: 8),
        if (_tab == 0) ...[
          SizedBox(
            height: 44,
            child: fadeSwap(
              _sel != null ? 'select' : _query != null ? 'search' : 'tools',
              _sel != null
                ? Row(
                    children: [
                      LinkButton(
                        label: visible.every((i) => _sel!.contains(_chapters[i].id)) ? 'Deselect All' : 'Select All',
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
                      GestureDetector(
                        onTap: _goTo, // Go to Chapter (2.43)
                        child: Text(
                          // The site's total shows at once; the list fills in behind it.
                          switch (math.max(_chapters.length, _info?.chapterCount ?? 0)) {
                            1 => '1 Chapter',
                            final n => '$n Chapters',
                          },
                          key: const Key('novel-chapter-count'),
                          style: Txt.headline,
                        ),
                      ),
                      if (_missing > 0 && _downloading == 0) ...[
                        const SizedBox(width: 8),
                        Text('· $_missing missing', key: const Key('novel-missing'), style: Txt.footnote),
                      ],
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
                        LoadingCat.small(color: Paper.fg2),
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
          ),
          if (_pattern case final p? when _query == null)
            GestureDetector(
              key: const Key('novel-pattern'),
              onTap: () => showPattern(context, p, widget.source.name, _bookId!).then((_) => _refreshBook()),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(patternLine(p), style: Txt.footnote.copyWith(color: Paper.accent)),
              ),
            ),
          if (_error != null && _chapters.isEmpty)
            Padding(
              key: const Key('novel-unavailable'),
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Column(
                children: [
                  BtIcon('wifi-off', size: 26, color: Paper.fg2),
                  const SizedBox(height: 10),
                  Text('${widget.source.name} isn’t working', style: Txt.headline),
                  const SizedBox(height: 4),
                  Text('Chapters you’ve downloaded can still be read.', style: Txt.footnote),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SoftButton(label: 'Try Again', onTap: _load),
                      if (_bookId != null) ...[
                        const SizedBox(width: 10),
                        SoftButton(
                          key: const Key('novel-unavailable-move'),
                          label: 'Move to New Source',
                          on: true,
                          onTap: _move,
                        ),
                      ],
                    ],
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
    ];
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
            if (cover != null && appPref(key: 'novel.tint') == 'on') // Settings › Appearance (7.45)
              ListenableBuilder(
                listenable: _scroll,
                builder: (_, _) => _Backdrop(
                  url: cover,
                  path: info?.coverPath ?? _book?.coverPath,
                  offset: _scroll.hasClients && !tablet ? _scroll.offset : 0,
                ),
              ),
            if (!tablet)
              // Fast scroll (2.50): drag the bar at the edge through long chapter lists. Hidden in select mode,
              // where that edge drags down the checkboxes instead (2.54).
              Listener(
                onPointerDown: _fingerDown,
                onPointerMove: _fingerMove,
                onPointerUp: _fingerUp,
                onPointerCancel: _fingerUp,
                child: Scrollbar(
                  controller: _scroll,
                  interactive: _sel == null,
                  thickness: 6,
                  radius: const Radius.circular(3),
                  notificationPredicate: (n) => _sel == null && defaultScrollNotificationPredicate(n),
                  child: CustomScrollView(
                    key: _listKey,
                    controller: _scroll,
                    physics: _lockScroll ? const NeverScrollableScrollPhysics() : null,
                    scrollCacheExtent: _scrub ? const ScrollCacheExtent.pixels(0) : null, // none off screen mid-drag
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(_hp, tablet ? 16 : pad.top + 66, _hp, 0),
                        sliver: SliverList.list(
                          children: tablet ? tools : [...header, if (loaded) const SizedBox(height: 24), ...tools],
                        ),
                      ),
                      if (_tab == 1 && _book != null)
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(_hp, 0, _hp, pad.bottom + 40),
                          sliver: SliverToBoxAdapter(
                            child: _Notes(marks: _marks, chapters: _chapters, onOpen: (i) => _read(i)),
                          ),
                        ),
                      if (_tab == 2 && _book != null) ..._similarSlivers(pad),
                      if (_tab == 0)
                        SliverPadding(
                          key: _listTop,
                          padding: EdgeInsets.fromLTRB(_hp, 0, _hp, pad.bottom + (_sel != null ? 140 : 40)),
                          sliver: SliverFixedExtentList.builder(
                            itemCount: visible.length,
                            itemExtent: 60,
                            itemBuilder: (context, n) {
                              final i = visible[n];
                              final c = _chapters[i];
                              final row = _ChapterRow(
                                key: Key('chapter-$i'),
                                chapter: c,
                                numbersOnly: _numbersOnly,
                                current: i == reading,
                                checked: _sel?.contains(c.id),
                                onTap: () => _sel == null ? _read(i) : _toggle(c),
                                onHold: (r) => _sel == null ? _chapterMenu(c, r) : _selectMenu(n, visible, r),
                                onRangeStart: (y) => _rangeStart(n, y, add: !_sel!.contains(c.id)),
                                onRangeMove: _rangeMove,
                                onRangeEnd: _rangeEnd,
                                bare: _scrub,
                              );
                              if (_sel != null || _scrub) return row;
                              // Swipe Actions (Figma 2.22): right for Download (or Bookmark once downloaded), left for Read.
                              return Swipe(
                                id: 'novel-chapter-${c.id}',
                                start: c.downloaded
                                    ? SwipeAction(
                                        c.bookmarked ? 'Unmark' : 'Bookmark',
                                        'bookmark',
                                        () => _bookmark([c], !c.bookmarked),
                                      )
                                    : SwipeAction('Download', 'download', () => _download([c]), dark: true),
                                end: SwipeAction(
                                  c.isRead ? 'Unread' : 'Read',
                                  c.isRead ? 'eye' : 'tick',
                                  () => _mark([c], !c.isRead),
                                ),
                                child: row,
                              );
                            },
                          ),
                        ),
                      if (_tab == 0 && _restFailed && _sel == null)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(_hp, 0, _hp, pad.bottom + 40),
                            child: Row(
                              key: const Key('novel-rest-failed'),
                              children: [
                                Expanded(child: Text('Couldn’t load the rest of the chapters.', style: Txt.footnote)),
                                LinkButton(label: 'Try Again', onTap: () => _loadRest(_bookId!, _restFrom)),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (tablet) ...[
              // Tablet (Figma T2.1): the novel on the left, its chapters in a raised panel on the right.
              Positioned(
                left: 24 + pad.left,
                top: 0,
                bottom: 0,
                width: 400,
                child: ListView(
                  padding: EdgeInsets.only(top: pad.top + 76, bottom: pad.bottom + 24),
                  children: header,
                ),
              ),
              Positioned(
                left: 24 + pad.left + 400 + 24,
                top: pad.top + 72,
                right: 24 + pad.right,
                bottom: 8 + pad.bottom,
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(28)),
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    removeBottom: true,
                    child:
                        // Fast scroll (2.50): drag the bar at the edge through long chapter lists. Hidden in select mode,
                        // where that edge drags down the checkboxes instead (2.54).
                        Listener(
                          onPointerDown: _fingerDown,
                          onPointerMove: _fingerMove,
                          onPointerUp: _fingerUp,
                          onPointerCancel: _fingerUp,
                          child: Scrollbar(
                            controller: _scroll,
                            interactive: _sel == null,
                            thickness: 6,
                            radius: const Radius.circular(3),
                            notificationPredicate: (n) => _sel == null && defaultScrollNotificationPredicate(n),
                            child: CustomScrollView(
                              key: _listKey,
                              controller: _scroll,
                              physics: _lockScroll ? const NeverScrollableScrollPhysics() : null,
                              scrollCacheExtent: _scrub
                                  ? const ScrollCacheExtent.pixels(0)
                                  : null, // none off screen mid-drag
                              slivers: [
                                SliverPadding(
                                  padding: EdgeInsets.fromLTRB(_hp, tablet ? 16 : pad.top + 66, _hp, 0),
                                  sliver: SliverList.list(
                                    children: tablet
                                        ? tools
                                        : [...header, if (loaded) const SizedBox(height: 24), ...tools],
                                  ),
                                ),
                                if (_tab == 1 && _book != null)
                                  SliverPadding(
                                    padding: EdgeInsets.fromLTRB(_hp, 0, _hp, pad.bottom + 40),
                                    sliver: SliverToBoxAdapter(
                                      child: _Notes(marks: _marks, chapters: _chapters, onOpen: (i) => _read(i)),
                                    ),
                                  ),
                                if (_tab == 2 && _book != null) ..._similarSlivers(pad),
                                if (_tab == 0)
                                  SliverPadding(
                                    key: _listTop,
                                    padding: EdgeInsets.fromLTRB(_hp, 0, _hp, pad.bottom + (_sel != null ? 140 : 40)),
                                    sliver: SliverFixedExtentList.builder(
                                      itemCount: visible.length,
                                      itemExtent: 60,
                                      itemBuilder: (context, n) {
                                        final i = visible[n];
                                        final c = _chapters[i];
                                        final row = _ChapterRow(
                                          key: Key('chapter-$i'),
                                          chapter: c,
                                          numbersOnly: _numbersOnly,
                                          current: i == reading,
                                          checked: _sel?.contains(c.id),
                                          onTap: () => _sel == null ? _read(i) : _toggle(c),
                                          onHold: (r) => _sel == null ? _chapterMenu(c, r) : _selectMenu(n, visible, r),
                                          onRangeStart: (y) => _rangeStart(n, y, add: !_sel!.contains(c.id)),
                                          onRangeMove: _rangeMove,
                                          onRangeEnd: _rangeEnd,
                                          bare: _scrub,
                                        );
                                        if (_sel != null || _scrub) return row;
                                        // Swipe Actions (Figma 2.22): right for Download (or Bookmark once downloaded), left for Read.
                                        return Swipe(
                                          id: 'novel-chapter-${c.id}',
                                          start: c.downloaded
                                              ? SwipeAction(
                                                  c.bookmarked ? 'Unmark' : 'Bookmark',
                                                  'bookmark',
                                                  () => _bookmark([c], !c.bookmarked),
                                                )
                                              : SwipeAction('Download', 'download', () => _download([c]), dark: true),
                                          end: SwipeAction(
                                            c.isRead ? 'Unread' : 'Read',
                                            c.isRead ? 'eye' : 'tick',
                                            () => _mark([c], !c.isRead),
                                          ),
                                          child: row,
                                        );
                                      },
                                    ),
                                  ),
                                if (_tab == 0 && _restFailed && _sel == null)
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: EdgeInsets.fromLTRB(_hp, 0, _hp, pad.bottom + 40),
                                      child: Row(
                                        key: const Key('novel-rest-failed'),
                                        children: [
                                          Expanded(
                                            child: Text('Couldn’t load the rest of the chapters.', style: Txt.footnote),
                                          ),
                                          LinkButton(label: 'Try Again', onTap: () => _loadRest(_bookId!, _restFrom)),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                  ),
                ),
              ),
            ],
            const Positioned(top: 0, left: 0, right: 0, child: TopFade()),
            Positioned(
              top: pad.top + 6,
              left: 16,
              child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).pop(_inLibrary)),
            ),
            if (_sel != null)
              Positioned(left: tablet ? 448 + pad.left : 0, right: 0, bottom: 0, height: 150 + pad.bottom, child: const BottomFade()),
            if (_drag case final d? when _dragY != null)
              Positioned(
                top: _dragY! - 26,
                right: 72,
                child: IgnorePointer(
                  child: _CountBubble(
                    count: (d.to - d.from).abs() + 1,
                    span: _span([
                      for (var k = math.min(d.from, d.to); k <= math.max(d.from, d.to); k++) _chapters[d.visible[k]],
                    ]),
                  ),
                ),
              ),
            if (_sel != null && _sel!.length > 1)
              Positioned(
                // Tablet: under the chapters panel (Figma T2.1).
                left: tablet ? 24 + pad.left + 400 + 24 + 12 : 16,
                right: tablet ? 24 + pad.right + 12 : 16,
                bottom: barBottom(context),
                child: _RangeBar(
                  label: [
                    // "Chapters 512–523" only when the selection is one unbroken run.
                    if (_selected case final s when s.length == (s.last.index - s.first.index).abs() + 1)
                      'Chapters ${_span(s)}',
                    '${_sel!.length} selected',
                  ].join(' · '),
                  last: _lastRange,
                  canDownload: _selected.any((c) => !c.downloaded),
                  onAction: _act,
                  onMore: _selectMore,
                ),
              )
            else
              Positioned(
                key: const Key('select-bar-slot'),
                // Tablet: under the chapters panel (Figma T2.1).
                left: tablet ? 24 + pad.left + 400 + 24 + 12 : 16,
                right: tablet ? 24 + pad.right + 12 : 16,
                bottom: barBottom(context),
                child: Leaving(child: _sel == null ? null : SelectBar(
                  count: _sel!.length,
                  onAction: _act,
                  onMore: _selectMore,
                  items: [
                    ('download', 'Download', 'download', _selected.any((c) => !c.downloaded), null),
                    ('read', 'Mark as Read', 'tick', true, null),
                    ('unread', 'Mark as Unread', 'check-circle', true, null),
                    ('more', 'More', 'more', true, null),
                  ],
                )),
              ),
            if (_bookId != null && aiOn)
              Positioned(
                top: pad.top + 6,
                right: _chapters.isNotEmpty ? 70 : 16,
                child: GlassButton(key: const Key('novel-ai'), icon: 'sparkles', label: 'AI', onTap: _ai),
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
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Paper.bg.withValues(alpha: 0.15), Paper.bg.withValues(alpha: 0.6), Paper.bg],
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
    this.rating,
    required this.source,
    required this.onSource,
    required this.onCover,
    this.onRating,
    required this.onTitleHold,
    required this.onAuthorHold,
    this.tracked = const [],
    this.onTracking,
  });

  final List<String> tracked;
  final VoidCallback? onTracking;
  final String title;
  final String? cover, coverPath, author, status;
  final double? rating;
  final String source;
  final void Function(Rect anchor) onSource, onTitleHold, onAuthorHold;
  final VoidCallback onCover;
  final VoidCallback? onRating;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      GestureDetector(
        key: const Key('novel-cover'),
        onTap: onCover,
        child: SizedBox(
          width: 120,
          height: 180,
          child: BookCover(title: title, path: coverPath, url: cover),
        ),
      ),
      const SizedBox(width: 16),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Builder(
              builder: (b) => GestureDetector(
                onLongPress: () => onTitleHold(rectOf(b).inflate(8)),
                child: Text(
                  title,
                  key: const Key('novel-title'),
                  style: Txt.novelTitleL,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (author != null) ...[
              const SizedBox(height: 6),
              Builder(
                builder: (b) => GestureDetector(
                  key: const Key('novel-author'),
                  onLongPress: () {
                    final r = rectOf(b); // room for the 14 pt person icon on the left (Figma 2.7)
                    onAuthorHold(Rect.fromLTRB(r.left - 28, r.top - 5, r.right + 10, r.bottom + 5));
                  },
                  child: Text(author!, style: Txt.footnote, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
            if (status != null || rating != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  if (status != null) Text(status!, style: Txt.footnote),
                  if (status != null && rating != null) Text(' · ', style: Txt.footnote),
                  if (rating != null)
                    GestureDetector(
                      key: const Key('novel-rating'),
                      behavior: HitTestBehavior.opaque,
                      onTap: onRating,
                      child: Row(
                        children: [
                          BtIcon('star', size: 13, color: Paper.fg2),
                          const SizedBox(width: 3),
                          Text(ratingText(rating!), style: Txt.footnote),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Flexible(
                  child: Builder(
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
                            Flexible(
                              child: Text(
                                source,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Txt.caption.copyWith(color: Paper.fg, fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)]),
                              ),
                            ),
                            const SizedBox(width: 5),
                            const BtIcon('chev-down', size: 14),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (onTracking != null) ...[
              const SizedBox(height: 8),
              // Tracking under the source, so it's easy to find (was only in the ••• menu).
              GestureDetector(
                key: const Key('novel-tracking'),
                onTap: onTracking,
                child: Container(
                  height: 28,
                  padding: EdgeInsets.only(left: tracked.isEmpty ? 10 : 4, right: 10),
                  decoration: BoxDecoration(
                    color: tracked.isEmpty ? Paper.selected : Paper.accentTint,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (tracked.isEmpty)
                        const BtIcon('bookmark', size: 15)
                      else
                        trackerChips(tracked, size: 20, ring: Paper.bg),
                      const SizedBox(width: 5),
                      Text(
                        tracked.isEmpty ? 'Track' : 'Tracking',
                        style: Txt.caption.copyWith(
                          color: tracked.isEmpty ? Paper.fg : Paper.accent,
                          fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)],
                        ),
                      ),
                    ],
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
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: Paper.inverse, borderRadius: BorderRadius.circular(24)),
      // "Continue Chapter 6173" shrinks a little instead of touching the edges.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(label, style: Txt.button.copyWith(color: Paper.onInverse), maxLines: 1),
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
    this.numbersOnly = false,
    required this.current,
    required this.checked,
    required this.onTap,
    required this.onHold,
    this.onRangeStart,
    this.onRangeMove,
    this.onRangeEnd,
    this.bare = false,
  });

  /// While the scroll bar is dragged: the row as drawn, without its tap and hold (a frame builds a dozen new rows).
  final bool bare;

  /// Select mode: a vertical drag that starts on the checkbox column selects a range (2.54); global y.
  final ValueChanged<double>? onRangeStart, onRangeMove;
  final VoidCallback? onRangeEnd;

  final ChapterItem chapter;
  final bool current, numbersOnly;

  /// Select mode: whether the row is selected; null outside select mode.
  final bool? checked;
  final VoidCallback onTap;
  final void Function(Rect row) onHold;

  @override
  Widget build(BuildContext context) {
    final card = current && checked == null; // the chapter being read: accent-tint card (Figma 2.1)
    final date = chapter.date == null ? null : _when(chapter.date!);
    final state = current ? 'Reading' : (chapter.downloaded ? 'Downloaded' : null);
    final sub = [?date, ?state].join(' · ');
    final body = Container(
      padding: EdgeInsets.symmetric(horizontal: card ? 12 : 0),
      decoration: BoxDecoration(
        color: card || checked == true ? Paper.accentTint : null,
        borderRadius: card ? BorderRadius.circular(14) : null,
        border: card ? null : Border(bottom: BorderSide(color: Paper.sep)),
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
                Row(
                  children: [
                    if (chapter.bookmarked)
                      Padding(
                        padding: EdgeInsets.only(right: 4),
                        child: BtIcon('bookmark', size: 14, color: Paper.accent),
                      ),
                    Flexible(
                      child: Text(
                        numbersOnly ? 'Chapter ${chapter.index + 1}' : chapter.title,
                        style: Txt.body.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)],
                          color: chapter.isRead && !current ? Paper.fg2 : Paper.fg,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    sub,
                    style: current
                        ? Txt.caption.copyWith(color: Paper.accent, fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)])
                        : Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
                  ),
                ],
              ],
            ),
          ),
          if (checked != null)
            // Figma 2.20 check: empty ring, or accent disc with a tick. The whole column is the drag handle (2.54);
            // a vertical drag here wins over the list's scroll, a tap still toggles the row.
            GestureDetector(
              key: Key('check-${chapter.index}'),
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: (d) => onRangeStart?.call(d.globalPosition.dy),
              onVerticalDragUpdate: (d) => onRangeMove?.call(d.globalPosition.dy),
              onVerticalDragEnd: (_) => onRangeEnd?.call(),
              onVerticalDragCancel: () => onRangeEnd?.call(),
              child: Container(
                width: 52,
                height: 60,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 4),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: checked! ? Paper.accent : null,
                    border: checked! ? null : Border.all(color: Paper.fg2, width: 1.5),
                  ),
                  child: checked! ? Center(child: BtIcon('tick', size: 14, color: Paper.onInverse)) : null,
                ),
              ),
            )
          else if (current)
            const SizedBox()
          else if (chapter.isRead)
            Padding(
              padding: EdgeInsets.only(left: 12),
              child: BtIcon('tick', size: 20, color: Paper.fg2),
            )
          else if (!chapter.downloaded)
            Padding(
              padding: EdgeInsets.only(left: 12),
              child: BtIcon('cloud-download', size: 20, color: Paper.fg2),
            ),
        ],
      ),
    );
    if (bare) return body;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: () => onHold(rectOf(context)),
      child: body,
    );
  }
}

/// "9h ago" within a day, then "Yesterday", "3 days ago", "Nov 11" (Figma 2.1 rows).
String _when(int secs) {
  final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(secs * 1000));
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours}h ago';
  return dayLabel(secs);
}

/// Synopsis (Figma 2.1, 2.9): four lines of Newsreader with an inline accent "More"; tap to expand.
class Synopsis extends StatelessWidget {
  const Synopsis({super.key, required this.text, required this.expanded, required this.onTap, this.style});

  final String text;
  final bool expanded;
  final VoidCallback onTap;

  /// Null = the novel page's Newsreader.
  final TextStyle? style;

  TextStyle get _style => style ?? TextStyle(fontFamily: Txt.book, fontSize: 16, height: 1.5, color: Paper.fg2);
  static final _more = Txt.subhead.copyWith(color: Paper.accent, fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)], height: 24 / 14);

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
      return Padding(
        padding: EdgeInsets.only(top: 40),
        child: Center(child: LoadingCat()),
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
                                  style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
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
                        }, style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)])),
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
                label: 'Notify Me When It Arrives',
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

/// A range being dragged out: the list order it started in, the row it started on, and the selection before it.
class _RangeDrag {
  _RangeDrag(this.visible, this.from, this.add, this.base) : to = from;

  final List<int> visible;
  final int from;
  final bool add;
  final Set<int> base;
  int to;
  var two = false; // started by two fingers (2.53): ends when one lifts
}

/// Count bubble beside the finger while dragging a range (Figma 2.54): "10 chapters" over "514–523".
class _CountBubble extends StatelessWidget {
  const _CountBubble({required this.count, required this.span});

  final int count;
  final String span;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('range-bubble'),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    decoration: BoxDecoration(
      color: Paper.inverse,
      borderRadius: BorderRadius.circular(14),
      boxShadow: Paper.glassShadow,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$count chapter${count == 1 ? '' : 's'}', style: Txt.headline.copyWith(color: Paper.onInverse)),
        Text(span, style: Txt.caption.copyWith(color: Paper.onInverse.withValues(alpha: 0.7))),
      ],
    ),
  );
}

/// Novel/Range Bar (Figma 2.55): replaces the select toolbar once two or more chapters are selected. The pill
/// is [last], the action last used on a range; the other two and More sit beside it.
class _RangeBar extends StatelessWidget {
  const _RangeBar({
    required this.label,
    required this.last,
    required this.canDownload,
    required this.onAction,
    required this.onMore,
  });

  final String label, last;
  final bool canDownload;
  final ValueChanged<String> onAction;
  final void Function(BuildContext button) onMore;

  static const _actions = {
    'read': ('Mark as Read', 'Read', 'tick'),
    'download': ('Download', 'Download', 'download'),
    'bookmark': ('Bookmark', 'Bookmark', 'bookmark'),
  };

  @override
  Widget build(BuildContext context) {
    final pill = _actions.containsKey(last) ? last : 'read';
    bool on(String id) => id != 'download' || canDownload;
    Widget small(String id, String text, String icon) => Builder(
      builder: (button) => Semantics(
        button: true,
        enabled: on(id),
        child: GestureDetector(
          key: Key('range-$id'),
          behavior: HitTestBehavior.opaque,
          onTap: on(id) ? () => id == 'more' ? onMore(button) : onAction(id) : null,
          child: Opacity(
            opacity: on(id) ? 1 : 0.35,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BtIcon(icon, size: 20, color: Paper.fg),
                  const SizedBox(height: 2),
                  Text(text, style: Txt.label.copyWith(fontSize: 10, color: Paper.fg)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final (pillText, _, pillIcon) = _actions[pill]!;
    return Glass(
      radius: 28,
      color: Paper.raised,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              key: const Key('range-label'),
              style: Txt.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)], color: Paper.fg2),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Semantics(
                  button: true,
                  enabled: on(pill),
                  child: GestureDetector(
                    key: Key('range-pill-$pill'),
                    onTap: on(pill) ? () => onAction(pill) : null,
                    child: Opacity(
                      opacity: on(pill) ? 1 : 0.35,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(14, 10, 16, 10),
                        decoration: BoxDecoration(color: Paper.accent, borderRadius: BorderRadius.circular(20)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            BtIcon(pillIcon, size: 18, color: Paper.onInverse),
                            const SizedBox(width: 6),
                            Text(
                              pillText,
                              style: Txt.subhead.copyWith(fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)], color: Paper.onInverse),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                for (final MapEntry(key: id, value: (_, text, icon)) in _actions.entries)
                  if (id != pill) small(id, text, icon),
                small('more', 'More', 'more'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
