import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../../src/rust/api/sources.dart' show SourceFailure, SourceProblem;
import '../library/library_page.dart' show BookCover, libraryChanged, openBook;
import '../reader/reader_page.dart';
import 'problems_page.dart';
import 'update_settings.dart';

/// Unread new chapters, for the Recent tab badge (Figma 1.1).
final recentBadge = ValueNotifier(0);

/// Recent (Figma 4.1–4.8, 4.19, 4.27): New chapters found by update checks, and reading History.
// ponytail: Select Chapters (4.17), per-row download progress (4.18), Bookmark and Share (4.15) come later.
class RecentPage extends StatefulWidget {
  const RecentPage({super.key, required this.visible, required this.onBrowse});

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
  (int, int)? _progress; // checking i of n
  List<UpdateProblemItem> _problems = const [];
  final _open = <int>{}; // expanded cards by book id

  static const _window = Duration(days: 30);

  @override
  void initState() {
    super.initState();
    libraryChanged.addListener(_changed);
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
    ]);
    if (!mounted) return;
    setState(() {
      _new = results[0] as List<NewGroup>;
      _history = results[1] as List<HistoryItem>;
      _checked = (results[2] as int?);
      _targets = (results[3] as List<UpdateTarget>).length;
      _problems = results[4] as List<UpdateProblemItem>;
      _paused = results[5] as bool;
      if (_open.isEmpty && _new!.isNotEmpty) _open.add(_new!.first.book.id); // newest card starts open (4.1)
    });
    recentBadge.value = [for (final g in _new!) ...g.chapters].where((c) => !c.isRead).length;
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
          label: _paused ? 'Resume History' : 'Pause History',
          icon: _paused ? 'play' : 'pause',
          onTap: () => Navigator.of(context).pop('pause'),
        ),
        if (_history?.isNotEmpty ?? false) ...[
          const MenuGap(),
          MenuRow(
            key: const Key('history-clear'),
            label: 'Clear History…',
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
        final ok = await showDialog<bool>(
          context: context,
          barrierColor: Paper.dim,
          builder: (context) => BtAlert(
            title: 'Clear Reading History?',
            message: 'Your place in each novel is kept. Only this list is cleared.',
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

  Future<void> _historyUnread(HistoryItem h) async {
    final id = await historyMarkUnread(bookId: h.book.id);
    libraryChanged.value++;
    if (!mounted || id == null) return;
    Toast.show(
      context,
      'Chapter ${h.chapterIndex + 1} marked as unread',
      icon: 'eye',
      undo: () async {
        await setChaptersRead(chapterIds: Int64List.fromList([id]), read: true);
        libraryChanged.value++;
      },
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
        MenuRow(label: 'Open Novel', icon: 'book', onTap: () => Navigator.of(context).pop('open')),
        MenuRow(
          key: const Key('history-menu-unread'),
          label: 'Mark as Unread',
          icon: 'eye',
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
        await _historyUnread(h);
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
        if (_problems.isNotEmpty) ...[
          MenuRow(
            key: const Key('recent-problems-menu'),
            label: 'Update Problems · ${_problems.length}',
            icon: 'alert',
            onTap: () => Navigator.of(context).pop('problems'),
          ),
          const MenuGap(),
        ],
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
    if (v == 'problems') openProblems();
    if (v == 'read') _markAll();
    if (v == 'settings' && mounted) {
      await showUpdateSettings(context, checkedAt: _checked);
      _reload();
    }
  }

  /// Update Problems (Figma 4.31), from the banner, the menu or the notification's Review.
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
          label: 'Read Chapter ${first.chapterIndex + 1}',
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
          label: unread.isEmpty ? 'Mark ${g.chapters.length} as Unread' : 'Mark ${unread.length} as Read',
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
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'download':
        await _download([c]);
      case 'read':
        await _mark([c], !c.isRead);
      case 'previous':
        await _markPrevious(g.book, c);
    }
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
      'Read up to Chapter ${c.chapterIndex}',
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

  /// Download chapters one at a time; stops at the first failure (likely offline or blocked).
  Future<void> _download(List<NewChapterItem> chapters) async {
    final todo = chapters.where((c) => !c.downloaded).toList();
    if (todo.isEmpty) return;
    final n = todo.length;
    Toast.show(context, 'Downloading $n Chapter${n == 1 ? '' : 's'}', icon: 'download');
    var done = 0;
    var failed = false;
    for (final c in todo) {
      try {
        await downloadChapter(chapterId: c.chapterId);
        done++;
      } catch (_) {
        failed = true;
        break;
      }
    }
    libraryChanged.value++;
    if (!mounted) return;
    Toast.show(
      context,
      failed ? 'Download stopped: couldn’t reach the site' : 'Downloaded $done Chapter${done == 1 ? '' : 's'}',
      icon: failed ? 'close' : 'tick',
    );
  }

  Future<void> _read(BookItem book, [int? chapter]) async {
    Toast.hide();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(book: book, startChapter: chapter),
      ),
    );
    libraryChanged.value++;
  }

  String get _subtitle {
    if (_progress case (final i, final n)) return 'Checking $i of $n…';
    if (_targets == 0 && (_new?.isEmpty ?? true)) return 'Your library is empty';
    final c = _checked;
    if (c == null) return 'Not checked yet';
    return 'Updated ${_ago(c, long: true)}';
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final news = _new, history = _history;
    final list = _tab == 0
        ? [
            if (_problems.isNotEmpty && _progress == null) _ProblemsBanner(problems: _problems, onReview: openProblems),
            ..._newList(news),
          ]
        : _historyList(history);
    return ColoredBox(
      color: Paper.bg,
      child: Stack(
        children: [
          RefreshIndicator(
            // Pull to check (4.2); History has nothing to check.
            notificationPredicate: (n) => _tab == 0 && _targets > 0 && n.depth == 0,
            color: Paper.accent,
            backgroundColor: Paper.panel,
            edgeOffset: pad.top,
            onRefresh: _check,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(16, pad.top + 10, 16, pad.bottom + 140),
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 56),
                  child: Text('Recent', style: Txt.largeTitle),
                ),
                const SizedBox(height: 2),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Row(
                    children: [
                      if (_progress != null) ...[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        _subtitle,
                        key: const Key('recent-subtitle'),
                        style: Txt.subhead.copyWith(color: Paper.fg2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 11),
                if (_tab == 1 && _historyQuery != null)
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
                              const BtIcon('search', size: 17, color: Paper.fg2),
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
                                  child: const BtIcon('close', size: 16, color: Paper.fg2),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      LinkButton(label: 'Cancel', onTap: () => setState(() => _historyQuery = null)),
                    ],
                  )
                else
                  Segments(labels: const ['New', 'History'], index: _tab, onChanged: (i) => setState(() => _tab = i)),
                const SizedBox(height: 14),
                ...list,
              ],
            ),
          ),
          Positioned(
            top: pad.top + 5,
            right: 16,
            child: Builder(
              builder: (b) => GlassButton(
                key: const Key('recent-more'),
                icon: 'more',
                label: 'More',
                onTap: () => _menu(rectOf(b)),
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
            art: SvgPicture.asset('assets/golpo/rest.svg', width: 150, height: 150),
            title: 'Nothing New Yet',
            text: empty
                ? 'Add novels to your library and their new chapters will show up here.'
                : 'New chapters of your library novels will show up here.',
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
              const BtIcon('check-circle', size: 16, color: Paper.fg2),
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
            child: _NewCard(
              key: Key('recent-novel-${g.book.id}'),
              group: g,
              open: _open.contains(g.book.id),
              onToggle: () =>
                  setState(() => _open.contains(g.book.id) ? _open.remove(g.book.id) : _open.add(g.book.id)),
              onChapter: (c) => _read(g.book, c.chapterIndex),
              onHold: (anchor, preview) => _novelMenu(g, anchor, preview),
              onChapterHold: (c, anchor, preview) => _chapterMenu(g, c, anchor, preview),
              onDownload: _download,
              onMark: _mark,
            ),
          ),
      ],
    ];
  }

  List<Widget> _historyList(List<HistoryItem>? history) {
    if (history == null) return const [];
    if (history.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 60),
          child: StateView(
            key: const Key('history-empty'),
            art: SvgPicture.asset('assets/golpo/rest.svg', width: 150, height: 150),
            title: 'No Reading History',
            text: 'Chapters you open will show up here, newest first.',
          ),
        ),
      ];
    }
    final q = _historyQuery?.toLowerCase() ?? '';
    final shown = [
      for (final h in history)
        if (h.book.title.toLowerCase().contains(q)) h,
    ];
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
              const BtIcon('eye-off', size: 20, color: Paper.fg2),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('History is paused', style: Txt.subhead),
                    Text(
                      'Chapters you read now won’t be saved',
                      style: Txt.caption.copyWith(fontWeight: FontWeight.w400),
                    ),
                  ],
                ),
              ),
              TintButton(
                key: const Key('history-resume'),
                label: 'Resume',
                onTap: () async {
                  await setHistoryPaused(on_: false);
                  _reload();
                },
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
                    end: SwipeAction('Unread', 'eye', () => _historyUnread(h)),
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

/// "9h ago" (rows); long: "5 min ago", "just now" (subtitle).
String _ago(int secs, {bool long = false}) {
  final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(secs * 1000));
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return long ? '${d.inHours} hr ago' : '${d.inHours}h ago';
  return '${d.inDays}d ago';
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
  });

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
            opacity: read ? 0.6 : 1,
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
                  style: Txt.novelTitleM.copyWith(color: read ? Paper.fg2 : Paper.fg),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  read ? '$n chapter${n == 1 ? '' : 's'} · Read' : '$unread new chapter${unread == 1 ? '' : 's'}',
                  style: Txt.footnote.copyWith(color: read ? Paper.fg2 : Paper.accent),
                ),
              ],
            ),
          ),
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(color: Paper.selected, shape: BoxShape.circle),
            child: Center(child: BtIcon(open ? 'chev-up' : 'chev-down', size: 16)),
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
                style: Txt.body.copyWith(color: c.isRead ? Paper.fg2 : Paper.fg),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(_ago(c.firstSeenAt), style: Txt.footnote),
          ],
        ),
      ),
    );
    return _Card(
      children: [
        Swipe(
          id: 'novel-${b.id}',
          start: missing ? SwipeAction('Download All', 'download', () => onDownload(group.chapters), dark: true) : null,
          end: read
              ? SwipeAction('Unread', 'eye', () => onMark(group.chapters, false))
              : SwipeAction('Read All', 'tick-double', () => onMark(group.chapters, true)),
          child: Builder(
            builder: (cx) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              onLongPress: () => onHold(rectOf(cx), _lifted(header, 20)),
              child: ColoredBox(color: Paper.panel, child: header),
            ),
          ),
        ),
        if (open)
          for (final c in group.chapters)
            Swipe(
              id: 'chapter-${c.chapterId}',
              start: c.downloaded ? null : SwipeAction('Download', 'download', () => onDownload([c]), dark: true),
              end: SwipeAction(c.isRead ? 'Unread' : 'Read', c.isRead ? 'eye' : 'tick', () => onMark([c], !c.isRead)),
              child: Builder(
                builder: (cx) => GestureDetector(
                  key: Key('recent-chapter-${c.chapterId}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChapter(c),
                  onLongPress: () => onChapterHold(c, rectOf(cx), _lifted(chapterRow(c), 16)),
                  child: ColoredBox(color: Paper.panel, child: chapterRow(c)),
                ),
              ),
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
    final pct = (item.fraction * 100).round();
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            height: 51,
            child: BookCover(title: item.book.title, path: item.book.coverPath, url: item.book.coverUrl, radius: 4),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.book.title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text('Chapter ${item.chapterIndex + 1}${pct > 0 ? ' · $pct%' : ''}', style: Txt.footnote),
              ],
            ),
          ),
          Text(_clock(item.readAt), style: Txt.footnote),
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

/// Some novels didn't update (Figma 4.5): count, the first reason, Review opens Update Problems.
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
            const BtIcon('alert', size: 20, color: Paper.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$n novel${n == 1 ? '' : 's'} didn’t update', style: Txt.subhead),
                  Text('$why · Review', style: Txt.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const BtIcon('chev-right', size: 15, color: Paper.fg2),
          ],
        ),
      ),
    );
  }
}
