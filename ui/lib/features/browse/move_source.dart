import 'package:material_ui/material_ui.dart';
import '../../l10n/l10n.dart';

import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover, libraryChanged;
import '../more/downloads_page.dart' show kickDownloads;
import 'novel_page.dart' show NovelPage;

/// A candidate on another source: its search card and, once loaded, its page (chapter count, saved book).
class _Match {
  _Match(this.source, this.card);
  final SourceInfo source;
  final NovelCard card;
  NovelInfo? info;
}

String normTitle(String t) => t.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

/// The result that is this novel: same title first, else the first one.
NovelCard? bestMatch(List<NovelCard> cards, String title) =>
    cards.where((c) => normTitle(c.title) == normTitle(title)).firstOrNull ?? cards.firstOrNull;

/// Move to New Source (Figma 2.12–2.14): the best match on each other source; pick one, confirm, move.
/// Returns the new novel's source and URL once moved.
Future<(SourceInfo, String)?> showMoveSource(
  BuildContext context, {
  required int bookId,
  required String title,
  required SourceInfo current,
  required int chapters,
  required int reading,
}) async {
  final sources = (await sourcesList()).where((s) => s.id != current.id).toList();
  if (!context.mounted) return null;
  final found = <String, _Match?>{}; // source id → match; null = no match; absent = still searching
  var started = false;
  return showBtSheet<(SourceInfo, String)>(
    context,
    title: l10n.moveToNewSource2,
    maxHeight: 0.85,
    builder: (sheet, setState) {
      if (!started) {
        started = true;
        for (final s in sources) {
          () async {
            _Match? m;
            try {
              final cards = (await sourceNovels(sourceId: s.id, query: title, picked: const [], page: 1)).novels;
              final best = bestMatch(cards, title);
              if (best != null) {
                m = _Match(s, best)..info = await sourceNovel(sourceId: s.id, url: best.url);
              }
            } catch (_) {}
            if (sheet.mounted) setState(() => found[s.id] = m);
          }();
        }
      }
      Widget row(
        Widget cover,
        String name,
        String line1,
        String line2, {
        Color? tint,
        Widget? trailing,
        VoidCallback? onTap,
        Key? key,
      }) => GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              SizedBox(width: 36, height: 50, child: cover),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: Txt.headline),
                    Text(line1, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.subhead),
                    Text(line2, style: Txt.footnote.copyWith(color: tint)),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Text(
            l10n.pickTheMatchToReadFrom,
            style: Txt.subhead.copyWith(color: Paper.fg2),
          ),
          pageLabel(l10n.current),
          Panel(
            children: [
              row(
                BookCover(title: title),
                current.name,
                title,
                '$chapters chapters · You’re on Chapter ${reading + 1}',
                trailing: BtIcon('tick', size: 18, color: Paper.accent),
              ),
            ],
          ),
          pageLabel(l10n.otherSources),
          if (sources.isEmpty)
            Text(l10n.installAnotherSourceInBrowseExtensions2, style: Txt.footnote)
          else
            Panel(
              children: [
                for (final s in sources)
                  switch (found[s.id]) {
                    final m? => () {
                      final n = m.info?.chapterCount ?? m.card.chapters ?? 0;
                      final has = n > reading;
                      return row(
                        key: Key('move-${s.id}'),
                        BookCover(title: m.card.title, url: m.card.cover),
                        s.name,
                        m.card.title,
                        n == 0
                            ? l10n.chaptersUnknown
                            : has
                            ? '$n chapters · Chapter ${reading + 1} found'
                            : '$n chapters · ${chapters - n} behind',
                        tint: n > 0 && n < chapters ? Paper.danger : null,
                        onTap: () async {
                          final to = await _confirmAndMove(sheet, bookId, m, reading);
                          if (to != null && sheet.mounted) Navigator.of(sheet).pop(to);
                        },
                      );
                    }(),
                    null when found.containsKey(s.id) => row(
                      ColoredBox(color: Paper.selected),
                      s.name,
                      l10n.noMatchFound,
                      '',
                      tint: Paper.fg2,
                    ),
                    _ => row(
                      Center(
                        child: SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Paper.fg2),
                        ),
                      ),
                      s.name,
                      l10n.searching,
                      '',
                    ),
                  },
              ],
            ),
          const SizedBox(height: 14),
          if (sources.isNotEmpty)
            GestureDetector(
              key: const Key('move-search'),
              onTap: () async {
                final to = await Navigator.of(sheet).push<(SourceInfo, String)>(
                  MaterialPageRoute(
                    builder: (_) => MoveSearchPage(
                      bookId: bookId,
                      title: title,
                      current: current,
                      sources: sources,
                      reading: reading,
                    ),
                  ),
                );
                if (to != null && sheet.mounted) Navigator.of(sheet).pop(to);
              },
              child: Row(
                children: [
                  BtIcon('search', size: 16, color: Paper.accent),
                  const SizedBox(width: 8),
                  Text(l10n.searchWithADifferentTitle, style: Txt.subhead.copyWith(color: Paper.accent)),
                ],
              ),
            ),
        ],
      );
    },
  );
}

