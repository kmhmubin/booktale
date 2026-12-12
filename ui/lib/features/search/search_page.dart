import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../browse/browse.dart';
import '../browse/novel_page.dart';
import '../library/library_page.dart' show BookCover, openBook;

/// Search (Figma 6.1 start, 6.7 searching, 6.8 results, 6.13 no results): your library and every installed source.
// ponytail: Search In (6.11–6.12), Your Tags, swipe-to-delete recents (6.2) and the result menu (6.9) come later.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.query});

  /// Opens on these results (Find on Other Sources, Figma 2.11).
  final String? query;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

typedef _Result = ({List<NovelCard>? novels, Object? error});

class _SearchPageState extends State<SearchPage> {
  final _field = TextEditingController();
  List<String> _recents = const [];
  String? _query;
  List<BookItem> _library = const [];
  List<SourceInfo> _sources = const [];
  final _results = <String, _Result>{};
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _loadRecents();
    if (widget.query case final q?) WidgetsBinding.instance.addPostFrameCallback((_) => _search(q));
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _loadRecents() async {
    final r = await searchRecents();
    if (mounted) setState(() => _recents = r);
  }

  Future<void> _search(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return;
    _field.text = q;
    FocusScope.of(context).unfocus();
    final gen = ++_gen;
    await searchRemember(query: q);
    final books = await libraryBooks(hidden: false);
    final sources = await sourcesList();
    if (!mounted || gen != _gen) return;
    final low = q.toLowerCase();
    setState(() {
      _query = q;
      _library = [
        for (final b in books)
          if (b.title.toLowerCase().contains(low) || (b.author?.toLowerCase().contains(low) ?? false)) b,
      ];
      _sources = sources;
      _results.clear();
    });
    for (final s in sources) {
      _runSource(s, q, gen);
    }
    _loadRecents();
  }

  Future<void> _runSource(SourceInfo s, String q, int gen) async {
    setState(() => _results.remove(s.id));
    _Result r;
    try {
      r = (novels: (await sourceNovels(sourceId: s.id, query: q, picked: const [], page: 1)).novels, error: null);
    } catch (e) {
      r = (novels: null, error: e);
    }
    if (mounted && gen == _gen) setState(() => _results[s.id] = r);
  }

