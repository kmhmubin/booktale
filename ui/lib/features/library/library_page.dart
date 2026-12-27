import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/rendering.dart' show SliverConstraints, SliverGridLayout;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../spike/spikes_page.dart';
import '../../src/rust/api/library.dart';
import '../../src/rust/api/net.dart' show fetchImage;
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../../src/rust/api/sources.dart';
import '../../src/rust/api/updates.dart' show UpdateProblemItem, updateProblems;
import '../browse/place_pages.dart' show addPlace, openPlace;
import '../browse/places.dart' show Place, Places;
import '../browse/move_source.dart' show showMoveSource;
import '../recent/problems_page.dart' show ProblemsPage, moveProblems;
import '../browse/novel_page.dart';
import '../browse/novel_settings.dart' show EditNovelPage;
import '../reader/pdf_import.dart';
import '../reader/reader_page.dart';
import 'bookshelf.dart';
import 'find_chapters.dart';
import 'hidden_shelf.dart';
import '../../l10n/l10n.dart';
import 'library_view.dart';
import 'shelves.dart';
import 'spines.dart' show Spines;

/// Library (Figma 1.1): large title, shelf chips, covers as Grid, Compact or List (1.3, 1.4), sorted and
/// filtered from the ••• menu (1.14–1.18). [hiddenShelf] is switched by the shell's Library-tab hold
/// (Figma 1.37); while on, only hidden books show (Figma 1.39).
/// Select mode (Figma 1.26–1.30, 1.27b): check circles on covers, a toolbar in the tab bar's place.
// ponytail: the optional biometric lock (spec §9.5) comes later.
/// Bumped when another screen adds or removes library books (Browse), so the kept-alive Library tab reloads.
final libraryChanged = ValueNotifier(0);

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.hiddenShelf, required this.selecting});

  final ValueNotifier<bool> hiddenShelf;

  /// True while select mode is on; the shell hides the tab bar.
  final ValueNotifier<bool> selecting;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<BookItem>? _books;
  final _edge = ValueNotifier(false); // scrolled past the title (1.2)
  // The shelf chips in the list and their pinned copy in the scroll edge keep one horizontal offset between them.
  final _chipScroll = ScrollController();
  var _bandChips = ScrollController();

  /// Library novels of the source that fails most (Figma 1.44); empty when nothing is broken.
  List<UpdateProblemItem> _broken = const [];
  List<ShelfItem> _shelves = const [];
  int? _shelfId; // null = All
  bool _importing = false;
  LibrarySettings? _view;

  /// Selected book ids; null = not in select mode.
  Set<int>? _sel;

  void _selectMode(bool on) {
    Toast.hide();
    setState(() => _sel = on ? {} : null);
    widget.selecting.value = on;
  }

  void _toggle(BookItem b) => setState(() => _sel!.contains(b.id) ? _sel!.remove(b.id) : _sel!.add(b.id));

  /// Page margin: 24 on tablets (Figma T1.1), 16 on phones.
  double get _side => isTablet(context) ? 24 : 16;

  void _tap(BookItem b) => _sel == null ? _open(b) : _toggle(b);

  void _hold(BookItem b, Rect r) => _sel == null ? _bookMenu(b, r) : _toggle(b);

  List<BookItem> get _selected => [
    for (final b in _books ?? const <BookItem>[])
      if (_sel!.contains(b.id)) b,
  ];

  String _novels(int n) => n == 1 ? '1 novel' : '$n novels';

  /// Toolbar actions (Figma 1.27b, 1.28–1.30). Each one ends select mode.
  Future<void> _act(String action) async {
    final books = _selected;
    final ids = Int64List.fromList([for (final b in books) b.id]);
    switch (action) {
      case 'move':
        if (!await showMoveToShelfSheet(context, books)) return;
      case 'read' || 'unread':
        // Every chapter of every book changes: thousands of books take seconds, so say so at once.
        _selectMode(false);
        if (books.length > 100) {
          Toast.show(
            context,
            'Marking ${_novels(books.length)} as ${action == 'read' ? 'read' : 'unread'}…',
            icon: action == 'read' ? 'tick-double' : 'book',
          );
        }
        await markBooksRead(bookIds: ids, read: action == 'read');
      case 'remove':
        final ok = await showDialog<bool>(
          context: context,
          animationStyle: einkStyle,
          builder: (context) => BtAlert(
            title: 'Remove ${books.length == 1 ? '1 Novel' : '${books.length} Novels'}?',
            message: 'Downloaded chapters are deleted. Notes and progress come back if you add them again.',
            action: 'Remove',
            actionKey: const Key('remove-confirm'),
            destructive: true,
            onAction: () => Navigator.of(context).pop(true),
          ),
        );
        if (ok != true) return;
        await removeBooks(bookIds: ids);
    }
    if (!mounted) return;
    _selectMode(false);
    await _refresh();
    if (!mounted) return;
    final n = _novels(books.length);
    switch (action) {
      case 'read':
        Toast.show(context, 'Marked $n as read', icon: 'tick-double');
      case 'unread':
        Toast.show(context, 'Marked $n as unread', icon: 'book');
      case 'remove':
        Toast.show(context, 'Removed $n', icon: 'delete');
    }
  }

  Future<void> _selectMore(BuildContext button) async {
    final choice = await showPopover<String>(
      context,
      anchor: rectOf(button),
      width: 268,
      above: true,
      items: (context) => [
        if (_selected.length == 1 && _selected.single.sourceId != null)
          MenuRow(
            key: const Key('select-move-source'),
            label: 'Move to New Source…',
            icon: 'sort',
            onTap: () => Navigator.of(context).pop('source'),
          ),
        MenuRow(
          key: const Key('select-unread'),
          label: 'Mark as Unread',
          icon: 'book',
          onTap: () => Navigator.of(context).pop('unread'),
        ),
        MenuRow(
          key: const Key('select-share'),
          label: 'Share',
          icon: 'share',
          onTap: () => Navigator.of(context).pop('share'),
        ),
      ],
    );
    if (choice == 'share') {
      _share(_selected);
      _selectMode(false);
    } else if (choice == 'source') {
      final book = _selected.single;
      _selectMode(false);
      await _moveSource(book);
    } else if (choice != null) {
      await _act(choice);
    }
  }

  /// Share novels (Figma 1.19, 1.27b): titles, with the source link for online ones.
  void _share(List<BookItem> books) => const MethodChannel('booktale/screen')
      .invokeMethod<void>(
        'share',
        [for (final b in books) b.remoteUrl == null ? b.title : '${b.title}\n${b.remoteUrl}'].join('\n\n'),
      )
      .catchError((_) {});

  /// Move to New Source (Figma 2.12–2.14) from the Library.
  Future<void> _moveSource(BookItem book) async {
    final source = (await sourcesList()).where((s) => s.id == book.sourceId).firstOrNull;
    if (source == null || !mounted) return;
    await showMoveSource(
      context,
      bookId: book.id.toInt(),
      title: book.title,
      current: source,
      chapters: book.totalChapters,
      reading: book.currentChapterIndex ?? 0,
    );
    await _refresh();
  }

  /// Fix (Figma 1.44): move every novel of the failing source (1.45).
  Future<void> _fixBroken() async {
    await moveProblems(context, _broken);
    await _refresh();
  }

  Future<void> _openProblems() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProblemsPage()));
    await _refresh();
  }

  /// A closed banner stays closed until that source fails for a different number of novels.
  static const _closedKey = 'library.banner.closed';
  static String _bannerId(List<UpdateProblemItem> p) => '${p.first.book.sourceId}:${p.length}';

  Future<void> _closeBroken() async {
    final closed = (appPref(key: _closedKey) ?? '').split(',');
    await setAppPref(key: _closedKey, value: {...closed.where((c) => c.isNotEmpty), _bannerId(_broken)}.join(','));
    await _refresh();
    if (mounted) Toast.show(context, 'Still in More › Update Problems', icon: 'alert');
  }

  bool get _hidden => widget.hiddenShelf.value;

  @override
  void initState() {
    super.initState();
    widget.hiddenShelf.addListener(_hiddenChanged);
    libraryChanged.addListener(_refresh);
    _refresh();
    _edge.addListener(_handOverChips);
  }

  void _handOverChips() {
    final (from, to) = _edge.value ? (_chipScroll, null) : (_bandChips, _chipScroll);
    final at = from.hasClients ? from.offset : 0.0;
    if (to == null) {
      _bandChips.dispose();
      _bandChips = ScrollController(initialScrollOffset: at);
    } else if (to.hasClients) {
      to.jumpTo(at.clamp(0, to.position.maxScrollExtent));
    }
  }

  @override
  void dispose() {
    widget.hiddenShelf.removeListener(_hiddenChanged);
    libraryChanged.removeListener(_refresh);
    _edge.dispose();
    _chipScroll.dispose();
    _bandChips.dispose();
    super.dispose();
  }

  void _hiddenChanged() {
    Toast.hide(); // it sits where the Hidden pill goes
    _refresh();
  }

  Future<void> _refresh() async {
    if (_sourceNames.isEmpty) {
      for (final s in await sourcesList().catchError((_) => <SourceInfo>[])) {
        _sourceNames[s.id] = s.name;
      }
    }
    final shelves = await libraryShelves();
    final view = _view ?? await librarySettings();
    final shelfId = shelves.any((s) => s.id == _shelfId) ? _shelfId : null;
    final books = await libraryBooks(hidden: _hidden, shelfId: _hidden ? null : shelfId);
    final bySource = <String, List<UpdateProblemItem>>{};
    for (final p in await updateProblems().catchError((_) => <UpdateProblemItem>[])) {
      // A site check or no internet aren't the source's fault; moving won't help.
      if (p.problem == SourceProblem.check || p.problem == SourceProblem.offline) continue;
      (bySource[p.book.sourceId ?? ''] ??= []).add(p);
    }
    final closed = (appPref(key: _closedKey) ?? '').split(',');
    bySource.removeWhere((_, p) => closed.contains(_bannerId(p)));
    final broken = bySource.values.fold(const <UpdateProblemItem>[], (a, b) => b.length > a.length ? b : a);
    if (mounted) {
      setState(() {
        _broken = broken;
        _shelves = shelves;
        _view = view;
        _shelfId = shelfId;
        _books = books;
      });
    }
  }

  void _select({int? shelf}) {
    setState(() => _shelfId = shelf);
    if (_hidden) {
      widget.hiddenShelf.value = false; // listener refreshes
    } else {
      _refresh();
    }
  }

  Future<void> _addBookFile() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['epub', 'txt', 'pdf']);
    if (files.isEmpty) return;
    setState(() => _importing = true);
    for (final f in files) {
      try {
        if (isPdf(f.name)) {
          // By path, never into memory: a PDF can be hundreds of MB.
          await addPdf(
            f.xFile.path,
            f.name,
            password: (wrong) async => mounted ? askPdfPassword(context, f.name, wrong) : null,
          );
          if (mounted) Toast.show(context, 'Added ${f.name}', icon: 'tick', done: true);
          continue;
        }
        final bytes = await f.xFile.readAsBytes();
        if (f.name.toLowerCase().endsWith('.txt')) {
          // Text File — Find Chapters (Figma 1.52): check the split first.
          if (!mounted || await showFindChapters(context, f.name, bytes) == null) continue;
        } else {
          await importBook(fileName: f.name, bytes: bytes);
        }
        if (mounted) Toast.show(context, 'Added ${f.name}', icon: 'tick', done: true);
      } catch (e) {
        if (e is PdfProblem && e.canceled) continue;
        if (mounted) Toast.show(context, 'Couldn’t add ${f.name}: $e');
      }
    }
    if (mounted) setState(() => _importing = false);
    await _refresh();
  }

  /// Own books open in the reader; online novels open their novel page (Figma 2.1).
  /// [reader]: straight to the reader (cover menu Continue Reading).
  Future<void> _open(BookItem book, {bool reader = false}) async {
    await openBook(context, book, reader: reader);
    await _refresh();
  }

  Future<void> _setHidden(BookItem book, bool hidden) async {
    await setHidden(bookIds: Int64List.fromList([book.id]), hidden: hidden);
    await _refresh();
    if (!mounted) return;
    Toast.show(
      context,
      hidden ? 'Moved to Hidden' : 'Moved back to Library',
      icon: hidden ? 'eye-off' : 'eye',
      undo: () async {
        await setHidden(bookIds: Int64List.fromList([book.id]), hidden: !hidden);
        await _refresh();
      },
    );
  }

  /// Touch and hold a cover (Figma 1.19): lifted cover over a dimmed screen, menu below.
  Future<void> _bookMenu(BookItem book, Rect cover) async {
    final current = book.currentChapterIndex;
    final action = await showPopover<String>(
      context,
      anchor: cover,
      dim: true,
      previewSize: const Size(168, 252),
      preview: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [BoxShadow(color: Color(0x59000000), offset: Offset(0, 16), blurRadius: 40)],
        ),
        child: BookCover(title: book.title, path: book.coverPath, url: book.coverUrl, radius: 14),
      ),
      items: (context) => [
        MenuRow(
          label: current == null ? 'Start Reading' : 'Continue Reading',
          detail: 'Chapter ${(current ?? 0) + 1}',
          icon: 'book-open',
          onTap: () => Navigator.of(context).pop('read'),
        ),
        if (!_hidden) MenuRow(label: 'Move to Shelf', icon: 'folder', onTap: () => Navigator.of(context).pop('shelf')),
        // Own books have no Download… or Move to New Source… (Figma 1I notes).
        if (book.sourceId != null)
          MenuRow(
            key: const Key('cover-move-source'),
            label: 'Move to New Source…',
            icon: 'sort',
            onTap: () => Navigator.of(context).pop('source'),
          ),
        MenuRow(
          key: const Key('cover-share'),
          label: 'Share',
          icon: 'share',
          onTap: () => Navigator.of(context).pop('share'),
        ),
        MenuRow(
          key: const Key('cover-mark-read'),
          label: 'Mark as Read',
          icon: 'tick-double',
          onTap: () => Navigator.of(context).pop('mark'),
        ),
        MenuRow(
          key: const Key('cover-select'),
          label: 'Select',
          icon: 'check-circle',
          onTap: () => Navigator.of(context).pop('select'),
        ),
        if (_hidden || hiddenShelfOn())
          MenuRow(
            label: _hidden ? 'Remove from Hidden Shelf' : 'Move to Hidden Shelf',
            icon: _hidden ? 'eye' : 'eye-off',
            onTap: () => Navigator.of(context).pop('hide'),
          ),
        if (book.sourceId == null) // own (imported) books; BookItem has no bookKey
          MenuRow(
            key: const Key('cover-edit-details'),
            label: l10n.editDetails,
            icon: 'text-font',
            onTap: () => Navigator.of(context).pop('details'),
          ),
        const MenuGap(),
        MenuRow(
          key: const Key('cover-remove'),
          label: 'Remove from Library',
          icon: 'delete',
          color: Paper.danger,
          onTap: () => Navigator.of(context).pop('remove'),
        ),
      ],
    );
    if (!mounted) return;
    final ids = Int64List.fromList([book.id]);
    switch (action) {
      case 'read':
        await _open(book, reader: true);
      case 'shelf':
        if (await showMoveToShelfSheet(context, [book])) await _refresh();
      case 'hide':
        await _setHidden(book, !_hidden);
      case 'share':
        _share([book]);
      case 'source':
        await _moveSource(book);
      case 'details':
        await EditNovelPage.openLocal(context, book.id.toInt());
        await _refresh();
      case 'select':
        _selectMode(true);
        _toggle(book);
      case 'mark': // Figma 1.22
        final changed = await markBooksRead(bookIds: ids, read: true);
        await _refresh();
        if (!mounted) return;
        Toast.show(
          context,
          'Marked as read',
          icon: 'tick-double',
          undo: () async {
            await setChaptersRead(chapterIds: changed, read: false);
            await _refresh();
          },
        );
      case 'remove': // Figma 1.23
        await removeBooks(bookIds: ids);
        await _refresh();
        if (!mounted) return;
        Toast.show(
          context,
          'Removed from Library',
          icon: 'delete',
          undo: () async {
            await restoreBooks(bookIds: ids);
            await _refresh();
          },
        );
    }
  }

  Future<void> _setView(LibrarySettings v) async {
    setState(() => _view = v);
    final saved = await setLibrarySettings(settings: v);
    if (mounted) setState(() => _view = saved);
  }

  /// Half of the + | ••• capsule.
  Widget _headerButton(String key, String icon, String label, void Function(BuildContext button)? onTap) => Builder(
    builder: (button) => Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: Pressable(
        key: Key(key),
        onTap: onTap == null ? null : () => onTap(button),
        child: SizedBox.square(dimension: 44, child: Center(child: BtIcon(icon, size: 24))),
      ),
    ),
  );

  /// + menu: a file, or a place books are kept (Claude Design "Booktale sources" v5).
  Future<void> _addMenu(BuildContext button) async {
    await Places.load();
    if (!mounted || !button.mounted) return;
    final v = await showPopover<Object>(
      context,
      anchor: rectOf(button),
      items: (context) => [
        MenuRow(
          key: const Key('add-files'),
          label: 'From Files…',
          icon: 'book',
          onTap: () => Navigator.of(context).pop('files'),
        ),
        const MenuGap(),
        if (Places.list.isNotEmpty) ...[
          for (final p in Places.list)
            MenuRow(
              label: p.name,
              trailing: BtIcon(
                p.locked
                    ? 'key'
                    : p.offline != null
                    ? 'wifi-off'
                    : (p.kind.cloud ? 'folder' : 'library'),
                color: p.locked || p.offline != null ? Paper.danger : null,
              ),
              onTap: () => Navigator.of(context).pop(p),
            ),
          const MenuGap(),
        ],
        MenuRow(
          key: const Key('add-place'),
          label: 'Cloud or Catalogue…',
          icon: 'cloud-download',
          onTap: () => Navigator.of(context).pop('place'),
        ),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'files':
        await _addBookFile();
      case 'place':
        await addPlace(context);
      case final Place p:
        await openPlace(context, p);
    }
  }

  /// ••• Library menu (Figma 1.14–1.18).
  Future<void> _moreMenu(BuildContext button) async {
    final view = _view;
    if (view == null) return;
    final choice = await showPopover<String>(
      context,
      anchor: rectOf(button),
      width: 268,
      items: (context) => [
        LibraryMenu(
          view: view,
          onChanged: _setView,
          extra: [
            if (kDebugMode) ...[
              const MenuGap(),
              MenuRow(label: 'Developer Spikes', onTap: () => Navigator.of(context).pop('spikes')),
            ],
          ],
        ),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'select':
        _selectMode(true);
        return;
      case 'edit':
        final show = await showEditShelvesSheet(context);
        if (show && await unlockHiddenShelf()) widget.hiddenShelf.value = true; // Figma 1.38
      case 'spikes':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SpikesPage()));
    }
    await _refresh();
  }

  /// Covers in the chosen layout: Grid by cover size (1.1, 1.7), Compact (1.3), List (1.4) or [Bookshelf].
  Widget _bookSliver(List<BookItem> books, LibrarySettings v, double bottom) {
    final side = _side;
    final pad = EdgeInsets.fromLTRB(side, 12, side, 170 + bottom);
    if (v.layout == 'bookshelf') {
      return SliverPadding(
        padding: EdgeInsets.only(bottom: 150 + bottom),
        sliver: Bookshelf(
          books: books,
          side: side,
          scale: switch (v.coverSize) {
            'small' => 0.85,
            'large' => 1.25,
            _ => 1,
          },
          showUnread: v.badge != 'off',
          selected: _sel,
          onOpen: _tap,
          onRead: (b) => _open(b, reader: true),
          onHold: _hold,
        ),
      );
    }
    if (v.layout == 'list') {
      return SliverPadding(
        padding: pad.copyWith(top: 0),
        sliver: SliverList.builder(
          itemCount: books.length,
          itemBuilder: (context, i) => _BookRow(
            book: books[i],
            badge: v.badge,
            last: i == books.length - 1,
            checked: _sel?.contains(books[i].id),
            onTap: () => _tap(books[i]),
            onLongPress: (r) => _hold(books[i], r),
          ),
        ),
      );
    }
    final compact = v.layout == 'compact';
    // Figma cells: Small 88 · Medium 116 · Large 182 wide, cover 2:3; Compact 88 with a one-line label.
    final (maxCell, gap, titleStyle, lines) = compact
        ? (98.0, 10.0, Txt.caption.copyWith(color: Paper.fg), 1)
        : switch (v.coverSize) {
            'small' => (98.0, 12.0, Txt.novelTitleS.copyWith(fontSize: 13, height: 17 / 13), 2),
            'large' => (200.0, 16.0, Txt.novelTitleS.copyWith(fontSize: 17, height: 22 / 17), 2),
            // Tablet medium covers are 110 wide (Figma T1.1: 8 a row beside the sidebar).
            _ => (isTablet(context) ? 118.0 : 130.0, 16.0, Txt.novelTitleS, 2),
          };
    final aspect = !compact && v.coverSize == 'medium' ? 180 / 116 : 3 / 2;
    final textH = MediaQuery.textScalerOf(context).scale(titleStyle.fontSize!) * titleStyle.height! * lines;
    return SliverPadding(
      padding: pad,
      sliver: SliverGrid.builder(
        gridDelegate: _CoverGrid(
          maxCell: maxCell,
          gap: gap,
          aspect: aspect,
          below: (compact ? 6 : 8) + textH + 2,
          rowGap: compact ? 16 : 20,
        ),
        itemCount: books.length,
        itemBuilder: (context, i) => _BookCell(
          book: books[i],
          badge: compact ? 'off' : v.badge,
          titleStyle: titleStyle,
          lines: lines,
          aspect: aspect,
          gap: compact ? 6 : 8,
          checked: _sel?.contains(books[i].id),
          onTap: () => _tap(books[i]),
          onLongPress: (r) => _hold(books[i], r),
        ),
      ),
    );
  }

  Widget _chips([ScrollController? controller]) {
    return SizedBox(
      height: 36,
      child: Stack(
        children: [
          ListView(
            controller: controller ?? _chipScroll,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: _side),
            children: [
              for (final chip in [
                ShelfChip(label: 'All', selected: !_hidden && _shelfId == null, onTap: () => _select()),
                if (_hidden)
                  ShelfChip(
                    key: const Key('chip-hidden'),
                    label: 'Hidden',
                    icon: 'eye-off',
                    selected: true,
                    onTap: () {},
                  ),
                for (final s in _shelves)
                  ShelfChip(
                    label: s.name,
                    selected: !_hidden && _shelfId == s.id,
                    onTap: () => _select(shelf: s.id),
                  ),
                Semantics(
                  button: true,
                  label: 'New Shelf',
                  child: GestureDetector(
                    key: const Key('new-shelf'),
                    onTap: () async {
                      await showNewShelfDialog(context);
                      await _refresh();
                    },
                    child: CustomPaint(
                      painter: _DashedCircle(),
                      child: SizedBox.square(
                        dimension: 36,
                        child: Center(child: BtIcon('add', size: 18, color: Paper.fg2)),
                      ),
                    ),
                  ),
                ),
              ])
                Padding(padding: const EdgeInsets.only(right: 8), child: chip),
            ],
          ),
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: 48,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: LinearGradient(colors: [Paper.bg.withValues(alpha: 0), Paper.bg])),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty() {
    final show = _view?.filter ?? 'all';
    final (title, hint) = show != 'all'
        ? ('No ${showLabels[show]} Novels', 'Change Show in the ••• menu to see more.')
        : _hidden
        ? ('Hidden Shelf Is Empty', 'Touch and hold a cover, then choose Move to Hidden Shelf.')
        : _shelfId != null
        // Figma 1.11
        ? (
            'No Novels in ${_shelves.where((s) => s.id == _shelfId).firstOrNull?.name ?? 'This Shelf'}',
            'Touch and hold a novel in your library, then choose Move to Shelf.',
          )
        // Figma 1.8 also offers Browse and Restore; those buttons arrive with their phases.
        : ('Your Library Is Empty', 'Add an EPUB, PDF or TXT file from your device.');
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(40, 0, 40, 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Golpo('Welcome'),
            const SizedBox(height: 16),
            Text(title, style: Txt.section, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: Txt.subhead.copyWith(color: Paper.fg2),
            ),
            if (!_hidden && _shelfId == null && show == 'all') ...[
              const SizedBox(height: 20),
              PillButton(
                key: const Key('add-book-file'),
                label: 'Add a Book File',
                onTap: _importing ? null : _addBookFile,
              ),
            ],
          ],
        ),
      ),
    );
  }

  // Filter and sort once per list or view, not on every rebuild (a tap in select mode, with 3,000 books).
  (List<BookItem>, LibrarySettings, List<BookItem>)? _shown;
  List<BookItem> _applied(List<BookItem> all, LibrarySettings view) {
    final s = _shown;
    if (s != null && identical(s.$1, all) && identical(s.$2, view)) return s.$3;
    return (_shown = (all, view, applyView(all, view))).$3;
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final all = _books;
    final books = all == null || view == null ? null : _applied(all, view);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final showChips = (all?.isNotEmpty ?? false) || _hidden || _shelves.isNotEmpty;
    final filtered = view != null && view.filter != 'all';
    return PopScope(
      canPop: _sel == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selectMode(false); // Android back leaves select mode
      },
      child: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: watchScroll(_edge),
            child: CustomScrollView(
              slivers: [
                SliverSafeArea(
                  bottom: false,
                  sliver: SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(_side + 4, 16, _side, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _sel == null ? 'Library' : '${_sel!.length} Selected',
                                  key: const Key('library-title'),
                                  style: Txt.largeTitle,
                                ),
                                // Figma 1.12: the active Show filter under the title, with a way back.
                                if (filtered && _sel == null)
                                  Row(
                                    children: [
                                      Text(
                                        '${showLabels[view.filter]} · ${books?.length ?? 0} '
                                        '${books?.length == 1 ? 'novel' : 'novels'}',
                                        style: Txt.footnote,
                                      ),
                                      const SizedBox(width: 8),
                                      GestureDetector(
                                        key: const Key('show-all'),
                                        onTap: () => _setView(copyView(view, filter: 'all')),
                                        child: Text('Show All', style: Txt.footnote.copyWith(color: Paper.accent)),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 44), // the pinned buttons' row
                        ],
                      ),
                    ),
                  ),
                ),
                if (showChips) SliverToBoxAdapter(child: _chips()),
                if (_sel != null && books != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(_side, 12, _side, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: GestureDetector(
                          key: const Key('select-all'),
                          onTap: () =>
                              setState(() => _sel = _sel!.length == books.length ? {} : {for (final b in books) b.id}),
                          child: SizedBox(
                            height: 28,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _sel!.length == books.length && books.isNotEmpty ? 'Deselect All' : 'Select All',
                                style: Txt.subhead.copyWith(color: Paper.accent),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (books == null)
                  const SliverFillRemaining(child: SizedBox())
                else if (books.isEmpty)
                  SliverFillRemaining(hasScrollBody: false, child: _empty())
                else
                  _bookSliver(books, view!, bottom),
              ],
            ),
          ),
          ScrollEdge(
            shown: _edge,
            title: _sel == null ? 'Library' : '${_sel!.length} Selected',
            top: 16,
            start: true,
            bottom: showChips ? _chips(_bandChips) : null,
          ),
          // Pinned so it stays when the grid scrolls under the scroll edge (1.2).
          Positioned(
            top: MediaQuery.paddingOf(context).top + 16,
            right: _side,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_importing)
                  Padding(
                    padding: EdgeInsets.only(right: 12),
                    child: LoadingCat.small(width: 34, color: Paper.accent),
                  ),
                if (_sel != null)
                  GestureDetector(
                    key: const Key('select-done'),
                    onTap: () => _selectMode(false),
                    child: SizedBox(
                      height: 44, // same as the ••• button, so nothing below moves
                      child: Center(
                        child: Text('Done', style: Txt.button.copyWith(color: Paper.accent)),
                      ),
                    ),
                  )
                else
                  // + opens where books can come from; ••• the view and shelves.
                  Glass(
                    radius: 22,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _headerButton('library-add', 'add', 'Add Books', _importing ? null : _addMenu),
                        SizedBox(width: 1, height: 20, child: ColoredBox(color: Palette.of(context).sep)),
                        _headerButton('library-more', 'more', 'Library Menu', _moreMenu),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (_sel != null) Positioned(left: 0, right: 0, bottom: 0, height: 150 + bottom, child: const BottomFade()),
          if (_sel != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: barBottom(context),
              child: SelectBar(
                count: _sel!.length,
                onAction: _act,
                onMore: _selectMore,
                items: [
                  ('move', 'Move', 'folder', true, null),
                  // Own books are always on the device; Download wakes up with online sources (Phase 2/4).
                  ('download', 'Download', 'download', !_selected.every((b) => b.downloaded), null),
                  ('read', 'Mark as Read', 'tick-double', true, null),
                  ('remove', 'Remove', 'delete', true, Paper.danger),
                  ('more', 'More', 'more', true, null),
                ],
              ),
            ),
          if (!_hidden && _sel == null && _broken.isNotEmpty)
            Positioned(
              left: 12,
              right: 12,
              bottom: aboveBar(context),
              child: _BrokenBanner(problems: _broken, onFix: _fixBroken, onOpen: _openProblems, onClose: _closeBroken),
            ),
          if (_hidden && _sel == null)
            Positioned(
              left: 0,
              right: 0,
              bottom: aboveBar(context),
              child: Center(
                child: _HiddenPill(count: books?.length ?? 0, onHide: () => widget.hiddenShelf.value = false),
              ),
            ),
        ],
      ),
    );
  }
}

