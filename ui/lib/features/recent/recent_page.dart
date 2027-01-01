import 'dart:async';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/golpo.dart';
import '../more/downloads_page.dart' show startDownloads;
import '../../src/rust/api/downloads.dart' show downloadQueue, QueueRow;
import '../../theme/liquid.dart' show Leaving;
import '../../theme/paper.dart';
import '../../theme/swipe_tabs.dart';
import '../../src/rust/api/sources.dart' show SourceFailure, SourceProblem;
import '../library/library_page.dart' show BookCover, libraryChanged, openBook;
import '../reader/reader_page.dart';
import 'problems_page.dart';
import '../trackers/trackers.dart' show Trackers;
import 'update_settings.dart';

/// Unread new chapters, for the Recent tab badge (Figma 1.1).
final recentBadge = ValueNotifier(0);

/// Recent (Figma 4.1–4.8, 4.19, 4.27): New chapters found by update checks, and reading History.
class RecentPage extends StatefulWidget {
  const RecentPage({super.key, required this.visible, required this.onBrowse, required this.selecting});

  /// Select mode is on: the shell hides its tab bar for the select toolbar.
  final ValueNotifier<bool> selecting;

  /// The tab is on screen: lists reload when it comes back.
  final bool visible;
  final VoidCallback onBrowse;

  @override
  State<RecentPage> createState() => RecentPageState();
}

class RecentPageState extends State<RecentPage> {
  var _tab = 0;
  List<NewGroup>? _new;
  List<HistoryItem>? _history;
  var _paused = false; // Pause History (4.25)
  String? _historyQuery; // Search History (4.21); null = not searching
  final _historyField = TextEditingController();
  int? _checked;
  int _targets = 0;
  final _edge = ValueNotifier(false); // scrolled past the title
  (int, int)? _progress; // checking i of n
  List<UpdateProblemItem> _problems = const [];
  final _open = <int>{}; // expanded cards by book id

  /// Tablet: the novel shown in the detail panel (Figma T4.1); the first one until another is picked.
  int? _pick;
  Set<int>? _sel; // selected chapter ids (4.17); null = not selecting
  Map<int, QueueRow> _queue = const {}; // download queue by book id (4.18)
  Timer? _poll; // reloads while chapters download
  var _bgPaused = false; // Android stops the background check (4.28)
  int _interval = 12;
  static var _notNow = false; // 4.29 Not Now: hidden until the app restarts
  late final _life = AppLifecycleListener(onResume: _checkPaused); // back from Android Settings

  static const _window = Duration(days: 30);

  @override
  void initState() {
    super.initState();
    libraryChanged.addListener(_changed);
    _life;
    if (widget.visible) _reload().then((_) => _autoCheck());
  }

  // ponytail: loads on first visit, not at app start; the badge shows after that until a background check lands.
  void _changed() {
    if (widget.visible) _reload();
  }

