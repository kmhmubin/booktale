import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover;
import 'novel_page.dart';

/// Browse tab (Figma 5.22): For You | Sources.
// ponytail: For You (5.1–5.21) needs reading history and recommendations; Extensions (5.27) installs sources.
class BrowsePage extends StatefulWidget {
  const BrowsePage({super.key});

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  var _tab = 1;
  List<SourceInfo>? _sources;

  @override
  void initState() {
    super.initState();
    sourcesList().then((s) {
      if (mounted) setState(() => _sources = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final sources = _sources ?? const <SourceInfo>[];
    return ColoredBox(
      color: Paper.bg,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, top + 10, 16, 140),
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text('Browse', style: Txt.largeTitle),
          ),
          const SizedBox(height: 16),
          Segments(labels: const ['For You', 'Sources'], index: _tab, onChanged: (i) => setState(() => _tab = i)),
          if (_tab == 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 80, 24, 0),
              child: Text(
                'Picks for you arrive after you have read a few novels.',
                textAlign: TextAlign.center,
                style: Txt.subhead.copyWith(color: Paper.fg2),
              ),
            )
          else ...[
            const SizedBox(height: 24),
            // ponytail: every built-in source is English; groups by language come with the plugin index.
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text('English', style: Txt.footnote),
            ),
            _Card(
              children: [
                for (final s in sources)
                  _SourceRow(
                    key: Key('source-${s.id}'),
                    source: s,
                    onTap: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SourcePage(source: s))),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Sources are extensions you choose to install. Booktale doesn’t host any novels.',
                style: Txt.caption,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// iOS segmented control (Figma "Segmented: For You | Sources").
class Segments extends StatelessWidget {
  const Segments({super.key, required this.labels, required this.index, required this.onChanged});

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 38,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(19)),
    child: Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: GestureDetector(
              key: Key('segment-${labels[i].toLowerCase()}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                alignment: Alignment.center,
                decoration: i == index
                    ? BoxDecoration(
                        color: Paper.panel,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [BoxShadow(color: Color(0x1F000000), offset: Offset(0, 2), blurRadius: 6)],
                      )
                    : null,
                child: Text(labels[i], style: Txt.button.copyWith(color: i == index ? Paper.fg : Paper.fg2)),
              ),
            ),
          ),
      ],
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Container(height: 1, margin: const EdgeInsets.only(left: 66), color: Paper.sep),
          children[i],
        ],
      ],
    ),
  );
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({super.key, required this.source, required this.onTap});

  final SourceInfo source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: SizedBox(
      height: 60,
      child: Row(
        children: [
          const SizedBox(width: 14),
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(10)),
            child: Text(source.name.characters.first, style: Txt.headline),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(source.name, style: Txt.body)),
          const BtIcon('chev-right', size: 15, color: Paper.fg2),
          const SizedBox(width: 14),
        ],
      ),
    ),
  );
}

/// Browse a source (Figma 5.37): popular novels, or search results (5.48), in a cover grid.
class SourcePage extends StatefulWidget {
  const SourcePage({super.key, required this.source});

