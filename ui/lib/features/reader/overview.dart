import 'dart:math';
import '../../l10n/l10n.dart';

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

String _n(int v) => v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// Two fingers moving apart (> 1) or together (< 1): their distance now over when the second one landed.
class Pinch {
  final _at = <int, Offset>{};
  double? _start;

  /// Returns the scale while two fingers are down, else null.
  double? down(PointerEvent e) {
    _at[e.pointer] = e.position;
    if (_at.length == 2) _start = _spread();
    return null;
  }

  double? move(PointerEvent e) {
    if (!_at.containsKey(e.pointer)) return null;
    _at[e.pointer] = e.position;
    final s = _start;
    return _at.length == 2 && s != null && s > 0 ? _spread() / s : null;
  }

  void up(PointerEvent e) {
    _at.remove(e.pointer);
    if (_at.length < 2) _start = null;
  }

  double _spread() {
    final p = _at.values.toList();
    return (p[0] - p[1]).distance;
  }
}

/// Chapter Overview (Figma 3.89–3.91): pinch in on the page for its block of 100 chapters as cards, pinch
/// again for every block. Tap a chapter (or pinch out) to read; returns the chapter index picked.
class ChapterOverview extends StatefulWidget {
  const ChapterOverview({
    super.key,
    required this.chapters,
    required this.current,
    required this.fraction,
    required this.notes,
    required this.bookmarks,
    required this.bg,
  });

  final List<ChapterItem> chapters;
  final Color bg;
  final int current;
  final double fraction;

  /// Chapter indexes with notes / bookmarks (for the glyphs).
  final Set<int> notes, bookmarks;

  static Future<int?> open(
    BuildContext context, {
    required List<ChapterItem> chapters,
    required int current,
    required double fraction,
    required Set<int> notes,
    required Set<int> bookmarks,
    required Color bg,
  }) {
    final palette = Palette.of(context);
    return Navigator.of(context).push<int>(
      PageRouteBuilder<int>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 320),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        // 3.89: the page shrinks into its card as the overview comes in.
        transitionsBuilder: (_, a, _, child) {
          final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
          return FadeTransition(
            opacity: c,
            child: ScaleTransition(scale: Tween(begin: 1.25, end: 1.0).animate(c), child: child),
          );
        },
        pageBuilder: (_, _, _) => PaletteScope(
          palette: palette,
          child: ChapterOverview(
            chapters: chapters,
            current: current,
            fraction: fraction,
            notes: notes,
            bookmarks: bookmarks,
            bg: bg,
          ),
        ),
      ),
    );
  }

  @override
  State<ChapterOverview> createState() => _ChapterOverviewState();
}

class _ChapterOverviewState extends State<ChapterOverview> {
  late int? _block = widget.current ~/ 100; // null: all blocks (3.91)
  final _pinch = Pinch();
  bool _pinched = false; // one step per pinch
  final _previews = <int, Future<List<String>>>{};

  int get _total => widget.chapters.length;

  static bool _isNew(ChapterItem c) =>
      !c.isRead && c.date != null && DateTime.now().millisecondsSinceEpoch ~/ 1000 - c.date! < 3 * 86400;

  void _onPinch(double scale) {
    if (_pinched) return;
    if (scale < 0.75 && _block != null) {
      _pinched = true;
      HapticFeedback.selectionClick();
      setState(() => _block = null); // pinch in: every block
    } else if (scale > 1.35) {
      _pinched = true;
      HapticFeedback.selectionClick();
      if (_block == null) {
        setState(() => _block = widget.current ~/ 100);
      } else {
        Navigator.of(context).pop(); // pinch out: back to the page
      }
    }
  }

