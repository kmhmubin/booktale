import 'dart:async';
import 'dart:typed_data' show Uint8List;
import 'dart:ui' show ImageFilter;

import '../../l10n/l10n.dart';

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/golpo.dart';
import '../search/search_page.dart' show SearchPage;
import '../../theme/paper.dart';
import '../../theme/swipe_tabs.dart';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;

import '../../src/rust/api/library.dart' show appPref, removeBooks, restoreBooks, setAppPref;
import '../library/library_page.dart' show BookCover, libraryChanged;
import '../../src/rust/api/extensions.dart'
    show ExtensionRow, ExtensionsView, sourceIcon;
import '../more/settings_help.dart' show extensionsFaq, picksFaq;
import '../../theme/faq.dart' show showHelp;
import 'place_pages.dart' show PlaceLogo, addFromDrive, addPlace, openPlace, placeMenu;
import 'places.dart' show Place, PlaceKind, Places;
import 'setup_parts.dart' show SetupGroup, SetupRow;
import 'extensions.dart';
import 'for_you.dart';
import 'links.dart';
import 'move_source.dart' show checkAlreadyInLibrary;
import 'novel_page.dart';

/// Grid or list (5.40) for every source and catalogue, kept in settings; read once per run.
bool? browseAsList;

void readBrowseView(VoidCallback then) {
  if (browseAsList != null) return;
  browseListView().catchError((_) => false).then((on) {
    browseAsList ??= on;
    then();
  });
}

void flipBrowseView() {
  browseAsList = !(browseAsList ?? false);
  setBrowseListView(on_: browseAsList!).ignore();
}

/// Show as Grid or List in a page's ⋯; pops 'view'.
MenuRow browseViewRow(BuildContext context) => MenuRow(
  key: const Key('source-menu-view'),
  label: browseAsList == true ? l10n.showAsGrid : l10n.showAsList,
  icon: browseAsList == true ? 'grid' : 'list',
  onTap: () => Navigator.of(context).pop('view'),
);

/// Browse tab (Figma 5.3, 5.22): For You | Sources.
class BrowsePage extends StatefulWidget {
  const BrowsePage({super.key});

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  final _edge = ValueNotifier(false); // scrolled past the title (5.5)

  @override
  void dispose() {
    sourceUpdates.removeListener(_reload);
    sourcesChanged.removeListener(_reload);
    _edge.dispose();
    super.dispose();
  }

  var _tab = appPref(key: 'browse.tab') == 'sources' ? 1 : 0;
  final _forYou = GlobalKey<ForYouViewState>();
  List<SourceInfo>? _sources;
  ExtensionsView? _ext;

  @override
  void initState() {
    super.initState();
    _reload();
    Places.look().ignore();
    sourceUpdates.addListener(_reload);
    sourcesChanged.addListener(_reload);
    checkSources().then((_) => _reload());
  }

  void _reload() => Future.wait([shownSources(), loadSources()]).then((r) {
    if (mounted) {
      setState(() {
        _sources = r[0] as List<SourceInfo>;
        _ext = r[1] as ExtensionsView;
      });
    }
  });

  Future<void> _go(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    _reload();
  }

  /// Nothing to browse yet: no tabs, only the ways to get something (the reader's own books need none of it).
  bool get _empty => (_sources?.isEmpty ?? false) && Places.list.isEmpty;

  Future<void> _extensions() => _go(const NovelSourcesPage(more: true));

  /// +: a website's source, or somewhere the reader's own books are.
  Future<void> _add() async {
    await addPlace(context);
    if (mounted) _reload();
  }

  var _updating = false;

  Future<void> _update() async {
    setState(() => _updating = true);
    await updateSources(context);
    if (!mounted) return;
    setState(() => _updating = false);
    _reload();
  }

