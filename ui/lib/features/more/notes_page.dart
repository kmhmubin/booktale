import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/faq.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover;
import '../reader/marks.dart' show markFill, markInk;
import '../reader/reader_page.dart';
import '../reader/share_quote.dart';
import 'settings_help.dart' show notesFaq;

const _screen = MethodChannel('booktale/screen');
const _colourNames = ['Yellow', 'Red', 'Green', 'Blue'];

/// A novel and its highlights.
typedef NovelNotes = ({BookItem book, List<MarkItem> marks});

Future<List<NovelNotes>> _loadAll() async {
  final out = <NovelNotes>[];
  for (final b in await markedBooks()) {
    out.add((book: b.book, marks: await bookMarks(bookId: b.book.id)));
  }
  return out;
}

bool _matches(MarkItem m, String q) =>
    q.isEmpty || m.text.toLowerCase().contains(q) || m.note.toLowerCase().contains(q);

List<MarkItem> _sorted(List<MarkItem> marks, bool byDate) =>
    byDate ? ([...marks]..sort((a, b) => b.createdAt.compareTo(a.createdAt))) : marks;

/// Notes & Highlights across books (Figma 7.22, 7.24 search, 7.27 ••• menu, 7.29 empty).
class NotesPage extends StatefulWidget {
  const NotesPage({super.key});

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  List<NovelNotes>? _all;
  var _query = '';
  var _byDate = false;
  final _search = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final all = await _loadAll();
    if (mounted) setState(() => _all = all);
  }

  Future<void> _more(Rect anchor, {Rect? from}) async {
    final pick = await showPopover<String>(
      context,
      anchor: anchor,
      from: from,
      width: 250,
      dim: true,
      items: (context) => [
        MenuRow(
          key: const Key('notes-export'),
          label: 'Export Notes',
          icon: 'share',
          onTap: () => Navigator.of(context).pop('export'),
        ),
        MenuRow(
          key: const Key('notes-sort'),
          label: _byDate ? 'Sort by Chapter' : 'Sort by Date',
          icon: 'sort',
          onTap: () => Navigator.of(context).pop('sort'),
        ),
      ],
    );
    if (!mounted) return;
    if (pick == 'sort') setState(() => _byDate = !_byDate);
    if (pick == 'export') await showExportNotes(context, _all ?? const []);
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final q = _query.trim().toLowerCase();
    final searching = _focus.hasFocus || q.isNotEmpty;
    final shown = [
      for (final n in all ?? const <NovelNotes>[])
        if (n.marks.where((m) => _matches(m, q)).isNotEmpty) n,
    ];
    final hits = shown.fold(0, (s, n) => s + n.marks.where((m) => _matches(m, q)).length);
    return TitlePage(
      key: const Key('notes-page'),
      action: all == null || all.isEmpty
          ? helpButton(context, 'About Notes', faq: notesFaq)
          : GlassPair(
              GlassPairButton(
                key: const Key('notes-more'),
                icon: 'more',
                label: 'More',
                onTap: (b) => _more(GlassPair.rectAround(b), from: rectOf(b)),
              ),
              GlassPairButton(
                key: const Key('help'),
                icon: 'help',
                label: 'Help',
                onTap: (_) => showHelp(context, 'About Notes', faq: notesFaq),
              ),
            ),
      children: [
        pageTitle('Notes & Highlights'),
        if (all != null && all.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 90),
            child: Column(
              key: const Key('notes-empty'),
              children: [
                Golpo('Notes'),
                const SizedBox(height: 14),
                Text('No Notes Yet', style: Txt.section),
                const SizedBox(height: 10),
                SizedBox(
                  width: 300,
                  child: Text(
                    'Highlight a line or add a note while reading. They’ll show up here.',
                    textAlign: TextAlign.center,
                    style: Txt.subhead.copyWith(color: Paper.fg2),
                  ),
                ),
              ],
            ),
          )
        else if (all != null) ...[
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(20)),
                  child: Row(
                    children: [
                      BtIcon('search', size: 16, color: Paper.fg2),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: const Key('notes-search'),
                          controller: _search,
                          focusNode: _focus,
                          onChanged: (v) => setState(() => _query = v),
                          style: Txt.body,
                          decoration: InputDecoration.collapsed(
                            hintText: 'Search notes',
                            hintStyle: Txt.body.copyWith(color: Paper.fg2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (searching) ...[
                const SizedBox(width: 14),
                GestureDetector(
                  onTap: () {
                    _search.clear();
                    _focus.unfocus();
                    setState(() => _query = '');
                  },
                  child: Text('Cancel', style: Txt.body.copyWith(color: Paper.accent)),
                ),
              ],
            ],
          ),
          if (q.isNotEmpty) ...[
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(hits == 1 ? '1 note matches' : '$hits notes match', style: Txt.footnote),
            ),
          ],
          for (final n in shown) ...[
            const SizedBox(height: 16),
            _NovelCard(
              notes: n,
              marks: _sorted(n.marks.where((m) => _matches(m, q)).toList(), _byDate),
              query: q,
              onChanged: _load,
            ),
          ],
        ],
      ],
    );
  }
}

