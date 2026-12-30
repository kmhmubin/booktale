import 'dart:async';

import '../../l10n/l10n.dart';

import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/downloads.dart';
import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/faq.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover, libraryChanged;
import 'settings_help.dart' show downloadsFaq;

const _screen = MethodChannel('booktale/screen');

/// Queue chapters and wake the Android download worker (it keeps going with the app closed).
Future<int> startDownloads(Iterable<int> chapterIds) async {
  final added = await downloadsEnqueue(chapterIds: Int64List.fromList(chapterIds.toList()));
  final prefs = await downloadPrefs();
  if (await downloadsWaiting() > 0) {
    await _screen.invokeMethod<void>('startDownloads', prefs.wifiOnly).catchError((_) {});
  }
  return added;
}

/// Wake the worker again (Resume, Retry, a changed Wi-Fi rule).
Future<void> kickDownloads() async {
  final prefs = await downloadPrefs();
  if (await downloadsWaiting() > 0) {
    await _screen.invokeMethod<void>('startDownloads', prefs.wifiOnly).catchError((_) {});
  }
}

String sizeLabel(BigInt bytes) => sizeOf(bytes.toInt());

// In thousands, as Android's own Storage page counts.
String sizeOf(int b) => b < 1000000
    ? '${b == 0 ? 0 : max(1, (b / 1000).round())} KB'
    : b < 1000000000
    ? '${(b / 1000000).round()} MB'
    : '${(b / 1000000000).toStringAsFixed(1)} GB';

Future<String> _usage(List<DeviceBook> books) async {
  final used = books.fold(0, (n, b) => n + b.bytes.toInt());
  final free = await _screen.invokeMethod<int>('freeSpace').catchError((_) => null);
  return free == null ? 'Using ${sizeOf(used)}.' : 'Using ${sizeOf(used)} of ${sizeOf(free)} available.';
}