  void _clearQuery() {
    _gen++;
    _field.clear();
    setState(() {
      _query = null;
      _results.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Scaffold(
      key: const Key('search-page'),
      backgroundColor: Paper.bg,
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          ListView(
            padding: EdgeInsets.fromLTRB(16, pad.top + 18, 16, 120),
            children: _query == null ? _start() : _resultsView(),
          ),
          const Positioned(left: 0, right: 0, bottom: 0, height: 150, child: BottomFade()),
          Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.viewInsetsOf(context).bottom > 0 ? 12 : pad.bottom + 24,
            child: Row(
              children: [
                Expanded(
                  child: Glass(
                    radius: 28,
                    child: SizedBox(
                      height: 56,
                      child: Row(
                        children: [
                          const SizedBox(width: 18),
                          const BtIcon('search', size: 20, color: Paper.fg2),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              key: const Key('search-field'),
                              controller: _field,
                              autofocus: true,
                              textInputAction: TextInputAction.search,
                              style: Txt.body,
                              cursorColor: Paper.accent,
                              decoration: InputDecoration.collapsed(
                                hintText: 'Novels, authors',
                                hintStyle: Txt.body.copyWith(color: Paper.fg2),
                              ),
                              onChanged: (v) => setState(() {}),
                              onSubmitted: _search,
                            ),
                          ),
                          if (_field.text.isNotEmpty)
                            GestureDetector(
                              key: const Key('search-clear'),
                              behavior: HitTestBehavior.opaque,
                              onTap: _clearQuery,
                              child: const Padding(
                                padding: EdgeInsets.all(12),
                                child: BtIcon('close', size: 18, color: Paper.fg2),
                              ),
                            ),
                          const SizedBox(width: 6),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                GlassButton(
                  key: const Key('search-close'),
                  icon: 'close',
                  label: 'Close',
                  size: 56,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _start() => [
    Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 4),
      child: Text('Search', style: Txt.largeTitle),
    ),
    if (_recents.isNotEmpty) ...[
      pageLabel(
        'Recent',
        trailing: GestureDetector(
          key: const Key('search-recents-clear'),
          onTap: () async {
            await searchForget();
            _loadRecents();
          },
          child: Text('Clear', style: Txt.subhead.copyWith(color: Paper.accent)),
        ),
      ),
      Panel(
        indent: 52,
        radius: 20,
        children: [
          for (final r in _recents) _RecentRow(key: Key('search-recent-$r'), text: r, onTap: () => _search(r)),
        ],
      ),
    ],
    pageNote('Searches your library and every installed source.'),
  ];

  List<Widget> _resultsView() {
    final found = _library.length + _results.values.fold(0, (n, r) => n + (r.novels?.length ?? 0));
    final sourcesWithHits = _results.values.where((r) => r.novels?.isNotEmpty ?? false).length;
    final done = _results.length == _sources.length;
    return [
      Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(
          done ? '$found novels from $sourcesWithHits sources' : 'Searching…',
          key: const Key('search-summary'),
          style: Txt.footnote,
        ),
      ),
      if (_library.isNotEmpty) ...[
        pageLabel('In Your Library'),
        Panel(indent: 16, radius: 20, children: [for (final b in _library) _LibraryRow(book: b)]),
      ],
      for (final s in _sources) ..._sourceSection(s),
      if (done && found == 0)
        Padding(
          padding: const EdgeInsets.only(top: 80),
          child: StateView(
            key: const Key('search-none'),
            art: const StateIcon('search'),
            title: 'No Results',
            text: 'Nothing for “$_query” in your library or your sources. Try another spelling.',
          ),
        ),
    ];
  }

  List<Widget> _sourceSection(SourceInfo s) {
    final r = _results[s.id];
    final q = _query!;
    // Sources with nothing found stay out of the way once loaded.
    if (r != null && r.error == null && r.novels!.isEmpty) return const [];
    Widget header({Widget? trailing}) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
      child: Row(
        children: [
          Expanded(child: Text(s.name, style: Txt.section)),
          ?trailing,
        ],
      ),
    );
    if (r == null) {
      return [
        header(),
        const SizedBox(
          height: 40,
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Paper.fg2)),
          ),
        ),
      ];
    }
    if (r.error case final e?) {
      final check = e is SourceFailure && e.problem == SourceProblem.check;
      return [
        header(
          trailing: TintButton(
            key: Key('search-retry-${s.id}'),
            label: check ? 'Verify' : 'Try Again',
            onTap: () async {
              if (check && !await verifySite(context, (e).url ?? s.baseUrl, s.name)) return;
              _runSource(s, q, _gen);
            },
          ),
        ),
        Row(
          children: [
            const BtIcon('alert', size: 15, color: Paper.danger),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                check ? 'Site check needed to show results' : failureCopy(e, s.name).$2,
                style: Txt.footnote.copyWith(color: Paper.danger),
              ),
            ),
          ],
        ),
      ];
    }
    return [
      header(
        trailing: GestureDetector(
          key: Key('search-all-${s.id}'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SourcePage(source: s, query: q),
            ),
          ),
          child: Row(
            children: [
              Text('See All', style: Txt.subhead.copyWith(color: Paper.accent)),
              const SizedBox(width: 4),
              const BtIcon('chev-right', size: 13, color: Paper.accent),
            ],
          ),
        ),
      ),
      SizedBox(
        height: 220,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: r.novels!.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, i) {
            final n = r.novels![i];
            return SizedBox(
              width: 112,
              child: NovelCell(
                novel: n,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => NovelPage(source: s, url: n.url, title: n.title, cover: n.cover),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ];
  }
}

/// A recent search: history icon, the words, chevron.
class _RecentRow extends StatelessWidget {
  const _RecentRow({super.key, required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: SizedBox(
      height: 52,
      child: Row(
        children: [
          const SizedBox(width: 16),
          const BtIcon('history', size: 20, color: Paper.fg2),
          const SizedBox(width: 16),
          Expanded(
            child: Text(text, style: Txt.body, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const BtIcon('chev-right', size: 15, color: Paper.fg2),
          const SizedBox(width: 16),
        ],
      ),
    ),
  );
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({required this.book});

  final BookItem book;

  @override
  Widget build(BuildContext context) {
    final b = book;
    final at = b.currentChapterIndex;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => openBook(context, b),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              height: 64,
              child: BookCover(title: b.title, path: b.coverPath, url: b.coverUrl),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(b.title, style: Txt.novelTitleS, maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(
                    at == null ? '${b.totalChapters} chapters' : 'Chapter ${at + 1}',
                    style: Txt.footnote,
                    maxLines: 1,
                  ),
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
