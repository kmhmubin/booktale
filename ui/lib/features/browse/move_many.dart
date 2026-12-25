import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import '../../l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover, libraryChanged;
import '../more/downloads_page.dart' show kickDownloads;
import 'extensions.dart' show langName;
import 'move_options.dart';
import 'move_source.dart' show MoveSearchPage, loadWholeNovel, normTitle;

/// One novel's match on another source.
class _Match {
  _Match(this.source, this.url, this.info);
  final SourceInfo source;
  final String url;
  final NovelInfo info;

  /// The site's count, else what its first page listed.
  int get chapters => info.chapterCount ?? info.firstPage;
}

enum _Do { move, keep, skip }

class _Item {
  _Item(this.book);
  final BookItem book;
  final found = <String, _Match?>{}; // source id → match; null = not there
  _Match? pick;
  bool checking = false;
  _Do action = _Do.move;
}

/// Library-wide Move to New Source (Figma 1.44–1.48): find a match for every novel, review, move them together.
/// Lives outside the pages so finding goes on after you leave (1.46).
class _Job extends ChangeNotifier {
  _Job(this.from, this.targets, List<BookItem> books, this.opt) : items = [for (final b in books) _Item(b)] {
    _run();
  }

  final SourceInfo from;
  final List<SourceInfo> targets;
  final List<_Item> items;
  final MoveOptions opt; // as Move Options was when Find Matches was tapped
  final _start = DateTime.now();
  int checked = 0;
  int? moving; // novels moved so far while Move runs

  bool get finding => checked < items.length;

  /// "About 30 s" from the pace so far.
  Duration? get left => checked == 0 ? null : DateTime.now().difference(_start) * ((items.length - checked) / checked);

  Future<void> _run() async {
    for (final it in items) {
      it.checking = true;
      notifyListeners();
      final others = targets.where((s) => s.id != it.book.sourceId).toList(); // a mixed batch: not where it already is
      final r = await Future.wait(others.map((s) => _find(s, it.book.title, opt.words)));
      for (final (i, m) in r.indexed) {
        // Only matches with newer chapters (1.45b): more than you have.
        it.found[others[i].id] = m != null && opt.newer && m.chapters <= it.book.totalChapters ? null : m;
      }
      // Best match: the most chapters; a tie goes to the source earlier in Move Options' order.
      // Let me choose each one: no pick until you choose.
      if (!opt.choose) {
        it.pick = it.found.values.nonNulls.fold<_Match?>(null, (a, m) => a == null || m.chapters > a.chapters ? m : a);
      }
      it.checking = false;
      checked++;
      notifyListeners();
    }
  }

  void changed() => notifyListeners();
}

/// Only a same-title result counts as found: a batch move has no one looking at each pick.
Future<_Match?> _find(SourceInfo s, String title, String words) async {
  try {
    final query = words.isEmpty ? title : '$title $words'; // Extra search words (1.45b)
    final cards = (await sourceNovels(sourceId: s.id, query: query, picked: const [], page: 1)).novels;
    // Titles in other scripts normalise to nothing: compare them as written.
    bool same(String a) => normTitle(title).isEmpty
        ? a.trim().toLowerCase() == title.trim().toLowerCase()
        : normTitle(a) == normTitle(title);
    final card = cards.where((c) => same(c.title)).firstOrNull;
    if (card == null) return null;
    return _Match(s, card.url, await sourceNovel(sourceId: s.id, url: card.url));
  } catch (_) {
    return null;
  }
}

// ponytail: one batch at a time; a second source's Fix waits for this one to be moved or dropped.
_Job? _job;