  Future<void> _open(SourceInfo s) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SourcePage(source: s)));
    _reload(); // last used, and a pin set from the source's More menu
  }

  /// Touch and hold a source (Figma 5.23).
  Future<void> _sourceMenu(SourceInfo s, Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 240,
      dim: true,
      items: (context) => [
        MenuRow(
          key: const Key('source-row-pin'),
          label: s.pinned ? l10n.unpin : l10n.pin,
          icon: 'bookmark',
          onTap: () => Navigator.of(context).pop('pin'),
        ),
        MenuRow(label: 'Open Website', icon: 'globe', onTap: () => Navigator.of(context).pop('web')),
        MenuRow(label: 'Source Details', icon: 'extension', onTap: () => Navigator.of(context).pop('ext')),
      ],
    );
    if (v == 'ext' && mounted) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ExtensionDetailPage(id: s.id)));
      _reload();
    }
    if (v == 'pin') {
      await sourcePin(sourceId: s.id, pinned: !s.pinned);
      _reload();
    }
    if (v == 'web') openInBrowser(s.baseUrl);
  }

  /// One list: where a book comes from is the reader's question, not how. What they pinned, then the rest A to Z.
  List<Widget> _all(List<SourceInfo> sources) {
    final updates = {for (final u in _ext?.updates ?? const <ExtensionRow>[]) u.id};
    final several = {for (final s in sources) s.lang}.length > 1;
    Widget place(Place p) => _SourceRow(
      key: Key('place-${p.id}'),
      // Off is a fact, not a fault: it fades. Red is for what the reader has to do.
      logo: Opacity(opacity: p.offline == null || p.locked ? 1 : 0.45, child: PlaceLogo(p.kind, size: 40)),
      name: p.name,
      detail: p.trouble ?? p.books ?? (p.name == p.kind.label ? null : p.kind.label),
      detailColor: p.locked ? Paper.danger : null,
      onTap: () => openPlace(context, p),
      onHold: (r) => placeMenu(context, p, r, dim: true),
    );
    Widget source(SourceInfo s) => _SourceRow(
      key: Key('source-${s.id}'),
      logo: SourceLogo(s.id, s.name),
      name: s.name,
      adult: s.nsfw,
      detail: updates.contains(s.id)
          ? l10n.updateAvailable
          : [if (several) langName(s.lang), if (s.lastUsed case final t?) lastUsed(t.toInt())].join(' · '),
      detailColor: updates.contains(s.id) ? Paper.accent : null,
      onTap: () => _open(s),
      onHold: (r) => _sourceMenu(s, r),
    );
    final pinned = [
      for (final p in Places.list)
        if (p.pinned) place(p),
      for (final s in sources) // already in pin order
        if (s.pinned) source(s),
    ];
    final rest = [
      for (final p in Places.list)
        if (!p.pinned) (p.name, place(p)),
      for (final s in sources)
        if (!s.pinned) (s.name, source(s)),
    ]..sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
    return [
      if (_ext case final v? when v.updates.isNotEmpty) ...[
        const SizedBox(height: 18),
        _UpdatesCard(names: [for (final u in v.updates) u.name], busy: _updating, onUpdate: _update, onOpen: () => _go(const NovelSourcesPage())),
      ],
      if (pinned.isNotEmpty) ...[pageLabel(l10n.pinned), Panel(children: pinned)],
      if (rest.isNotEmpty) ...[
        if (pinned.isNotEmpty) pageLabel(l10n.allSources) else const SizedBox(height: 18),
        Panel(children: [for (final (_, row) in rest) row]),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final sources = _sources ?? const <SourceInfo>[];
    return ColoredBox(
      color: Paper.bg,
      child: Stack(
        children: [
          ListenableBuilder(
            listenable: Places.changed,
            builder: (_, _) => SwipeTabs(
              index: _tab,
              onChanged: _show,
              edge: _edge,
              builder: (tab, scroll, still) => _list(top, sources, tab, scroll, still),
            ),
          ),
          ScrollEdge(shown: _edge, title: l10n.browse, top: 15),
          Positioned(
            top: top + 15,
            right: 16,
            child: _tab == 0 && !_empty
                ? _menuButton()
                : GlassPair(
                    GlassPairButton(
                      key: const Key('source-add'),
                      icon: 'add',
                      label: 'Add a Source',
                      onTap: (_) => _add(),
                    ),
                    GlassPairButton(
                      key: const Key('help'),
                      icon: 'help',
                      label: 'Help',
                      onTap: (_) => showHelp(context, 'About Sources', faq: extensionsFaq),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  /// For You's menu (5.6) and ?, pinned top right so they stay when the page scrolls (5.5).
  Widget _menuButton() => GlassPair(
    GlassPairButton(
      key: const Key('foryou-menu'),
      icon: 'more',
      label: l10n.forYouOptions,
      onTap: (b) => _forYou.currentState?.menu(GlassPair.rectAround(b), from: rectOf(b)),
    ),
    GlassPairButton(
      key: const Key('foryou-help'),
      icon: 'help',
      label: 'Help',
      onTap: (_) => showHelp(context, 'How Picks Work', faq: picksFaq),
    ),
  );

  void _show(int tab) {
    setState(() => _tab = tab);
    setAppPref(key: 'browse.tab', value: tab == 1 ? 'sources' : 'foryou').ignore();
  }

  Widget _list(
    double top,
    List<SourceInfo> sources,
    int tab,
    ScrollController scroll,
    Widget Function(Widget) still,
  ) {
    return ListView(
      controller: scroll,
      clipBehavior: Clip.none,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(16, top + 15, 16, 140),
      children: [
        still(Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(l10n.browse, style: Txt.largeTitle),
              ),
            ),
            const SizedBox(height: 44), // the pinned button's row (_menuButton)
          ],
        )),
        const SizedBox(height: 16),
        if (!_empty)
          still(Segments(
            labels: [l10n.forYou, l10n.sources],
            index: _tab,
            dot: (_ext?.updates.isEmpty ?? true) ? null : (1, l10n.updateAvailable),
            onChanged: _show,
          )),
        if (_empty)
          still(_Start(onRepository: () async {
            await addRepository(context);
            if (mounted) _reload();
          }, onCatalogue: () async {
            await addPlace(context, catalogue: true);
            if (mounted) _reload();
          }))
        else if (tab == 0)
          if (_sources == null)
            const SizedBox.shrink()
          else
            ForYouView(
              key: _forYou,
              sources: sources,
              onFindNovels: () => setState(() => _tab = 1),
              onFindSources: _extensions,
            )
        else ...[
          if (_sources != null) ..._all(sources),
        ],
      ],
    );
  }
}

/// Browse before there is anything in it.
class _Start extends StatelessWidget {
  const _Start({required this.onCatalogue, required this.onRepository});

  final VoidCallback onCatalogue, onRepository;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('browse-start'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
        child: Text('More places to get books', style: Txt.section),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text('Your library works without any of these.', style: Txt.subhead.copyWith(color: Paper.fg2)),
      ),
      SetupGroup(
        label: 'Catalogues and Cloud',
        children: [
          SetupRow(
            key: const Key('start-catalogue'),
            icon: 'add',
            label: 'Add a Catalogue',
            sub: 'Calibre, Kavita, Komga and more',
            chevron: true,
            onTap: onCatalogue,
          ),
          SetupRow(
            key: const Key('start-drive'),
            logo: PlaceLogo(PlaceKind.of('gdrive')),
            label: 'Google Drive',
            sub: 'Books you keep there',
            chevron: true,
            onTap: () => addFromDrive(context, PlaceKind.of('gdrive')),
          ),
        ],
      ),
      SetupGroup(
        label: 'Web Novels',
        children: [
          SetupRow(
            key: const Key('start-repository'),
            icon: 'layers',
            label: 'Add a Repository',
            sub: 'A list of novel sources, by link',
            chevron: true,
            onTap: onRepository,
          ),
        ],
      ),
    ],
  );
}

/// "Last used today" (5.22) from unix seconds.
String lastUsed(int secs) {
  final at = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  return switch (days) {
    <= 0 => l10n.lastUsedToday,
    1 => l10n.lastUsedYesterday,
    < 7 => 'Last used $days days ago',
    _ => 'Last used ${at.day}/${at.month}/${at.year}',
  };
}

/// A source's own logo (Mihon-style: the site's icon makes it easy to find), the name's first letter until it
/// loads or when its repository has none.
class SourceLogo extends StatelessWidget {
  const SourceLogo(this.id, this.name, {super.key, this.size = 40});

  final String id;
  final String name;
  final double size;

  // ponytail: kept for the app's life; a few KB per source.
  static final _cache = <String, Future<Uint8List?>>{};

  /// When a logo that didn't load may be tried again.
  static final _retry = <String, DateTime>{};
  static int _asked = 0;

  /// Three logos at a time: a long list would take every worker, and opening a source or chapter would wait for it.
  static final _lanes = List<Future<void>>.filled(3, Future.value());

  static Future<Uint8List?> _load(String id) {
    final lane = _asked++ % _lanes.length;
    _retry.remove(id);
    final logo = _lanes[lane].then((_) => sourceIcon(id: id)).catchError((_) => null).then((png) {
      if (png == null) _retry[id] = DateTime.now().add(const Duration(seconds: 30));
      return png;
    });
    _lanes[lane] = logo;
    return logo;
  }

  static Future<Uint8List?> _logo(String id) {
    if (_retry[id]?.isBefore(DateTime.now()) ?? false) _cache.remove(id);
    return _cache[id] ??= _load(id);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _logo(id),
    builder: (context, snap) => switch (snap.data) {
      final png? => ClipRRect(
        borderRadius: BorderRadius.circular(size / 4),
        child: Image.memory(png, width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true),
      ),
      null => LetterTile(name, size: size),
    },
  );
}

/// "18+" beside the name of a source that is mostly adult fiction.
class AdultLabel extends StatelessWidget {
  const AdultLabel({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Adults only',
    excludeSemantics: true,
    child: Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: Paper.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
      child: Text('18+', style: Txt.label.copyWith(color: Paper.danger)),
    ),
  );
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    super.key,
    required this.logo,
    required this.name,
    this.adult = false,
    this.detail,
    this.detailColor,
    required this.onTap,
    required this.onHold,
  });

  final Widget logo;
  final String name;
  final bool adult;
  final String? detail;
  final Color? detailColor;
  final VoidCallback onTap;
  final ValueChanged<Rect> onHold;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Pressable(
      onTap: onTap,
      onLongPress: () => onHold(rectOf(context)),
      highlight: Paper.selected,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Row(
          children: [
            const SizedBox(width: 14),
            logo,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: Text(name, style: Txt.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      if (adult) const AdultLabel(),
                    ],
                  ),
                  if (detail case final d? when d.isNotEmpty)
                    Text(
                      d,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Txt.footnote.copyWith(color: detailColor ?? Paper.fg2),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            BtIcon('chev-right', size: 15, color: Paper.fg2),
            const SizedBox(width: 14),
          ],
        ),
      ),
    ),
  );
}

