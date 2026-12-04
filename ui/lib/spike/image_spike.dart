import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

/// Phase 0.5 spike: cover grids and illustrated chapters under scroll, with load-latency metrics.
// ponytail: throwaway; real covers come from the Rust image lane (disk cache, resized) in Phase 1/3.
class ImageMetrics {
  static final latenciesMs = <int>[];
  static final _cells = <_CoverCellState>{};

  static void reset() => latenciesMs.clear();

  /// Cells inside the viewport whose image has not appeared yet.
  static int visibleBlanks(double viewportTop, double viewportBottom) => _cells.where((c) {
        if (c._loaded || !c.mounted) return false;
        final box = c.context.findRenderObject() as RenderBox?;
        if (box == null || !box.attached) return false;
        final top = box.localToGlobal(Offset.zero).dy;
        return top + box.size.height > viewportTop && top < viewportBottom;
      }).length;
}

/// Grid of 2:3 covers. Layout space is reserved up front, so loading never shifts the grid.
class CoverGrid extends StatelessWidget {
  const CoverGrid({
    super.key,
    required this.itemCount,
    required this.image,
    this.cacheExtent,
    this.glassBar = false,
  });

  final int itemCount;
  final ImageProvider Function(int index) image;
  /// Build (and start loading) tiles this far beyond the viewport.
  final ScrollCacheExtent? cacheExtent;

  /// Frosted app bar over the scrolling covers (Liquid Glass style).
  final bool glassBar;

  @override
  Widget build(BuildContext context) {
    final grid = GridView.builder(
      key: const Key('cover-grid'),
      scrollCacheExtent: cacheExtent,
      padding: EdgeInsets.fromLTRB(16, glassBar ? 110 : 16, 16, 16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 16,
        crossAxisSpacing: 12,
        childAspectRatio: 2 / 3.6, // cover 2:3 + title line
      ),
      itemCount: itemCount,
      itemBuilder: (context, i) => _CoverCell(image: image(i), title: 'Novel ${i + 1}'),
    );
    if (!glassBar) return Scaffold(body: SafeArea(child: grid));
    return Scaffold(
      body: Stack(
        children: [
          grid,
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 100,
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  color: const Color(0x66FFFFFF),
                  alignment: Alignment.bottomLeft,
                  padding: const EdgeInsets.all(16),
                  child: const Text('Library', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverCell extends StatefulWidget {
  const _CoverCell({required this.image, required this.title});

  final ImageProvider image;
  final String title;

  @override
  State<_CoverCell> createState() => _CoverCellState();
}

class _CoverCellState extends State<_CoverCell> {
  final _sw = Stopwatch()..start();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    ImageMetrics._cells.add(this);
  }

  @override
  void dispose() {
    ImageMetrics._cells.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 2 / 3,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image(
                  image: widget.image,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  frameBuilder: (context, child, frame, sync) {
                    if (frame != null && !_loaded) {
                      _loaded = true;
                      ImageMetrics.latenciesMs.add(_sw.elapsedMilliseconds);
                    }
                    return frame == null ? const ColoredBox(color: Color(0xFFE8E2D6)) : child;
                  },
                  errorBuilder: (context, error, stack) => const ColoredBox(color: Color(0xFFD6C9C9)),
                ),
                // Cover-with-text: title band over the image.
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 28,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x00000000), Color(0x99000000)],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
      ],
    );
  }
}

/// Chapter text with a full-width illustration every [every] paragraphs.
class IllustratedReader extends StatelessWidget {
  const IllustratedReader({
    super.key,
    required this.paragraphs,
    required this.illustration,
    required this.aspectRatio,
    this.every = 5,
  });

  final List<String> paragraphs;
  final ImageProvider Function(int index) illustration;

  /// Known width/height of the illustrations (from metadata), so space is reserved before loading.
  final double aspectRatio;
  final int every;

  @override
  Widget build(BuildContext context) {
    final count = paragraphs.length + paragraphs.length ~/ every;
    return Scaffold(
      body: SafeArea(
        child: ListView.builder(
          key: const Key('reader-list'),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          itemCount: count,
          itemBuilder: (context, i) {
            if (i % (every + 1) == every) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: AspectRatio(
                  aspectRatio: aspectRatio,
                  child: _CoverCellImage(image: illustration(i ~/ (every + 1))),
                ),
              );
            }
            final p = paragraphs[i - i ~/ (every + 1)];
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text(p, style: const TextStyle(fontSize: 19, height: 1.6)),
            );
          },
        ),
      ),
    );
  }
}

/// Image with the same latency tracking as covers.
class _CoverCellImage extends _CoverCell {
  const _CoverCellImage({required super.image}) : super(title: '');

  @override
  State<_CoverCell> createState() => _IllustrationState();
}

class _IllustrationState extends _CoverCellState {
  @override
  Widget build(BuildContext context) => Image(
        image: widget.image,
        fit: BoxFit.cover,
        frameBuilder: (context, child, frame, sync) {
          if (frame != null && !_loaded) {
            _loaded = true;
            ImageMetrics.latenciesMs.add(_sw.elapsedMilliseconds);
          }
          return frame == null ? const ColoredBox(color: Color(0xFFE8E2D6)) : child;
        },
      );
}
