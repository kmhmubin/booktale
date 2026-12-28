import 'dart:io';
import 'dart:ui' as ui;

import 'package:booktale/theme/golpo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Every pose draws something of its own. `SHEET=<file.png> flutter test test/golpo_test.dart` also writes a sheet of
/// them, to look at after changing the drawing.
void main() {
  testWidgets('poses', (tester) async {
    Future<ui.Image> draw(double w, double h, void Function(Canvas) paint) {
      final r = ui.PictureRecorder();
      paint(Canvas(r));
      return r.endRecording().toImage(w.toInt(), h.toInt());
    }

    void pose(Canvas c, String name, double at) => GolpoPainter(
      name,
      AlwaysStoppedAnimation(at),
      const AlwaysStoppedAnimation(1),
      circle: const Color(0x1F9C4128),
    ).paint(c, const Size.square(200));

    await tester.runAsync(() async {
      final seen = <int>{};
      for (final p in Golpo.poses) {
        final bytes = await (await draw(200, 200, (c) => pose(c, p, GolpoPainter.stillAt))).toByteData();
        seen.add(Object.hashAll(bytes!.buffer.asUint8List()));
      }
      expect(seen.length, Golpo.poses.length);

      final sheet = Platform.environment['SHEET'];
      if (sheet == null) return;
      final n = Golpo.poses.length;
      final image = await draw(200.0 * 7, 860, (c) {
        c.drawRect(const Rect.fromLTWH(0, 0, 1400, 430), Paint()..color = const Color(0xFFF6F1E7));
        c.drawRect(const Rect.fromLTWH(0, 430, 1400, 430), Paint()..color = const Color(0xFF1C1A18));
        for (var i = 0; i < 2 * n; i++) {
          c.save();
          c.translate((i % n % 7) * 200, 7 + (i ~/ n) * 430 + (i % n ~/ 7) * 212);
          pose(c, Golpo.poses[i % n], i < n ? 0.9 : 0.2);
          c.restore();
        }
      });
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(sheet).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