class _NovelCard extends StatelessWidget {
  const _NovelCard({required this.notes, required this.marks, required this.query, required this.onChanged});

  final NovelNotes notes;
  final List<MarkItem> marks;
  final String query;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final b = notes.book;
    final total = notes.marks.length;
    final count = query.isEmpty
        ? '$total highlight${total == 1 ? '' : 's'}'
        : '${marks.length} of $total highlight${total == 1 ? '' : 's'}';
    return Container(
      decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
      child: Column(
        children: [
          GestureDetector(
            key: Key('notes-novel-${b.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NovelNotesPage(book: b)));
              onChanged();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 32,
                    height: 48,
                    child: BookCover(title: b.title, path: b.coverPath, url: b.coverUrl, radius: 5),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(b.title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 1),
                        Text(count, style: Txt.footnote),
                      ],
                    ),
                  ),
                  BtIcon('chev-right', size: 15, color: Paper.fg2),
                ],
              ),
            ),
          ),
          for (final m in marks) ...[
            Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 14), color: Paper.sep),
            NoteEntry(book: b, mark: m, onChanged: onChanged),
          ],
        ],
      ),
    );
  }
}

/// One highlight: colour bar, the quote, the note, "Chapter n · when". Tap opens the chapter; touch and hold
/// opens its menu (Figma 7.25).
class NoteEntry extends StatelessWidget {
  const NoteEntry({super.key, required this.book, required this.mark, required this.onChanged});

  final BookItem book;
  final MarkItem mark;
  final VoidCallback onChanged;

