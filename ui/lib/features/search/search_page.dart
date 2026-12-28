import 'dart:async';

import '../../l10n/l10n.dart';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import '../browse/browse.dart';
import '../browse/extensions.dart' show shownSources;
import '../browse/novel_page.dart';
import '../library/library_page.dart' show BookCover, openBook, placeIn;

/// Search (Figma 6.1–6.15): your library and every installed source. Start: recents (swipe to delete), Your
/// Tags, Incognito note; typing: suggestions; results: Search In, touch and hold a cover, offline state.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.query, this.onClose});

  /// Tablet: shown inside the shell beside the sidebar (Figma T6.1); closes with this instead of a pop.
  final VoidCallback? onClose;

  /// Opens on these results (Find on Other Sources, Figma 2.11).
  final String? query;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

typedef _Result = ({List<NovelCard>? novels, Object? error});

class _SearchPageState extends State<SearchPage> {
  final _field = TextEditingController();
  final _focus = FocusNode();
  List<String> _recents = const [];
  String? _query;
  List<BookItem> _library = const [];
  List<SourceInfo> _sources = const [];
  final _results = <String, _Result>{};
  int _gen = 0;
  Set<String>? _scope = _savedScope(); // Search In (6.11): source ids; null = all. Kept between searches.
  Timer? _suggestTimer;
  ({String query, List<String> titles}) _remote = (query: '', titles: const []); // source titles for the typed text
  List<LibraryTag> _tags = const [];
  List<BookItem> _all = const []; // the library, for suggestions (6.6)
  var _incognito = false;

  @override
  void initState() {
    super.initState();
    _loadRecents();
    libraryTags().then((t) => mounted ? setState(() => _tags = t) : null, onError: (_) {});
    libraryBooks(hidden: false).then((b) => mounted ? setState(() => _all = b) : null, onError: (_) {});
    historyPaused().then((p) => mounted ? setState(() => _incognito = p) : null, onError: (_) {});
    if (widget.query case final q?) WidgetsBinding.instance.addPostFrameCallback((_) => _search(q));
  }

  static Set<String>? _savedScope() {
    final v = appPref(key: 'search_in');
    return v == null || v.isEmpty ? null : v.split(',').toSet();
  }

  /// Source titles for what is being typed (6.6 "From Sources"), once typing stops.
  // ponytail: one page-1 search per source per pause, results not reused by the real search; a source
  // suggestion endpoint or a short cache if this ever hits rate limits.
  void _typed(String v) {
    setState(() {});
    _suggestTimer?.cancel();
    final q = v.trim();
    if (q.length < 3 || q == _query) return;
    _suggestTimer = Timer(const Duration(milliseconds: 600), () async {
      final titles = <String>{};
      final sources = [
        for (final s in await shownSources().catchError((_) => <SourceInfo>[]))
          if (_scope?.contains(s.id) ?? true) s,
      ];
      // Each source's titles show as they arrive; a slow site doesn't hold up the rest.
      for (final s in sources) {
        sourceNovels(sourceId: s.id, query: q, picked: const [], page: 1).then((r) {
          // A site also finds words in descriptions; a suggestion has to show what was typed.
          titles.addAll(r.novels.map((n) => n.title).where((t) => t.toLowerCase().contains(q.toLowerCase())).take(3));
          if (mounted && _field.text.trim() == q) setState(() => _remote = (query: q, titles: titles.take(5).toList()));
        }, onError: (_) {});
      }
    });
  }