/// Fix on "Novel Bin isn't working" (Figma 1.44) and Move All in Update Problems. [why] is the line under the
/// title (1.45). Back on a batch still running or waiting for review opens it again.
Future<void> openMoveMany(
  BuildContext context, {
  required SourceInfo from,
  required List<BookItem> books,
  required String why,
}) async {
  final job = _job;
  final page = job != null && job.from.id == from.id
      ? _JobPage(job)
      : _ChooseSourcePage(from: from, books: books, why: why);
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

/// "Progress, shelves and notes come along" from Move Options' Bring along.
String _bringing(MoveOptions o) {
  final on = [if (o.progress) 'progress', if (o.shelves) 'shelves', if (o.notes) 'notes', if (o.cover) 'cover'];
  if (on.isEmpty) return l10n.onlyTheNovelMoves;
  final list = on.length == 1 ? on.first : '${on.take(on.length - 1).join(', ')} and ${on.last}';
  return '${list[0].toUpperCase()}${list.substring(1)} come${on.length == 1 ? 's' : ''} along';
}

String _novels(int n) => n == 1 ? '1 Novel' : '$n Novels';

Widget _radio(bool on) => Container(
  width: 20,
  height: 20,
  decoration: BoxDecoration(
    shape: BoxShape.circle,
    color: on ? Paper.accent : null,
    border: on ? null : Border.all(color: Paper.fg2.withValues(alpha: 0.5), width: 1.5),
  ),
);

Widget _choice(bool on, String label, String detail, VoidCallback onTap, {Key? key}) => GestureDetector(
  key: key,
  behavior: HitTestBehavior.opaque,
  onTap: onTap,
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    child: Row(
      children: [
        _radio(on),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Txt.body),
              Text(detail, style: Txt.footnote),
            ],
          ),
        ),
      ],
    ),
  ),
);

/// Choose a New Source (Figma 1.45).
class _ChooseSourcePage extends StatefulWidget {
  const _ChooseSourcePage({required this.from, required this.books, required this.why});

  final SourceInfo from;
  final List<BookItem> books;
  final String why;

  @override
  State<_ChooseSourcePage> createState() => _ChooseSourcePageState();
}

class _ChooseSourcePageState extends State<_ChooseSourcePage> {
  List<SourceInfo>? _sources;
  String? _to; // null = best match from any source
  var _opt = MoveOptions.load();

  @override
  void initState() {
    super.initState();
    sourcesList().then((all) {
      if (mounted) setState(() => _sources = all.where((s) => s.id != widget.from.id).toList());
    });
  }

  void _find() {
    final sources = _sources!;
    _job = _Job(
      widget.from,
      _to == null ? _opt.searched(sources) : sources.where((s) => s.id == _to).toList(),
      widget.books,
      _opt,
    );
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => _JobPage(_job!)));
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    return TitlePage(
      key: const Key('move-many-page'),
      children: [
        pageTitle('Move ${_novels(widget.books.length)}', widget.why),
        pageLabel(l10n.readFrom),
        if (sources != null && sources.isEmpty)
          pageNote(l10n.installAnotherSourceInBrowseExtensions)
        else if (sources != null)
          Panel(
            indent: 48,
            children: [
              _choice(
                _to == null,
                l10n.bestMatchFromAnySource,
                l10n.recommendedChecksAllYourSources,
                () => setState(() => _to = null),
                key: const Key('move-many-best'),
              ),
              for (final s in sources)
                _choice(
                  _to == s.id,
                  s.name,
                  langName(s.lang),
                  () => setState(() => _to = s.id),
                  key: Key('move-many-${s.id}'),
                ),
            ],
          ),
        pageLabel(l10n.options),
        Panel(
          indent: 14,
          children: [
            GestureDetector(
              key: const Key('move-options'),
              behavior: HitTestBehavior.opaque,
              onTap: sources == null
                  ? null
                  : () async {
                      await Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => MoveOptionsPage(sources: sources)));
                      setState(() => _opt = MoveOptions.load());
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.moveOptions, style: Txt.body),
                          Text(_bringing(_opt), style: Txt.footnote),
                        ],
                      ),
                    ),
                    BtIcon('chev-right', size: 15, color: Paper.fg2),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        PillButton(
          key: const Key('find-matches'),
          label: l10n.findMatches,
          height: 52,
          onTap: sources == null || sources.isEmpty ? null : _find,
        ),
        pageNote(l10n.nothingMovesUntilYouCheckThe),
      ],
    );
  }
}

