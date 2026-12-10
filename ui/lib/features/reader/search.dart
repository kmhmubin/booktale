import 'dart:async';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// What the reader shows after a pick: every hit of [query] in the searched scope, [index] the one to show.
class SearchState {
  SearchState(this.query, this.hits, this.index);

  final String query;
  final List<SearchHit> hits;
  final int index;

  SearchHit get hit => hits[index];
  SearchState step(int d) => SearchState(query, hits, (index + d) % hits.length);
}

/// Search in Chapter (Figma 3.19, 3.20). Returns the picked hit, or null on Cancel.
Future<SearchState?> showSearchSheet(
  BuildContext context, {
  required BookItem book,
  required ChapterItem chapter,
  String query = '',
}) {
  Toast.hide();
  final palette = Palette.of(context);
  return showModalBottomSheet<SearchState>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0x00000000),
    barrierColor: const Color(0x33000000),
    elevation: 0,
    builder: (context) => PaletteScope(
      palette: palette,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, 8 + MediaQuery.viewInsetsOf(context).bottom),
        child: Glass(
          radius: 40,
          color: palette.sheet,
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height,
            child: _SearchSheet(book: book, chapter: chapter, query: query),
          ),
        ),
      ),
    ),
  );
}

class _SearchSheet extends StatefulWidget {
  const _SearchSheet({required this.book, required this.chapter, required this.query});

  final BookItem book;
  final ChapterItem chapter;
  final String query;

  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  late final _field = TextEditingController(text: widget.query);
  var _all = false; // Downloaded Chapters
  List<SearchHit>? _hits;
  Timer? _wait;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _field.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final gen = ++_gen;
    final q = _field.text.trim();
    if (q.isEmpty) return setState(() => _hits = null);
    final hits = await searchBook(bookId: widget.book.id, query: q, chapterId: _all ? null : widget.chapter.id);
    if (mounted && gen == _gen) setState(() => _hits = hits);
  }

  void _typed(String _) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 200), _search);
  }

  void _scope(bool all) {
    setState(() => _all = all);
    _search();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final hits = _hits;
    final q = _field.text.trim();
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(22)),
                      padding: const EdgeInsets.only(left: 14, right: 6),
                      child: Row(
                        children: [
                          BtIcon('search', size: 17, color: p.fg2),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const Key('search-field'),
                              controller: _field,
                              autofocus: widget.query.isEmpty,
                              onChanged: _typed,
                              textInputAction: TextInputAction.search,
                              cursorColor: p.accent,
                              style: Txt.body.copyWith(color: p.fg),
                              decoration: InputDecoration.collapsed(
                                hintText: 'Search',
                                hintStyle: Txt.body.copyWith(color: p.fg2),
                              ),
                            ),
                          ),
                          if (_field.text.isNotEmpty)
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                _field.clear();
                                _search();
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: BtIcon('close', size: 15, color: p.fg2),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).pop(),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Text('Cancel', style: Txt.body.copyWith(color: p.accent)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _Segments(
              labels: const ['This Chapter', 'Downloaded Chapters'],
              index: _all ? 1 : 0,
              onChanged: (i) => _scope(i == 1),
            ),
            const SizedBox(height: 14),
            if (hits != null && hits.isNotEmpty) ...[
              Text(
                hits.length == 1 ? '1 result' : '${hits.length} results',
                key: const Key('search-count'),
                style: Txt.footnote.copyWith(color: p.fg2),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: ListView.separated(
                  padding: EdgeInsets.zero,
                  itemCount: hits.length,
                  separatorBuilder: (_, _) => Container(height: 1, color: p.sep),
                  itemBuilder: (context, i) => _Result(
                    key: Key('search-result-$i'),
                    hit: hits[i],
                    detail: hits[i].heading
                        ? 'Chapter title'
                        // ponytail: no pages in a scrolling reader, so the paragraph stands in for Figma's "Page n".
                        : _all
                        ? 'Chapter ${hits[i].chapterIndex + 1}'
                        : 'Paragraph ${hits[i].block + 1}',
                    onTap: () => Navigator.of(context).pop(SearchState(q, hits, i)),
                  ),
                ),
              ),
            ] else if (hits != null)
              Expanded(
                child: SingleChildScrollView(
                  child: _Empty(query: q, all: _all, onAll: () => _scope(true)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One result (Figma 3.19): the match accent and underlined, in a short excerpt of its paragraph.
class _Result extends StatelessWidget {
  const _Result({super.key, required this.hit, required this.detail, required this.onTap});

  final SearchHit hit;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = hit.text;
    var from = hit.start > 60 ? t.lastIndexOf(' ', hit.start - 50) + 1 : 0;
    if (from < 0) from = 0;
    final style = TextStyle(fontFamily: Txt.book, fontSize: 16, height: 1.5, color: p.fg);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                style: style,
                children: [
                  TextSpan(text: (from > 0 ? '…' : '') + t.substring(from, hit.start)),
                  TextSpan(
                    text: t.substring(hit.start, hit.end),
                    style: TextStyle(color: p.accent, decoration: TextDecoration.underline, decorationColor: p.accent),
                  ),
                  TextSpan(text: t.substring(hit.end)),
                ],
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(detail, style: Txt.caption.copyWith(color: p.fg2)),
          ],
        ),
      ),
    );
  }
}