/// Select-mode check circle (Figma 1.26 "Checked" / "Unchecked"): 26 round, white ring.
class _Check extends StatelessWidget {
  const _Check({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) => Container(
    width: 26,
    height: 26,
    decoration: BoxDecoration(
      color: on ? Paper.accent : const Color(0x40000000),
      shape: BoxShape.circle,
      border: Border.all(color: const Color(0xFFFFFFFF), width: 2),
    ),
    child: on ? Center(child: BtIcon('tick', size: 14, color: Paper.onInverse)) : null,
  );
}

/// Figma 1.44: a source fails for some library novels; Fix moves them.
class _BrokenBanner extends StatelessWidget {
  const _BrokenBanner({required this.problems, required this.onFix, required this.onOpen, required this.onClose});

  final List<UpdateProblemItem> problems;
  final VoidCallback onFix, onOpen, onClose;

  @override
  Widget build(BuildContext context) {
    final n = problems.length;
    return Glass(
      radius: 20,
      color: Paper.raised,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                key: const Key('broken-open'),
                behavior: HitTestBehavior.opaque,
                onTap: onOpen,
                child: Row(
                  children: [
                    BtIcon('alert', size: 20, color: Paper.danger),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            n == 1 ? '1 novel can’t update' : '$n novels can’t update',
                            style: Txt.headline,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            problems.first.problem == SourceProblem.removed
                                ? '${problems.first.sourceName} isn’t installed'
                                : '${problems.first.sourceName} isn’t working',
                            style: Txt.footnote,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            PillButton(key: const Key('broken-fix'), label: 'Fix', onTap: onFix, height: 36, padding: 16),
            Semantics(
              button: true,
              label: 'Close',
              child: GestureDetector(
                key: const Key('broken-close'),
                behavior: HitTestBehavior.opaque,
                onTap: onClose,
                child: SizedBox.square(dimension: 44, child: Center(child: BtIcon('close', size: 16, color: Paper.fg2))),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Figma 1.39 "Hidden pill": shown while the Hidden Shelf is open.
class _HiddenPill extends StatelessWidget {
  const _HiddenPill({required this.count, required this.onHide});

  final int count;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) => Glass(
    radius: 24,
    color: Paper.raised,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const BtIcon('eye-off', size: 18),
          const SizedBox(width: 10),
          Text('Hidden shelf · $count ${count == 1 ? 'novel' : 'novels'}', style: Txt.subhead),
          const SizedBox(width: 10),
          PillButton(key: const Key('hide-again'), label: 'Hide', onTap: onHide, height: 36, padding: 16),
        ],
      ),
    ),
  );
}

class _BookCell extends StatelessWidget {
  const _BookCell({
    required this.book,
    required this.badge,
    required this.titleStyle,
    required this.lines,
    required this.gap,
    required this.aspect,
    required this.checked,
    required this.onTap,
    required this.onLongPress,
  });

  final BookItem book;
  final bool? checked;
  final String badge;
  final TextStyle titleStyle;
  final int lines;
  final double gap, aspect;
  final VoidCallback onTap;
  final void Function(Rect cover) onLongPress;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Builder(
          builder: (cover) => GestureDetector(
            onTap: onTap,
            onLongPress: () => onLongPress(rectOf(cover)),
            child: AspectRatio(
              aspectRatio: 1 / aspect,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BookCover(title: book.title, path: book.coverPath, url: book.coverUrl),
                  Positioned(
                    left: badge == 'dot' ? 8 : 5.5,
                    top: badge == 'dot' ? 8 : 5.5,
                    child: UnreadBadge(count: book.unread, style: badge),
                  ),
                  if (checked != null) Positioned(top: 6, right: 6, child: _Check(on: checked!)),
                ],
              ),
            ),
          ),
        ),
        SizedBox(height: gap),
        GestureDetector(
          onTap: onTap,
          onLongPress: () => onLongPress(rectOf(context)),
          child: Text(book.title, maxLines: lines, overflow: TextOverflow.ellipsis, style: titleStyle),
        ),
      ],
    );
  }
}

