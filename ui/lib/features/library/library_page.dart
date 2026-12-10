import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../spike/spikes_page.dart';
import '../../src/rust/api/library.dart';
import '../../theme/paper.dart';
import '../reader/reader_page.dart';
import 'shelves.dart';

/// Library: books on the device, most recently read first, narrowed by shelf chips.
/// The Hidden Shelf is revealed by touching and holding the Library title.
// ponytail: grid only; list view, sort/filter and select mode come later. The hold moves to the
// Library tab when the tab bar shell lands; optional biometric lock (spec §9.5) is a later setting.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<BookItem>? _books;
  List<ShelfItem> _shelves = const [];
  int? _shelfId; // null = All
  bool _hidden = false; // showing the Hidden Shelf
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final shelves = await libraryShelves();
    final shelfId = shelves.any((s) => s.id == _shelfId) ? _shelfId : null;
    final books = await libraryBooks(hidden: _hidden, shelfId: _hidden ? null : shelfId);
    if (mounted) {
      setState(() {
        _shelves = shelves;
        _shelfId = shelfId;
        _books = books;
      });
    }
  }

  void _select({int? shelf, bool hidden = false}) {
    setState(() {
      _shelfId = shelf;
      _hidden = hidden;
    });
    _refresh();
  }

  void _toast(String text, {VoidCallback? undo}) {
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text),
        action: undo == null ? null : SnackBarAction(label: 'Undo', onPressed: undo),
        persist: false, // Undo toasts time out (Figma); Flutter keeps toasts with an action by default
        duration: const Duration(seconds: 8),
      ),
    );
  }

  Future<void> _addBookFile() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['epub', 'txt']);
    if (files.isEmpty) return;
    setState(() => _importing = true);
    for (final f in files) {
      try {
        await importBook(fileName: f.name, bytes: await f.xFile.readAsBytes());
        if (mounted) _toast('Added ${f.name}');
      } catch (e) {
        if (mounted) _toast('Couldn’t add ${f.name}: $e');
      }
    }
    if (mounted) setState(() => _importing = false);
    await _refresh();
  }

  Future<void> _open(BookItem book) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReaderPage(book: book)));
    await _refresh();
  }

  Future<void> _setHidden(BookItem book, bool hidden) async {
    await setHidden(bookIds: Int64List.fromList([book.id]), hidden: hidden);
    await _refresh();
    if (!mounted) return;
    _toast(
      hidden ? 'Moved to Hidden Shelf' : 'Moved back to your Library',
      undo: () async {
        await setHidden(bookIds: Int64List.fromList([book.id]), hidden: !hidden);
        await _refresh();
      },
    );
  }

  /// Touch and hold a cover.
  Future<void> _bookMenu(BookItem book) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Paper.panel,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (!_hidden)
              ListTile(
                leading: const Icon(Icons.bookmarks_outlined),
                title: const Text('Move to Shelf'),
                onTap: () => Navigator.of(context).pop('shelf'),
              ),
            ListTile(
              leading: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              title: Text(_hidden ? 'Remove from Hidden Shelf' : 'Move to Hidden Shelf'),
              onTap: () => Navigator.of(context).pop('hide'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'shelf':
        if (await showMoveToShelfSheet(context, book)) await _refresh();
      case 'hide':
        await _setHidden(book, !_hidden);
    }
  }

  /// Touch and hold the Library title (stand-in for the Library tab).
  Future<void> _titleMenu(LongPressStartDetails d) async {
    final p = d.globalPosition;
    final choice = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromLTRB(p.dx, p.dy, p.dx, p.dy),
      items: [
        PopupMenuItem(
          key: const Key('toggle-hidden-shelf'),
          value: !_hidden,
          child: Text(_hidden ? 'Hide Again' : 'Show Hidden Shelf'),
        ),
      ],
    );
    if (choice != null) _select(hidden: choice);
  }

  Future<void> _moreMenu(String choice) async {
    switch (choice) {
      case 'new':
        await showNewShelfDialog(context);
      case 'edit':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EditShelvesPage()));
      case 'spikes':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SpikesPage()));
    }
    await _refresh();
  }

  Widget _chips() {
    Widget chip(String label, bool selected, VoidCallback onTap, {Key? key}) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(key: key, label: Text(label), selected: selected, onSelected: (_) => onTap()),
    );
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: _hidden
            ? [
                chip('Hidden', true, () {}, key: const Key('chip-hidden')),
                TextButton(key: const Key('hide-again'), onPressed: () => _select(), child: const Text('Hide Again')),
              ]
            : [
                chip('All', _shelfId == null, () => _select()),
                for (final s in _shelves) chip(s.name, _shelfId == s.id, () => _select(shelf: s.id)),
              ],
      ),
    );
  }

  Widget _empty() {
    final (title, hint) = _hidden
        ? ('Hidden Shelf is empty', 'Touch and hold a cover, then choose Move to Hidden Shelf.')
        : _shelfId != null
        ? ('No books on this shelf', 'Touch and hold a cover, then choose Move to Shelf.')
        : ('No books yet', 'Add an EPUB or TXT file from your device.');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_hidden ? Icons.visibility_off_outlined : Icons.menu_book_outlined, size: 48, color: Paper.fg2),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Paper.fg2),
            ),
            if (!_hidden && _shelfId == null) ...[
              const SizedBox(height: 16),
              FilledButton(onPressed: _addBookFile, child: const Text('Add a Book File')),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final books = _books;
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar.large(
            title: GestureDetector(
              key: const Key('library-title'),
              onLongPressStart: _titleMenu,
              child: const Text('Library'),
            ),
            backgroundColor: Paper.bg,
            actions: [
              IconButton(
                key: const Key('add-book-file'),
                tooltip: 'Add a Book File',
                onPressed: _importing ? null : _addBookFile,
                icon: _importing
                    ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add),
              ),
              PopupMenuButton<String>(
                key: const Key('library-more'),
                tooltip: 'More',
                icon: const Icon(Icons.more_horiz),
                onSelected: _moreMenu,
                itemBuilder: (context) => [
                  const PopupMenuItem(value: 'new', child: Text('New Shelf')),
                  const PopupMenuItem(value: 'edit', child: Text('Edit Shelves')),
                  if (kDebugMode) const PopupMenuItem(value: 'spikes', child: Text('Developer spikes')),
                ],
              ),
            ],
          ),
          if (_hidden || _shelves.isNotEmpty) SliverToBoxAdapter(child: _chips()),
          if (books == null)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
          else if (books.isEmpty)
            SliverFillRemaining(hasScrollBody: false, child: _empty())
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              sliver: SliverLayoutBuilder(
                builder: (context, c) {
                  // Tile height = 2:3 cover + two title lines + one detail line at the user's text size.
                  const maxTile = 130.0, gap = 16.0;
                  final cols = ((c.crossAxisExtent + gap) / (maxTile + gap)).ceil();
                  final tileW = (c.crossAxisExtent - gap * (cols - 1)) / cols;
                  final scale = MediaQuery.textScalerOf(context);
                  final textH = scale.scale(13) * 1.25 * 2 + 2 + scale.scale(12) * 1.5;
                  return SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: 20,
                      crossAxisSpacing: gap,
                      mainAxisExtent: tileW * 1.5 + 8 + textH + 4,
                    ),
                    itemCount: books.length,
                    itemBuilder: (context, i) =>
                        _BookTile(book: books[i], onTap: () => _open(books[i]), onLongPress: () => _bookMenu(books[i])),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _BookTile extends StatelessWidget {
  const _BookTile({required this.book, required this.onTap, required this.onLongPress});

  final BookItem book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final current = book.currentChapterIndex;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: BookCover(title: book.title, path: book.coverPath),
          ),
          const SizedBox(height: 8),
          Text(
            book.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.25),
          ),
          const SizedBox(height: 2),
          Text(
            current == null ? '${book.totalChapters} chapters' : 'Ch ${current + 1} of ${book.totalChapters}',
            style: const TextStyle(fontSize: 12, color: Paper.fg2),
          ),
        ],
      ),
    );
  }
}

