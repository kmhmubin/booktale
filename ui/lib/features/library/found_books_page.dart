import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/found.dart';
import '../../theme/components.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../browse/places.dart' show grouped;
import '../more/booktale_folder.dart';
import '../more/downloads_page.dart' show sizeOf;
import '../onboarding/step_parts.dart';
import 'folder_books.dart';
import 'library_page.dart' show CoverGrid, TextCover;

/// Choose a folder and go over the books in it: from the empty library and Settings. True when that was confirmed.
Future<bool> chooseFolderOfBooks(BuildContext context) async =>
    await chooseBooktaleFolder(context, say: false) && context.mounted && await goOverFolder(context);

/// Go over the books in the folder in use.
Future<bool> goOverFolder(BuildContext context) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => FoundBooksPage(
          onDone: ({bool skipped = false, String? first}) => Navigator.of(context).pop(!skipped),
        ),
      ),
    ) ??
    false;

/// The books in the folder, each ticked or left out, then added; or that there are none. Nothing is added, and the
/// folder isn't watched, until the button is pressed.
class FoundBooksPage extends StatefulWidget {
  const FoundBooksPage({super.key, required this.onDone, this.step, this.freeSpace});

  /// Where it is in the first launch; null anywhere else.
  final int? step;

  /// [first]: the title of the first book being added. [skipped]: Not Now.
  final void Function({bool skipped, String? first}) onDone;

  /// For tests; the device's otherwise.
  final Future<int?> Function()? freeSpace;

  @override
  State<FoundBooksPage> createState() => _FoundBooksPageState();
}

class _FoundBooksPageState extends State<FoundBooksPage> {
  List<FoundBook>? _books;
  final _ticked = <String>{};
  final _covers = _Covers();
  String? _folder;
  int? _free;
  Timer? _count;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void dispose() {
    _count?.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    setState(() => _books = null);
    _count ??= Timer.periodic(const Duration(milliseconds: 250), (_) => setState(() {}));
    final folder = await folderRoot();
    final free =
        await (widget.freeSpace?.call() ??
            const MethodChannel('booktale/screen').invokeMethod<int>('freeSpace').catchError((_) => null));
    final books = await foundScan().catchError((_) => <FoundBook>[]);
    _count?.cancel();
    _count = null;
    if (!mounted) return;
    setState(() {
      _folder = folder;
      _free = free;
      _books = books;
      _ticked
        ..clear()
        // A text file is often notes, not a book; and what was left out or removed once isn't pushed again.
        ..addAll([for (final b in books) if (b.format != 'TXT' && !b.before) b.rel]);
    });
  }

  Future<void> _another() async {
    if (await chooseBooktaleFolder(context, say: false) && mounted) await _look();
  }

  void _done() {
    // Another page is on top already: a second tap. Back from it, the button works again.
    if (ModalRoute.isCurrentOf(context) == false) return;
    final books = _books!;
    FolderBooks.confirm(
      // The shelf shows what came last first: A to Z that way.
      [for (final b in books.reversed) if (_ticked.contains(b.rel)) b.rel],
      [for (final b in books) if (!_ticked.contains(b.rel)) b.rel],
    ).catchError((Object e) => logLine('Folder: $e'));
    widget.onDone(first: books.where((b) => _ticked.contains(b.rel)).firstOrNull?.title);
  }

  void _toggle(FoundBook b) => setState(() => _ticked.remove(b.rel) ? null : _ticked.add(b.rel));

  @override
  Widget build(BuildContext context) {
    final books = _books;
    if (books == null) return _looking();
    return books.isEmpty ? _none() : _found(books);
  }