/// Updates waiting, over the list: which sources, and one button for all of them.
class _UpdatesCard extends StatelessWidget {
  const _UpdatesCard({required this.names, required this.busy, required this.onUpdate, required this.onOpen});

  final List<String> names;
  final bool busy;
  final VoidCallback onUpdate, onOpen;

  @override
  Widget build(BuildContext context) => Panel(
    children: [
      Pressable(
        key: const Key('source-updates'),
        onTap: onOpen,
        highlight: Paper.selected,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Row(
            children: [
              const SizedBox(width: 14),
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(10)),
                child: BtIcon('refresh', size: 21, color: Paper.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(names.length == 1 ? '1 Update' : '${names.length} Updates', style: Txt.headline),
                    Text(
                      names.join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Txt.footnote.copyWith(color: Paper.fg2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (busy)
                LoadingCat.small(color: Paper.accent)
              else
                TintButton(
                  key: const Key('source-update-all'),
                  label: names.length == 1 ? l10n.update : 'Update All',
                  onTap: onUpdate,
                ),
              const SizedBox(width: 14),
            ],
          ),
        ),
      ),
    ],
  );
}

/// How many screens of novels a feed keeps loaded below the reader.
const screensAhead = 4;

/// The covers of a feed that grows. Flutter measures a grid again only when its shape changes, not when it gets more
/// novels, so the end kept looking near and page after page loaded with nobody scrolling.
class FeedGrid extends SliverGridDelegateWithFixedCrossAxisCount {
  const FeedGrid({
    required this.count,
    required super.crossAxisCount,
    required super.mainAxisExtent,
    super.crossAxisSpacing = 16,
    super.mainAxisSpacing = 20,
  });

  final int count;

  @override
  bool shouldRelayout(FeedGrid oldDelegate) => oldDelegate.count != count || super.shouldRelayout(oldDelegate);
}

/// Browse a source (Figma 5.37): popular novels, or search results (5.48), in a cover grid.
class SourcePage extends StatefulWidget {
  const SourcePage({super.key, required this.source, this.query, this.author});

  final SourceInfo source;

  /// Opens on these search results (Search tab › See All, Figma 6.8).
  final String? query;

  /// Lists this author's novels instead (novel page › More by, for a source with `byAuthor`).
  final String? author;

  @override
  State<SourcePage> createState() => _SourcePageState();
}

class _SourcePageState extends State<SourcePage> {
  final _novels = <NovelCard>[];
  final _field = TextEditingController();
  final _scroll = ScrollController();
  String? _query;
  var _page = 0;
  var _hasNext = true;
  var _loading = false;
  var _searching = false; // field shown (5.47)
  Object? _error; // a SourceFailure
  int _gen = 0;
  Map<String, List<String>> _picked = {}; // Sort & Filter picks by group id; absent = the group's default
  Timer? _live; // picks reload the grid behind the sheet (5.42), a moment after the last tap

  late var _pinned = widget.source.pinned;
  late var _signedIn = signedIn(widget.source);

  Future<void> _signIn() async {
    if (await signIn(context, widget.source) && mounted) {
      setState(() => _signedIn = true);
      _restart(); // the signed-in list (5.64)
    }
  }

  /// The account button: the site's sign-in page, then what to do with the account.
  Future<void> _account(Rect anchor) async {
    if (!_signedIn) return _signIn();
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 220,
      items: (context) => [
        MenuRow(label: l10n.signInAgain, icon: 'user', onTap: () => Navigator.of(context).pop('again')),
        MenuRow(
          key: const Key('source-sign-out'),
          label: 'Sign Out',
          icon: 'external',
          onTap: () => Navigator.of(context).pop('out'),
        ),
      ],
    );
    if (v == 'again') return _signIn();
    if (v != 'out') return;
    await signOut(widget.source.id);
    if (!mounted) return;
    setState(() => _signedIn = false);
    Toast.show(context, 'Signed out of ${widget.source.name}', icon: 'tick');
    _restart();
  }

  List<FilterGroup> get _groups => widget.source.filters;

  List<String> _default(FilterGroup g) => g.optional || g.kind == 'multi' ? const [] : [g.options.first.id];

  List<String> _value(FilterGroup g) => _picked[g.id] ?? _default(g);

  bool _set(FilterGroup g) => !listEquals(_value(g), _default(g));

  /// A group doesn't apply while one it names in `disabledBy` is set (no sort inside a genre).
  bool _applies(FilterGroup g) => !g.disabledBy.any((id) => _groups.any((o) => o.id == id && _set(o)));

