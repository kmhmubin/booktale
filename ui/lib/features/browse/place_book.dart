part of 'place_pages.dart';

/// "Oathbringer: Book Three of the Stormlight Archive" → "Oathbringer", when the series is said beside it.
@visibleForTesting
String shortTitle(String title, String? series) {
  final m = RegExp(r'^(.+?)\s*[:(–—]\s*(.+)$').firstMatch(title);
  if (m == null || series == null) return title;
  final name = series.toLowerCase().replaceFirst(RegExp(r'^(the|an?) '), '');
  return m[2]!.toLowerCase().contains(name) ? m[1]! : title;
}

/// The books whose [field] is [name], as the catalogue's own search finds them.
// ponytail: four pages, 120 books from Calibre; enough for a row of covers.
Future<List<PlaceEntry>> _find(Place p, String field, String name, bool Function(PlaceEntry) ok) async {
  final search = Places.homes[p.id]?.search;
  if (search == null) return const [];
  // Calibre can look in one field only. Calibre-Web, often added as Calibre, can't, and then finds nothing.
  for (final words in [if (p.kind.id == 'calibre' && !name.contains('"')) '$field:"=$name"', name]) {
    final found = <String, PlaceEntry>{};
    PlacePage? page = await placeSearch(search: search, words: words);
    for (var i = 0; page != null; i++) {
      for (final e in page.entries) {
        if (e.files.isNotEmpty && ok(e)) found[e.id] = e;
      }
      page = page.next == null || i == 3 ? null : await placePage(url: page.next!);
    }
    if (found.isNotEmpty) return [...found.values];
  }
  return const [];
}

/// A book in a catalogue: what it is, getting it, and the rest of its series.
class PlaceBookPage extends StatefulWidget {
  const PlaceBookPage({super.key, required this.place, required this.entry});

  final Place place;
  final PlaceEntry entry;

  @override
  State<PlaceBookPage> createState() => _PlaceBookPageState();
}

class _PlaceBookPageState extends State<PlaceBookPage> {
  Place get _p => widget.place;
  PlaceEntry get _e => widget.entry;
  late final _title = shortTitle(_e.title, _e.series);
  late final _writer = _e.author?.split(', ').first;
  final _edge = ValueNotifier(false);
  final _scroll = ScrollController();
  var _pick = 0, _whole = false, _begun = false;

  /// The rest of the series, in reading order with this book in its place; else more by its author. Null while asked.
  List<PlaceEntry>? _shelf;
  var _series = false;

  @override
  void initState() {
    super.initState();
    _series = _e.series != null;
    _look();
    _gather();
  }