  Future<List<String>> _preview(int block) => _previews[block] ??= chapterPreviews(
    chapterIds: Int64List.fromList([
      for (var i = block * 100; i < min(_total, block * 100 + 100); i++) widget.chapters[i].id,
    ]),
  ).catchError((_) => <String>[]);

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final block = _block;
    final read = widget.chapters.where((c) => c.isRead).length;
    final from = (block ?? 0) * 100;
    final to = min(_total, from + 100);
    return Listener(
      onPointerDown: _pinch.down,
      onPointerMove: (e) {
        final s = _pinch.move(e);
        if (s != null) _onPinch(s);
      },
      onPointerUp: (e) {
        _pinch.up(e);
        _pinched = false;
      },
      onPointerCancel: (e) {
        _pinch.up(e);
        _pinched = false;
      },
      child: Scaffold(
        backgroundColor: widget.bg,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  children: [
                    GlassButton(
                      key: const Key('overview-close'),
                      icon: 'close',
                      label: l10n.close,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            block == null ? l10n.allChapters : 'Chapters ${_n(from + 1)}–${_n(to)}',
                            key: const Key('overview-title'),
                            style: Txt.headline.copyWith(color: p.fg),
                          ),
                          Text(
                            block == null
                                ? '${_n(_total)} chapters · ${_n(read)} read'
                                : 'Pinch in for all ${_n(_total)}',
                            style: Txt.caption.copyWith(color: p.fg2),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 44),
                  ],
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: block == null ? _blocks(p) : _cards(p, block),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(16, 10, 16, MediaQuery.paddingOf(context).bottom + 14),
                child: Text(
                  block == null ? l10n.tapABlockToOpenIts : l10n.pinchOutOrTapAChapter,
                  style: Txt.caption.copyWith(color: p.fg2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 3.90: one card per chapter in the block.
  Widget _cards(Palette p, int block) {
    final from = block * 100;
    final count = min(_total, from + 100) - from;
    return FutureBuilder(
      key: ValueKey(block),
      future: _preview(block),
      builder: (context, snap) {
        final previews = snap.data ?? const <String>[];
        return LayoutBuilder(
          builder: (context, box) {
            const extent = 196.0;
            final at = (widget.current - from).clamp(0, count - 1) ~/ 2;
            return GridView.builder(
              controller: ScrollController(initialScrollOffset: max(0, at * (extent + 10) - box.maxHeight / 3)),
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                mainAxisExtent: extent,
              ),
              itemCount: count,
              itemBuilder: (context, k) {
                final i = from + k;
                return _ChapterCard(
                  chapter: widget.chapters[i],
                  number: i + 1,
                  preview: k < previews.length ? previews[k] : '',
                  current: i == widget.current,
                  percent: (widget.fraction * 100).round(),
                  isNew: _isNew(widget.chapters[i]),
                  note: widget.notes.contains(i),
                  bookmark: widget.bookmarks.contains(i) || widget.chapters[i].bookmarked,
                  onTap: () => Navigator.of(context).pop(i),
                );
              },
            );
          },
        );
      },
    );
  }

  /// 3.91: blocks of 100.
  Widget _blocks(Palette p) {
    final n = (_total + 99) ~/ 100;
    return ListView(
      key: const ValueKey('blocks'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      children: [
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 112,
          ),
          itemCount: n,
          itemBuilder: (context, b) {
            final from = b * 100, to = min(_total, from + 100);
            final list = widget.chapters.sublist(from, to);
            final read = list.where((c) => c.isRead).length;
            final fresh = list.where(_isNew).length;
            final here = widget.current >= from && widget.current < to;
            final status = read == list.length
                ? l10n.allRead
                : read > 0
                ? '$read of ${list.length} read'
                : list.length < 100
                ? '${list.length} chapters'
                : l10n.unread;
            final glyphs = [
              if (list.any((c) => c.bookmarked) || widget.bookmarks.any((i) => i >= from && i < to)) 'bookmark',
              if (widget.notes.any((i) => i >= from && i < to)) 'note',
              if (list.any((c) => !c.downloaded)) 'cloud-download',
            ];
            return Semantics(
              button: true,
              label: 'Chapters ${from + 1} to $to, $status',
              child: GestureDetector(
                key: Key('overview-block-$b'),
                onTap: () => setState(() => _block = b),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                  decoration: BoxDecoration(
                    color: p.raised,
                    borderRadius: BorderRadius.circular(14),
                    border: here ? Border.all(color: p.accent, width: 1.5) : null,
                    boxShadow: const [BoxShadow(color: Color(0x0F4F3D1F), offset: Offset(0, 2), blurRadius: 8)],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${_n(from + 1)}–${_n(to)}',
                          style: Txt.novelTitleS.copyWith(fontSize: 17, color: read == list.length ? p.fg2 : p.fg),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        here ? '$read of ${list.length} read' : status,
                        style: Txt.caption.copyWith(color: here ? p.accent : p.fg2),
                      ),
                      const Spacer(),
                      Row(
                        children: [
                          for (final g in glyphs) ...[
                            BtIcon(g, size: 13, color: g == 'cloud-download' ? p.fg2 : p.accent),
                            const SizedBox(width: 4),
                          ],
                          if (here) ...[
                            Text(l10n.youreHere, style: Txt.caption.copyWith(fontSize: 10, color: p.accent)),
                          ] else if (fresh > 0)
                            _Badge('$fresh NEW'),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (icon, label) in [('bookmark', l10n.bookmark), ('note', l10n.notes), ('cloud-download', l10n.notDownloaded)]) ...[
              BtIcon(icon, size: 13, color: icon == 'cloud-download' ? p.fg2 : p.accent),
              const SizedBox(width: 4),
              Text(label, style: Txt.caption.copyWith(color: p.fg2)),
              const SizedBox(width: 14),
            ],
          ],
        ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(8)),
      child: Text(label, style: Txt.caption.copyWith(fontSize: 10, color: p.onAccent, fontWeight: FontWeight.w600)),
    );
  }
}

/// One chapter in the overview (3.90).
class _ChapterCard extends StatelessWidget {
  const _ChapterCard({
    required this.chapter,
    required this.number,
    required this.preview,
    required this.current,
    required this.percent,
    required this.isNew,
    required this.note,
    required this.bookmark,
    required this.onTap,
  });

  final ChapterItem chapter;
  final int number, percent;
  final String preview;
  final bool current, isNew, note, bookmark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final status = current
        ? Text('Reading · $percent%', style: Txt.caption.copyWith(color: p.accent))
        : isNew
        ? const _Badge('NEW')
        : !chapter.downloaded
        ? BtIcon('cloud-download', size: 14, color: p.fg2)
        : chapter.isRead
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BtIcon('tick', size: 12, color: p.fg2),
              const SizedBox(width: 3),
              Text(l10n.read, style: Txt.caption.copyWith(color: p.fg2)),
            ],
          )
        : const SizedBox.shrink();
    return Semantics(
      button: true,
      label: 'Chapter $number, ${chapter.title}',
      child: GestureDetector(
        key: Key('overview-chapter-${number - 1}'),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: p.raised,
            borderRadius: BorderRadius.circular(16),
            border: current ? Border.all(color: p.accent, width: 1.5) : null,
            boxShadow: const [BoxShadow(color: Color(0x0F4F3D1F), offset: Offset(0, 2), blurRadius: 8)],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('Ch $number', style: Txt.caption.copyWith(color: current ? p.accent : p.fg2)),
                  const Spacer(),
                  if (note) ...[BtIcon('note', size: 13, color: p.accent), const SizedBox(width: 4)],
                  if (bookmark) ...[BtIcon('bookmark', size: 13, color: p.accent), const SizedBox(width: 4)],
                  status,
                ],
              ),
              const SizedBox(height: 4),
              Text(
                chapter.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Txt.novelTitleS.copyWith(fontSize: 16, height: 1.25, color: chapter.isRead && !current ? p.fg2 : p.fg),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: ShaderMask(
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFF000000), Color(0x00000000)],
                    stops: [0.6, 1],
                  ).createShader(r),
                  blendMode: BlendMode.dstIn,
                  child: Text(
                    preview.isEmpty && !chapter.downloaded ? l10n.notDownloadedYetOpensFromThe : preview,
                    overflow: TextOverflow.clip,
                    style: Txt.reading.copyWith(fontSize: 12, height: 1.45, color: p.fg2),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Figma 3.88 coach: "Pinch to see every chapter". Lets touches through; any touch dismisses it.
class PinchCoach extends StatelessWidget {
  const PinchCoach({super.key, required this.total});

  final int total;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return IgnorePointer(
      child: ColoredBox(
        color: p.dim,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, MediaQuery.paddingOf(context).bottom + 40),
            child: Container(
              key: const Key('pinch-coach'),
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
              decoration: BoxDecoration(
                color: p.raised,
                borderRadius: BorderRadius.circular(28),
                boxShadow: Paper.glassShadow,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 90,
                    height: 44,
                    child: CustomPaint(painter: _Fingers(p.accent)),
                  ),
                  const SizedBox(height: 14),
                  Text(l10n.pinchToSeeEveryChapter, style: Txt.headline.copyWith(color: p.fg)),
                  const SizedBox(height: 6),
                  Text(
                    'Pinch in on the page for a chapter overview, pinch again for all ${_n(total)}. Pinch out or tap '
                    'a chapter to read.',
                    textAlign: TextAlign.center,
                    style: Txt.footnote.copyWith(color: p.fg2),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(20)),
                    alignment: Alignment.center,
                    child: Text(l10n.gotIt, style: Txt.subhead.copyWith(color: p.onAccent)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Two fingertips with arrows pointing in.
class _Fingers extends CustomPainter {
  _Fingers(this.accent);

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = accent.withValues(alpha: 0.18);
    final line = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final a = Offset(14, size.height - 12), b = Offset(size.width - 14, 12);
    for (final c in [a, b]) {
      canvas.drawCircle(c, 10, fill);
      canvas.drawCircle(c, 10, line);
    }
    final m = Offset(size.width / 2, size.height / 2);
    for (final (from, dir) in [(a, 1.0), (b, -1.0)]) {
      final start = from + Offset(16 * dir, -8 * dir);
      final end = m + Offset(-6 * dir, 3 * dir);
      canvas.drawLine(start, end, line);
      canvas.drawLine(end, end + Offset(-6 * dir, 0), line);
      canvas.drawLine(end, end + Offset(-2 * dir, 5 * dir), line);
    }
  }

  @override
  bool shouldRepaint(_Fingers old) => old.accent != accent;
}