  @override
  void didUpdateWidget(RecentPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) _reload().then((_) => _autoCheck());
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_changed);
    _poll?.cancel();
    _life.dispose();
    _edge.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final since = DateTime.now().subtract(_window).millisecondsSinceEpoch ~/ 1000;
    final results = await Future.wait([
      recentNew(since: since),
      recentHistory(limit: 200),
      updatesChecked(),
      updateTargets(),
      updateProblems(),
      historyPaused(),
      downloadQueue(),
    ]);
    if (!mounted) return;
    setState(() {
      _new = results[0] as List<NewGroup>;
      _history = results[1] as List<HistoryItem>;
      _checked = (results[2] as int?);
      _targets = (results[3] as List<UpdateTarget>).length;
      _problems = results[4] as List<UpdateProblemItem>;
      _paused = results[5] as bool;
      _queue = {for (final q in results[6] as List<QueueRow>) q.bookId.toInt(): q};
      if (_open.isEmpty && _new!.isNotEmpty) _open.add(_new!.first.book.id); // newest card starts open (4.1)
    });
    // ponytail: polls every 2 s while anything downloads; a progress stream if that ever shows.
    if (_queue.isEmpty) {
      _poll?.cancel();
      _poll = null;
    } else {
      _poll ??= Timer.periodic(const Duration(seconds: 2), (_) => _reload());
    }
    recentBadge.value = [for (final g in _new!) ...g.chapters].where((c) => !c.isRead).length;
    await _checkPaused();
  }

  Future<void> _checkPaused() async {
    final s = await updateSettings();
    final paused =
        s.intervalHours > 0 &&
        (await const MethodChannel('booktale/screen').invokeMethod<bool>('updatesPaused').catchError((_) => false) ??
            false);
    if (!mounted) return;
    setState(() {
      _bgPaused = paused;
      _interval = s.intervalHours;
    });
  }

  /// Keep Checking in the Background (Figma 4.29).
  Future<void> _keepChecking() async {
    final how = switch (_interval) {
      24 => 'every day',
      168 => 'every week',
      final h => 'every $h hours',
    };
    final allow = await showModalBottomSheet<bool>(
      context: context,
      sheetAnimationStyle: sheetStyle,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0x00000000),
      barrierColor: Paper.dim,
      elevation: 0,
      builder: (context) => _KeepChecking(how: how),
    );
    if (allow == null) return;
    if (allow) {
      await const MethodChannel('booktale/screen').invokeMethod<void>('allowBackground').catchError((_) {});
    } else {
      setState(() => _notNow = true);
    }
  }

  /// Check when the tab opens if the last check is over an hour old.
  void _autoCheck() {
    // Background checks notify about new chapters (Figma 4.35); Android 13+ asks permission once there are novels to check.
    if (_targets > 0) const MethodChannel('booktale/screen').invokeMethod<void>('askNotifications').catchError((_) {});
    final last = _checked;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (widget.visible && _targets > 0 && (last == null || now - last > 3600)) _check();
  }

  /// Check every library novel from a source (4.3 Checking 12 of 86…, 4.4 Updated just now).
  Future<void> _check() async {
    if (_progress != null) return;
    final targets = await updateTargets();
    if (!mounted || targets.isEmpty) return;
    setState(() => _progress = (0, targets.length));
    for (final (i, t) in targets.indexed) {
      if (!mounted) return;
      setState(() => _progress = (i + 1, targets.length));
      try {
        await updateBook(bookId: t.bookId);
      } on SourceFailure catch (e) {
        // Offline (4.6): every other novel would fail the same way; what's on the device still shows.
        if (e.problem == SourceProblem.offline) {
          if (mounted) Toast.show(context, 'You’re offline. Check again when you’re connected.', icon: 'wifi-off');
          break;
        }
      } catch (_) {}
    }
    await updatesFinished();
    // Trackers both ways, after the chapters are in (Komikku's library-update tracker refresh).
    unawaited(Trackers.syncLibrary(targets.map((t) => t.bookId.toInt())));
    if (!mounted) return;
    setState(() => _progress = null);
    await _reload();
  }

  /// History's More menu (Figma 4.20).
  Future<void> _historyMenu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 240,
      items: (context) => [
        if (_history?.isNotEmpty ?? false)
          MenuRow(
            key: const Key('history-search'),
            label: 'Search History',
            icon: 'search',
            onTap: () => Navigator.of(context).pop('search'),
          ),
        MenuRow(
          key: const Key('history-pause'),
          label: _paused ? 'Turn Off Incognito' : 'Turn On Incognito', // the same switch as in More
          icon: _paused ? 'eye-off' : 'eye',
          onTap: () => Navigator.of(context).pop('pause'),
        ),
        if (_history?.isNotEmpty ?? false) ...[
          const MenuGap(),
          MenuRow(
            key: const Key('history-clear'),
            label: 'Clear History',
            icon: 'delete',
            color: Paper.danger,
            onTap: () => Navigator.of(context).pop('clear'),
          ),
        ],
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'search':
        _historyField.clear();
        setState(() => _historyQuery = '');
      case 'pause':
        await setHistoryPaused(on_: !_paused);
        _reload();
      case 'clear':
        final ok = await showBtDialog<bool>(
          context: context,
          barrierColor: Paper.dim,
          builder: (context) => BtAlert(
            title: 'Clear History?',
            message: 'Your place in every book is kept.',
            action: 'Clear',
            actionKey: const Key('history-clear-confirm'),
            destructive: true,
            onAction: () => Navigator.of(context).pop(true),
          ),
        );
        if (ok != true) return;
        await historyRemove();
        _reload();
    }
  }

  /// Remove from History with Undo (Figma 4.24).
  Future<void> _removeHistory(HistoryItem h) async {
    final marks = await historyRemove(bookId: h.book.id);
    await _reload();
    if (!mounted) return;
    Toast.show(
      context,
      'Removed from History',
      icon: 'delete',
      undo: () async {
        await historyRestore(marks: marks);
        _reload();
      },
    );
  }

  Future<void> _historyMark(HistoryItem h) async {
    final ids = Int64List.fromList([h.chapterId]);
    await _setRead(ids, !h.isRead);
    if (!mounted) return;
    Toast.show(
      context,
      h.isRead ? 'Marked as unread' : 'Marked as read',
      icon: h.isRead ? 'eye' : 'tick',
      undo: () => _setRead(ids, h.isRead),
    );
  }

  /// Touch and hold a History row (Figma 4.22).
  Future<void> _historyRowMenu(HistoryItem h, Rect anchor, Widget preview) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      dim: true,
      lifted: preview,
      items: (context) => [
        MenuRow(
          key: const Key('history-menu-continue'),
          label: 'Continue Reading',
          icon: 'book-open',
          onTap: () => Navigator.of(context).pop('read'),
        ),
        if (h.book.sourceId != null) // a book file has no page of its own
          MenuRow(label: 'Open Novel', icon: 'book', onTap: () => Navigator.of(context).pop('open')),
        MenuRow(
          key: const Key('history-menu-unread'),
          label: h.isRead ? 'Mark as Unread' : 'Mark as Read',
          icon: h.isRead ? 'eye' : 'tick',
          onTap: () => Navigator.of(context).pop('unread'),
        ),
        const MenuGap(),
        MenuRow(
          key: const Key('history-menu-remove'),
          label: 'Remove from History',
          icon: 'delete',
          color: Paper.danger,
          onTap: () => Navigator.of(context).pop('remove'),
        ),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'read':
        await _read(h.book);
      case 'open':
        await openBook(context, h.book);
        libraryChanged.value++;
      case 'unread':
        await _historyMark(h);
      case 'remove':
        await _removeHistory(h);
    }
  }

  Future<void> _menu(Rect anchor) async {
    if (_tab == 1) return _historyMenu(anchor);
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 240,
      items: (context) => [
        if (_new?.isNotEmpty ?? false)
          MenuRow(
            key: const Key('recent-select'),
            label: 'Select',
            icon: 'check-circle',
            onTap: () => Navigator.of(context).pop('select'),
          ),
        MenuRow(
          key: const Key('recent-check'),
          label: 'Check for Updates',
          icon: 'refresh',
          onTap: () => Navigator.of(context).pop('check'),
        ),
        if (_new?.any((g) => g.chapters.any((c) => !c.isRead)) ?? false)
          MenuRow(label: 'Mark All as Read', icon: 'tick-double', onTap: () => Navigator.of(context).pop('read')),
        const MenuGap(),
        MenuRow(
          key: const Key('recent-settings'),
          label: 'Update Settings',
          icon: 'settings',
          onTap: () => Navigator.of(context).pop('settings'),
        ),
      ],
    );
    if (v == 'check') _check();
    if (v == 'select') _selectMode(true);
    if (v == 'read') _markAll();
    if (v == 'settings' && mounted) {
      await showUpdateSettings(context, checkedAt: _checked);
      _reload();
    }
  }

  /// Update Problems (Figma 4.31), from the banner or the notification's Review.
  Future<void> openProblems() async {
    Toast.hide();
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProblemsPage()));
    _reload();
  }

  Future<void> _markAll() async {
    final ids = Int64List.fromList([
      for (final g in _new!)
        for (final c in g.chapters)
          if (!c.isRead) c.chapterId,
    ]);
    await setChaptersRead(chapterIds: ids, read: true);
    libraryChanged.value++;
    if (!mounted) return;
    Toast.show(
      context,
      '${ids.length} chapter${ids.length == 1 ? '' : 's'} marked as read',
      icon: 'tick-double',
      undo: () async {
        await setChaptersRead(chapterIds: ids, read: false);
        libraryChanged.value++;
      },
    );
  }

  /// Touch and hold a novel card (Figma 4.11).
  Future<void> _novelMenu(NewGroup g, Rect anchor, Widget preview) async {
    final unread = g.chapters.where((c) => !c.isRead).toList();
    final first = unread.firstOrNull ?? g.chapters.first;
    final missing = g.chapters.where((c) => !c.downloaded).length;
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      dim: true,
      lifted: preview,
      items: (context) => [
        MenuRow(
          key: const Key('recent-menu-open'),
          label: 'Open Novel',
          icon: 'book',
          onTap: () => Navigator.of(context).pop('open'),
        ),
        MenuRow(
          key: const Key('recent-menu-read-chapter'),
          label: 'Read Next Chapter',
          detail: first.title,
          icon: 'book-open',
          onTap: () => Navigator.of(context).pop('read'),
        ),
        const MenuGap(),
        if (missing > 0)
          MenuRow(
            key: const Key('recent-menu-download'),
            label: 'Download $missing Chapter${missing == 1 ? '' : 's'}',
            icon: 'download',
            onTap: () => Navigator.of(context).pop('download'),
          ),
        MenuRow(
          key: const Key('recent-menu-mark'),
          label: unread.isEmpty ? 'Mark as Unread' : 'Mark as Read',
          icon: unread.isEmpty ? 'eye' : 'tick-double',
          onTap: () => Navigator.of(context).pop('mark'),
        ),
        const MenuGap(),
        MenuRow(
          key: const Key('recent-menu-hide'),
          label: 'Hide from Recent',
          icon: 'eye-off',
          onTap: () => Navigator.of(context).pop('hide'),
        ),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'open':
        await openBook(context, g.book);
        libraryChanged.value++;
      case 'read':
        await _read(g.book, first.chapterIndex);
      case 'download':
        await _download(g.chapters);
      case 'mark':
        await _mark(g.chapters, unread.isNotEmpty);
      case 'hide':
        await _hide(g.book);
    }
  }

  /// Touch and hold a new chapter (Figma 4.15).
  Future<void> _chapterMenu(NewGroup g, NewChapterItem c, Rect anchor, Widget preview) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      dim: true,
      lifted: preview,
      items: (context) => [
        if (!c.downloaded)
          MenuRow(
            key: const Key('recent-chapter-download'),
            label: 'Download',
            icon: 'download',
            onTap: () => Navigator.of(context).pop('download'),
          ),
        MenuRow(
          key: const Key('recent-chapter-read'),
          label: c.isRead ? 'Mark as Unread' : 'Mark as Read',
          icon: c.isRead ? 'eye' : 'tick',
          onTap: () => Navigator.of(context).pop('read'),
        ),
        if (c.chapterIndex > 0)
          MenuRow(
            key: const Key('recent-chapter-previous'),
            label: 'Mark Previous as Read',
            icon: 'tick-double',
            onTap: () => Navigator.of(context).pop('previous'),
          ),
        MenuRow(
          key: const Key('recent-chapter-bookmark'),
          label: c.bookmarked ? 'Remove Bookmark' : 'Bookmark',
          icon: 'bookmark',
          onTap: () => Navigator.of(context).pop('bookmark'),
        ),
        const MenuGap(),
        MenuRow(
          key: const Key('recent-chapter-share'),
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
        const MethodChannel('booktale/screen')
            .invokeMethod<void>('share', [g.book.title, c.title, ?c.url].join('\n'))
            .catchError((_) {});
      case 'download':
        await _download([c]);
      case 'read':
        await _mark([c], !c.isRead);
      case 'previous':
        await _markPrevious(g.book, c);
    }
  }

  void _selectMode(bool on) {
    Toast.hide();
    setState(() {
      _sel = on ? {} : null;
      if (on) _open.addAll([for (final g in _new ?? const <NewGroup>[]) g.book.id.toInt()]);
    });
    widget.selecting.value = on;
  }

  List<NewChapterItem> get _selected => [
    for (final g in _new ?? const <NewGroup>[])
      for (final c in g.chapters)
        if (_sel!.contains(c.chapterId.toInt())) c,
  ];

  /// Select toolbar (4.17). Each action ends select mode.
  Future<void> _selectAct(String a) async {
    final chapters = _selected;
    _selectMode(false);
    switch (a) {
      case 'download':
        await _download(chapters);
      case 'read':
        await _mark(chapters, true);
      case 'bookmark':
        await _bookmark(chapters, true);
    }
  }

  Future<void> _bookmark(List<NewChapterItem> chapters, bool on) async {
    final ids = Int64List.fromList([for (final c in chapters) c.chapterId]);
    await setChaptersBookmarked(chapterIds: ids, on_: on);
    await _reload();
    if (!mounted) return;
    Toast.show(
      context,
      on ? (ids.length == 1 ? 'Bookmarked' : '${ids.length} chapters bookmarked') : 'Bookmark removed',
      icon: 'bookmark',
      undo: () async {
        await setChaptersBookmarked(chapterIds: ids, on_: !on);
        await _reload();
      },
    );
  }

  Future<void> _setRead(Int64List ids, bool read) async {
    await setChaptersRead(chapterIds: ids, read: read);
    libraryChanged.value++;
  }

  /// Mark chapters read or unread, with Undo (4.11, 4.13–4.15).
  Future<void> _mark(List<NewChapterItem> chapters, bool read) async {
    final ids = Int64List.fromList([
      for (final c in chapters)
        if (c.isRead != read) c.chapterId,
    ]);
    if (ids.isEmpty) return;
    await _setRead(ids, read);
    if (!mounted) return;
    final n = ids.length;
    Toast.show(
      context,
      n == 1 ? 'Marked as ${read ? 'read' : 'unread'}' : '$n chapters marked as ${read ? 'read' : 'unread'}',
      icon: read ? 'tick-double' : 'eye',
      undo: () => _setRead(ids, !read),
    );
  }

  /// Mark Previous as Read (4.16): every unread chapter of the novel before this one.
  Future<void> _markPrevious(BookItem book, NewChapterItem c) async {
    final ids = Int64List.fromList([
      for (final ch in await bookChapters(bookId: book.id))
        if (ch.index < c.chapterIndex && !ch.isRead) ch.id,
    ]);
    if (ids.isNotEmpty) await _setRead(ids, true);
    if (!mounted) return;
    Toast.show(
      context,
      switch (ids.length) {
        0 => 'Already read',
        1 => 'Marked as read',
        final n => '$n chapters marked as read',
      },
      icon: 'tick-double',
      undo: ids.isEmpty ? null : () => _setRead(ids, false),
    );
  }

  /// Hide from Recent (4.12): later new chapters of the novel show again.
  Future<void> _hide(BookItem book) async {
    final old = await hideFromRecent(bookId: book.id);
    libraryChanged.value++;
    if (!mounted) return;
    Toast.show(
      context,
      'Hidden from Recent',
      icon: 'eye-off',
      undo: () async {
        await setRecentHidden(bookId: book.id, at: old);
        libraryChanged.value++;
      },
    );
  }

  /// Queue chapters; the download worker fetches them (Figma 7.16).
  Future<void> _download(List<NewChapterItem> chapters) async {
    final todo = chapters.where((c) => !c.downloaded).map((c) => c.chapterId).toList();
    if (todo.isEmpty) return;
    await startDownloads(todo);
    if (!mounted) return;
    _reload(); // starts the 2 s poll, or picks up chapters that finished already
    Toast.show(context, 'Downloading ${todo.length} chapter${todo.length == 1 ? '' : 's'}', icon: 'download');
  }

  Future<void> _read(BookItem book, [int? chapter]) async {
    Toast.hide();
    await Navigator.of(context).push(
      ZoomRoute<void>(
        book: book.title,
        builder: (_) => readerFor(book, startChapter: chapter),
      ),
    );
    libraryChanged.value++;
  }

  String get _subtitle {
    if (_progress case (final i, final n)) return 'Checking $i of $n…';
    if (_new == null) return ''; // not read yet
    if (_targets == 0 && _new!.isEmpty) return ''; // the page says it
    final c = _checked;
    if (c == null) return 'Not checked yet';
    return 'Checked ${ago(c)}';
  }

  /// New (0) or History (1): the list, and on a tablet the picked novel beside it.
  Widget _page(BuildContext context, int tab, ScrollController scroll, Widget Function(Widget) still) {
    final pad = MediaQuery.paddingOf(context);
    final news = _new, history = _history;
    final list = tab == 0
        ? [
            if (_problems.isNotEmpty && _progress == null) _ProblemsBanner(problems: _problems, onReview: openProblems),
            ..._newList(news),
          ]
        : _historyList(history);
    final tablet = isTablet(context);
    final side = tablet ? 24.0 : 16.0;
    // Tablet New (Figma T4.1): novels in a 380 column, the picked one's chapters in a panel beside it.
    final picked = _split(context) && tab == 0 && _sel == null && (news?.isNotEmpty ?? false)
        ? news!.firstWhere((g) => g.book.id == _pickedId(news))
        : null;
    final listView = CatRefresh(
      // Pull to check (4.2); History has nothing to check.
      enabled: tab == 0 && _targets > 0,
      top: pad.top + 12,
      onRefresh: () {
        Haptic.tick(); // the pull caught
        return _check();
      },
      child: ListView(
        controller: scroll,
        clipBehavior: Clip.none,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(side, pad.top + 18, picked == null ? side : 0, pad.bottom + 140),
        children: [
          still(Padding(
            padding: const EdgeInsets.only(left: 4, right: 56),
            child: fadeSwap(_sel == null, Text(_sel == null ? 'Recent' : '${_sel!.length} Selected', style: Txt.largeTitle)),
          )),
          const SizedBox(height: 2),
          if (_new == null || _subtitle.isNotEmpty) // not read yet: keeps its place
            still(Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Row(
                children: [
                  if (_progress != null) ...[
                    LoadingCat.small(color: Paper.accent),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    _subtitle,
                    key: const Key('recent-subtitle'),
                    style: Txt.subhead.copyWith(color: Paper.fg2),
                  ),
                ],
              ),
            )),
          SizedBox(height: _new != null && _subtitle.isEmpty ? 17 : 11), // as Browse, which has no line here
          if (tab == 1 && _historyQuery != null)
            // Search History (4.21)
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(19)),
                    child: Row(
                      children: [
                        BtIcon('search', size: 17, color: Paper.fg2),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            key: const Key('history-search-field'),
                            controller: _historyField,
                            autofocus: true,
                            onChanged: (q) => setState(() => _historyQuery = q),
                            style: Txt.body,
                            decoration: InputDecoration.collapsed(
                              hintText: 'Search History',
                              hintStyle: Txt.body.copyWith(color: Paper.fg2),
                            ),
                          ),
                        ),
                        if (_historyQuery!.isNotEmpty)
                          GestureDetector(
                            onTap: () => setState(() {
                              _historyField.clear();
                              _historyQuery = '';
                            }),
                            child: BtIcon('close', size: 16, color: Paper.fg2),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                LinkButton(label: 'Cancel', onTap: () => setState(() => _historyQuery = null)),
              ],
            )
          else if (_sel != null)
            Align(
              alignment: Alignment.centerLeft,
              child: LinkButton(
                key: const Key('recent-select-all'),
                label: 'Select All',
                onTap: () => setState(
                  () => _sel!.addAll([
                    for (final g in _new ?? const <NewGroup>[])
                      for (final c in g.chapters) c.chapterId.toInt(),
                  ]),
                ),
              ),
            )
          else if (!_split(context))
            still(Segments(labels: const ['New', 'History'], index: _tab, onChanged: (i) => setState(() => _tab = i))),
          const SizedBox(height: 14),
          ...list,
        ],
      ),
    );
    if (picked == null) return listView;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: side + 380, child: listView),
        const SizedBox(width: 18),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(0, pad.top + 120, side, pad.bottom + 12),
            child: _NewDetail(
              group: picked,
              card: _newCard(picked, detail: true, below: _detailActions(picked)),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final tablet = isTablet(context);
    final side = tablet ? 24.0 : 16.0;
    return ColoredBox(
      color: Paper.bg,
      child: Stack(
        children: [
          SwipeTabs(
            index: _tab,
            onChanged: (i) => setState(() => _tab = i),
            edge: _edge,
            enabled: _sel == null && _historyQuery == null,
            builder: (tab, scroll, still) => _page(context, tab, scroll, still),
          ),
          if (_split(context) && _sel == null)
            // Tablet: New | History sits in the top bar, centred (Figma T4.1).
            Positioned(
              top: pad.top + 19,
              left: 0,
              right: 0,
              child: Center(
                child: SizedBox(
                  width: 380,
                  child: Segments(
                    labels: const ['New', 'History'],
                    index: _tab,
                    onChanged: (i) => setState(() => _tab = i),
                  ),
                ),
              ),
            ),
          ScrollEdge(shown: _edge, title: _sel == null ? 'Recent' : '${_sel!.length} Selected', top: 16),
          Positioned(
            top: pad.top + 16,
            right: side,
            child: _sel != null
                ? GestureDetector(
                    key: const Key('recent-select-done'),
                    onTap: () => _selectMode(false),
                    child: SizedBox(
                      height: 44,
                      child: Center(
                        child: Text('Done', style: Txt.button.copyWith(color: Paper.accent)),
                      ),
                    ),
                  )
                : Row(
                    children: [
                      // Tablet: no pull to refresh on a wide list, so Check for Updates is a button (Figma T4.1).
                      if (tablet && _tab == 0 && _targets > 0) ...[
                        GlassButton(
                          key: const Key('recent-check'),
                          icon: 'refresh',
                          iconSize: 22,
                          label: 'Check for Updates',
                          onTap: _progress == null ? _check : null,
                        ),
                        const SizedBox(width: 12),
                      ],
                      Builder(
                        builder: (b) => GlassButton(
                          key: const Key('recent-more'),
                          icon: 'more',
                          label: 'More',
                          onTap: () => _menu(rectOf(b)),
                        ),
                      ),
                    ],
                  ),
          ),
          if (_bgPaused && !_notNow && _sel == null && _tab == 0 && _targets > 0)
            // 4.28: floats 8 above the tab bar.
            Positioned(
              left: 16,
              right: 16,
              bottom: barBottom(context) + barHeight + 8,
              child: _PausedNotice(onFix: _keepChecking),
            ),
          if (_sel != null)
            Positioned(left: 0, right: 0, bottom: 0, height: 150 + pad.bottom, child: const BottomFade()),
          Positioned(
            key: const Key('select-bar-slot'), // keyed: the BottomFade before it comes and goes
            left: 16,
            right: 16,
            bottom: barBottom(context),
            child: Leaving(
              child: _sel == null
                  ? null
                  : SelectBar(
                      count: _sel!.length,
                      onAction: _selectAct,
                      onMore: (_) {},
                      items: [
                        ('download', 'Download', 'download', _selected.any((c) => !c.downloaded), null),
                        ('read', 'Mark as Read', 'tick', true, null),
                        ('bookmark', 'Bookmark', 'bookmark', true, null),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _newList(List<NewGroup>? news) {
    if (news == null) return const [];
    if (news.isEmpty) {
      // 4.8: nothing to check yet; else the library has novels but no new chapters so far.
      final empty = _targets == 0;
      return [
        Padding(
          padding: const EdgeInsets.only(top: 60),
          child: StateView(
            key: const Key('recent-empty'),
            art: const Golpo('Caught Up'),
            title: 'Nothing New Yet',
            text: 'New chapters of novels in your library show up here.',
            action: empty ? 'Browse Novels' : null,
            onAction: empty ? widget.onBrowse : null,
            primary: true,
          ),
        ),
      ];
    }
    final unread = news.any((g) => g.chapters.any((c) => !c.isRead));
    return [
      if (!unread && _progress == null)
        // 4.7
        Padding(
          key: const Key('recent-caught-up'),
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              BtIcon('check-circle', size: 16, color: Paper.fg2),
              const SizedBox(width: 6),
              Text('You’re all caught up', style: Txt.footnote),
            ],
          ),
        ),
      for (final (day, groups) in _byDay(news, (g) => g.latest)) ...[
        _DayLabel(day),
        for (final g in groups)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _newCard(g, picked: _split(context) && _sel == null ? g.book.id == _pickedId(news) : null),
          ),
      ],
    ];
  }

  /// Figma T4.1 detail: Read Next Chapter (the first unread new one) · Mark All as Read.
  Widget _detailActions(NewGroup g) {
    final unread = g.chapters.where((c) => !c.isRead).toList();
    final next = (unread.isEmpty ? g.chapters : unread).reduce((a, b) => a.chapterIndex < b.chapterIndex ? a : b);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        children: [
          Expanded(
            child: PillButton(
              key: const Key('recent-detail-read'),
              label: 'Read Next Chapter',
              onTap: () => _read(g.book, next.chapterIndex),
            ),
          ),
          if (unread.isNotEmpty) ...[
            const SizedBox(width: 10),
            SoftButton(
              key: const Key('recent-detail-mark-all'),
              label: 'Mark All as Read',
              icon: 'tick-double',
              onTap: () => _mark(g.chapters, true),
            ),
          ],
        ],
      ),
    );
  }

  /// List + detail needs a wide tablet (landscape); a portrait tablet keeps the cards that open in place.
  bool _split(BuildContext context) => wideTablet(context);

  /// The novel in the tablet detail panel: the picked one while it still has new chapters, else the first.
  int _pickedId(List<NewGroup> news) => news.any((g) => g.book.id == _pick) ? _pick! : news.first.book.id;

  /// A novel's card: on the phone it opens in place; on a tablet the list card picks ([picked]) and the
  /// [detail] panel shows the chapters.
  Widget _newCard(NewGroup g, {bool? picked, bool detail = false, Widget? below}) => _NewCard(
    below: below,
    key: Key('recent-${detail ? 'detail' : 'novel'}-${g.book.id}'),
    picked: picked,
    detail: detail,
    group: g,
    open: detail || _open.contains(g.book.id),
    onToggle: detail
        ? () => openBook(context, g.book)
        : picked != null
        ? () => setState(() => _pick = g.book.id)
        : () => setState(() => _open.contains(g.book.id) ? _open.remove(g.book.id) : _open.add(g.book.id)),
    onChapter: (c) => _read(g.book, c.chapterIndex),
    onHold: (anchor, preview) => _novelMenu(g, anchor, preview),
    onChapterHold: (c, anchor, preview) => _chapterMenu(g, c, anchor, preview),
    onDownload: _download,
    onMark: _mark,
    selected: _sel,
    queue: _queue[g.book.id.toInt()],
    onSelect: (c) => setState(
      () => _sel!.contains(c.chapterId.toInt()) ? _sel!.remove(c.chapterId.toInt()) : _sel!.add(c.chapterId.toInt()),
    ),
  );

  Future<void> _resumeHistory() async {
    await setHistoryPaused(on_: false);
    _reload();
  }

  List<Widget> _historyList(List<HistoryItem>? history) {
    if (history == null) return const [];
    if (history.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 60),
          child: StateView(
            key: const Key('history-empty'),
            art: const Golpo('Reading'),
            title: 'No Reading History',
            text: _paused
                ? 'Incognito is on. Chapters you open now won’t show up here.'
                : 'Chapters you open show up here.',
            action: _paused ? 'Turn Off Incognito' : null,
            onAction: _paused ? _resumeHistory : null,
          ),
        ),
      ];
    }
    final q = _historyQuery?.toLowerCase() ?? '';
    final shown = [
      for (final h in history)
        if (h.book.title.toLowerCase().contains(q)) h,
    ];
    if (shown.isEmpty) {
      return [
        Padding(
          // One line, high up: the keyboard and the tab bar over it leave no room for a picture.
          padding: const EdgeInsets.only(top: 24),
          child: Text(
            'No results for “${_historyQuery!}”',
            key: const Key('history-no-results'),
            textAlign: TextAlign.center,
            style: Txt.body.copyWith(color: Paper.fg2),
          ),
        ),
      ];
    }
    return [
      if (_paused && _historyQuery == null)
        // 4.25
        Container(
          key: const Key('history-paused'),
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(16)),
          child: Row(
            children: [
              BtIcon('eye-off', size: 20, color: Paper.fg2),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Incognito is on', style: Txt.subhead),
                    Text(
                      'Reading isn’t added to History.',
                      style: Txt.caption.copyWith(
                        fontWeight: FontWeight.w400,
                        fontVariations: const [FontVariation.weight(400)],
                      ),
                    ),
                  ],
                ),
              ),
              TintButton(
                key: const Key('history-resume'),
                label: 'Turn Off',
                onTap: _resumeHistory,
              ),
            ],
          ),
        ),
      for (final (day, items) in _byDay(shown, (h) => h.readAt)) ...[
        _DayLabel(day),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: _Card(
              children: [
                for (final h in items)
                  Swipe(
                    id: 'history-${h.book.id}',
                    start: SwipeAction('Remove', 'delete', () => _removeHistory(h), danger: true),
                    end: SwipeAction(h.isRead ? 'Unread' : 'Read', h.isRead ? 'eye' : 'tick', () => _historyMark(h)),
                    child: _HistoryRow(
                      key: Key('history-${h.book.id}'),
                      item: h,
                      onTap: () => _read(h.book),
                      onHold: (anchor, row) => _historyRowMenu(h, anchor, _NewCard._lifted(row, 16)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ];
  }
}

/// Items grouped under "Today", "Yesterday" or a date, keeping their order.
List<(String, List<T>)> _byDay<T>(List<T> items, int Function(T) at) {
  final out = <(String, List<T>)>[];
  for (final it in items) {
    final label = _day(at(it));
    if (out.isNotEmpty && out.last.$1 == label) {
      out.last.$2.add(it);
    } else {
      out.add((label, [it]));
    }
  }
  return out;
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String _day(int secs) {
  final at = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  return switch (days) {
    <= 0 => 'Today',
    1 => 'Yesterday',
    < 7 => _weekdays[at.weekday - 1],
    _ => '${at.day} ${_months[at.month - 1]}',
  };
}

String _clock(int secs) {
  final t = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

class _DayLabel extends StatelessWidget {
  const _DayLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 2, bottom: 12),
    child: Text(text, style: Txt.footnote),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ClipRRect(
    // clips swipe panels to the card
    borderRadius: BorderRadius.circular(20),
    child: ColoredBox(
      color: Paper.panel,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Container(height: 1, margin: const EdgeInsets.only(left: 14), color: Paper.sep),
            children[i],
          ],
        ],
      ),
    ),
  );
}

/// One novel's new chapters (Figma 4.1): cover, title, "3 new chapters", chevron; open shows the chapters.
/// Swipes (4.13, 4.14) and touch and hold (4.11, 4.15) act on the novel or one chapter.
class _NewCard extends StatelessWidget {
  const _NewCard({
    super.key,
    required this.group,
    required this.open,
    required this.onToggle,
    required this.onChapter,
    required this.onHold,
    required this.onChapterHold,
    required this.onDownload,
    required this.onMark,
    required this.selected,
    required this.queue,
    required this.onSelect,
    this.picked,
    this.detail = false,
    this.below,
  });

  /// Detail panel: what sits between the header and the chapters (the actions).
  final Widget? below;

  /// Tablet list (Figma T4.1): whether this is the novel in the detail panel; null on the phone.
  final bool? picked;

  /// Tablet detail panel: header and chapters without the card, always open.
  final bool detail;

  /// Selected chapter ids in select mode (4.17), else null.
  final Set<int>? selected;

  /// This novel's downloads, while it has some queued (4.18).
  final QueueRow? queue;
  final ValueChanged<NewChapterItem> onSelect;
  final NewGroup group;
  final bool open;
  final VoidCallback onToggle;
  final ValueChanged<NewChapterItem> onChapter;
  final void Function(Rect anchor, Widget preview) onHold;
  final void Function(NewChapterItem c, Rect anchor, Widget preview) onChapterHold;
  final ValueChanged<List<NewChapterItem>> onDownload;
  final void Function(List<NewChapterItem> chapters, bool read) onMark;

  /// The lifted row shown above the dimmed screen while its menu is open.
  static Widget _lifted(Widget row, double radius) => Container(
    decoration: BoxDecoration(
      color: Paper.panel,
      borderRadius: BorderRadius.circular(radius),
      boxShadow: Paper.glassShadow,
    ),
    child: Material(type: MaterialType.transparency, child: row),
  );

  @override
  Widget build(BuildContext context) {
    final n = group.chapters.length;
    final read = group.chapters.every((c) => c.isRead);
    final unread = group.chapters.where((c) => !c.isRead).length;
    final missing = group.chapters.any((c) => !c.downloaded);
    final b = group.book;
    final header = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Opacity(
            opacity: read ? 0.5 : 1,
            child: SizedBox(
              width: 40,
              height: 60,
              child: BookCover(title: b.title, path: b.coverPath, url: b.coverUrl),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min, // centred when lifted (4.11)
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  b.title,
                  style: Txt.novelTitleM.copyWith(color: read ? Paper.done : Paper.fg),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  queue != null
                      ? 'Downloading ${queue!.done} of ${queue!.total}'
                      : read
                      ? '$n chapter${n == 1 ? '' : 's'} · Read'
                      : '$unread new chapter${unread == 1 ? '' : 's'}',
                  style: Txt.footnote.copyWith(color: read ? Paper.done : Paper.accent),
                ),
              ],
            ),
          ),
          if (!detail)
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: Paper.selected, shape: BoxShape.circle),
              child: Center(child: BtIcon(picked != null ? 'chev-right' : (open ? 'chev-up' : 'chev-down'), size: 16)),
            ),
        ],
      ),
    );
    Widget chapterRow(NewChapterItem c) => SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                c.title,
                style: Txt.body.copyWith(color: c.isRead ? Paper.done : Paper.fg),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            if (selected case final sel?)
              _Check(on: sel.contains(c.chapterId.toInt()))
            else if (queue != null && c.download != null)
              _Status(c, queue!)
            else
              Text(ago(c.firstSeenAt), style: Txt.footnote.copyWith(color: c.isRead ? Paper.done : null)),
          ],
        ),
      ),
    );
    final bg = picked == true ? Paper.accentTint : Paper.panel;
    final rows = [
      for (final c in group.chapters)
        Swipe(
          id: 'chapter-${c.chapterId}',
          start: c.downloaded ? null : SwipeAction('Download', 'download', () => onDownload([c]), dark: true),
          end: SwipeAction(c.isRead ? 'Unread' : 'Read', c.isRead ? 'eye' : 'tick', () => onMark([c], !c.isRead)),
          child: Builder(
            builder: (cx) => GestureDetector(
              key: Key('recent-chapter-${c.chapterId}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => selected == null ? onChapter(c) : onSelect(c),
              onLongPress: selected != null ? null : () => onChapterHold(c, rectOf(cx), _lifted(chapterRow(c), 16)),
              child: ColoredBox(color: Paper.panel, child: chapterRow(c)),
            ),
          ),
        ),
    ];
    if (detail) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Builder(
            builder: (cx) => GestureDetector(
              key: const Key('recent-detail-novel'),
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              onLongPress: () => onHold(rectOf(cx), _lifted(header, 20)),
              child: header,
            ),
          ),
          ?below,
          const SizedBox(height: 18),
          Text('New', style: Txt.footnote),
          const SizedBox(height: 4),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Container(height: 1, margin: const EdgeInsets.only(left: 14), color: Paper.sep),
            rows[i],
          ],
        ],
      );
    }
    if (picked != null) {
      // Tablet list: picks the novel; the panel beside it has the chapters.
      return ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Swipe(
          id: 'novel-${b.id}',
          start: missing ? SwipeAction('Download', 'download', () => onDownload(group.chapters), dark: true) : null,
          end: read
              ? SwipeAction('Unread', 'eye', () => onMark(group.chapters, false))
              : SwipeAction('Read', 'tick-double', () => onMark(group.chapters, true)),
          child: Builder(
            builder: (cx) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              onLongPress: () => onHold(rectOf(cx), _lifted(header, 20)),
              child: Semantics(
                selected: picked,
                child: ColoredBox(color: bg, child: header),
              ),
            ),
          ),
        ),
      );
    }
    return _Card(
      children: [
        Swipe(
          id: 'novel-${b.id}',
          start: missing ? SwipeAction('Download', 'download', () => onDownload(group.chapters), dark: true) : null,
          end: read
              ? SwipeAction('Unread', 'eye', () => onMark(group.chapters, false))
              : SwipeAction('Read', 'tick-double', () => onMark(group.chapters, true)),
          child: Builder(
            builder: (cx) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              onLongPress: () => onHold(rectOf(cx), _lifted(header, 20)),
              child: ColoredBox(color: Paper.panel, child: header),
            ),
          ),
        ),
        if (open) ...rows,
      ],
    );
  }
}