  @override
  void dispose() {
    _suggestTimer?.cancel();
    _field.dispose();
    _focus.dispose();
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
    final books = _all.isNotEmpty ? _all : await libraryBooks(hidden: false); // loaded on open
    final sources = [
      for (final s in await shownSources())
        if (_scope?.contains(s.id) ?? true) s,
    ];
    if (!mounted || gen != _gen) return;
    final low = q.toLowerCase();
    final tagged = {
      for (final t in _tags)
        if (t.tag.toLowerCase() == low)
          for (final id in t.bookIds) id.toInt(),
    };
    setState(() {
      _query = q;
      _library = [
        for (final b in books)
          if (b.title.toLowerCase().contains(low) ||
              (b.author?.toLowerCase().contains(low) ?? false) ||
              tagged.contains(b.id.toInt()))
            b,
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
      r = (
        novels: (await solving(
          () => sourceNovels(sourceId: s.id, query: q, picked: const [], page: 1),
          source: s.name,
        )).novels,
        error: null,
      );
    } catch (e) {
      r = (novels: null, error: e);
    }
    if (mounted && gen == _gen) setState(() => _results[s.id] = r);
  }

  /// Search In (6.11, 6.12): All Sources or a few.
  Future<void> _pickScope(Rect anchor) async {
    final all = await shownSources();
    if (!mounted) return;
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 240,
      items: (context) => [
        MenuRow(
          key: const Key('search-in-all'),
          label: l10n.allSources,
          trailing: _scope == null ? BtIcon('tick', size: 18, color: Paper.accent) : null,
          onTap: () => Navigator.of(context).pop(''),
        ),
        const MenuGap(),
        for (final s in all)
          MenuRow(
            key: Key('search-in-${s.id}'),
            label: s.name,
            trailing: _scope?.contains(s.id) ?? false ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(s.id),
          ),
      ],
    );
    if (v == null || !mounted) return;
    setState(() {
      if (v.isEmpty) {
        _scope = null;
      } else {
        final next = {...?_scope};
        next.contains(v) ? next.remove(v) : next.add(v);
        _scope = next.isEmpty || next.length == all.length ? null : next;
      }
    });
    setAppPref(key: 'search_in', value: _scope?.join(',') ?? '').ignore();
    if (_query case final q?) _search(q);
  }

  void _markResult(NovelCard n, bool inLibrary) {
    if (!mounted) return;
    setState(() {
      for (final r in _results.values) {
        final list = r.novels;
        final i = list?.indexWhere((x) => x.url == n.url) ?? -1;
        if (i >= 0) {
          list![i] = NovelCard(
            title: n.title,
            url: n.url,
            cover: n.cover,
            inLibrary: inLibrary,
            chapters: n.chapters,
            genre: n.genre,
          );
        }
      }
    });
  }

  /// Typing a new search (6.6): suggestions instead of the start page or the last results.
  bool get _typing => _field.text.trim().isNotEmpty && _field.text.trim() != _query;

  List<Widget> _suggestions() {
    final low = _field.text.trim().toLowerCase();
    final books = _all.where((b) => b.title.toLowerCase().contains(low)).take(3).toList();
    // Each once, however it is written, and not what is typed already.
    final seen = {low}, words = <(String, String)>[];
    void suggest(String icon, String w) {
      if (seen.add(w.trim().toLowerCase())) words.add((icon, w));
    }

    for (final q in _recents) {
      if (q.toLowerCase().contains(low)) suggest('history', q);
    }
    for (final t in _tags) {
      if (t.tag.toLowerCase().contains(low)) suggest('search', t.tag.toLowerCase());
    }
    final own = words.length.clamp(0, 4);
    words.length = own;
    if (_remote.query.toLowerCase() == low) {
      for (final t in _remote.titles) {
        suggest('search', t);
      }
    }
    return [
      if (books.isNotEmpty) ...[
        pageLabel(l10n.inYourLibrary),
        Panel(indent: 68, radius: 20, children: [for (final b in books) _LibraryRow(book: b)]),
      ],
      if (words.isNotEmpty) ...[
        pageLabel(l10n.suggested),
        Panel(
          indent: 52,
          radius: 20,
          children: [
            for (final (i, (icon, w)) in words.indexed)
              _WordRow(
                key: Key('search-${i < own ? 'suggest' : 'remote'}-$w'),
                icon: icon,
                text: w,
                onTap: () => _search(w),
              ),
          ],
        ),
      ],
    ];
  }

  void _clearQuery() {
    _gen++;
    _field.clear();
    _focus.requestFocus(); // cleared to type something else
    setState(() {
      _query = null;
      _results.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final field = Glass(
                    radius: 28,
                    child: SizedBox(
                      height: 56,
                      child: Row(
                        children: [
                          const SizedBox(width: 18),
                          BtIcon('search', size: 20, color: Paper.fg2),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              key: const Key('search-field'),
                              controller: _field,
                              focusNode: _focus,
                              autofocus: true,
                              textInputAction: TextInputAction.search,
                              style: Txt.body,
                              cursorColor: Paper.accent,
                              decoration: InputDecoration.collapsed(
                                hintText: l10n.novelsAuthors,
                                hintStyle: Txt.body.copyWith(color: Paper.fg2),
                              ),
                              onChanged: _typed,
                              onSubmitted: _search,
                            ),
                          ),
                          if (_field.text.isNotEmpty)
                            GestureDetector(
                              key: const Key('search-clear'),
                              behavior: HitTestBehavior.opaque,
                              onTap: _clearQuery,
                              // Filled and small: the button beside the field, also an ✕, closes Search.
                              child: Semantics(
                                button: true,
                                label: l10n.clear,
                                child: SizedBox.square(
                                  dimension: 44,
                                  child: Center(
                                    child: Container(
                                      width: 20,
                                      height: 20,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(color: Paper.fg2, shape: BoxShape.circle),
                                      child: BtIcon('close', size: 12, color: Paper.bg),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(width: 6),
                        ],
                      ),
                    ),
                  );
    final body = _typing
        ? _suggestions()
        : _query == null
        ? _start()
        : _resultsView();
    if (widget.onClose != null) {
      // Tablet (Figma T6.1): beside the sidebar, the field on top under the title; back closes it.
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) => didPop ? null : widget.onClose!(),
        child: Material(
          key: const Key('search-page'),
          color: Paper.bg,
          child: ListView(
            padding: EdgeInsets.fromLTRB(24, pad.top + 18, 24, pad.bottom + 40),
            children: [
              _title(),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: field),
                  const SizedBox(width: 10),
                  GlassButton(
                    key: const Key('search-close'),
                    icon: 'close',
                    label: l10n.close,
                    size: 56,
                    onTap: widget.onClose!,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ...body,
            ],
          ),
        ),
      );
    }
    return Scaffold(
      key: const Key('search-page'),
      backgroundColor: Paper.bg,
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          ListView(padding: EdgeInsets.fromLTRB(16, pad.top + 18, 16, 120), children: [_title(), ...body]),
          const Positioned(left: 0, right: 0, bottom: 0, height: 150, child: BottomFade()),
          Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.viewInsetsOf(context).bottom > 0 ? 12 : pad.bottom + 24,
            child: Row(
              children: [
                Expanded(child: field),
                const SizedBox(width: 10),
                GlassButton(
                  key: const Key('search-close'),
                  icon: 'close',
                  label: l10n.close,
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

  /// The title, and where Search looks once that matters: with results, or when it isn't everywhere.
  Widget _title() => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(l10n.search, style: Txt.largeTitle),
          ),
        ),
        if (_scope != null || _query != null && !_typing && _sources.length > 1)
          Builder(
            builder: (b) => Semantics(
              button: true,
              child: Pressable(
                key: const Key('search-in'),
                onTap: () => _pickScope(rectOf(b)),
                child: Container(
                  // As tall as the title with its gap, so the title stays put when this comes.
                  height: Txt.largeTitle.fontSize! * Txt.largeTitle.height! + 4,
                  padding: const EdgeInsets.only(left: 12, bottom: 4),
                  child: Row(
                    children: [
                      Text(
                        _scope == null ? l10n.allSources : '${_scope!.length} Source${_scope!.length == 1 ? '' : 's'}',
                        style: Txt.subhead.copyWith(color: Paper.accent),
                      ),
                      const SizedBox(width: 4),
                      BtIcon('chev-down', size: 13, color: Paper.accent),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  List<Widget> _start() {
    final recents = _recentsPart(), tags = _tagsPart();
    if (widget.onClose == null || recents.isEmpty || tags.isEmpty) {
      // Said once: a reader with searches behind them knows.
      return [if (_recents.isEmpty) pageNote(l10n.searchesYourLibraryAndEveryInstalled), ...recents, ...tags];
    }
    // Tablet (Figma T6.1): Recent and Your Tags side by side.
    Widget col(List<Widget> c) => Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: c),
    );
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [col(recents), const SizedBox(width: 24), col(tags)],
      ),
    ];
  }

  List<Widget> _recentsPart() => [
    if (_incognito)
      Container(
        key: const Key('search-incognito'),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            BtIcon('eye-off', size: 16, color: Paper.fg2),
            const SizedBox(width: 10),
            Expanded(child: Text(l10n.incognitoIsOnSearchesWontBe, style: Txt.footnote)),
          ],
        ),
      ),
    if (_recents.isNotEmpty) ...[
      pageLabel(
        l10n.recent,
        trailing: GestureDetector(
          key: const Key('search-recents-clear'),
          onTap: () async {
            await searchForget();
            _loadRecents();
          },
          child: Text(l10n.clear, style: Txt.subhead.copyWith(color: Paper.accent)),
        ),
      ),
      Panel(
        indent: 52,
        radius: 20,
        children: [
          for (final r in _recents)
            Swipe(
              id: 'recent-$r',
              end: SwipeAction(l10n.delete, 'delete', () async {
                await searchForget(query: r);
                _loadRecents();
              }, danger: true),
              child: ColoredBox(
                color: Paper.panel,
                child: _WordRow(key: Key('search-recent-$r'), icon: 'history', text: r, onTap: () => _search(r)),
              ),
            ),
        ],
      ),
    ],
  ];

  List<Widget> _tagsPart() => [
    if (_tags.isNotEmpty) ...[
      pageLabel(l10n.yourTags),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final t in _tags.take(8))
            GestureDetector(
              key: Key('search-tag-${t.tag}'),
              onTap: () => _search(t.tag),
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(16)),
                child: Center(
                  widthFactor: 1,
                  child: Text(t.tag, style: Txt.caption.copyWith(color: Paper.accent)),
                ),
              ),
            ),
        ],
      ),
    ],
  ];

  List<Widget> _resultsView() {
    final found = _library.length + _results.values.fold(0, (n, r) => n + (r.novels?.length ?? 0));
    final failed = _results.values.any((r) => r.error != null);
    final done = _results.length == _sources.length;
    // Offline (6.14): no source answered for lack of a connection; the library still searches.
    final offline =
        done &&
        _results.isNotEmpty &&
        _results.values.every(
          (r) => r.error is SourceFailure && (r.error! as SourceFailure).problem == SourceProblem.offline,
        );
    return [
      if (offline)
        Container(
          key: const Key('search-offline'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(14)),
          child: Row(
            children: [
              BtIcon('wifi-off', size: 18, color: Paper.fg2),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.youreOffline2, style: Txt.subhead),
                    Text(l10n.showingResultsFromYourLibraryOnly, style: Txt.footnote),
                  ],
                ),
              ),
            ],
          ),
        ),
      if (_library.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 10),
          child: Text(l10n.inYourLibrary, style: Txt.section),
        ),
        Panel(indent: 68, radius: 20, children: [for (final b in _library) _LibraryRow(book: b)]),
      ],
      if (!offline)
        for (final s in _sources) ..._sourceSection(s),
      if (done && found == 0 && !offline && !failed)
        Padding(
          padding: const EdgeInsets.only(top: 80),
          child: StateView(
            key: const Key('search-none'),
            art: const StateIcon('search'),
            title: l10n.noResults,
            text: _scope == null
                ? 'Nothing matches “$_query”. Check the spelling, or try fewer words.'
                : 'Nothing matches “$_query” in the sources you chose.',
            action: _scope == null ? null : 'Search All Sources',
            onAction: () {
              setState(() => _scope = null);
              setAppPref(key: 'search_in', value: '').ignore();
              _search(_query!);
            },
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
        SizedBox(
          height: 40,
          child: Align(
            alignment: Alignment.centerLeft,
            child: LoadingCat.small(width: 34, color: Paper.fg2),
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
            label: check ? l10n.verify : l10n.tryAgain,
            onTap: () async {
              if (check && !await verifySite(context, (e).url ?? s.baseUrl, s.name)) return;
              _runSource(s, q, _gen);
            },
          ),
        ),
        Row(
          children: [
            BtIcon('alert', size: 15, color: Paper.danger),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                check ? l10n.siteCheckNeededToShowResults : failureCopy(e, s.name).$2,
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
              Text(l10n.seeAll, style: Txt.subhead.copyWith(color: Paper.accent)),
              const SizedBox(width: 4),
              BtIcon('chev-right', size: 13, color: Paper.accent),
            ],
          ),
        ),
      ),
      SizedBox(
        height: 220,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          itemCount: r.novels!.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, i) {
            final n = r.novels![i];
            return SizedBox(
              width: 112,
              child: NovelCell(
                novel: n,
                onHold: (r) => showCoverMenu(context, s, n, r, _markResult),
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

/// Words to search for: a recent search, or a suggestion.
class _WordRow extends StatelessWidget {
  const _WordRow({super.key, required this.icon, required this.text, required this.onTap});

  final String icon, text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    highlight: Paper.selected,
    onTap: onTap,
    child: SizedBox(
      height: 52,
      child: Row(
        children: [
          const SizedBox(width: 16),
          BtIcon(icon, size: 20, color: Paper.fg2),
          const SizedBox(width: 16),
          Expanded(
            child: Text(text, style: Txt.body, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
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
    return Pressable(
      highlight: Paper.selected,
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
                    b.currentChapterIndex == null ? 'Not started' : placeIn(b),
                    style: Txt.footnote,
                    maxLines: 1,
                  ),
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