/// Downloads (Figma 7.16 queue, 7.17 paused, 7.18 retrying, 7.20 Edit, 7.21 deleted).
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  List<QueueRow> _queue = const [];
  List<DeviceBook> _books = const [];
  String _usageText = '';
  bool _editing = false;
  final _picked = <int>{};
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    kickDownloads();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final q = await downloadQueue();
    final b = await deviceBooks();
    final u = await _usage(b);
    if (!mounted) return;
    setState(() {
      _queue = q;
      _books = b;
      _usageText = u;
      _picked.retainWhere((id) => b.any((x) => x.bookId == id));
    });
  }

  Future<void> _deletePicked() async {
    final ids = _picked.toList();
    final ok = await showDialog<bool>(
      context: context,
      animationStyle: einkStyle,
      barrierColor: Paper.dim,
      builder: (context) => BtAlert(
        title: 'Delete ${ids.length} Novel${ids.length == 1 ? '' : 's'}’ Downloads?',
        message: l10n.theChaptersDownloadAgainWhenYou,
        action: l10n.delete,
        destructive: true,
        actionKey: const Key('downloads-delete-confirm'),
        onAction: () => Navigator.of(context).pop(true),
      ),
    );
    if (ok != true) return;
    var freed = 0;
    for (final id in ids) {
      final chapters = await bookDownloads(bookId: id);
      freed += chapters.fold(0, (n, c) => n + c.bytes.toInt());
      await deleteChapterDownloads(chapterIds: Int64List.fromList([for (final c in chapters) c.chapterId]));
    }
    libraryChanged.value++;
    if (!mounted) return;
    setState(() {
      _editing = false;
      _picked.clear();
    });
    await _load();
    // Figma 7.21. ponytail: no Undo; the files are gone, and the confirm alert above is the guard.
    if (mounted) {
      Toast.show(
        context,
        'Deleted ${ids.length} novel${ids.length == 1 ? '' : 's'} · ${sizeOf(freed)} freed',
        icon: 'delete',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final allPaused = _queue.isNotEmpty && _queue.every((r) => r.paused);
    final page = TitlePage(
      key: const Key('downloads-page'),
      action: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_books.isNotEmpty) ...[
            LinkButton(
              key: const Key('downloads-edit'),
              label: _editing ? l10n.done : l10n.edit,
              onTap: () => setState(() {
                _editing = !_editing;
                _picked.clear();
              }),
            ),
            const SizedBox(width: 14),
          ],
          helpButton(context, 'About Downloads', faq: downloadsFaq),
        ],
      ),
      children: [
        pageTitle(l10n.downloads),
        if (_queue.isEmpty && _books.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 120),
            child: StateView(
              key: const Key('downloads-empty'),
              art: const Golpo('Offline'),
              title: l10n.noDownloads,
              text: l10n.downloadChaptersFromANovelsPage,
            ),
          ),
        if (_queue.isNotEmpty) ...[
          pageLabel(l10n.downloading),
          Panel(
            indent: 16,
            children: [for (final r in _queue) _QueueRowView(row: r, onChanged: _load)],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: GestureDetector(
                key: const Key('downloads-pause-all'),
                onTap: () async {
                  await downloadsPause(paused: !allPaused);
                  if (allPaused) await kickDownloads();
                  _load();
                },
                child: Text(
                  allPaused ? l10n.resumeAll : l10n.pauseAll,
                  style: Txt.subhead.copyWith(color: Paper.accent),
                ),
              ),
            ),
          ),
        ],
        if (_books.isNotEmpty) ...[
          pageLabel(l10n.onThisDevice),
          Panel(
            indent: 16,
            children: [
              for (final b in _books)
                _BookRow(
                  key: Key('downloads-book-${b.bookId}'),
                  title: b.title,
                  coverPath: b.coverPath,
                  coverUrl: b.coverUrl,
                  sub: '${b.chapters} chapter${b.chapters == 1 ? '' : 's'} · ${sizeLabel(b.bytes)}',
                  trailing: _editing
                      ? _Check(on: _picked.contains(b.bookId))
                      : BtIcon('chev-right', size: 15, color: Paper.fg2),
                  onTap: () async {
                    if (_editing) {
                      setState(() => _picked.contains(b.bookId) ? _picked.remove(b.bookId) : _picked.add(b.bookId));
                      return;
                    }
                    await Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => NovelDownloadsPage(book: b)));
                    _load();
                  },
                ),
            ],
          ),
          pageNote(_usageText),
        ],
        if (_editing) const SizedBox(height: 90),
      ],
    );
    if (!_editing) return page;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          page,
          Positioned(
            left: 16,
            right: 16,
            bottom: barBottom(context),
            child: Glass(
              radius: 30,
              color: Paper.raised,
              child: SizedBox(
                height: 60,
                child: Row(
                  children: [
                    const SizedBox(width: 22),
                    GestureDetector(
                      key: const Key('downloads-select-all'),
                      onTap: () => setState(() => _picked.addAll(_books.map((b) => b.bookId))),
                      child: Text(l10n.selectAll, style: Txt.body.copyWith(color: Paper.accent)),
                    ),
                    const Spacer(),
                    GestureDetector(
                      key: const Key('downloads-delete'),
                      onTap: _picked.isEmpty ? null : _deletePicked,
                      child: Text(
                        _picked.isEmpty
                            ? l10n.delete
                            : 'Delete ${_picked.length} Novel${_picked.length == 1 ? '' : 's'}',
                        style: Txt.body.copyWith(color: _picked.isEmpty ? Paper.fg2 : Paper.danger),
                      ),
                    ),
                    const SizedBox(width: 22),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) => Container(
    width: 24,
    height: 24,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: on ? Paper.accent : null,
      border: on ? null : Border.all(color: Paper.sep, width: 1.5),
    ),
    child: on ? Center(child: BtIcon('tick', size: 14, color: Paper.onInverse)) : null,
  );
}

class _BookRow extends StatelessWidget {
  const _BookRow({
    super.key,
    required this.title,
    required this.sub,
    required this.trailing,
    this.coverPath,
    this.coverUrl,
    this.subColor,
    this.progress,
    this.onTap,
  });

  final String title, sub;
  final String? coverPath, coverUrl;
  final Color? subColor;
  final Widget trailing;
  final Widget? progress;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 16, 10),
      child: Row(
        children: [
          SizedBox(
            width: 42,
            height: 62,
            child: BookCover(title: title, path: coverPath, url: coverUrl, radius: 4),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(
                  sub,
                  style: Txt.footnote.copyWith(color: subColor),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (progress != null) ...[const SizedBox(height: 6), progress!],
              ],
            ),
          ),
          const SizedBox(width: 10),
          trailing,
        ],
      ),
    ),
  );
}