  /// Set groups that apply: what the grid shows and what the header and badge count (5.43).
  List<FilterGroup> get _active => [
    for (final g in _groups)
      if (_set(g) && _applies(g)) g,
  ];

  @override
  void initState() {
    super.initState();
    sourceOpened(sourceId: widget.source.id).ignore(); // "Last used today" on Sources
    readBrowseView(() => mounted ? setState(() {}) : null);
    if (widget.query case final q?) {
      _field.text = q;
      _query = q;
      _searching = true;
    }
    _scroll.addListener(() {
      _ahead();
    });
    _more();
  }

  @override
  void dispose() {
    _live?.cancel();
    _field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The next page loads in the background while a few screens are still left, so scrolling never meets the end.
  /// After a failed page only reaching the end asks again, and once; then Try Again is up to the reader.
  void _ahead() {
    if (!mounted || !_scroll.hasClients || _loading || !_hasNext) return;
    final p = _scroll.position;
    if (_error == null ? p.extentAfter < screensAhead * p.viewportDimension : p.extentAfter < 600 && !_retried) {
      _retried = _error != null;
      _more();
    }
  }

  var _retried = false;

  Future<NovelCards> _fetch(int page) => switch (widget.author) {
    final a? => sourceAuthor(sourceId: widget.source.id, author: a, page: page),
    null => sourceNovels(
      sourceId: widget.source.id,
      query: _query,
      // Search takes no filters (many don't); only set groups go, so none = Popular.
      picked: _query != null ? const [] : [for (final g in _active) FilterPick(id: g.id, values: _value(g))],
      page: page,
    ),
  };

  Future<void> _more() async {
    if (_loading || !_hasNext) return;
    final gen = _gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // A site with tiny pages (six novels) can't keep ahead of a reader one page at a time: three at once.
      final several = _page > 0 && _novels.length < 12 * _page;
      final pages = await Future.wait([
        solving(() => _fetch(_page + 1), source: widget.source.name),
        // One that fails is asked for again when its turn comes.
        if (several)
          for (final i in [2, 3]) _fetch(_page + i).then<NovelCards?>((p) => p, onError: (_) => null),
      ]);
      if (!mounted || gen != _gen) return;
      setState(() {
        // Sites repeat novels across pages; keep the first.
        final seen = {for (final n in _novels) n.url};
        for (final page in pages.takeWhile((p) => p != null)) {
          if (!_hasNext) break;
          _page++;
          final fresh = [...page!.novels.where((n) => seen.add(n.url))];
          _novels.addAll(fresh);
          // Nothing new: the site keeps answering its last page.
          _hasNext = page.hasNext && fresh.isNotEmpty;
        }
        _retried = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _ahead());
    } catch (e) {
      if (mounted && gen == _gen) setState(() => _error = e);
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  void _search(String? q) {
    _query = q;
    _restart();
  }

  /// Start the list again from page 1 (new search or filters).
  void _restart() {
    _gen++;
    setState(() {
      _novels.clear();
      _page = 0;
      _hasNext = true;
      _loading = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _more();
  }

  /// Sort & Filter (Figma 5.41, 5.42): picks apply live behind the sheet; ✓ keeps them, close puts back what was
  /// there, ↺ goes back to the defaults.
  Future<void> _filterSheet() async {
    final before = {..._picked};
    void changed() {
      setState(() {});
      _live?.cancel();
      _live = Timer(const Duration(milliseconds: 350), _restart);
    }

    final kept = await showBtSheet<bool>(
      context,
      title: l10n.sortFilter,
      maxHeight: 0.6, // the grid stays in view and changes as you pick (5.42)
      confirmKey: const Key('filter-done'),
      onConfirm: (context) async => Navigator.of(context).pop(true),
      onReset: () {
        _picked = {};
        changed();
      },
      builder: (context, setSheet) {
        void pick(FilterGroup g, List<String> v) {
          setSheet(() => _picked = {..._picked, g.id: v});
          changed();
        }

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final g in _groups) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                  child: Text(g.label, style: Txt.footnote),
                ),
                if (g.kind == 'segments')
                  Opacity(
                    opacity: _applies(g) ? 1 : 0.4,
                    child: Segments(
                      labels: [for (final o in g.options) o.label],
                      index: g.options.indexWhere((o) => o.id == _value(g).firstOrNull),
                      onChanged: (i) => _applies(g) ? pick(g, [g.options[i].id]) : null,
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final o in g.options)
                        OptionChip(
                          key: Key('filter-${g.id}-${o.id}'),
                          label: o.label,
                          on: _value(g).contains(o.id),
                          enabled: _applies(g),
                          onTap: () {
                            final v = _value(g);
                            if (g.kind == 'multi') {
                              pick(g, v.contains(o.id) ? [...v.where((x) => x != o.id)] : [...v, o.id]);
                            } else if (v.contains(o.id)) {
                              if (g.optional) pick(g, const []); // tap again to clear an optional pick
                            } else {
                              pick(g, [o.id]);
                            }
                          },
                        ),
                    ],
                  ),
                const SizedBox(height: 18),
              ],
            ],
          ),
        );
      },
    );
    if (kept != true && !mapEquals(before, _picked)) {
      _picked = before;
      _live?.cancel();
      _restart();
    }
  }

  Future<void> _openNovel(NovelCard n) async {
    final inLibrary = await Navigator.of(context).push<bool>(
      ZoomRoute(
        book: n.title,
        builder: (_) => NovelPage(source: widget.source, url: n.url, title: n.title, cover: n.cover),
      ),
    );
    if (mounted && inLibrary != null) _mark(n, inLibrary);
  }

  /// Show [n] in or out of the library (badge, list row) without reloading the page.
  void _mark(NovelCard n, bool inLibrary) {
    if (!mounted) return;
    final i = _novels.indexWhere((x) => x.url == n.url);
    if (i < 0 || _novels[i].inLibrary == inLibrary) return;
    setState(
      () => _novels[i] = NovelCard(
        title: n.title,
        url: n.url,
        cover: n.cover,
        inLibrary: inLibrary,
        chapters: n.chapters,
        genre: n.genre,
      ),
    );
  }

  /// More (Figma 5.39).
  // ponytail: Extension Details comes with Extensions (5.27).
  Future<void> _moreMenu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 240,
      items: (context) => [
        browseViewRow(context),
        MenuRow(
          key: const Key('source-menu-pin'),
          label: _pinned ? l10n.unpinSource : l10n.pinSource,
          icon: 'bookmark',
          onTap: () => Navigator.of(context).pop('pin'),
        ),
        MenuRow(label: 'Open Website', icon: 'globe', onTap: () => Navigator.of(context).pop('web')),
      ],
    );
    if (v == 'view') {
      setState(flipBrowseView);
    }
    if (v == 'pin') {
      await sourcePin(sourceId: widget.source.id, pinned: !_pinned);
      if (!mounted) return;
      setState(() => _pinned = !_pinned);
      Toast.show(context, _pinned ? 'Pinned' : 'Unpinned', icon: 'bookmark');
    }
    if (v == 'web') openInBrowser(widget.source.baseUrl);
  }

  /// Touch and hold a cover (Figma 5.50): add without opening, share, open on the site.
  // ponytail: "Already in Your Library" from another source (5.52) needs a second source to match against.
  Future<void> _coverMenu(NovelCard n, Rect anchor) => showCoverMenu(context, widget.source, n, anchor, _mark);

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width;
    // Three columns on a phone; a tablet fits as many cells of at most 150 as the width allows.
    final cols = ((width - 32 + 16) / (150 + 16)).ceil();
    final cell = (width - 32 - (cols - 1) * 16) / cols;
    // Nothing to show yet, or ever: the header loses its subtitle and a state fills the page (5.49, 5.53, 5.54).
    final blank = _novels.isEmpty && (_error != null || !_loading && !_hasNext);
    final grid = FeedGrid(
      count: _novels.length,
      crossAxisCount: cols,
      mainAxisExtent: NovelCell.heightFor(context, cell),
    );
    return Scaffold(
      backgroundColor: Paper.bg,
      body: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, pad.top + 58, 20, 16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.author == null ? widget.source.name : 'By ${widget.author}', style: Txt.largeTitle),
                      const SizedBox(height: 4),
                      if (widget.author != null)
                        Text(
                          'On ${widget.source.name}',
                          key: const Key('source-subtitle'),
                          style: Txt.subhead.copyWith(color: Paper.fg2),
                        )
                      else if (_query == null && _active.isNotEmpty)
                        // Filtered (5.43): what is picked, in accent.
                        Text(
                          _active
                              .expand((g) => g.options.where((o) => _value(g).contains(o.id)))
                              .map((o) => o.label)
                              .join(' · '),
                          key: const Key('source-subtitle'),
                          style: Txt.subhead.copyWith(color: Paper.accent),
                        )
                      else if (!blank)
                        Text(
                          _query == null
                              ? l10n.sortedByPopular
                              : _novels.isEmpty
                              ? '' // still searching: no count yet
                              : '${_novels.length}${_hasNext ? '+' : ''} results for “$_query”',
                          key: const Key('source-subtitle'),
                          style: Txt.subhead.copyWith(color: Paper.fg2),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: _novels.isEmpty && _loading
                    ? SliverGrid.builder(
                        // Loading (5.38): grey covers where the novels will be.
                        gridDelegate: grid,
                        itemCount: 9,
                        itemBuilder: (_, i) => SkeletonCell(key: i == 0 ? const Key('source-skeleton') : null),
                      )
                    : browseAsList == true
                    // List View (5.40).
                    ? SliverList.separated(
                        itemCount: _novels.length,
                        separatorBuilder: (_, _) =>
                            Container(height: 1, margin: const EdgeInsets.only(left: 60), color: Paper.sep),
                        itemBuilder: (context, i) => NovelRow(
                          key: Key('novel-row-$i'),
                          novel: _novels[i],
                          onTap: () => _openNovel(_novels[i]),
                          onHold: (r) => _coverMenu(_novels[i], r),
                        ),
                      )
                    : SliverGrid.builder(
                        gridDelegate: grid,
                        itemCount: _novels.length,
                        itemBuilder: (context, i) => NovelCell(
                          key: Key('novel-$i'),
                          novel: _novels[i],
                          onTap: () => _openNovel(_novels[i]),
                          onHold: (r) => _coverMenu(_novels[i], r),
                        ),
                      ),
              ),
              if (blank)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: pad.bottom + 140),
                    child: Center(
                      child: _error != null
                          ? FailureView(
                              error: _error!,
                              source: widget.source.name,
                              url: widget.source.baseUrl,
                              onRetry: _more,
                            )
                          : _query == null && _active.isNotEmpty
                          // No Matches (5.44).
                          ? StateView(
                              key: const Key('source-no-match'),
                              art: Golpo('Search'),
                              title: l10n.noNovelsMatch,
                              text: '${widget.source.name} has nothing for these filters. Try removing one.',
                              action: l10n.resetFilters,
                              onAction: () {
                                _picked = {};
                                _restart();
                              },
                            )
                          : StateView(
                              key: const Key('source-empty'),
                              art: Golpo('Search'),
                              title: _query == null ? l10n.nothingHereYet : 'No Results for “$_query”',
                              text: widget.author != null
                                  ? '${widget.source.name} lists nothing by ${widget.author}. Another source might.'
                                  : _query == null
                                  ? '${widget.source.name} has no novels to show.'
                                  : l10n.checkTheSpellingOrSearchAll,
                              action: (widget.author ?? _query) == null ? null : l10n.searchAllSources,
                              onAction: () => Navigator.of(context).push<void>(
                                MaterialPageRoute(builder: (_) => SearchPage(query: widget.author ?? _query)),
                              ),
                            ),
                    ),
                  ),
                )
              else
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(24, 24, 24, pad.bottom + 120),
                    child: Center(
                      child: _error != null
                          // Couldn't load more (5.46): the grid stays.
                          ? Row(
                              key: const Key('source-more-failed'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(l10n.couldntLoadMore, style: Txt.footnote),
                                LinkButton(label: l10n.tryAgain, onTap: _more),
                              ],
                            )
                          : _loading && _novels.isNotEmpty
                          ? const LoadingCat()
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
            ],
          ),
          Positioned(left: 0, right: 0, bottom: 0, height: 150 + pad.bottom, child: const BottomFade()),
          Positioned(
            top: pad.top + 6,
            left: 16,
            child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).pop()),
          ),
          Positioned(
            top: pad.top + 6,
            right: 16,
            child: widget.source.signInUrl == null
                ? Builder(
                    builder: (b) => GlassButton(
                      key: const Key('source-more'),
                      icon: 'more',
                      label: l10n.more,
                      onTap: () => _moreMenu(rectOf(b)),
                    ),
                  )
                // Only where an account opens more chapters.
                : GlassPair(
                    GlassPairButton(
                      key: const Key('source-account'),
                      icon: 'user',
                      label: _signedIn ? 'Account, signed in' : l10n.signIn,
                      done: _signedIn,
                      onTap: (b) => _account(GlassPair.rectAround(b)),
                    ),
                    GlassPairButton(
                      key: const Key('source-more'),
                      icon: 'more',
                      label: l10n.more,
                      onTap: (b) => _moreMenu(GlassPair.rectAround(b)),
                    ),
                  ),
          ),
          if (_searching)
            // Search (5.47–5.49): a glass bar at the bottom, 8 above the keyboard while typing.
            Positioned(
              left: 16,
              right: 16,
              bottom: MediaQuery.viewInsetsOf(context).bottom > 0 ? 8 : barBottom(context),
              child: SourceSearchBar(
                controller: _field,
                onSubmit: (q) => _search(q.trim().isEmpty ? null : q.trim()),
                onClose: () {
                  _field.clear();
                  FocusManager.instance.primaryFocus?.unfocus();
                  setState(() => _searching = false);
                  if (_query != null) _search(null);
                },
              ),
            )
          else if (widget.author == null)
            Positioned(
              left: 0,
              right: 0,
              bottom: barBottom(context),
              child: Center(
                child: ToolPill(
                  filters: _groups.isEmpty ? null : _active.length,
                  onFilter: _filterSheet,
                  onSearch: () => setState(() => _searching = true),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Source search bar (Figma 5.47): glass field with a round close beside it.
class SourceSearchBar extends StatelessWidget {
  const SourceSearchBar({super.key, required this.controller, required this.onSubmit, required this.onClose, this.hint});

  final TextEditingController controller;
  final ValueChanged<String> onSubmit;
  final VoidCallback onClose;

  /// "Search" when null.
  final String? hint;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Glass(
          radius: 26,
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                const SizedBox(width: 18),
                const BtIcon('search', size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('source-search-field'),
                    controller: controller,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onSubmitted: onSubmit,
                    style: Txt.body,
                    cursorColor: Paper.accent,
                    decoration: InputDecoration.collapsed(
                      hintText: hint ?? l10n.search,
                      hintStyle: Txt.body.copyWith(color: Paper.fg2),
                    ),
                  ),
                ),
                const SizedBox(width: 18),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(width: 8),
      GlassButton(
        key: const Key('source-search-close'),
        icon: 'close',
        label: l10n.closeSearch,
        size: 52,
        iconSize: 20,
        onTap: onClose,
      ),
    ],
  );
}

/// Cover grid cell (Figma 5.37, 2.17): cover with In Library badge, title, optional source name.
/// What to show when `source` fails: icon, title and one line (Figma 5.53, 5.54, 5.20 copy).
(String, String, String) failureCopy(Object e, String source) => switch (e) {
  SourceFailure(problem: SourceProblem.check) => ('alert', '$source Needs a Quick Check', l10n.theSiteWantsToMakeSure),
  SourceFailure(problem: SourceProblem.offline) => (
    'wifi-off',
    l10n.youreOffline,
    'Connect to the internet to browse $source. Your library and downloads still work.',
  ),
  SourceFailure(problem: SourceProblem.notResponding) => (
    'wifi-off',
    '$source Isn’t Responding',
    l10n.theSiteMayBeDownYour,
  ),
  SourceFailure(problem: SourceProblem.signIn) => (
    'user',
    'Sign In to $source',
    'This needs your $source account. Sign in on its site, then try again.',
  ),
  SourceFailure(problem: SourceProblem.gone) => ('alert', 'Not on $source Any More', l10n.theSiteTookThisPageDown),
  _ => ('alert', 'Couldn’t Read $source', l10n.theSiteMayHaveChangedThe),
};

/// One line for small spaces (the Similar tab).
String failureText(Object e, String source) => failureCopy(e, source).$3;

/// Full-screen failure with Try Again and Open in Browser.
class FailureView extends StatelessWidget {
  const FailureView({super.key, required this.error, required this.source, required this.url, required this.onRetry});

  final Object error;
  final String source, url;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final (icon, title, text) = failureCopy(error, source);
    final problem = error is SourceFailure ? (error as SourceFailure).problem : null;
    // Needs a Quick Check (5.53): Verify in Browser, then Try Again; the rest: Try Again, then Open in Browser.
    if (problem == SourceProblem.check) {
      return StateView(
        key: const Key('source-failure'),
        art: StateIcon(icon),
        title: title,
        text: text,
        action: l10n.verifyInBrowser,
        onAction: () async {
          if (await verifySite(context, (error as SourceFailure).url ?? url, source)) onRetry();
        },
        link: l10n.tryAgain,
        onLink: onRetry,
      );
    }
    if (problem == SourceProblem.signIn) {
      return StateView(
        key: const Key('source-failure'),
        art: StateIcon(icon),
        title: title,
        text: text,
        action: 'Sign In',
        onAction: () async {
          if (await signInTo(context, name: source)) onRetry();
        },
        link: l10n.tryAgain,
        onLink: onRetry,
      );
    }
    return StateView(
      key: const Key('source-failure'),
      art: StateIcon(icon),
      title: title,
      text: text,
      action: l10n.tryAgain,
      onAction: onRetry,
      link: problem == SourceProblem.offline ? null : l10n.openInBrowser,
      onLink: () => openInBrowser(url),
    );
  }
}