/// Source id → name, for list rows. Filled on the first library refresh.
final _sourceNames = <String, String>{};

/// List layout row (Figma 1.4): 46×69 cover, title and chapter line, unread count right, inset hairline.
class _BookRow extends StatelessWidget {
  const _BookRow({
    required this.book,
    required this.badge,
    required this.last,
    required this.checked,
    required this.onTap,
    required this.onLongPress,
  });

  final BookItem book;
  final bool? checked;
  final String badge;
  final bool last;
  final VoidCallback onTap;
  final void Function(Rect cover) onLongPress;

  @override
  Widget build(BuildContext context) {
    final current = book.currentChapterIndex;
    // "Chapter 508 · <source>" (Figma 1.4); own books say how far along they are instead.
    final source = _sourceNames[book.sourceId];
    final detail = current == null
        ? '${book.totalChapters} ${book.totalChapters == 1 ? 'chapter' : 'chapters'}${source == null ? '' : ' · $source'}'
        : source == null
        ? 'Chapter ${current + 1} of ${book.totalChapters}'
        : 'Chapter ${current + 1} · $source';
    return InkWell(
      onTap: onTap,
      onLongPress: () => onLongPress(rectOf(context)),
      child: SizedBox(
        height: 90,
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  SizedBox(
                    width: 46,
                    height: 69,
                    child: BookCover(title: book.title, path: book.coverPath, url: book.coverUrl, radius: 5),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.novelTitleS),
                        const SizedBox(height: 4),
                        Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.footnote),
                      ],
                    ),
                  ),
                  if (checked != null) ...[const SizedBox(width: 14), _Check(on: checked!)],
                  if (checked == null && badge != 'off' && book.unread > 0) ...[
                    const SizedBox(width: 14),
                    badge == 'dot'
                        ? UnreadBadge(count: book.unread, style: 'dot')
                        : Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(color: Paper.accent, borderRadius: BorderRadius.circular(10)),
                            child: Text('${book.unread}', style: Txt.caption.copyWith(color: Paper.onInverse)),
                          ),
                  ],
                ],
              ),
            ),
            if (!last) Container(height: 1, margin: const EdgeInsets.only(left: 60), color: Paper.sep),
          ],
        ),
      ),
    );
  }
}