class _QueueRowView extends StatelessWidget {
  const _QueueRowView({required this.row, required this.onChanged});

  final QueueRow row;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final failed = r.failedChapter;
    final count = '${r.done} of ${r.total}';
    final sub = failed != null && r.nextChapter == null
        ? 'Couldn’t download Chapter $failed'
        : r.paused
        ? 'Paused · $count'
        : r.retrying
        ? 'Chapter ${r.nextChapter} · Retrying…'
        : 'Chapter ${r.nextChapter ?? failed} · $count';
    final stuck = failed != null && r.nextChapter == null;
    return _BookRow(
      key: Key('downloads-queue-${r.bookId}'),
      title: r.title,
      coverPath: r.coverPath,
      coverUrl: r.coverUrl,
      sub: sub,
      subColor: stuck ? Paper.danger : null,
      progress: stuck ? null : WaveProgress(value: r.total == 0 ? 0 : r.done / r.total, moving: !r.paused),
      trailing: stuck
          ? GestureDetector(
              key: Key('downloads-retry-${r.bookId}'),
              onTap: () async {
                await downloadsRetry(bookId: r.bookId);
                await kickDownloads();
                onChanged();
              },
              child: Text(l10n.retry, style: Txt.body.copyWith(color: Paper.accent)),
            )
          : GestureDetector(
              key: Key('downloads-pause-${r.bookId}'),
              onTap: () async {
                await downloadsPause(bookId: r.bookId, paused: !r.paused);
                if (r.paused) await kickDownloads();
                onChanged();
              },
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: Paper.selected, shape: BoxShape.circle),
                child: Center(child: BtIcon(r.paused ? 'play' : 'pause', size: 16)),
              ),
            ),
    );
  }
}

/// Figma 7.16 progress: a wavy accent line for what's done, a flat track for the rest, a dot at the end.
class WaveProgress extends StatefulWidget {
  const WaveProgress({super.key, required this.value, this.moving = true});

  final double value;
  final bool moving;

  @override
  State<WaveProgress> createState() => _WaveProgressState();
}

class _WaveProgressState extends State<WaveProgress> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(vsync: this, duration: const Duration(seconds: 2));

  // Reduce Motion or E-ink: the wave holds still.
  void _sync() => widget.moving && !MediaQuery.disableAnimationsOf(context)
      ? (_t.isAnimating ? null : _t.repeat())
      : _t.stop();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(WaveProgress old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 10,
    width: double.infinity,
    child: AnimatedBuilder(
      animation: _t,
      builder: (_, _) => CustomPaint(painter: _Wave(widget.value.clamp(0, 1), _t.value)),
    ),
  );
}

class _Wave extends CustomPainter {
  _Wave(this.value, this.phase);