  Widget _body() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 3,
            decoration: BoxDecoration(color: markFill(mark.colour), borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(mark.text, style: Txt.reading.copyWith(fontSize: 16, height: 23 / 16)),
                if (mark.note.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(mark.note, style: Txt.subhead.copyWith(color: Paper.accent)),
                ],
                const SizedBox(height: 4),
                Text('Chapter ${mark.chapterIndex + 1} · ${dayLabel(mark.createdAt.toInt())}', style: Txt.caption),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  void _open(BuildContext context, {int? chapter}) => Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => ReaderPage(book: book, startChapter: chapter ?? mark.chapterIndex),
    ),
  );

  Future<void> _menu(BuildContext context) async {
    final pick = await showPopover<String>(
      context,
      anchor: rectOf(context),
      width: 250,
      dim: true,
      lifted: Container(
        decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(14)),
        child: _body(),
      ),
      items: (context) => [
        for (final (id, label, icon) in const [
          ('chapter', 'Go to Chapter', 'book-open'),
          ('edit', 'Edit Note', 'note'),
          ('copy', 'Copy', 'note'),
          ('share', 'Share Quote', 'share'),
        ])
          MenuRow(key: Key('note-$id'), label: label, icon: icon, onTap: () => Navigator.of(context).pop(id)),
        const MenuGap(),
        MenuRow(
          key: const Key('note-delete'),
          label: 'Delete',
          icon: 'delete',
          color: Paper.danger,
          onTap: () => Navigator.of(context).pop('delete'),
        ),
      ],
    );
    if (!context.mounted) return;
    switch (pick) {
      case 'chapter':
        _open(context);
      case 'edit':
        if (await showEditNote(context, mark)) onChanged();
      case 'copy':
        await Clipboard.setData(ClipboardData(text: mark.text));
        if (context.mounted) Toast.show(context, 'Copied', icon: 'tick');
      case 'share':
        await showShareQuote(
          context,
          quote: mark.text,
          book: book.title,
          author: book.author,
          chapter: mark.chapterIndex + 1,
          font: 'Newsreader',
        );
      case 'delete':
        await deleteMark(id: mark.id);
        onChanged();
        if (context.mounted) {
          Toast.show(
            context,
            'Highlight deleted',
            icon: 'delete',
            undo: () async {
              await restoreMark(id: mark.id);
              onChanged();
            },
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: Key('note-entry-${mark.id}'),
    behavior: HitTestBehavior.opaque,
    onTap: () => _open(context),
    onLongPress: () => _menu(context),
    child: _body(),
  );
}

/// Edit Note (Figma 7.26).
Future<bool> showEditNote(BuildContext context, MarkItem mark) async {
  final field = TextEditingController(text: mark.note);
  final saved = await showBtSheet<bool>(
    context,
    title: 'Note',
    confirmKey: const Key('note-save'),
    onConfirm: (context) async {
      await updateMark(id: mark.id, colour: mark.colour, note: field.text.trim());
      if (context.mounted) Navigator.of(context).pop(true);
    },
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '“${mark.text}”',
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: Txt.reading.copyWith(color: Paper.fg2),
        ),
        const SizedBox(height: 14),
        Container(
          height: 96,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(14)),
          child: TextField(
            key: const Key('note-field'),
            controller: field,
            autofocus: true,
            maxLines: null,
            expands: true,
            style: Txt.body,
            decoration: InputDecoration.collapsed(
              hintText: 'Add a note',
              hintStyle: Txt.body.copyWith(color: Paper.fg2),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Chapter ${mark.chapterIndex + 1} · Highlighted ${dayLabel(mark.createdAt.toInt()).toLowerCase()}',
          style: Txt.footnote,
        ),
      ],
    ),
  );
  // Not disposed: the sheet still animates out with it. GC takes it.
  return saved == true;
}

/// One novel's notes (Figma 7.23): filter by colour or notes only.
class NovelNotesPage extends StatefulWidget {
  const NovelNotesPage({super.key, required this.book});

  final BookItem book;

  @override
  State<NovelNotesPage> createState() => _NovelNotesPageState();
}

class _NovelNotesPageState extends State<NovelNotesPage> {
  List<MarkItem>? _marks;

