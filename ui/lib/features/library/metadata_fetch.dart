import 'dart:io' show File;

import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/metadata.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

String _providerName(String id) =>
    id == 'googlebooks' ? 'Google Books' : 'Open Library';

/// Strips `Vol. N`, `[…]` and `(…)` from a file-derived title so the search matches more.
String _cleanTitle(String t) => t
    .replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), ' ')
    .replaceAll(RegExp(r'\bvol(ume)?\.?\s*\d+\b', caseSensitive: false), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

Widget _thumb(Widget? image, {double w = 44, double h = 64}) => SizedBox(
  width: w,
  height: h,
  child: ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: image ?? ColoredBox(color: Paper.selected),
  ),
);

Widget _netCover(String? url, {double w = 44, double h = 64}) => _thumb(
  url == null
      ? null
      : Image.network(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => ColoredBox(color: Paper.selected),
        ),
  w: w,
  h: h,
);

/// Search a free provider for the book's details. Pops true when details were applied.
class MetadataSearchPage extends StatefulWidget {
  const MetadataSearchPage({
    super.key,
    required this.bookId,
    required this.title,
    this.author,
  });

  final int bookId;
  final String title;
  final String? author;

  @override
  State<MetadataSearchPage> createState() => _MetadataSearchPageState();
}

class _MetadataSearchPageState extends State<MetadataSearchPage> {
  late final _title = TextEditingController(text: _cleanTitle(widget.title));
  late final _author = TextEditingController(text: widget.author ?? '');
  MetaSearch? _result;
  var _searching = false;
  var _opening = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final t = _title.text.trim();
    if (t.isEmpty || _searching) return;
    final a = _author.text.trim();
    setState(() => _searching = true);
    MetaSearch? r;
    try {
      r = await localMetaSearch(title: t, author: a.isEmpty ? null : a);
    } catch (e) {
      if (mounted) Toast.show(context, '$e', icon: 'alert');
    }
    if (mounted) {
      setState(() {
        _result = r;
        _searching = false;
      });
    }
  }

  Future<void> _open(MetaCandidate c) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final full = await localMetaDetail(candidate: c);
      if (!mounted) return;
      final ok = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) =>
              MetadataReviewPage(bookId: widget.bookId, candidate: full),
        ),
      );
      if (ok == true && mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) Toast.show(context, '$e', icon: 'alert');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _field(TextEditingController c, String hint, Key key) => TextField(
    key: key,
    controller: c,
    style: Txt.body,
    textInputAction: TextInputAction.search,
    onSubmitted: (_) => _search(),
    decoration: InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: Txt.body.copyWith(color: Paper.fg2),
      filled: true,
      fillColor: Paper.selected,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final bothFailed =
        r != null && r.candidates.isEmpty && r.failed.length >= 2;
    return TitlePage(
      key: const Key('metadata-search'),
      children: [
        pageTitle(l10n.fetchMetadata),
        _field(_title, l10n.title, const Key('metadata-title')),
        const SizedBox(height: 10),
        _field(_author, l10n.author, const Key('metadata-author')),
        const SizedBox(height: 14),
        PillButton(
          key: const Key('metadata-search-button'),
          label: l10n.search,
          onTap: _searching ? null : _search,
        ),
        const SizedBox(height: 12),
        if (_searching || _opening)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: LoadingDot()),
          )
        else if (r != null) ...[
          if (r.candidates.isNotEmpty)
            Panel(
              indent: 72,
              children: [
                for (final (i, c) in r.candidates.indexed)
                  Pressable(
                    key: Key('metadata-result-$i'),
                    onTap: () => _open(c),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          _netCover(c.coverUrl),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Txt.body,
                                ),
                                if (c.author != null)
                                  Text(
                                    c.author!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Txt.footnote,
                                  ),
                                Text(
                                  [
                                    if (c.year != null) '${c.year}',
                                    _providerName(c.provider),
                                  ].join(' · '),
                                  style: Txt.footnote,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            )
          else if (!bothFailed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  l10n.noMetadataResults,
                  style: Txt.subhead.copyWith(color: Paper.fg2),
                ),
              ),
            ),
          if (bothFailed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  l10n.metadataUnreachable,
                  textAlign: TextAlign.center,
                  style: Txt.subhead.copyWith(color: Paper.fg2),
                ),
              ),
            )
          else
            for (final n in r.failed) pageNote(l10n.providerFailed(n)),
        ],
      ],
    );
  }
}

