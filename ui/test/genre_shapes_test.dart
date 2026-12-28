import 'dart:io';

import 'package:booktale/features/browse/genre_shapes.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every genre name gets an icon that exists', () {
    const want = {
      'Shounen Ai': 'genre-heart',
      'Shounen': 'genre-bolt',
      'Sci-fi': 'genre-planet',
      'Martial Arts': 'genre-yinyang',
      'Action': 'genre-swords',
      'Slice of Life': 'genre-cup',
      'Something New': 'book-open',
    };
    want.forEach((g, i) => expect(genreIcon(g), i, reason: g));
    final src = File('lib/features/browse/genre_shapes.dart').readAsStringSync();
    for (final m in RegExp("'(genre-[a-z-]+)', \\[").allMatches(src)) {
      expect(File('assets/icons/${m[1]}.svg').existsSync(), isTrue, reason: m[1]);
    }
  });

  test('shapes stay inside their box', () {
    const box = Rect.fromLTWH(0, 0, 70, 70);
    for (var i = 0; i < 6; i++) {
      for (final m in GenreShapePainter.path(i, box).computeMetrics()) {
        for (var d = 0.0; d < m.length; d += 1) {
          final at = m.getTangentForOffset(d)!.position;
          expect(box.inflate(0.5).contains(at), isTrue, reason: '$i: $at');
        }
      }
    }
  });
}
