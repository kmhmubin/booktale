import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../spike/spikes_page.dart';
import '../../src/rust/api/library.dart';
import '../../theme/paper.dart';
import '../reader/reader_page.dart';

/// Library: every book on the device, most recently read first.
// ponytail: grid only; shelves, list view, sort/filter, select mode and the tab bar shell come in 1d.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<BookItem>? _books;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final books = await libraryBooks();
    if (mounted) setState(() => _books = books);
  }

  void _toast(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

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

  @override
  Widget build(BuildContext context) {
    final books = _books;
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar.large(
            title: const Text('Library'),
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
              if (kDebugMode)
                IconButton(
                  tooltip: 'Developer spikes',
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SpikesPage())),
                  icon: const Icon(Icons.science_outlined),
                ),
            ],
          ),
          if (books == null)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
          else if (books.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.menu_book_outlined, size: 48, color: Paper.fg2),
                    const SizedBox(height: 12),
                    const Text('No books yet', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    const Text('Add an EPUB or TXT file from your device.', style: TextStyle(color: Paper.fg2)),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _addBookFile, child: const Text('Add a Book File')),
                  ],
                ),
              ),
            )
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
                    itemBuilder: (context, i) => _BookTile(book: books[i], onTap: () => _open(books[i])),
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
  const _BookTile({required this.book, required this.onTap});

  final BookItem book;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final current = book.currentChapterIndex;
    return GestureDetector(
      onTap: onTap,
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