  @override
  void dispose() {
    _edge.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Has it been opened before?
  Future<void> _look() async {
    final mine = Places.mine(_p, _e.id);
    if (mine == null) return;
    final b = await bookItem(bookId: mine).then((b) => b, onError: (_) => null);
    if (mounted) setState(() => _begun = b?.lastReadAt != null);
  }

  Future<List<PlaceEntry>> _by(String writer) =>
      _find(_p, 'authors', writer, (e) => (e.author ?? '').contains(writer));

  Future<void> _gather() async {
    var books = <PlaceEntry>[];
    try {
      if (_e.series case final name?) {
        double at(PlaceEntry e) => double.tryParse(e.number ?? '') ?? double.infinity;
        final found = await _find(_p, 'series', name, (e) => e.series == name && e.id != _e.id);
        if (found.isNotEmpty) {
          books = [_e, ...found]..sort((a, b) => at(a).compareTo(at(b)));
        }
      }
      if (books.isEmpty) {
        if (mounted) setState(() => _series = false);
        if (_writer case final w?) books = [...(await _by(w)).where((e) => e.id != _e.id).take(20)];
      }
    } on PlaceProblem {
      // The page is whole without them.
      if (mounted) setState(() => _series = false);
    }
    if (mounted) setState(() => _shelf = books);
  }

  void _list(String title, List<PlaceEntry> books) =>
      _push<void>(context, EntriesPage(place: _p, title: title, read: () async => PlacePage(title: title, entries: books)));

  Future<void> _start(int id) async {
    await _read(context, id);
    await _look();
  }

  Future<void> _format(Rect anchor) async {
    final i = await showPopover<int>(
      context,
      anchor: anchor,
      items: (context) => [
        for (final (i, f) in _e.files.indexed)
          MenuRow(
            key: Key('place-format-$i'),
            label: f.size == null ? f.format : '${f.format} · ${_size(f.size!.toInt())}',
            trailing: i == _pick ? BtIcon('tick', size: 20, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(i),
          ),
      ],
    );
    if (i != null && mounted) setState(() => _pick = i);
  }

  Future<void> _more(Rect anchor) async {
    final w = _writer;
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      items: (context) => [
        if (w != null && Places.homes[_p.id]?.search != null)
          MenuRow(
            key: const Key('place-by'),
            label: 'More by $w',
            icon: 'user',
            onTap: () => Navigator.of(context).pop('by'),
          ),
        MenuRow(
          key: const Key('place-copy'),
          label: 'Copy Title',
          icon: 'note',
          onTap: () => Navigator.of(context).pop('copy'),
        ),
      ],
    );
    if (!mounted) return;
    if (v == 'by') {
      _push<void>(context, EntriesPage(place: _p, title: w!, read: () async => PlacePage(title: w, entries: await _by(w))));
    } else if (v == 'copy') {
      await Clipboard.setData(ClipboardData(text: _e.title));
      if (mounted) Toast.show(context, 'Title copied', icon: 'tick');
    }
  }

  Widget _cover(double width) => GestureDetector(
    key: const Key('place-cover'),
    onTap: () => Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: Motion.page,
        reverseTransitionDuration: Motion.page,
        pageBuilder: (_, _, _) => CoverViewer(title: _e.title, url: _e.cover),
        transitionsBuilder: (_, a, _, child) => fadeIn(a, child),
      ),
    ),
    child: SizedBox(
      width: width,
      height: width * 1.5,
      child: BookCover(title: _e.title, url: _e.cover),
    ),
  );

  Widget _names({bool large = false}) {
    final all = _series && (_shelf?.length ?? 0) > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_title, key: const Key('place-title'), style: large ? Txt.novelTitleL.copyWith(fontSize: 34, height: 1.15) : Txt.novelTitleL, maxLines: 5, overflow: TextOverflow.ellipsis),
        if (_e.author != null) ...[
          const SizedBox(height: 8),
          Text(_e.author!, style: Txt.body, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
        if (_e.series case final name?) ...[
          const SizedBox(height: 6),
          Semantics(
            button: all,
            child: Pressable(
              key: const Key('place-series'),
              onTap: all ? () => _list(name, _shelf!) : null,
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      name,
                      style: Txt.subhead.copyWith(color: all ? Paper.accent : Paper.fg2),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (all) ...[const SizedBox(width: 2), BtIcon('chev-right', size: 14, color: Paper.accent)],
                ],
              ),
            ),
          ),
          if (_e.number != null) ...[const SizedBox(height: 3), Text('Book ${_e.number}', style: Txt.footnote)],
        ],
      ],
    );
  }

  Widget _button() => ListenableBuilder(
    listenable: Places.changed,
    builder: (context, _) {
      final mine = Places.mine(_p, _e.id), f = _e.files[_pick];
      return _GetButton(
        percent: Places.percent(_p, _e.id),
        file: f,
        read: mine == null ? null : (_begun ? 'Continue Reading' : 'Start Reading'),
        onTap: () => mine != null
            ? _start(mine)
            : Places.get(this.context, _p, key: _e.id, title: _e.title, format: f.format, file: f),
        onFormat: _e.files.length > 1 ? _format : null,
      );
    },
  );

  List<Widget> _about(double side) {
    final shelf = _shelf, wait = shelf == null && _series;
    final edge = EdgeInsets.symmetric(horizontal: side);
    return [
      if (_e.about.isNotEmpty)
        Padding(
          padding: edge.copyWith(top: 20),
          child: Synopsis(text: _e.about, expanded: _whole, onTap: () => setState(() => _whole = !_whole)),
        ),
      if (_e.tags.isNotEmpty)
        Padding(
          padding: edge.copyWith(top: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in _e.tags.take(12))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(16)),
                  child: Text(t, style: Txt.caption.copyWith(color: Paper.fg)),
                ),
            ],
          ),
        ),
      if (wait || shelf != null && shelf.isNotEmpty) ...[
        Padding(
          padding: edge.copyWith(top: 26, bottom: 12),
          child: Semantics(
            button: !wait,
            child: Pressable(
              key: const Key('place-shelf'),
              onTap: wait ? null : () => _list(_series ? _e.series! : _writer!, shelf!),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      _series ? 'In This Series' : 'More by $_writer',
                      style: Txt.section,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  BtIcon('chev-right', size: 16, color: Paper.fg2),
                ],
              ),
            ),
          ),
        ),
        _Shelf(place: _p, books: shelf, here: _e, series: _series, side: side),
      ],
    ];
  }

  Widget _details(double side) {
    Widget fact(String label, String value) => MenuRow(
      label: label,
      trailing: Expanded(
        child: Text(
          value,
          style: Txt.body.copyWith(color: Paper.fg2),
          textAlign: TextAlign.end,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
    final size = _e.files[_pick].size;
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 28, side, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Details', style: Txt.section),
          const SizedBox(height: 12),
          Panel(
            indent: 18,
            children: [
              fact(_e.files.length == 1 ? 'Format' : 'Formats', _e.files.map((f) => f.format).join(', ')),
              if (size != null) fact('Size', _size(size.toInt())),
              fact('From', _p.name),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context), width = MediaQuery.sizeOf(context).width;
    final wide = wideTablet(context);
    final side = math.max(wide ? 40.0 : 16.0, (width - (wide ? 1040 : 680)) / 2);
    final page = ListView(
      controller: _scroll,
      padding: EdgeInsets.only(top: pad.top + (wide ? 76 : 62), bottom: pad.bottom + 32),
      children: wide
          ? [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: side),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 300,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(child: _cover(240)),
                          const SizedBox(height: 24),
                          _button(),
                          _details(0),
                        ],
                      ),
                    ),
                    const SizedBox(width: 48),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [const SizedBox(height: 12), _names(large: true), ..._about(0)],
                      ),
                    ),
                  ],
                ),
              ),
            ]
          : [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: side),
                child: Row(children: [_cover(128), const SizedBox(width: 18), Expanded(child: _names())]),
              ),
              Padding(padding: EdgeInsets.fromLTRB(side, 22, side, 0), child: _button()),
              ..._about(side),
              _details(side),
            ],
    );
    return Scaffold(
      backgroundColor: Paper.bg,
      body: Stack(
        children: [
          if (_e.cover != null && appPref(key: 'novel.tint') == 'on') // Settings › Appearance
            ListenableBuilder(
              listenable: _scroll,
              builder: (_, _) => CoverBackdrop(url: _e.cover!, offset: _scroll.hasClients ? _scroll.offset : 0),
            ),
          NotificationListener<ScrollNotification>(onNotification: watchScroll(_edge, after: wide ? 60 : 130), child: page),
          ScrollEdge(shown: _edge, title: _title, cover: _e.cover),
          Positioned(
            top: pad.top + 6,
            left: 16,
            child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).maybePop()),
          ),
          Positioned(top: pad.top + 6, right: 16, child: _corner()),
        ],
      ),
    );
  }

  /// The menu; once the button has scrolled away, how far the download is.
  Widget _corner() => ListenableBuilder(
    listenable: Listenable.merge([_edge, Places.changed]),
    builder: (context, _) {
      final percent = Places.percent(_p, _e.id);
      if (percent != null && _edge.value) {
        return Glass(
          key: const Key('place-ring'),
          radius: 22,
          child: SizedBox.square(dimension: 44, child: Center(child: _Ring(percent, size: 30, stroke: 3))),
        );
      }
      return Builder(
        builder: (b) => GlassButton(
          key: const Key('place-book-more'),
          icon: 'more',
          label: 'More',
          onTap: () => _more(rectOf(b)),
        ),
      );
    },
  );
}

