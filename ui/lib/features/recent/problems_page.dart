import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/sources.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../browse/browse.dart' show verifySite;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;

import '../../src/rust/api/library.dart' show BookItem, removeBooks, restoreBooks;
import '../browse/extensions.dart' show NovelSourcesPage;
import '../browse/move_many.dart' show openMoveMany;
import '../browse/move_source.dart' show showMoveSource;
import '../library/library_page.dart' show BookCover, libraryChanged, openBook;

/// Update Problems (Figma 4.31–4.33): novels whose last check failed, grouped by why. Problems clear themselves when
/// a check works again.
/// Touch and hold starts select mode (4.34): Move, Try Again, Remove.
class ProblemsPage extends StatefulWidget {
  const ProblemsPage({super.key});

  @override
  State<ProblemsPage> createState() => _ProblemsPageState();
}

class _ProblemsPageState extends State<ProblemsPage> {
  List<UpdateProblemItem>? _problems;
  final _checking = <int>{}; // book ids being retried
  final _open = <String>{}; // groups showing every row
  Set<int>? _sel; // selected book ids (4.34); null = not selecting

  List<UpdateProblemItem> get _selected => [
    for (final p in _problems ?? const <UpdateProblemItem>[])
      if (_sel!.contains(p.book.id)) p,
  ];

  void _toggle(UpdateProblemItem p) =>
      setState(() => _sel!.contains(p.book.id) ? _sel!.remove(p.book.id) : _sel!.add(p.book.id));

  /// Move to New Source (2.12); several find matches for all of them at once (Figma 1.45).
  Future<void> _move(List<UpdateProblemItem> items) async {
    if (items.length > 1) {
      await moveProblems(context, items);
    } else {
      final p = items.single;
      await showMoveSource(
        context,
        bookId: p.book.id,
        title: p.book.title,
        current: _sourceOf(p),
        chapters: p.book.totalChapters,
        reading: p.book.currentChapterIndex ?? 0,
      );
    }
    await _reload();
  }

  Future<void> _remove(List<UpdateProblemItem> items) async {
    final ids = Int64List.fromList([for (final p in items) p.book.id]);
    await removeBooks(bookIds: ids);
    libraryChanged.value++;
    await _reload();
    if (!mounted) return;
    Toast.show(
      context,
      'Removed ${items.length} novel${items.length == 1 ? '' : 's'}',
      icon: 'delete',
      undo: () async {
        await restoreBooks(bookIds: ids);
        libraryChanged.value++;
        await _reload();
      },
    );
  }

  Future<void> _selectAct(String a) async {
    final items = _selected;
    setState(() => _sel = null);
    switch (a) {
      case 'move':
        await _move(items);
      case 'retry':
        await _retry(items);
      case 'remove':
        await _remove(items);
    }
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final p = await updateProblems();
    if (mounted) setState(() => _problems = p);
  }

  /// One group per problem; sites that aren't answering are grouped per source ("Novel Bin isn't answering").
  List<(String, List<UpdateProblemItem>)> get _groups {
    final out = <String, List<UpdateProblemItem>>{};
    for (final p in _problems ?? <UpdateProblemItem>[]) {
      out.putIfAbsent(_groupTitle(p), () => []).add(p);
    }
    return [for (final e in out.entries) (e.key, e.value)];
  }

  static String _groupTitle(UpdateProblemItem p) => switch (p.problem) {
    SourceProblem.notResponding => '${p.sourceName} isn’t answering',
    SourceProblem.check => 'Site check needed',
    SourceProblem.gone => 'No longer on ${p.sourceName}',
    SourceProblem.removed => '${p.sourceName} isn’t installed',
    _ => 'Chapter list couldn’t be read',
  };

  Future<void> _retry(List<UpdateProblemItem> picked) async {
    // Without its source a novel can't be checked.
    final items = picked.where((p) => p.problem != SourceProblem.removed).toList();
    if (items.isEmpty || _checking.isNotEmpty) return;
    final before = _problems!.length;
    setState(() => _checking.addAll(items.map((p) => p.book.id)));
    for (final p in items) {
      try {
        await updateBook(bookId: p.book.id);
      } catch (_) {}
      if (!mounted) return;
    }
    setState(_checking.clear);
    await _reload();
    if (!mounted) return;
    final fixed = before - _problems!.length;
    final sources = {for (final p in items) p.sourceName};
    Toast.show(
      context,
      fixed == 0
          ? 'Still not working'
          : sources.length == 1 && fixed == items.length
          ? '${sources.single} is working again · $fixed novel${fixed == 1 ? '' : 's'} updated'
          : '$fixed novel${fixed == 1 ? '' : 's'} updated',
      icon: fixed == 0 ? 'alert' : 'tick',
    );
  }

