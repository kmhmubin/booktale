import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../theme/components.dart';
import '../../theme/paper.dart';

/// Icon for a genre in any source's spelling: the first entry with a word the name contains.
const _icons = [
  ('genre-heart', ['romance', 'shoujo', 'josei', 'yaoi', 'yuri', 'boys love', 'girls love', 'shounen ai']),
  ('genre-hearts', ['harem', 'ecchi', 'smut', 'adult', 'mature']),
  ('genre-planet', ['sci-fi', 'scifi', 'science fiction', 'space', 'cyberpunk']),
  ('genre-cup', ['slice of life', 'cooking', 'food', 'daily life']),
  ('genre-yinyang', ['martial', 'wuxia', 'eastern', 'murim']),
  ('genre-lotus', ['cultivation', 'xianxia', 'xuanhuan']),
  ('genre-rewind', ['regression', 'time', 'loop']),
  ('genre-cycle', ['reincarnation', 'rebirth', 'gender bender']),
  ('genre-portal', ['transmigration', 'isekai', 'portal']),
  ('genre-gamepad', ['system', 'litrpg', 'gamelit', 'game']),
  ('genre-crown', ['villain', 'royal', 'noble', 'kingdom']),
  ('genre-tower', ['tower', 'dungeon']),
  ('genre-mind', ['psychological']),
  ('genre-school', ['school', 'academy']),
  ('genre-temple', ['histor']),
  ('genre-heart-broken', ['tragedy', 'angst']),
  ('genre-trophy', ['sport']),
  ('genre-shield', ['military', 'war', 'superhero', 'super hero']),
  ('genre-crystal', ['supernatural', 'paranormal', 'occult']),
  ('genre-ghost', ['horror', 'ghost', 'zombie']),
  ('genre-bolt', ['thriller', 'suspense', 'shounen', 'seinen', 'super power', 'apocalyp']),
  ('genre-city', ['urban', 'modern', 'contemporary', 'realistic']),
  ('genre-robot', ['mecha', 'robot']),
  ('genre-paw', ['beast', 'animal', 'monster', 'non-human']),
  ('genre-quill', ['satire', 'fan-fic', 'fanfic', 'fan fic', 'poetry', 'short stor', 'original']),
  ('genre-mystery', ['mystery', 'detective', 'crime']),
  ('genre-mask', ['drama']),
  ('genre-laugh', ['comedy', 'humor']),
  ('genre-mountain', ['adventure']),
  ('genre-wand', ['fantasy', 'magic']),
  ('genre-swords', ['action']),
];

String genreIcon(String genre) {
  final g = genre.toLowerCase();
  return _icons.where((e) => e.$2.any(g.contains)).firstOrNull?.$1 ?? 'book-open';
}

/// Browse by Genre (5.5b), as in Kothagolp: two rows of shapes, each with its genre's icon, the name below.
class GenreShapes extends StatelessWidget {
  const GenreShapes({super.key, required this.genres, required this.onTap});

  final List<String> genres;
  final ValueChanged<String> onTap;

  static const _shape = 70.0, _width = 96.0, _gap = 6.0, _between = 16.0;

  @override
  Widget build(BuildContext context) {
    final style = Txt.footnote.copyWith(color: Paper.fg);
    final label = MediaQuery.textScalerOf(context).scale(style.fontSize!) * (style.height ?? 1.3) + 2;
    final row = _shape + _gap + label;
    final tones = [(Paper.accentTint, Paper.accent), (Paper.panel, Paper.accent), (Paper.selected, Paper.fg)];
    return SizedBox(
      height: row * 2 + _between,
      // Cells are wider than their shapes, for long names: the first shape still lines up with the covers above.
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(left: (_shape - _width) / 2, child: _grid(style, label, tones)),
        ],
      ),
    );
  }

  Widget _grid(TextStyle style, double label, List<(Color, Color)> tones) => GridView.builder(
    scrollDirection: Axis.horizontal,
    clipBehavior: Clip.none,
    padding: EdgeInsets.zero,
    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 2,
      mainAxisExtent: _width,
      crossAxisSpacing: _between,
    ),
    itemCount: genres.length,
    itemBuilder: (_, i) {
      final (fill, ink) = tones[i % tones.length];
      return Semantics(
        button: true,
        child: Pressable(
          key: Key('genre-${genres[i]}'),
          onTap: () => onTap(genres[i]),
          child: Column(
            children: [
              CustomPaint(
                painter: GenreShapePainter(i, fill),
                child: SizedBox.square(
                  dimension: _shape,
                  child: Center(child: BtIcon(genreIcon(genres[i]), size: 28, color: ink)),
                ),
              ),
              const SizedBox(height: _gap),
              SizedBox(
                height: label,
                child: Text(
                  genres[i],
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Kothagolp's six Material shapes, in its order: cookie, sun, clover, pill, arch, gem.
class GenreShapePainter extends CustomPainter {
  const GenreShapePainter(this.index, this.color);

  final int index;
  final Color color;

  static Path path(int index, Rect r) {
    final c = r.center, w = r.width;
    return switch (index % 6) {
      0 => _cookie(c, w * 0.465),
      1 => const StarBorder(points: 8, innerRadiusRatio: 0.8, pointRounding: 0.35, valleyRounding: 0.1).getOuterPath(r.deflate(w * 0.03)),
      2 => [
        for (final d in const [Offset(-1, -1), Offset(1, -1), Offset(1, 1), Offset(-1, 1)])
          Path()..addOval(Rect.fromCircle(center: c + d * (w * 0.205), radius: w * 0.275)),
      ].reduce((a, b) => Path.combine(PathOperation.union, a, b)),
      3 => (Path()..addRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(center: Offset.zero, width: w * 1.1, height: w * 0.72),
              Radius.circular(w * 0.36),
            ),
          ))
          .transform((Matrix4.translationValues(c.dx, c.dy, 0)..rotateZ(-pi / 4)).storage),
      4 => Path()
        ..addRRect(
          RRect.fromRectAndCorners(
            r.deflate(w * 0.04),
            topLeft: Radius.circular(w * 0.46),
            topRight: Radius.circular(w * 0.46),
            bottomLeft: Radius.circular(w * 0.18),
            bottomRight: Radius.circular(w * 0.18),
          ),
        ),
      _ => const StarBorder.polygon(sides: 6, pointRounding: 0.35).getOuterPath(r),
    };
  }

  /// A circle whose edge swells nine times.
  static Path _cookie(Offset c, double radius) => Path()
    ..addPolygon([
      for (var i = 0; i < 180; i++) c + Offset.fromDirection(pi * i / 90, radius * (1 + 0.07 * cos(pi * i / 10))),
    ], true);

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(path(index, Offset.zero & size), Paint()..color = color);

  @override
  bool shouldRepaint(GenreShapePainter old) => old.index != index || old.color != color;
}