/// A row of covers; grey ones while [books] is null. It starts with the book before [here] in view.
class _Shelf extends StatefulWidget {
  const _Shelf({required this.place, required this.books, required this.here, required this.series, required this.side});

  final Place place;
  final List<PlaceEntry>? books;
  final PlaceEntry here;
  final bool series;
  final double side;

  @override
  State<_Shelf> createState() => _ShelfState();
}

class _ShelfState extends State<_Shelf> {
  static const _w = 96.0, _gap = 14.0;
  ScrollController? _at;

  @override
  void dispose() {
    _at?.dispose();
    super.dispose();
  }

  Widget _book(BuildContext context, int i) {
    final _Shelf(:place, :books, :here, :series) = widget;
    final e = books![i], me = e.id == here.id;
    final line = !series || e.number == null ? shortTitle(e.title, e.series) : 'Book ${e.number}';
    return Semantics(
      button: !me,
      label: me ? 'This Book' : _said(place, e),
      excludeSemantics: true,
      child: Pressable(
        key: Key('place-shelf-$i'),
        onTap: me ? null : () => _open(context, place, e),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(aspectRatio: 2 / 3, child: _Cover(place: place, entry: e)),
            const SizedBox(height: 8),
            Text(
              me ? 'This Book' : line,
              style: me
                  ? Txt.footnote.copyWith(color: Paper.accent, fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)])
                  : Txt.footnote,
              maxLines: series ? 1 : 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final books = widget.books;
    final height = _w * 1.5 + 10 + MediaQuery.textScalerOf(context).scale(widget.series ? 18 : 36);
    if (books != null) {
      final before = books.indexWhere((e) => e.id == widget.here.id) - 1;
      _at ??= ScrollController(initialScrollOffset: math.max(0, before) * (_w + _gap));
    }
    return SizedBox(
      height: height,
      child: ListView.separated(
        key: ValueKey(books == null),
        controller: _at,
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: widget.side),
        physics: books == null ? const NeverScrollableScrollPhysics() : null,
        itemCount: books?.length ?? 8,
        separatorBuilder: (_, _) => const SizedBox(width: _gap),
        itemBuilder: (context, i) => SizedBox(
          width: _w,
          child: books == null
              ? Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    height: _w * 1.5,
                    decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(6)),
                  ),
                )
              : _book(context, i),
        ),
      ),
    );
  }
}