  Future<void> _verify(List<UpdateProblemItem> items) async {
    final url = items.map((p) => p.url).nonNulls.firstOrNull;
    if (url == null) return _retry(items);
    if (await verifySite(context, url, items.first.sourceName)) await _retry(items);
  }

  Future<void> _openNovel(UpdateProblemItem p) async {
    await openBook(context, p.book);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final problems = _problems;
    final n = problems?.length ?? 0;
    final busy = _checking.isNotEmpty;
    return PopScope(
      canPop: _sel == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _sel = null);
      },
      child: Scaffold(
        backgroundColor: Paper.bg,
        body: Stack(
          children: [
            ListView(
              padding: EdgeInsets.fromLTRB(16, pad.top + 60, 16, pad.bottom + (_sel == null ? 32 : 130)),
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: fadeSwap(
                    _sel == null,
                    Text(_sel == null ? 'Update Problems' : '${_sel!.length} Selected', style: Txt.largeTitle),
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: Text(
                    n == 0
                        ? 'Every novel updated. Nothing to fix.'
                        : '$n novel${n == 1 ? '' : 's'} can’t get new chapters. Everything you’ve downloaded still opens.',
                    style: Txt.subhead.copyWith(color: Paper.fg2),
                  ),
                ),
                const SizedBox(height: 16),
                for (final (title, items) in _groups) ...[
                  Padding(
                    padding: const EdgeInsets.only(left: 2, bottom: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$title · ${items.length}',
                            style: Txt.subhead.copyWith(fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 12),
                        GestureDetector(
                          key: Key('problems-action-$title'),
                          onTap: busy
                              ? null
                              : () => switch (items.first.problem) {
                                  SourceProblem.check => _verify(items),
                                  SourceProblem.notResponding when _sel != null => _move(items),
                                  // The page or the source is gone: retrying won't help.
                                  SourceProblem.gone || SourceProblem.removed => _move(items),
                                  _ => _retry(items),
                                },
                          child: Text(
                            switch (items.first.problem) {
                              SourceProblem.check => 'Verify',
                              SourceProblem.notResponding when _sel != null => 'Move All',
                              SourceProblem.gone || SourceProblem.removed => items.length == 1 ? 'Move' : 'Move All',
                              _ => 'Try Again',
                            },
                            style: Txt.subhead.copyWith(
                              color: busy ? Paper.accent.withValues(alpha: 0.4) : Paper.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
                    child: Column(
                      children: [
                        for (final (i, p) in (_open.contains(title) ? items : items.take(3)).indexed) ...[
                          if (i > 0) Container(height: 1, margin: const EdgeInsets.only(left: 58), color: Paper.sep),
                          _ProblemRow(
                            key: Key('problem-${p.book.id}'),
                            problem: p,
                            checking: _checking.contains(p.book.id),
                            checked: _sel?.contains(p.book.id),
                            onTap: () => _sel == null ? _openNovel(p) : _toggle(p),
                            onHold: () {
                              if (_sel == null) setState(() => _sel = {p.book.id});
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (items.length > 3 && !_open.contains(title))
                    GestureDetector(
                      onTap: () => setState(() => _open.add(title)),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(2, 10, 0, 0),
                        child: Text('And ${items.length - 3} more', style: Txt.footnote),
                      ),
                    ),
                  if (items.first.problem == SourceProblem.removed && _sel == null)
                    GestureDetector(
                      key: Key('problems-install-$title'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NovelSourcesPage(more: true)));
                        await _reload();
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(2, 10, 2, 4),
                        child: Text.rich(
                          TextSpan(
                            text: 'Still works? ',
                            children: [
                              TextSpan(text: 'Install it in Sources', style: TextStyle(color: Paper.accent)),
                            ],
                          ),
                          style: Txt.footnote,
                        ),
                      ),
                    ),
                  const SizedBox(height: 22),
                ],
                if (_sel == null && (problems ?? const []).any((p) => p.problem != SourceProblem.removed)) ...[
                  Opacity(
                    opacity: busy ? 0.5 : 1,
                    child: PillButton(
                      key: const Key('problems-try-all'),
                      label: busy ? 'Trying Again…' : 'Try All Again',
                      height: 44,
                      onTap: busy ? null : () => _retry(problems!),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Problems clear when a source works again.',
                    style: Txt.footnote,
                  ),
                ],
              ],
            ),
            if (_sel == null && !SplitDetail.rootOf(context))
              Positioned(
                top: pad.top + 6,
                left: 16,
                child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).pop()),
              ),
            if (_sel != null) ...[
              Positioned(
                top: pad.top + 16,
                left: 18,
                child: LinkButton(
                  key: const Key('problems-select-all'),
                  label: 'Select All',
                  onTap: () =>
                      setState(() => _sel!.addAll([for (final p in problems ?? <UpdateProblemItem>[]) p.book.id])),
                ),
              ),
              Positioned(
                top: pad.top + 16,
                right: 18,
                child: LinkButton(
                  key: const Key('problems-done'),
                  label: 'Done',
                  onTap: () => setState(() => _sel = null),
                ),
              ),
              Positioned(left: 0, right: 0, bottom: 0, height: 150 + pad.bottom, child: const BottomFade()),
              Positioned(
                left: 16,
                right: 16,
                bottom: barBottom(context),
                child: SelectBar(
                  count: _sel!.length,
                  onAction: _selectAct,
                  onMore: (_) {},
                  items: [
                    ('move', 'Move', 'move', true, null),
                    ('retry', 'Try Again', 'refresh', true, null),
                    ('remove', 'Remove', 'delete', true, Paper.danger),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// "today", "yesterday", "Monday", "12 days".
String sinceDay(int secs) {
  final at = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  return switch (days) {
    <= 0 => 'today',
    1 => 'yesterday',
    < 7 => _weekdays[at.weekday - 1],
    _ => '$days days',
  };
}

/// The source a novel can't update from; one that isn't installed has only its name.
SourceInfo _sourceOf(UpdateProblemItem p) =>
    SourceInfo(id: p.book.sourceId ?? '', name: p.sourceName, baseUrl: '', lang: '', filters: const [], pinned: false, nsfw: false, byAuthor: false);

/// Find new sources for [items] together, whichever sources they come from.
Future<void> moveProblems(BuildContext context, List<UpdateProblemItem> items) {
  final one = items.every((p) => p.book.sourceId == items.first.book.sourceId);
  return openMoveMany(
    context,
    from: one
        ? _sourceOf(items.first)
        : const SourceInfo(id: '', name: 'their old sources', baseUrl: '', lang: '', filters: [], pinned: false, nsfw: false, byAuthor: false),
    books: <BookItem>[for (final p in items) p.book],
    why: one ? moveWhy(items) : 'They come from different sources. Choose where these novels should read from.',
  );
}

/// The line under Move N Novels (Figma 1.45) for one source's problems.
String moveWhy(List<UpdateProblemItem> items) {
  final p = items.first;
  final what = switch (p.problem) {
    SourceProblem.notResponding =>
      '${p.sourceName} hasn’t answered since ${sinceDay(items.map((i) => i.since).reduce((a, b) => a < b ? a : b))}.',
    SourceProblem.gone => 'These novels are gone from ${p.sourceName}.',
    SourceProblem.removed => '${p.sourceName} isn’t installed any more.',
    _ => '${p.sourceName} changed its pages.',
  };
  return '$what Choose where ${items.length == 1 ? 'this novel' : 'these novels'} should read from.';
}

/// Figma 4.31 row: cover, title, "Novel Bin · since Monday" ("Checking…" while retrying).
class _ProblemRow extends StatelessWidget {
  const _ProblemRow({
    super.key,
    required this.problem,
    required this.checking,
    required this.checked,
    required this.onTap,
    required this.onHold,
  });

  final UpdateProblemItem problem;
  final bool checking;

  /// In select mode: selected or not; null otherwise.
  final bool? checked;
  final VoidCallback onTap, onHold;

  String get _why {
    if (checking) return 'Checking…';
    return switch (problem.problem) {
      SourceProblem.check => 'asks for a quick check',
      SourceProblem.notResponding => 'since ${sinceDay(problem.since)}',
      SourceProblem.gone => 'page removed',
      SourceProblem.removed => 'can’t be checked',
      _ => 'changed its page',
    };
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    onLongPress: onHold,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      child: Row(
        children: [
          if (checked case final on?) ...[
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? Paper.accent : null,
                border: on ? null : Border.all(color: Paper.fg2, width: 1.5),
              ),
              child: on ? Center(child: BtIcon('tick', size: 14, color: Paper.onInverse)) : null,
            ),
            const SizedBox(width: 12),
          ],
          SizedBox(
            width: 34,
            height: 51,
            child: BookCover(
              title: problem.book.title,
              path: problem.book.coverPath,
              url: problem.book.coverUrl,
              radius: 4,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(problem.book.title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(
                  '${problem.sourceName} · $_why',
                  style: Txt.footnote,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