  final SourceInfo source;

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
  String? _error;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) _more();
    });
    _more();
  }

  @override
  void dispose() {
    _field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _more() async {
    if (_loading || !_hasNext) return;
    final gen = _gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await sourceNovels(sourceId: widget.source.id, query: _query, page: _page + 1);
      if (!mounted || gen != _gen) return;
      setState(() {
        _page++;
        // Sites repeat novels across pages; keep the first.
        final seen = {for (final n in _novels) n.url};
        _novels.addAll(page.novels.where((n) => seen.add(n.url)));
        _hasNext = page.hasNext && page.novels.isNotEmpty;
      });
    } catch (e) {
      if (mounted && gen == _gen) setState(() => _error = '$e');
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  void _search(String? q) {
    _gen++;
    setState(() {
      _query = q;
      _novels.clear();
      _page = 0;
      _hasNext = true;
      _loading = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _more();
  }

  Future<void> _openNovel(NovelCard n) async {
    final inLibrary = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => NovelPage(source: widget.source, url: n.url, title: n.title, cover: n.cover),
      ),
    );
    final i = _novels.indexWhere((x) => x.url == n.url);
    if (!mounted || inLibrary == null || i < 0 || inLibrary == n.inLibrary) return;
    setState(() => _novels[i] = NovelCard(title: n.title, url: n.url, cover: n.cover, inLibrary: inLibrary));
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final cell = (width - 32 - 2 * 16) / 3;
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
                  child: _searching
                      ? _SearchField(
                          controller: _field,
                          onSubmit: (q) => _search(q.trim().isEmpty ? null : q.trim()),
                          onCancel: () {
                            _field.clear();
                            setState(() => _searching = false);
                            if (_query != null) _search(null);
                          },
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.source.name, style: Txt.largeTitle),
                            const SizedBox(height: 4),
                            Text(
                              _query == null ? 'Sorted by Popular' : 'Results for “$_query”',
                              style: Txt.subhead.copyWith(color: Paper.fg2),
                            ),
                          ],
                        ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 20,
                    mainAxisExtent: cell * 1.5 + 50,
                  ),
                  itemCount: _novels.length,
                  itemBuilder: (context, i) =>
                      _NovelCell(key: Key('novel-$i'), novel: _novels[i], onTap: () => _openNovel(_novels[i])),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(24, 24, 24, pad.bottom + 120),
                  child: _error != null
                      ? Column(
                          children: [
                            Text(
                              _novels.isEmpty ? '${widget.source.name} Isn’t Responding' : 'Couldn’t Load More',
                              style: Txt.headline,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: Txt.footnote,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 14),
                            PillButton(label: 'Try Again', height: 44, onTap: _more),
                          ],
                        )
                      : _loading
                      ? const Center(child: CircularProgressIndicator(color: Paper.accent))
                      : _novels.isEmpty
                      ? Text(
                          _query == null ? 'Nothing here yet.' : 'No Results for “$_query”',
                          textAlign: TextAlign.center,
                          style: Txt.headline,
                        )
                      : const SizedBox.shrink(),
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
          // ponytail: Sort & Filter (5.41) joins this pill when sources declare filters.
          if (!_searching)
            Positioned(
              left: 0,
              right: 0,
              bottom: pad.bottom + 24,
              child: Center(
                child: GlassButton(
                  key: const Key('source-search'),
                  icon: 'search',
                  label: 'Search',
                  size: 58,
                  iconSize: 22,
                  onTap: () => setState(() => _searching = true),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onSubmit, required this.onCancel});

  final TextEditingController controller;
  final ValueChanged<String> onSubmit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(22)),
            child: Row(
              children: [
                const BtIcon('search', size: 17, color: Paper.fg2),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('source-search-field'),
                    controller: controller,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onSubmitted: onSubmit,
                    style: Txt.body,
                    decoration: InputDecoration.collapsed(
                      hintText: 'Search',
                      hintStyle: Txt.body.copyWith(color: Paper.fg2),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        GestureDetector(
          onTap: onCancel,
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Text('Cancel', style: Txt.body.copyWith(color: Paper.accent)),
          ),
        ),
      ],
    ),
  );
}

class _NovelCell extends StatelessWidget {
  const _NovelCell({super.key, required this.novel, required this.onTap});

  final NovelCard novel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 2 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              BookCover(title: novel.title, url: novel.cover),
              if (novel.inLibrary) const Positioned(top: 6, left: 6, right: 6, child: Align(child: InLibraryBadge())),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(novel.title, style: Txt.novelTitleS, maxLines: 2, overflow: TextOverflow.ellipsis),
      ],
    ),
  );
}

/// Dark "✓ In Library" capsule on a cover (Figma 5.37).
class InLibraryBadge extends StatelessWidget {
  const InLibraryBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
    height: 22,
    padding: const EdgeInsets.only(left: 8, right: 8),
    decoration: BoxDecoration(color: Paper.inverse, borderRadius: BorderRadius.circular(11)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const BtIcon('tick', size: 12, color: Paper.onInverse),
        const SizedBox(width: 4),
        Text('In Library', style: Txt.label.copyWith(color: Paper.onInverse)),
      ],
    ),
  );
}
