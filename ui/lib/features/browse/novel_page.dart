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
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (!did) Navigator.of(context).pop(_inLibrary);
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
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Row(
                              children: [
                                Text(
                                  _chapters.length == 1 ? '1 Chapter' : '${_chapters.length} Chapters',
                                  key: const Key('novel-chapter-count'),
                                  style: Txt.headline,
                                ),
                                if (_loadingMore) ...[
                                  const SizedBox(width: 10),
                                  const SizedBox.square(
                                    dimension: 14,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Paper.fg2),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, pad.bottom + 40),
                  sliver: SliverFixedExtentList.builder(
                    itemCount: _chapters.length,
                    itemExtent: 60,
                    itemBuilder: (context, i) => _ChapterRow(
                      key: Key('chapter-$i'),
                      chapter: _chapters[i],
                      current: i == reading,
                      onTap: () => _read(i),
                    ),
                  ),
                ),
              ],
            ),
            Positioned(
              top: pad.top + 6,
              left: 16,
              child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).pop(_inLibrary)),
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
  const _ChapterRow({super.key, required this.chapter, required this.current, required this.onTap});

  final ChapterItem chapter;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Paper.sep)),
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
          if (current) Text('Reading', style: Txt.caption.copyWith(color: Paper.accent)),
        ],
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