/// A source novel saved with its whole chapter list (a move needs every chapter to match positions).
Future<NovelInfo> loadWholeNovel(String sourceId, String url, [NovelInfo? first]) async {
  final info = first ?? await sourceNovel(sourceId: sourceId, url: url);
  if (info.moreChapters) {
    var from = info.firstPage;
    for (var page = 2; ; page++) {
      final more = await sourceChapterPage(sourceId: sourceId, bookId: info.bookId, url: url, page: page, from: from);
      from += more.added;
      if (!more.hasNext) break;
    }
  }
  return info;
}

/// Before adding a novel: if the library has it from another source, ask (5.52). Returns true to go on adding.
/// "Move" moves the library copy here (so it is added); "Open" opens the library copy.
Future<bool> checkAlreadyInLibrary(
  BuildContext context, {
  required SourceInfo source,
  required String url,
  required String title,
  String? cover,
}) async {
  final match = await libraryMatch(title: title, sourceId: source.id).catchError((_) => null);
  if (match == null || !context.mounted) return true;
  final v = await showAlreadyInLibrary(context, title: title, cover: cover, match: match, here: source.name);
  if (!context.mounted) return false;
  switch (v) {
    case 'add':
      return true;
    case 'move':
      try {
        final info = await loadWholeNovel(source.id, url);
        final r = await moveNovel(from: match.bookId, to: info.bookId);
        libraryChanged.value++;
        if (r.queued > 0) kickDownloads().ignore();
        if (context.mounted) Toast.show(context, 'Moved to ${source.name}', icon: 'tick', done: true);
      } catch (_) {
        if (context.mounted) Toast.show(context, 'Couldn’t move: ${source.name} didn’t load', icon: 'alert');
      }
      return false;
    case 'open':
      final from = (await sourcesList()).where((s) => s.id == match.sourceId).firstOrNull;
      if (from != null && context.mounted) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => NovelPage(source: from, url: match.url, title: title),
          ),
        );
      }
      return false;
  }
  return false;
}

/// Confirm (2.14), load the rest of the new chapter list, move. Returns the target on success.
Future<(SourceInfo, String)?> _confirmAndMove(BuildContext context, int bookId, _Match m, int reading) async {
  final ok = await showDialog<bool>(
    context: context,
    animationStyle: einkStyle,
    barrierColor: Paper.dim,
    builder: (d) => BtAlert(
      title: 'Move to ${m.source.name}?',
      message:
          'You’ll continue at Chapter ${reading + 1}. Notes and shelves come too; downloads start over.',
      action: l10n.move,
      actionKey: const Key('move-confirm'),
      onAction: () => Navigator.of(d).pop(true),
    ),
  );
  if (ok != true || !context.mounted) return null;
  try {
    final info = await loadWholeNovel(m.source.id, m.card.url, m.info);
    final r = await moveNovel(from: bookId, to: info.bookId);
    libraryChanged.value++;
    if (r.queued > 0) kickDownloads().ignore();
    if (context.mounted) Toast.show(context, 'Moved to ${m.source.name}', icon: 'tick', done: true);
    return (m.source, m.card.url);
  } catch (e) {
    if (context.mounted) Toast.show(context, 'Couldn’t move: ${m.source.name} didn’t load', icon: 'alert');
    return null;
  }
}

/// Search With a Different Title (Figma 2.13b): every result from every other source, each with Use.
class MoveSearchPage extends StatefulWidget {
  const MoveSearchPage({
    super.key,
    required this.bookId,
    required this.title,
    required this.current,
    required this.sources,
    required this.reading,
    this.pick = false,
  });

  final int bookId, reading;

  /// Search Manually (Figma 1.47d): Use returns the pick instead of moving.
  final bool pick;
  final String title;
  final SourceInfo current;
  final List<SourceInfo> sources;

  @override
  State<MoveSearchPage> createState() => _MoveSearchPageState();
}