  final double value, phase;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final end = size.width * value;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final wave = Path()..moveTo(0, mid);
    for (var x = 0.0; x <= end; x += 1) {
      wave.lineTo(x, mid + 3 * sin((x / 18 - phase) * 2 * pi));
    }
    canvas.drawPath(wave, paint..color = Paper.accent);
    if (end + 6 < size.width - 4) {
      canvas.drawLine(Offset(end + 6, mid), Offset(size.width - 4, mid), paint..color = Paper.accentTint);
    }
    canvas.drawCircle(Offset(size.width - 2, mid), 2, Paint()..color = Paper.accent);
  }

  @override
  bool shouldRepaint(_Wave old) => old.value != value || old.phase != phase;
}

/// One novel's downloads (Figma 7.19): chapters with sizes; swipe to delete one, or delete them all.
class NovelDownloadsPage extends StatefulWidget {
  const NovelDownloadsPage({super.key, required this.book});

  final DeviceBook book;

  @override
  State<NovelDownloadsPage> createState() => _NovelDownloadsPageState();
}

class _NovelDownloadsPageState extends State<NovelDownloadsPage> {
  List<DownloadedChapter> _chapters = const [];
  var _all = false; // Figma 7.19 shows the newest 5; Show All lists the rest

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await bookDownloads(bookId: widget.book.bookId);
    if (mounted) setState(() => _chapters = c);
  }

  Future<void> _delete(List<DownloadedChapter> chapters) async {
    await deleteChapterDownloads(chapterIds: Int64List.fromList([for (final c in chapters) c.chapterId]));
    libraryChanged.value++;
    await _load();
    if (!mounted) return;
    if (_chapters.isEmpty) Navigator.of(context).pop();
    Toast.show(
      context,
      chapters.length == 1 ? 'Deleted Chapter ${chapters.first.number}' : 'Deleted ${chapters.length} Chapters',
      icon: 'delete',
    );
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _chapters.fold(0, (n, c) => n + c.bytes.toInt());
    return TitlePage(
      key: const Key('novel-downloads-page'),
      children: [
        pageTitle(widget.book.title, '${_chapters.length} chapters · ${sizeOf(bytes)}'),
        Panel(
          indent: 16,
          children: [
            for (final c in _all ? _chapters : _chapters.take(5))
              Swipe(
                id: c.chapterId,
                end: SwipeAction(l10n.delete, 'delete', () => _delete([c]), danger: true),
                child: ColoredBox(
                  color: Paper.panel,
                  child: SizedBox(
                    height: 52,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              c.title.startsWith('Chapter') ? c.title : 'Chapter ${c.number} · ${c.title}',
                              key: Key('novel-download-${c.number}'),
                              style: Txt.body,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(sizeLabel(c.bytes), style: Txt.subhead.copyWith(color: Paper.fg2)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (!_all && _chapters.length > 5) ...[
          pageNote('Showing 5 of ${_chapters.length} · Swipe to delete'),
          const SizedBox(height: 8),
          Panel(
            indent: 16,
            children: [
              OptionRow(
                key: const Key('novel-downloads-all'),
                label: 'Show All ${_chapters.length} Chapters',
                color: Paper.accent,
                onTap: () => setState(() => _all = true),
              ),
            ],
          ),
        ] else
          pageNote(l10n.swipeAChapterToDeleteIt),
        const SizedBox(height: 8),
        Panel(
          indent: 16,
          children: [
            OptionRow(
              key: const Key('novel-downloads-delete-all'),
              label: l10n.deleteAllDownloads,
              color: Paper.danger,
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  animationStyle: einkStyle,
                  barrierColor: Paper.dim,
                  builder: (context) => BtAlert(
                    title: l10n.deleteAllDownloads2,
                    message: '${_chapters.length} chapters of ${widget.book.title} leave this device.',
                    action: l10n.delete,
                    destructive: true,
                    actionKey: const Key('novel-downloads-delete-confirm'),
                    onAction: () => Navigator.of(context).pop(true),
                  ),
                );
                if (ok == true) _delete(_chapters);
              },
            ),
          ],
        ),
      ],
    );
  }
}