/// Select mode's check circle (4.17).
class _Check extends StatelessWidget {
  const _Check({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: on ? Paper.accent : null,
      border: on ? null : Border.all(color: Paper.fg2, width: 1.5),
    ),
    child: on ? Center(child: BtIcon('tick', size: 14, color: Paper.onInverse)) : null,
  );
}

/// A chapter's place in the download queue (4.18): Downloaded, Downloading · 40%, Queued or Failed. The percentage
/// shows once the chapter's size is known (the site's Content-Length, or its last chapter's size).
class _Status extends StatelessWidget {
  const _Status(this.c, this.q);
  final NewChapterItem c;
  final QueueRow q;

  @override
  Widget build(BuildContext context) {
    final (icon, label, color) = switch (c.download) {
      _ when c.downloaded => ('check-circle', 'Downloaded', Paper.fg2),
      'failed' => ('alert', 'Failed', Paper.danger),
      _ when q.nextChapter == c.chapterIndex + 1 && !q.paused => (
        null,
        q.percent == null ? 'Downloading' : 'Downloading · ${q.percent}%',
        Paper.fg2,
      ),
      _ => ('clock', q.paused ? 'Paused' : 'Queued', Paper.fg2),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null)
          BtIcon(icon, size: 15, color: color)
        else if (q.percent == null)
          LoadingCat.small(width: 22, color: Paper.accent)
        else
          SizedBox.square(
            dimension: 13,
            child: CircularProgressIndicator(
              value: q.percent! / 100,
              strokeWidth: 1.6,
              color: Paper.accent,
              backgroundColor: Paper.sep,
            ),
          ),
        const SizedBox(width: 6),
        Text(
          label,
          key: Key('recent-status-${c.chapterId}'),
          style: Txt.footnote.copyWith(color: color),
        ),
      ],
    );
  }
}