/// Verify Site (Figma 5.24): the site's check in a sheet; on success its cookies are kept for every later request
/// and "<source> is ready" shows (5.25). False when closed unsolved.
// ponytail: steps 2–3 of the ladder (solve, replay). A host that stays challenged after a solve (fingerprint-bound,
// some sites) needs step 4, the WebView request proxy, when such a source is added (spec §9.1).
Future<bool> verifySite(BuildContext context, String url, String source) async {
  final solved = await webSheet('solve', {'url': url, 'name': source}).catchError((_) => null);
  final cookie = solved?['cookie'] as String?;
  if (cookie == null) return false;
  if (cookie.isNotEmpty) await saveClearance(url: url, cookie: cookie, userAgent: solved!['userAgent'] as String);
  if (context.mounted) Toast.show(context, '$source is ready', icon: 'check-circle', done: true);
  return true;
}

/// The site check URL in a failed source call, or null when something else went wrong. Chapter fetches fail
/// with plain text ("browser check required for …"); listings with a [SourceFailure].
String? checkUrl(Object e) => e is SourceFailure
    ? (e.problem == SourceProblem.check ? e.url : null)
    : RegExp(r'browser check required for (\S+)').firstMatch('$e')?.group(1);

final _solving = <String, Future<bool>>{};