class _MoveSearchPageState extends State<MoveSearchPage> {
  late final _field = TextEditingController(text: widget.title);
  final _results = <String, List<NovelCard>?>{}; // source id → results; null while searching
  var _gen = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  void _search() {
    final gen = ++_gen;
    final q = _field.text.trim();
    if (q.isEmpty) return;
    setState(() {
      for (final s in widget.sources) {
        _results[s.id] = null;
      }
    });
    for (final s in widget.sources) {
      sourceNovels(
        sourceId: s.id,
        query: q,
        picked: const [],
        page: 1,
      ).then((r) => r.novels, onError: (_) => <NovelCard>[]).then((cards) {
        if (mounted && gen == _gen) setState(() => _results[s.id] = cards);
      });
    }
  }

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('move-search-page'),
    children: [
      pageTitle(widget.pick ? l10n.searchManually2 : l10n.moveToNewSource2),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            BtIcon('search', size: 18, color: Paper.fg2),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                key: const Key('move-search-field'),
                controller: _field,
                style: Txt.body,
                cursorColor: Paper.accent,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  helperText: widget.pick
                      ? 'Searching all ${widget.sources.length} sources'
                      : 'Now on ${widget.current.name} · searching ${widget.sources.length} sources',
                  helperStyle: Txt.caption,
                ),
                onSubmitted: (_) => _search(),
              ),
            ),
          ],
        ),
      ),
      for (final s in widget.sources) ...[
        pageLabel(switch (_results[s.id]) {
          null => '${s.name} · searching…',
          final r => '${s.name} · ${r.isEmpty ? 'no results' : '${r.length} result${r.length == 1 ? '' : 's'}'}',
        }),
        if (_results[s.id] case final r? when r.isNotEmpty)
          Panel(
            children: [
              for (final c in r)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 36,
                        height: 50,
                        child: BookCover(title: c.title, url: c.cover),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(c.title, style: Txt.novelTitleS, maxLines: 2, overflow: TextOverflow.ellipsis),
                            // 1.47d: "1,322 chapters · Yu Ryeo Han"; either half may be missing, then no line.
                            if ([if (c.chapters != null) '${c.chapters} chapters', ?c.author] case final m
                                when m.isNotEmpty)
                              Text(m.join(' · '), style: Txt.footnote, maxLines: 1, overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                      LinkButton(
                        label: l10n.use,
                        onTap: () async {
                          if (widget.pick) return Navigator.of(context).pop((s, c.url));
                          final to = await _confirmAndMove(context, widget.bookId, _Match(s, c), widget.reading);
                          if (to != null && context.mounted) Navigator.of(context).pop(to);
                        },
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    ],
  );
}

/// Already in Your Library (Figma 5.52): adding a novel the library has from another source. Returns 'open',
/// 'move' or 'add'; null on dismiss.
Future<String?> showAlreadyInLibrary(
  BuildContext context, {
  required String title,
  required String? cover,
  required LibraryMatch match,
  required String here,
}) => showModalBottomSheet<String>(
  context: context,
  sheetAnimationStyle: einkStyle,
  backgroundColor: Paper.panel,
  barrierColor: Paper.dim,
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
  builder: (context) => Padding(
    key: const Key('already-in-library'),
    padding: EdgeInsets.fromLTRB(20, 24, 20, MediaQuery.paddingOf(context).bottom + 16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 48,
          height: 68,
          child: BookCover(title: title, url: cover),
        ),
        const SizedBox(height: 14),
        Text(l10n.alreadyInYourLibrary, style: Txt.headline),
        const SizedBox(height: 6),
        Text(
          '$title is in your library from ${match.sourceName}.',
          textAlign: TextAlign.center,
          style: Txt.subhead.copyWith(color: Paper.fg2),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: PillButton(
            key: const Key('already-open'),
            label: l10n.openInLibrary,
            height: 52,
            onTap: () => Navigator.of(context).pop('open'),
          ),
        ),
        const SizedBox(height: 14),
        GestureDetector(
          key: const Key('already-move'),
          onTap: () => Navigator.of(context).pop('move'),
          child: Text('Move to $here', style: Txt.button.copyWith(color: Paper.accent)),
        ),
        const SizedBox(height: 14),
        GestureDetector(
          key: const Key('already-add'),
          onTap: () => Navigator.of(context).pop('add'),
          child: Text(l10n.addAnyway, style: Txt.button.copyWith(color: Paper.fg2)),
        ),
      ],
    ),
  ),
);