/// History row (Figma 4.19): cover, title, "Chapter 508 · 22%", time read.
class _HistoryRow extends StatelessWidget {
  const _HistoryRow({super.key, required this.item, required this.onTap, required this.onHold});

  final HistoryItem item;
  final VoidCallback onTap;
  final void Function(Rect anchor, Widget row) onHold;

  @override
  Widget build(BuildContext context) {
    final pct = (item.fraction * 100).round(), read = item.isRead;
    final small = Txt.footnote.copyWith(color: read ? Paper.done : null);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            height: 51,
            child: Opacity(
              opacity: read ? 0.5 : 1,
              child: BookCover(title: item.book.title, path: item.book.coverPath, url: item.book.coverUrl, radius: 4),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.book.title,
                  style: Txt.novelTitleS.copyWith(color: read ? Paper.done : Paper.fg2),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                // The time is down here, so a long title has the whole line.
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${chapterLabel(item.chapterIndex, item.chapterTitle)}${read ? ' · Read' : pct > 0 ? ' · $pct%' : ''}',
                        style: small,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(_clock(item.readAt), style: small),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Builder(
      builder: (cx) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: () => onHold(rectOf(cx), row),
        child: ColoredBox(color: Paper.panel, child: row),
      ),
    );
  }
}

/// Some novels can't update (Figma 4.5): count and the first reason; opens Update Problems.
class _ProblemsBanner extends StatelessWidget {
  const _ProblemsBanner({required this.problems, required this.onReview});