/// One browser render at a time: the platform side runs one, and a newer request cancels the one before (a
/// chapter opened while the progressive chapter list renders its next page).
Future<void> _rendering = Future.value();

Future<Map<String, Object?>?> _render(Map<String, Object?> args) {
  final run = _rendering.then(
    (_) =>
        webSheet('render', args).catchError((_) => null),
  );
  _rendering = run.then((_) {});
  return run;
}

/// Hosts that turned a plain request away even with a passed check's cookies: their pages come through the browser
/// for the rest of the run.
final _browserOnly = <String>{};

/// The page at [url] fetched inside the hidden browser, handed to the source call's retry. One at a time (the
/// platform side keeps one page open).
Future<void> _fetching = Future.value();

Future<bool> _fetchInBrowser(String url) {
  final run = _fetching.then((_) async {
    try {
      final r = await const MethodChannel('booktale/webfetch')
          .invokeMapMethod<String, Object?>('get', {'url': url})
          .timeout(const Duration(seconds: 45));
      if (r?['status'] != 200) return false;
      await provideFetched(url: url, html: r!['body'] as String);
      return true;
    } catch (_) {
      return false;
    }
  });
  _fetching = run.then((_) {});
  return run;
}

/// Runs a source call. When a site check is in the way, solves it unseen first (a hidden WebView, as Kothagolp and
/// Komikku do; the Verify Site sheet appears only when the check wants a person), then runs the call once more.
/// Calls that hit the same host at once share one solve. A site that still refuses the app after its check passed
/// has its pages fetched by that browser instead.
Future<T> solving<T>(
  Future<T> Function() call, {
  String? source,
  Set<String> given = const {},
  Set<String> checked = const {},
}) async {
  try {
    return await call();
  } catch (e) {
    // A call may need several pages from the browser, one per retry (a novel, then its chapters).
    if (given.length >= 6) rethrow;
    // A page the plugin needs rendered by the browser (bt.http.render): render it unseen, hand it over, retry.
    final render = RegExp(r'page render required for (\S+) wait (.+)$')
        .firstMatch(e is SourceFailure ? e.message : '$e');
    if (render != null) {
      final url = render.group(1)!;
      if (given.contains(url)) rethrow;
      final r = await _render({'url': url, 'name': source ?? Uri.parse(url).host, 'wait': render.group(2)});
      final html = r?['html'] as String?;
      if (html == null) rethrow;
      final cookie = r!['cookie'] as String?;
      if (cookie != null) await saveClearance(url: url, cookie: cookie, userAgent: r['userAgent'] as String);
      await provideRendered(url: url, html: html);
      return solving(call, source: source, given: {...given, url}, checked: checked);
    }
    final url = checkUrl(e);
    if (url == null || given.contains(url)) rethrow;
    final host = Uri.tryParse(url)?.host ?? url;
    if (!_browserOnly.contains(host) && !checked.contains(host)) {
      // Block body: `=> _solving.remove(host)` would return this very future, and whenComplete would wait on itself.
      final solved = await (_solving[host] ??= _solveHidden(url, source ?? host).whenComplete(() {
        _solving.remove(host);
      }));
      if (!solved) rethrow;
      return solving(call, source: source, given: given, checked: {...checked, host});
    }
    if (!await _fetchInBrowser(url)) rethrow;
    _browserOnly.add(host);
    return solving(call, source: source, given: {...given, url}, checked: checked);
  }
}