  Widget _looking() {
    final n = foundCount();
    return StepPage(
      key: const Key('found-looking'),
      step: widget.step,
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 60),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Golpo('Search'),
                const SizedBox(height: 24),
                StepWords('Looking for books', text: n == 0 ? ' ' : '${grouped(n)} found', centre: true),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _none() => StepPage(
    key: const Key('found-none'),
    step: widget.step == null ? null : 1,
    skip: widget.step == null ? null : 'Not Now',
    onSkip: () => widget.onDone(skipped: true),
    slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Golpo('Search'),
              const SizedBox(height: 24),
              StepWords(
                // Gone over before: what it has was taken then, or is on its way.
                foundOn()
                    ? 'Nothing new in ${_folder ?? 'that folder'}'
                    : 'No books in ${_folder ?? 'that folder'}',
                text: foundOn()
                    ? 'The books there are in your library, or on their way. New ones you put there are added too.'
                    : 'Booktale looked for EPUB, PDF, Kindle, FB2, DjVu and text files. Books you put there later will '
                    'still be added.',
                centre: true,
              ),
            ],
          ),
        ),
      ),
    ],
    foot: [
      PillButton(key: const Key('ob-next'), label: 'Choose Another Folder', height: 52, onTap: _another),
      SoftButton(key: const Key('found-continue'), label: 'Continue', onTap: _done),
    ],
  );

  Widget _found(List<FoundBook> books) {
    final n = books.length, ticked = _ticked.length;
    int size(Iterable<FoundBook> of) => of.fold(0, (sum, b) => sum + b.size.toInt());
    final folders = {for (final b in books) b.rel.contains('/') ? b.rel.substring(0, b.rel.lastIndexOf('/')) : ''}.length;
    final needs = size(books.where((b) => _ticked.contains(b.rel)));
    final free = _free;
    final full = free != null && needs > free;
    final text = MediaQuery.textScalerOf(context).scale(18) * 2;
    return StepPage(
      key: const Key('found-books'),
      step: widget.step,
      wide: true,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StepWords('Found ${grouped(n)} book${n == 1 ? '' : 's'}'),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '$folders folder${folders == 1 ? '' : 's'} · ${sizeOf(size(books))}',
                      style: Txt.subhead.copyWith(color: Paper.fg2),
                    ),
                    StepLink(
                      ticked == 0 ? 'Select All' : 'Deselect All',
                      onTap: () => setState(() {
                        ticked == 0 ? _ticked.addAll([for (final b in books) b.rel]) : _ticked.clear();
                      }),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverGrid.builder(
            gridDelegate: CoverGrid(maxCell: 132, gap: 14, aspect: 1.36, below: 8 + text + 2, rowGap: 18),
            itemCount: n,
            itemBuilder: (context, i) => _Cell(
              key: Key('found-${books[i].rel}'),
              book: books[i],
              covers: _covers,
              ticked: _ticked.contains(books[i].rel),
              onTap: () => _toggle(books[i]),
            ),
          ),
        ),
      ],
      foot: [
        if (full)
          Text(
            'Needs ${sizeOf(needs)}. ${sizeOf(free)} is free.',
            textAlign: TextAlign.center,
            style: Txt.subhead.copyWith(color: Paper.danger),
          ),
        Opacity(
          opacity: full ? 0.45 : 1,
          child: PillButton(
            key: const Key('ob-next'),
            label: ticked == 0 ? 'Continue' : 'Add ${grouped(ticked)} Book${ticked == 1 ? '' : 's'}',
            height: 52,
            onTap: full ? null : _done,
          ),
        ),
      ],
    );
  }
}

class _Cell extends StatefulWidget {
  const _Cell({super.key, required this.book, required this.covers, required this.ticked, required this.onTap});

  final FoundBook book;
  final _Covers covers;
  final bool ticked;
  final VoidCallback onTap;

  @override
  State<_Cell> createState() => _CellState();
}

class _CellState extends State<_Cell> {
  Uint8List? _cover;

  @override
  void initState() {
    super.initState();
    if (widget.book.format != 'EPUB') return;
    _cover = widget.covers.known(widget.book.rel);
    if (_cover == null) widget.covers.ask(widget.book.rel, this, (c) => setState(() => _cover = c));
  }

  @override
  void dispose() {
    widget.covers.drop(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.book.title, on = widget.ticked;
    return Semantics(
      container: true,
      button: true,
      selected: on,
      label: title,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: Pressable(
        onTap: widget.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1 / 1.36,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedOpacity(
                    opacity: on ? 1 : 0.45,
                    duration: Motion.quick,
                    child: DecoratedBox(
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), boxShadow: on ? Paper.coverShadow : null),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: switch (_cover) {
                          null => TextCover(title: title, top: true), // the tick is at the bottom
                          final bytes => Image.memory(
                            bytes,
                            fit: BoxFit.cover,
                            cacheWidth: (132 * MediaQuery.devicePixelRatioOf(context)).round(),
                            errorBuilder: (_, _, _) => TextCover(title: title, top: true),
                          ),
                        },
                      ),
                    ),
                  ),
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: on ? Paper.accent : Paper.panel.withValues(alpha: 0.6),
                        border: Border.all(color: on ? Paper.panel : Paper.fg2, width: on ? 2 : 1.5),
                      ),
                      child: on ? BtIcon('tick', size: 14, color: Paper.panel) : null,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Txt.novelTitleS),
            ),
          ],
        ),
      ),
    );
  }
}

/// Covers of files not in the library yet: two at a time, those last scrolled to first, and only the last 80 kept.
class _Covers {
  final _kept = <String, Uint8List>{};
  final _asked = <(String, Object, ValueChanged<Uint8List>)>[];
  var _busy = 0;

  Uint8List? known(String rel) {
    final c = _kept.remove(rel);
    return c == null ? null : _kept[rel] = c;
  }

  void ask(String rel, Object who, ValueChanged<Uint8List> got) {
    _asked.add((rel, who, got));
    _next();
  }

  void drop(Object who) => _asked.removeWhere((a) => a.$2 == who);

  Future<void> _next() async {
    if (_busy >= 2 || _asked.isEmpty) return;
    _busy++;
    final (rel, who, got) = _asked.removeLast();
    final c = await foundCover(rel: rel).catchError((_) => null);
    _busy--;
    if (c != null) {
      _kept[rel] = c;
      if (_kept.length > 80) _kept.remove(_kept.keys.first);
      if ((who as State).mounted) got(c);
    }
    unawaited(_next());
  }
}