  /// null = All, 0–3 a colour, -1 = with a note.
  int? _filter;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final m = await bookMarks(bookId: widget.book.id);
    if (mounted) setState(() => _marks = m);
  }

  Widget _chip(String label, int? value, {Color? dot}) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: GestureDetector(
      onTap: () => setState(() => _filter = value),
      child: Container(
        height: 35,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: _filter == value ? Paper.accentTint : Paper.selected,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dot != null) ...[
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
            ],
            Text(label, style: Txt.subhead.copyWith(color: _filter == value ? Paper.accent : Paper.fg)),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final all = _marks ?? const <MarkItem>[];
    final colours = {for (final m in all) m.colour}.toList()..sort();
    final shown = [
      for (final m in all)
        if (_filter == null || (_filter == -1 ? m.note.isNotEmpty : m.colour == _filter)) m,
    ];
    return TitlePage(
      key: const Key('novel-notes'),
      children: [
        pageTitle(widget.book.title),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            children: [
              _chip('All ${all.length}', null),
              for (final c in colours) _chip(_colourNames[c.clamp(0, 3)], c, dot: markInk(c)),
              if (all.any((m) => m.note.isNotEmpty)) _chip('Notes', -1),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (shown.isNotEmpty)
          Container(
            decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
            child: Column(
              children: [
                for (final (i, m) in shown.indexed) ...[
                  if (i > 0) Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 14), color: Paper.sep),
                  NoteEntry(book: widget.book, mark: m, onChanged: _load),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// Export Notes (Figma 7.28): Markdown or plain text, all novels or one, saved to Downloads.
Future<void> showExportNotes(BuildContext context, List<NovelNotes> all) async {
  var markdown = true;
  NovelNotes? only;
  int count(NovelNotes? n) => n == null ? all.fold(0, (s, x) => s + x.marks.length) : n.marks.length;
  final go = await showBtSheet<bool>(
    context,
    title: 'Export Notes',
    confirmKey: const Key('export-notes-save'),
    onConfirm: (context) async => Navigator.of(context).pop(true),
    builder: (context, setState) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Format', style: Txt.footnote),
        const SizedBox(height: 8),
        Panel(
          indent: 16,
          color: Paper.selected,
          radius: 14,
          children: [
            for (final (md, label, detail) in const [
              (true, 'Markdown', 'Works with Obsidian and Notion'),
              (false, 'Plain Text', '.txt'),
            ])
              GestureDetector(
                key: Key('export-${md ? 'md' : 'txt'}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => markdown = md),
                child: SizedBox(
                  height: 60,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(label, style: Txt.body),
                              Text(detail, style: Txt.footnote),
                            ],
                          ),
                        ),
                        if (markdown == md) BtIcon('tick', size: 18, color: Paper.accent),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text('Include', style: Txt.footnote),
        const SizedBox(height: 8),
        Builder(
          builder: (cx) => Panel(
            indent: 16,
            color: Paper.selected,
            radius: 14,
            children: [
              OptionRow(
                label: only?.book.title ?? 'All Novels',
                onTap: () async {
                  final pick = await showPopover<NovelNotes?>(
                    cx,
                    anchor: rectOf(cx),
                    width: 280,
                    items: (context) => [
                      MenuRow(label: 'All Novels', onTap: () => Navigator.of(context).pop(null)),
                      for (final n in all) MenuRow(label: n.book.title, onTap: () => Navigator.of(context).pop(n)),
                    ],
                  );
                  setState(() => only = pick);
                },
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${count(only)} notes', style: Txt.body.copyWith(color: Paper.fg2)),
                    const SizedBox(width: 6),
                    BtIcon('chev-right', size: 15, color: Paper.fg2),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  final text = notesText(only == null ? all : [only!], markdown: markdown);
  final d = DateTime.now();
  final name =
      'booktale-notes-${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}.${markdown ? 'md' : 'txt'}';
  final file = File('${(await getTemporaryDirectory()).path}/$name');
  await file.writeAsString(text);
  final saved = await _screen.invokeMethod<bool>('saveFile', file.path).catchError((_) => false) == true;
  if (!context.mounted) return;
  Toast.show(
    context,
    saved ? 'Saved to Downloads · $name' : 'Exported $name',
    icon: 'tick',
    action: 'Share',
    undo: () => _screen.invokeMethod<void>('shareFile', file.path).catchError((_) {}), done: true);
}

/// The export file's text. Public for the test.
String notesText(List<NovelNotes> novels, {required bool markdown}) {
  final out = StringBuffer(markdown ? '# Notes & Highlights\n' : 'Notes & Highlights\n');
  for (final n in novels) {
    final by = n.book.author == null || n.book.author!.isEmpty ? '' : ' — ${n.book.author}';
    out.write(markdown ? '\n## ${n.book.title}$by\n' : '\n${n.book.title}$by\n${'=' * 20}\n');
    for (final m in n.marks) {
      final when = DateTime.fromMillisecondsSinceEpoch(m.createdAt.toInt() * 1000).toIso8601String().substring(0, 10);
      if (markdown) {
        out.write('\n> ${m.text.replaceAll('\n', '\n> ')}\n');
        if (m.note.isNotEmpty) out.write('\n${m.note}\n');
        out.write('\n*Chapter ${m.chapterIndex + 1} · $when*\n');
      } else {
        out.write('\n“${m.text}”\n');
        if (m.note.isNotEmpty) out.write('${m.note}\n');
        out.write('Chapter ${m.chapterIndex + 1} · $when\n');
      }
    }
  }
  return out.toString();
}