/// Finding Matches (1.46), then Review Matches (1.47).
class _JobPage extends StatefulWidget {
  const _JobPage(this.job);

  final _Job job;

  @override
  State<_JobPage> createState() => _JobPageState();
}

class _JobPageState extends State<_JobPage> {
  _Job get job => widget.job;
  bool _all = false; // every ready novel shows, not just three

  @override
  void initState() {
    super.initState();
    job.addListener(_changed);
  }

  @override
  void dispose() {
    job.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Widget _row(_Item it, String line, {Widget? trailing, VoidCallback? onTap, Key? key, Color? tint}) => GestureDetector(
    key: key,
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            height: 48,
            child: BookCover(title: it.book.title, path: it.book.coverPath, url: it.book.coverUrl, radius: 3),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(it.book.title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  line,
                  style: Txt.footnote.copyWith(color: tint),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );

  // ---- 1.46 Finding Matches ----

  List<Widget> _finding() {
    final left = job.left;
    return [
      pageTitle(l10n.findingMatches),
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: job.checked / job.items.length,
          minHeight: 6,
          color: Paper.accent,
          backgroundColor: Paper.selected,
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 14),
        child: Row(
          children: [
            Expanded(child: Text('${job.checked} of ${job.items.length} checked', style: Txt.subhead)),
            if (left != null)
              Text(
                'About ${left.inMinutes > 0 ? '${left.inMinutes + 1} min' : '${(left.inSeconds ~/ 10 + 1) * 10} s'}',
                style: Txt.subhead.copyWith(color: Paper.fg2),
              ),
          ],
        ),
      ),
      Panel(
        indent: 60,
        children: [
          for (final it in job.items)
            _row(
              it,
              it.checking
                  ? l10n.checking
                  : !it.found.containsKey(job.targets.first.id)
                  ? l10n.waiting
                  : it.pick == null
                  ? l10n.notFound
                  : 'Found on ${it.pick!.source.name}',
              trailing: it.pick == null ? null : BtIcon('tick', size: 16, color: Paper.accent),
            ),
        ],
      ),
      pageNote(l10n.youCanLeaveThisScreenWell),
    ];
  }

  // ---- 1.47 Review Matches ----

  String _line(_Item it) {
    final m = it.pick!;
    final mine = it.book.totalChapters;
    final count = m.chapters == mine
        ? 'same $mine chapters'
        : m.chapters > mine
        ? '${m.chapters - mine} more chapters'
        : '${mine - m.chapters} behind';
    return switch (it.action) {
      _Do.move => '${m.source.name} · $count',
      _Do.keep => '${m.source.name} · keep both copies',
      _Do.skip => l10n.wontMove,
    };
  }

  /// Search Manually (1.47d): any title on any other source.
  Future<void> _search(_Item it) async {
    final to = await Navigator.of(context).push<(SourceInfo, String)>(
      MaterialPageRoute(
        builder: (_) => MoveSearchPage(
          bookId: it.book.id.toInt(),
          title: it.book.title,
          current: job.from,
          sources: job.targets,
          reading: it.book.currentChapterIndex ?? 0,
          pick: true,
        ),
      ),
    );
    if (to == null) return;
    try {
      final info = await sourceNovel(sourceId: to.$1.id, url: to.$2);
      it.pick = _Match(to.$1, to.$2, info);
      it.action = _Do.move;
      job.changed();
    } catch (_) {
      if (mounted) Toast.show(context, '${to.$1.name} didn’t load', icon: 'alert');
    }
  }