/// Novel cover (Figma "Cover"): image decoded at display size (spec §9.2 image rule 1), hairline
/// border, spine light, cover shadow. [TextCover] if there's no artwork.
/// Covers the plain image loader was refused (sites behind Cloudflare), fetched again through Rust, which replays
/// the browser check's cookie and User-Agent. A failure is dropped so a later check can retry it.
// ponytail: unbounded, a few KB per cover browsed this run; an LRU if memory ever shows it.
final _cleared = <String, Future<Uint8List?>>{};

Widget _clearedCover(String url, String title, int cacheWidth) => FutureBuilder(
  future: _cleared[url] ??= fetchImage(url: url).then<Uint8List?>((b) => b, onError: (_) {
    _cleared.remove(url);
    return null;
  }),
  builder: (_, s) => s.data == null
      ? TextCover(title: title)
      : Image.memory(s.data!, fit: BoxFit.cover, cacheWidth: cacheWidth, errorBuilder: (_, _, _) => TextCover(title: title)),
);

class BookCover extends StatelessWidget {
  const BookCover({super.key, required this.title, this.path, this.url, this.radius = 6});

  final String title;
  final String? path;

  /// Online novels: the source's cover image, used when there is no local file.
  final String? url;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final path = this.path;
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: r, boxShadow: Paper.coverShadow),
      child: ClipRRect(
        borderRadius: r,
        child: LayoutBuilder(
          builder: (context, box) => Stack(
            fit: StackFit.expand,
            children: [
              if (path == null && url != null)
                Image.network(
                  url!,
                  fit: BoxFit.cover,
                  cacheWidth: (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).round(),
                  errorBuilder: (_, _, _) =>
                      _clearedCover(url!, title, (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).round()),
                )
              else if (path == null)
                TextCover(title: title)
              else if (path.endsWith('.svg')) // a drawn EPUB cover
                SvgPicture.file(File(path), fit: BoxFit.cover)
              else
                Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  cacheWidth: (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).round(),
                  errorBuilder: (_, _, _) => TextCover(title: title),
                ),
              const Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 10,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0x29FFFFFF), Color(0x00FFFFFF), Color(0x14000000), Color(0x00000000)],
                      stops: [0, 0.5, 0.7, 1],
                    ),
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: r,
                  border: Border.all(color: const Color(0x1FFFFFFF), width: 0.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cover for books without artwork: the title in Newsreader on a tone picked from the title.
class TextCover extends StatelessWidget {
  const TextCover({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Spines.toneOf(title),
      // List-size covers (46 wide) show the tone only; the title sits beside them.
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 70
            ? const SizedBox.expand()
            : Padding(
                padding: const EdgeInsets.all(10),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    title,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.novelTitleS.copyWith(color: const Color(0xFFFFFDF8), fontSize: 13, height: 1.2),
                  ),
                ),
              ),
      ),
    );
  }
}