Future<bool> _solveHidden(String url, String source) async {
  final r = await webSheet('solve', {'url': url, 'name': source, 'hidden': true}).catchError((_) => null);
  final cookie = r?['cookie'] as String?;
  if (cookie == null) return false;
  // Empty: the browser wasn't checked at all.
  if (cookie.isNotEmpty) await saveClearance(url: url, cookie: cookie, userAgent: r!['userAgent'] as String);
  return true;
}

/// Open `url` in the phone's browser.
Future<void> openInBrowser(String url) =>
    const MethodChannel('booktale/screen').invokeMethod<void>('openUrl', url).catchError((_) {});

/// The source page's floating pill (Figma 5.37, 5.43): Sort & Filter | Search. When filters are set, the filter
/// half turns accent with their count. `filters` null or no `onSearch`: the other half stands alone.
class ToolPill extends StatelessWidget {
  const ToolPill({super.key, required this.filters, required this.onFilter, required this.onSearch});

  final int? filters;
  final VoidCallback onFilter;
  final VoidCallback? onSearch;

  @override
  Widget build(BuildContext context) {
    Widget tap(Key key, String label, VoidCallback onTap, Widget child) => Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(width: 54, height: 58, child: Center(child: child)),
      ),
    );
    final n = filters ?? 0;
    return Glass(
      radius: 29,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (filters != null) ...[
            tap(
              const Key('source-filter'),
              l10n.sortFilter,
              onFilter,
              n == 0
                  ? const BtIcon('sort', size: 22)
                  : Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                          child: Center(child: BtIcon('sort', size: 20, color: Paper.onInverse)),
                        ),
                        Positioned(
                          top: -4,
                          right: -4,
                          child: Container(
                            key: const Key('source-filter-count'),
                            constraints: const BoxConstraints(minWidth: 18),
                            height: 18,
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            decoration: BoxDecoration(color: Paper.fg, borderRadius: BorderRadius.circular(9)),
                            child: Center(
                              widthFactor: 1,
                              child: Text('$n', style: Txt.label.copyWith(color: Paper.onInverse)),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            if (onSearch != null) Container(width: 1, height: 22, color: Paper.sep),
          ],
          if (onSearch case final search?)
            tap(const Key('source-search'), 'Search', search, const BtIcon('search', size: 22)),
        ],
      ),
    );
  }
}

/// List View row (Figma 5.40): small cover, title, genre · chapters, In Library.
class NovelRow extends StatelessWidget {
  const NovelRow({super.key, required this.novel, required this.onTap, this.onHold});

  final NovelCard novel;
  final VoidCallback onTap;
  final ValueChanged<Rect>? onHold;