/// The book's cover image, decoded at display size (spec §9.2 image rule 1); [TextCover] if none.
class BookCover extends StatelessWidget {
  const BookCover({super.key, required this.title, this.path});

  final String title;
  final String? path;

  @override
  Widget build(BuildContext context) {
    final path = this.path;
    if (path == null) return TextCover(title: title);
    return LayoutBuilder(
      builder: (context, box) => ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.file(
          File(path),
          fit: BoxFit.cover,
          cacheWidth: (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).round(),
          errorBuilder: (_, _, _) => TextCover(title: title),
        ),
      ),
    );
  }
}

/// Cover for books without artwork: the title on a tone picked from the title.
class TextCover extends StatelessWidget {
  const TextCover({super.key, required this.title});

  final String title;

  static const _tones = [Color(0xFF9C4128), Color(0xFF3F5E5A), Color(0xFF4A5578), Color(0xFF7A5C2E), Color(0xFF5E4A6B)];

  @override
  Widget build(BuildContext context) {
    final tone = _tones[title.codeUnits.fold(0, (a, c) => a + c) % _tones.length];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tone,
        borderRadius: BorderRadius.circular(6),
        boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Text(
            title,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFFFFDF8), fontFamily: 'serif', fontSize: 15, height: 1.2),
          ),
        ),
      ),
    );
  }
}