class _DashedCircle extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Paper.sep
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final r = size.width / 2 - 0.5;
    const dashes = 16;
    for (var i = 0; i < dashes; i++) {
      final a = i * 2 * 3.14159265 / dashes;
      canvas.drawArc(
        Rect.fromCircle(center: size.center(Offset.zero), radius: r),
        a,
        3.14159265 / dashes,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Sources as last listed: waiting for a fresh list held each novel page back ~30 ms after the tap.
List<SourceInfo>? _knownSources;

/// Open a book: online novels get their novel page (Figma 2.1), own books (or [reader]) the reader.
Future<void> openBook(BuildContext context, BookItem book, {bool reader = false}) async {
  Toast.hide();
  final (sourceId, url) = (book.sourceId, book.remoteUrl);
  SourceInfo? source;
  if (sourceId != null && !reader) {
    final fresh = sourcesList().then((l) => _knownSources = l);
    SourceInfo? find(List<SourceInfo> l) => l.where((s) => s.id == sourceId).firstOrNull;
    source = find(_knownSources ?? const []);
    // Not in the known list (just installed, or first open): wait for the fresh one.
    source == null ? source = find(await fresh) : fresh.ignore();
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => source != null && url != null
          ? NovelPage(source: source, url: url, title: book.title, cover: book.coverUrl, book: book)
          // ponytail: a novel whose source was uninstalled still opens in the reader with its saved chapters.
          : readerFor(book),
    ),
  );
}

/// Columns from the width: as many cells of at most [maxCell] as fit, cover [aspect] tall plus [below] for the
/// title. A delegate, not a SliverLayoutBuilder: that rebuilt the whole grid on every scrolled frame.
class _CoverGrid extends SliverGridDelegate {
  const _CoverGrid({
    required this.maxCell,
    required this.gap,
    required this.aspect,
    required this.below,
    required this.rowGap,
  });

  final double maxCell, gap, aspect, below, rowGap;

  @override
  SliverGridLayout getLayout(SliverConstraints c) {
    final cols = ((c.crossAxisExtent + gap) / (maxCell + gap)).ceil();
    final cellW = (c.crossAxisExtent - gap * (cols - 1)) / cols;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: cols,
      mainAxisSpacing: rowGap,
      crossAxisSpacing: gap,
      mainAxisExtent: cellW * aspect + below,
    ).getLayout(c);
  }

  @override
  bool shouldRelayout(_CoverGrid old) =>
      old.maxCell != maxCell || old.gap != gap || old.aspect != aspect || old.below != below || old.rowGap != rowGap;
}