/// Download with its size and, when there are several, the format; the same pill fills up and becomes Start Reading.
class _GetButton extends StatelessWidget {
  const _GetButton({required this.percent, required this.file, required this.read, required this.onTap, this.onFormat});

  final int? percent;
  final PlaceFile file;

  /// What to say once it is in the library.
  final String? read;
  final VoidCallback onTap;
  final ValueChanged<Rect>? onFormat;

  @override
  Widget build(BuildContext context) {
    final percent = this.percent, read = this.read, on = Paper.onInverse;
    final soft = on.withValues(alpha: 0.62);
    Widget fit(List<Widget> parts) => Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: parts)),
      ),
    );
    Widget tap(Widget child, {Key? key, required VoidCallback onTap}) => Semantics(
      button: true,
      child: Pressable(key: key, onTap: onTap, child: SizedBox.expand(child: child)),
    );
    final style = Txt.button.copyWith(color: on);
    final Widget face;
    if (percent != null) {
      face = Semantics(
        liveRegion: true,
        child: fit([
          Text(percent == 0 ? 'Downloading' : percent == 100 ? 'Adding to Library' : 'Downloading $percent%', style: Txt.button),
        ]),
      );
    } else if (read != null) {
      face = tap(
        key: const Key('place-get'),
        onTap: onTap,
        fit([BtIcon('book-open', size: 20, color: on), const SizedBox(width: 8), Text(read, style: style)]),
      );
    } else {
      face = Row(
        children: [
          Expanded(
            child: tap(
              key: const Key('place-get'),
              onTap: onTap,
              fit([
                Text('Download', style: style),
                if (file.size != null) ...[
                  const SizedBox(width: 7),
                  Text(_size(file.size!.toInt()), style: Txt.button.copyWith(color: soft, fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)])),
                ],
              ]),
            ),
          ),
          if (onFormat != null) ...[
            Container(width: 1, height: 20, color: on.withValues(alpha: 0.22)),
            SizedBox(
              width: 104,
              child: Builder(
                builder: (b) => tap(
                  key: const Key('place-format'),
                  onTap: () => onFormat!(rectOf(b)),
                  fit([Text(file.format, style: style), const SizedBox(width: 5), BtIcon('chev-down', size: 15, color: on)]),
                ),
              ),
            ),
          ],
        ],
      );
    }
    return AnimatedContainer(
      duration: Motion.page,
      curve: Motion.curve,
      height: 50,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: percent == null ? Paper.inverse : Paper.selected, borderRadius: BorderRadius.circular(25)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (percent != null)
            AnimatedFractionallySizedBox(
              duration: Motion.page,
              alignment: Alignment.centerLeft,
              widthFactor: percent / 100,
              heightFactor: 1,
              child: ColoredBox(color: Paper.accentTint),
            ),
          fadeSwap(percent != null ? 'busy' : read == null ? 'get' : 'read', face, alignment: Alignment.center),
        ],
      ),
    );
  }
}