  /// Choose a Match (1.47c): the match on each source searched.
  Future<void> _choose(_Item it) async {
    var chosen = it.pick;
    final reading = (it.book.currentChapterIndex ?? 0) + 1;
    final v = await showBtSheet<String>(
      context,
      title: l10n.chooseAMatch,
      maxHeight: 0.85,
      builder: (sheet, setState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          Text(
            '${it.book.title} · you’re on chapter $reading',
            textAlign: TextAlign.center,
            style: Txt.subhead.copyWith(color: Paper.fg2),
          ),
          pageLabel(l10n.foundOn),
          Panel(
            indent: 48,
            children: [
              for (final s in job.targets)
                switch (it.found[s.id] ?? (it.pick?.source.id == s.id ? it.pick : null)) {
                  final m? => _choice(
                    chosen == m,
                    s.name,
                    m.chapters >= it.book.totalChapters
                        ? '${m.chapters} chapters'
                        : '${m.chapters} chapters · ${it.book.totalChapters - m.chapters} behind',
                    () => setState(() => chosen = m),
                  ),
                  null => Opacity(opacity: 0.5, child: _choice(false, s.name, l10n.notFound, () {})),
                },
            ],
          ),
          pageLabel(l10n.notRight),
          Panel(
            children: [
              OptionRow(
                label: l10n.searchManually,
                onTap: () => Navigator.of(sheet).pop('search'),
                trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
              ),
            ],
          ),
          const SizedBox(height: 16),
          PillButton(
            label: chosen == null ? l10n.use : 'Use ${chosen!.source.name}',
            height: 52,
            onTap: chosen == null ? null : () => Navigator.of(sheet).pop('use'),
          ),
        ],
      ),
    );
    if (v == 'search') return _search(it);
    if (v == 'use') {
      it.pick = chosen;
      it.action = _Do.move;
      job.changed();
    }
  }

  /// Tap a ready novel (1.47b).
  Future<void> _menu(_Item it, Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      dim: true,
      items: (menu) => [
        MenuLabel(it.book.title),
        MenuRow(label: 'Pick Another Match', icon: 'sort', onTap: () => Navigator.of(menu).pop('pick')),
        MenuRow(label: 'Search Manually…', icon: 'search', onTap: () => Navigator.of(menu).pop('search')),
        MenuRow(label: 'Move This One Now', icon: 'tick', onTap: () => Navigator.of(menu).pop('now')),
        MenuRow(label: 'Keep Both Copies', icon: 'add', onTap: () => Navigator.of(menu).pop('keep')),
        if (it.action == _Do.skip)
          MenuRow(label: 'Move', icon: 'refresh', onTap: () => Navigator.of(menu).pop('move'))
        else
          MenuRow(label: 'Don’t Move', icon: 'close', color: Paper.danger, onTap: () => Navigator.of(menu).pop('skip')),
      ],
    );
    switch (v) {
      case 'pick':
        await _choose(it);
      case 'search':
        await _search(it);
      case 'now':
        it.action = _Do.move;
        final ok = await _apply(it);
        if (!mounted) return;
        if (ok) {
          job.items.remove(it);
          Toast.show(context, 'Moved to ${it.pick!.source.name}', icon: 'tick', done: true);
        } else {
          Toast.show(context, 'Couldn’t move: ${it.pick!.source.name} didn’t load', icon: 'alert');
        }
        job.changed();
      case 'keep':
        it.action = _Do.keep;
      case 'skip':
        it.action = _Do.skip;
      case 'move':
        it.action = _Do.move;
    }
    job.changed();
  }

  /// Move (or add next to) one novel. False when the new source didn't load.
  Future<bool> _apply(_Item it) async {
    final m = it.pick!;
    try {
      final info = await loadWholeNovel(m.source.id, m.url, m.info);
      if (it.action == _Do.keep) {
        await restoreBooks(bookIds: Int64List.fromList([info.bookId]));
        sourceKeepCover(bookId: info.bookId).ignore();
      } else {
        final r = await moveNovelWith(from: it.book.id, to: info.bookId, choices: job.opt.choices);
        if (r.queued > 0) kickDownloads().ignore();
      }
      libraryChanged.value++;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Move N Novels / Keep Both Copies Instead (1.47), then back to Library with 1.48's toast.
  Future<void> _go({bool keepAll = false}) async {
    final ready = [
      for (final it in job.items)
        if (it.pick != null && it.action != _Do.skip) it,
    ];
    if (keepAll) {
      for (final it in ready) {
        it.action = _Do.keep;
      }
    }
    var done = 0;
    job.moving = 0;
    job.changed();
    for (final it in ready) {
      if (await _apply(it)) done++;
      job.moving = job.moving! + 1;
      job.changed();
    }
    final stay = job.items.length - done;
    _job = null;
    if (!mounted) return;
    final what = keepAll ? 'added' : 'moved';
    // Before leaving: the navigator's own context has no overlay above it.
    Toast.show(
      context,
      '${done == 1 ? '1 novel' : '$done novels'} $what${stay > 0 ? ' · $stay still on ${job.from.name}' : ''}',
      icon: 'tick',
      done: true,
    );
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  List<Widget> _review() {
    final ready = [
      for (final it in job.items)
        if (it.pick != null) it,
    ];
    // Let me choose each one (1.45b): found somewhere, waiting for you to pick.
    final open = [
      for (final it in job.items)
        if (it.pick == null && it.found.values.any((m) => m != null)) it,
    ];
    final missing = [
      for (final it in job.items)
        if (it.pick == null && !open.contains(it)) it,
    ];
    final moving = job.moving;
    final n = ready.where((it) => it.action != _Do.skip).length;
    return [
      pageTitle(l10n.reviewMatches),
      if (ready.isNotEmpty) ...[
        pageLabel('Ready to Move · ${ready.length}'),
        Panel(
          indent: 60,
          children: [
            for (final it in _all ? ready : ready.take(3))
              Builder(
                builder: (cx) => _row(
                  it,
                  _line(it),
                  key: Key('review-${it.book.id}'),
                  tint: it.action == _Do.skip ? Paper.fg2 : null,
                  trailing: it.action == _Do.skip ? null : BtIcon('tick', size: 16, color: Paper.accent),
                  onTap: moving != null ? null : () => _menu(it, rectOf(cx)),
                ),
              ),
          ],
        ),
        // Figma 1.47: three rows, then "And 9 more." opens the rest.
        if (!_all && ready.length > 3)
          GestureDetector(
            key: const Key('review-more'),
            onTap: () => setState(() => _all = true),
            child: pageNote('And ${ready.length - 3} more. Tap a novel to change its match.'),
          )
        else
          pageNote(l10n.tapANovelToPickAnother),
      ],
      if (open.isNotEmpty) ...[
        pageLabel('Choose a Match · ${open.length}'),
        Panel(
          indent: 60,
          children: [
            for (final it in open)
              _row(
                it,
                'Found on ${it.found.values.nonNulls.length} '
                'source${it.found.values.nonNulls.length == 1 ? '' : 's'}',
                key: Key('review-choose-${it.book.id}'),
                trailing: LinkButton(label: l10n.choose, onTap: moving != null ? null : () => _choose(it)),
              ),
          ],
        ),
      ],
      // Hide novels with no match (1.45b).
      if (missing.isNotEmpty && !job.opt.hideMissing) ...[
        pageLabel('Not Found · ${missing.length}'),
        Panel(
          indent: 60,
          children: [
            for (final it in missing)
              _row(
                it,
                l10n.noSourceHasThisYet,
                trailing: LinkButton(label: l10n.search, onTap: moving != null ? null : () => _search(it)),
              ),
          ],
        ),
        pageNote(
          job.from.id.isEmpty
              ? 'These stay where they are.'
              : 'These stay on ${job.from.name} and keep working if it comes back.',
        ),
      ],
      const SizedBox(height: 24),
      PillButton(
        key: const Key('move-many-go'),
        label: moving != null ? 'Moving ${moving + 1} of $n…' : 'Move ${_novels(n)}',
        height: 52,
        onTap: n == 0 || moving != null ? null : _go,
      ),
      if (n > 0 && moving == null) ...[
        const SizedBox(height: 16),
        Center(
          child: LinkButton(label: l10n.keepBothCopiesInstead, onTap: () => _go(keepAll: true)),
        ),
      ],
      pageNote('${_bringing(job.opt)}. Change this in Move Options.'),
    ];
  }

  @override
  Widget build(BuildContext context) =>
      TitlePage(key: const Key('move-job-page'), children: job.finding ? _finding() : _review());
}