  final List<UpdateProblemItem> problems;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final n = problems.length;
    final first = problems.first;
    final why = switch (first.problem) {
      SourceProblem.check => '${first.sourceName} asks for a quick check',
      SourceProblem.notResponding => '${first.sourceName} isn’t answering',
      SourceProblem.gone =>
        n == 1 ? '${first.book.title} isn’t on ${first.sourceName} any more' : 'No longer on ${first.sourceName}',
      SourceProblem.removed => '${first.sourceName} isn’t installed',
      _ => '${first.sourceName} changed its page',
    };
    return GestureDetector(
      key: const Key('recent-problems'),
      onTap: onReview,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            BtIcon('alert', size: 20, color: Paper.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$n novel${n == 1 ? '' : 's'} can’t update', style: Txt.subhead),
                  Text(why, style: Txt.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            BtIcon('chev-right', size: 15, color: Paper.fg2),
          ],
        ),
      ),
    );
  }
}

/// Updates Paused by Android (Figma 4.28).
class _PausedNotice extends StatelessWidget {
  const _PausedNotice({required this.onFix});

  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('updates-paused'),
    padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
    decoration: BoxDecoration(
      color: Paper.panel,
      borderRadius: BorderRadius.circular(22),
      boxShadow: const [BoxShadow(color: Color(0x1F000000), offset: Offset(0, 6), blurRadius: 20)],
    ),
    child: Row(
      children: [
        BtIcon('alert', size: 20, color: Paper.danger),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Updates are paused', style: Txt.headline),
              const SizedBox(height: 1),
              Text('Android stopped Booktale to save battery.', style: Txt.footnote),
            ],
          ),
        ),
        const SizedBox(width: 12),
        PillButton(key: const Key('updates-paused-fix'), label: 'Fix', height: 36, padding: 16, onTap: onFix),
      ],
    ),
  );
}