/// Pick which fetched fields to keep, then apply. Pops true after a successful apply.
class MetadataReviewPage extends StatefulWidget {
  const MetadataReviewPage({
    super.key,
    required this.bookId,
    required this.candidate,
  });

  final int bookId;
  final MetaCandidate candidate;

  @override
  State<MetadataReviewPage> createState() => _MetadataReviewPageState();
}

class _MetadataReviewPageState extends State<MetadataReviewPage> {
  LocalBookDetails? _cur;
  var _applying = false;
  // title, author, description, tags, cover
  final _on = {
    'title': true,
    'author': true,
    'description': true,
    'tags': true,
    'cover': true,
  };

  MetaCandidate get _c => widget.candidate;

  @override
  void initState() {
    super.initState();
    localBookDetails(bookId: widget.bookId).then((d) {
      if (mounted) setState(() => _cur = d);
    }, onError: (_) {});
  }

  bool _has(String k) => switch (k) {
    'title' => _c.title.isNotEmpty,
    'author' => _c.author?.isNotEmpty ?? false,
    'description' => _c.description?.isNotEmpty ?? false,
    'tags' => _c.tags.isNotEmpty,
    _ => _c.coverUrl != null,
  };

  bool _picked(String k) => _has(k) && _on[k]!;

  Future<void> _apply() async {
    setState(() => _applying = true);
    try {
      await localMetaApply(
        bookId: widget.bookId,
        candidate: _c,
        fields: MetaFields(
          title: _picked('title'),
          author: _picked('author'),
          description: _picked('description'),
          tags: _picked('tags'),
          cover: _picked('cover'),
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _applying = false);
        Toast.show(context, '$e', icon: 'alert');
      }
    }
  }

  Widget _row(
    String k,
    String label,
    String? current,
    String? fetched, {
    Widget? images,
  }) {
    final has = _has(k);
    return Padding(
      key: Key('metadata-row-$k'),
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Txt.footnote),
                if (images != null)
                  Padding(padding: const EdgeInsets.only(top: 6), child: images)
                else ...[
                  if (current != null && current.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        l10n.currentValue(current),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Txt.footnote.copyWith(color: Paper.fg2),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    has ? fetched! : l10n.notFound,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.body.copyWith(color: has ? Paper.fg : Paper.fg2),
                  ),
                ],
              ],
            ),
          ),
          if (has)
            Semantics(
              checked: _on[k],
              child: GestureDetector(
                key: Key('metadata-check-$k'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _on[k] = !_on[k]!),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: _on[k]! ? Paper.accent : null,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _on[k]! ? Paper.accent : Paper.fg2,
                        width: 1.5,
                      ),
                    ),
                    child: _on[k]!
                        ? Center(
                            child: BtIcon(
                              'tick',
                              size: 14,
                              color: Paper.onInverse,
                            ),
                          )
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _cur;
    final any = _on.keys.any(_picked);
    return PopScope(
      canPop: !_applying,
      child: TitlePage(
      key: const Key('metadata-review'),
      children: [
        pageTitle(l10n.fetchMetadata, _providerName(_c.provider)),
        Panel(
          indent: 16,
          children: [
            _row('title', l10n.title, d?.title, _c.title),
            _row('author', l10n.author, d?.author, _c.author),
            _row('description', l10n.description, d?.synopsis, _c.description),
            _row('tags', l10n.tags, d?.tags.join(', '), _c.tags.join(', ')),
            _row(
              'cover',
              l10n.cover,
              null,
              null,
              images: _has('cover')
                  ? Row(
                      children: [
                        _thumb(
                          d?.coverPath == null
                              ? null
                              : Image.file(
                                  File(d!.coverPath!),
                                  fit: BoxFit.cover,
                                ),
                          w: 56,
                          h: 80,
                        ),
                        const SizedBox(width: 12),
                        BtIcon('chev-right', size: 16, color: Paper.fg2),
                        const SizedBox(width: 12),
                        _netCover(_c.coverUrl, w: 56, h: 80),
                      ],
                    )
                  : Text(
                      l10n.notFound,
                      style: Txt.body.copyWith(color: Paper.fg2),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        if (_applying)
          const Center(child: LoadingDot(key: Key('metadata-apply')))
        else
          Opacity(
            opacity: any ? 1 : 0.4,
            child: PillButton(
              key: const Key('metadata-apply'),
              label: l10n.applyMetadata,
              onTap: any ? _apply : null,
            ),
          ),
      ],
    ));
  }
}