  @override
  Widget build(BuildContext context) {
    final n = novel.chapters;
    final detail = [
      ?novel.genre,
      if (n != null) '${n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',')} chapters',
    ].join(' · ');
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onHold == null ? null : () => onHold!(rectOf(context)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            SizedBox(
              width: 46,
              height: 69,
              child: BookCover(title: novel.title, url: novel.cover, radius: 5),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(novel.title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(detail, style: Txt.footnote.copyWith(color: Paper.fg2), maxLines: 1),
                  ],
                  if (novel.inLibrary) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        BtIcon('tick', size: 12, color: Paper.accent),
                        const SizedBox(width: 4),
                        Text(l10n.inLibrary, style: Txt.footnote.copyWith(color: Paper.accent)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SkeletonCell extends StatelessWidget {
  const SkeletonCell({super.key});

  @override
  Widget build(BuildContext context) {
    Widget bar(double w) => FractionallySizedBox(
      widthFactor: w,
      alignment: Alignment.centerLeft,
      child: Container(
        height: 10,
        decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(5)),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(8)),
          ),
        ),
        const SizedBox(height: 10),
        bar(0.85),
        const SizedBox(height: 8),
        bar(0.55),
        const SizedBox(height: 12),
      ],
    );
  }
}

class NovelCell extends StatelessWidget {
  const NovelCell({super.key, required this.novel, required this.onTap, this.source, this.onHold});

  final NovelCard novel;
  final VoidCallback onTap;
  final String? source;

  /// Touch and hold, with the cell's place on screen for the menu.
  final ValueChanged<Rect>? onHold;

  /// The height of a cell this wide: the cover and two title lines (and the source), at the phone's text size.
  static double heightFor(BuildContext context, double width, {bool source = false}) =>
      width * 1.5 + (source ? 12 : 14) + MediaQuery.textScalerOf(context).scale(source ? 54 : 36);

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    onLongPress: onHold == null ? null : () => onHold!(rectOf(context)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 2 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              BookCover(title: novel.title, url: novel.cover),
              if (novel.inLibrary) const Positioned(top: 6, right: 6, child: InLibraryBadge()),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(novel.title, style: Txt.novelTitleS, maxLines: 2, overflow: TextOverflow.ellipsis),
        if (source != null) ...[const SizedBox(height: 2), Text(source!, style: Txt.footnote, maxLines: 1)],
      ],
    ),
  );
}

/// A filled bookmark on a frosted glass disc in a cover's corner: the novel is In Library. The blur, a light tint
/// that is brighter top-left, a white rim and a soft shadow keep it readable on any cover, dark, busy or white. It
/// stays light in every app theme since it sits on cover art (replaces Figma 5.37's capsule, which covered much of a
/// small cover).
class InLibraryBadge extends StatelessWidget {
  const InLibraryBadge({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: l10n.inLibrary,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Color(0x38000000), blurRadius: 8, offset: Offset(0, 2))],
      ),
      child: ClipOval(
        child: BackdropFilter(
          enabled: frosted, // one per in-library cover, while the grid scrolls
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            // The theme's raised glass, light catching the top-left; white in the light themes, the dark themes'
            // raised grey at night.
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Paper.t.raised.withValues(alpha: 0.9), Paper.t.raised.withValues(alpha: 0.7)],
              ),
              border: Border.all(color: Paper.glassBorder, width: 1),
            ),
            child: BtIcon('bookmark-fill', size: 16, color: Paper.accent),
          ),
        ),
      ),
    ),
  );
}

/// Touch and hold a novel cover (Figma 5.50, 6.9): Add to / Remove from Library, Share, Open in Browser.
/// `mark` hears the novel's new library state.
Future<void> showCoverMenu(
  BuildContext context,
  SourceInfo source,
  NovelCard n,
  Rect anchor,
  void Function(NovelCard n, bool inLibrary) mark,
) async {
  final v = await showPopover<String>(
    context,
    anchor: anchor,
    width: 240,
    dim: true,
    items: (context) => [
      MenuRow(
        key: const Key('cover-library'),
        label: n.inLibrary ? l10n.removeFromLibrary : l10n.addToLibrary,
        icon: n.inLibrary ? 'delete' : 'bookmark',
        onTap: () => Navigator.of(context).pop('library'),
      ),
      MenuRow(label: 'Share', icon: 'share', onTap: () => Navigator.of(context).pop('share')),
      MenuRow(label: 'Open in Browser', icon: 'globe', onTap: () => Navigator.of(context).pop('web')),
    ],
  );
  if (!context.mounted) return;
  switch (v) {
    case 'library':
      await setInLibrary(context, source, n, !n.inLibrary, mark);
    case 'share':
      const MethodChannel('booktale/screen').invokeMethod<void>('share', '${n.title}\n${n.url}').catchError((_) {});
    case 'web':
      openInBrowser(n.url);
  }
}

/// Add a source novel to the library (asking first if it is there from another source, 5.52) or remove it.
Future<void> setInLibrary(
  BuildContext context,
  SourceInfo source,
  NovelCard n,
  bool on,
  void Function(NovelCard n, bool inLibrary) mark, {
  bool checked = false,
}) async {
  // Already in Your Library from another source (5.52)?
  if (on &&
      !checked &&
      !await checkAlreadyInLibrary(context, source: source, url: n.url, title: n.title, cover: n.cover)) {
    final id = await sourceBookId(sourceId: source.id, url: n.url).catchError((_) => null);
    final saved = id == null ? null : await sourceNovelSaved(sourceId: source.id, url: n.url).catchError((_) => null);
    if (saved != null) mark(n, saved.inLibrary);
    return;
  }
  try {
    // A novel never opened has no book yet: loading its page saves it.
    final id =
        await sourceBookId(sourceId: source.id, url: n.url) ??
        (await sourceNovel(sourceId: source.id, url: n.url)).bookId;
    final ids = Int64List.fromList([id]);
    on ? await restoreBooks(bookIds: ids) : await removeBooks(bookIds: ids);
    if (on) sourceKeepCover(bookId: id).then((_) => libraryChanged.value++, onError: (_) {});
  } catch (e) {
    if (context.mounted) Toast.show(context, failureText(e, source.name), icon: 'alert');
    return;
  }
  libraryChanged.value++;
  mark(n, on);
  if (!context.mounted) return;
  Toast.show(
    context,
    on ? l10n.addedToYourLibrary : l10n.removedFromYourLibrary,
    icon: on ? 'bookmark' : 'delete',
    undo: () => setInLibrary(context, source, n, !on, mark, checked: true),
  );
}