/// No results (Figma 3.20).
class _Empty extends StatelessWidget {
  const _Empty({required this.query, required this.all, required this.onAll});

  final String query;
  final bool all;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 40),
      child: Column(
        children: [
          SvgPicture.asset('assets/golpo/search.svg', width: 150, height: 150),
          const SizedBox(height: 8),
          Text(
            'No Results for “$query”',
            textAlign: TextAlign.center,
            style: Txt.headline.copyWith(color: p.fg),
          ),
          const SizedBox(height: 8),
          Text(
            all
                ? 'Check the spelling, or try fewer words.'
                : 'Try Downloaded Chapters to search the rest of the novel.',
            textAlign: TextAlign.center,
            style: Txt.subhead.copyWith(color: p.fg2),
          ),
          if (!all) ...[
            const SizedBox(height: 8),
            GestureDetector(
              key: const Key('search-all'),
              onTap: onAll,
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text('Search Downloaded Chapters', style: Txt.subhead.copyWith(color: p.accent)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Segments extends StatelessWidget {
  const _Segments({required this.labels, required this.index, required this.onChanged});

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                key: Key('search-scope-$i'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  alignment: Alignment.center,
                  decoration: i == index
                      ? BoxDecoration(
                          color: p.segmentOn,
                          borderRadius: BorderRadius.circular(15),
                          boxShadow: const [BoxShadow(color: Color(0x1F000000), offset: Offset(0, 2), blurRadius: 6)],
                        )
                      : null,
                  child: Text(labels[i], style: Txt.footnote.copyWith(color: i == index ? p.fg : p.fg2)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Match bar over the page (Figma 3.21): previous, next, "“query” · n of m", Done.
class MatchBar extends StatelessWidget {
  const MatchBar({super.key, required this.state, required this.onStep, required this.onDone});

  final SearchState state;
  final ValueChanged<int> onStep;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget round(String icon, int d, Key key) => GestureDetector(
      key: key,
      onTap: () => onStep(d),
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: p.fill, shape: BoxShape.circle),
        child: BtIcon(icon, size: 16, color: p.fg),
      ),
    );
    return Glass(
      radius: 26,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            round('chev-up', -1, const Key('search-prev')),
            const SizedBox(width: 6),
            round('chev-down', 1, const Key('search-next')),
            const SizedBox(width: 6),
            Text(
              '“${state.query}” · ${state.index + 1} of ${state.hits.length}',
              key: const Key('search-position'),
              style: Txt.subhead.copyWith(color: p.fg),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              key: const Key('search-done'),
              onTap: onDone,
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: p.fg, borderRadius: BorderRadius.circular(18)),
                child: Text('Done', style: Txt.footnote.copyWith(color: p.sheet.withValues(alpha: 1))),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