/// Keep Checking in the Background (Figma 4.29). Pops true for Allow, false for Not Now.
class _KeepChecking extends StatelessWidget {
  const _KeepChecking({required this.how});

  final String how;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final callout = Txt.button.copyWith(fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)]);
    Widget info(String icon, String text) => Row(
      children: [
        BtIcon(icon, size: 18, color: Paper.fg2),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: callout)),
      ],
    );
    return Padding(
      key: const Key('keep-checking'),
      padding: EdgeInsets.fromLTRB(8, 0, 8, 8 + MediaQuery.paddingOf(context).bottom),
      child: Glass(
        radius: 36,
        color: p.sheet,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Golpo('Notify', size: 120),
              const SizedBox(height: 14),
              Text('Keep checking for new chapters?', textAlign: TextAlign.center, style: Txt.section),
              const SizedBox(height: 14),
              Text(
                'Let Booktale run without battery limits, so it can check while you’re away.',
                textAlign: TextAlign.center,
                style: Txt.body.copyWith(color: Paper.fg2),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(color: Paper.bg, borderRadius: BorderRadius.circular(18)),
                child: Column(
                  children: [
                    info('timer', 'Checks $how, only for novels in your library'),
                    const SizedBox(height: 12),
                    info('settings', 'Change it any time in Settings › New Chapters'),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: PillButton(
                  key: const Key('keep-checking-allow'),
                  label: 'Allow in Android Settings',
                  height: 50,
                  onTap: () => Navigator.of(context).pop(true),
                ),
              ),
              const SizedBox(height: 14),
              GestureDetector(
                key: const Key('keep-checking-not-now'),
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(false),
                child: Text('Not Now', style: callout.copyWith(color: Paper.fg2)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Golpo's ink and accent from the theme: the SVG carries the light ones, unreadable on dark.

/// Tablet detail panel (Figma T4.1): the picked novel's header, actions and new chapters.
// ponytail: Figma's "Earlier" rows left out; the phone app doesn't show them (phone is the source of truth).
class _NewDetail extends StatelessWidget {
  const _NewDetail({required this.group, required this.card});

  final NewGroup group;
  final Widget card;

  @override
  Widget build(BuildContext context) => Container(
    key: Key('recent-detail-${group.book.id}'),
    decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(28)),
    clipBehavior: Clip.antiAlias,
    child: ListView(padding: const EdgeInsets.all(20), children: [card]),
  );
}

