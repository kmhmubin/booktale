// A menu taller than the room beside its button (a phone on its side) scrolls instead of clipping.
import 'package:booktale/theme/components.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final top in [140.0, 300.0]) {
    testWidgets('every row can be reached, button at $top', (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext page;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        page = c;
        return const SizedBox();
      })));
      final picked = showPopover<int>(
        page,
        anchor: Rect.fromLTWH(600, top, 100, 40),
        items: (c) => [for (var i = 0; i < 8; i++) MenuRow(label: 'Row $i', onTap: () => Navigator.of(c).pop(i))],
      );
      await tester.pumpAndSettle();
      for (final row in ['Row 0', 'Row 7']) {
        await tester.ensureVisible(find.text(row));
        await tester.pumpAndSettle();
        final r = tester.getRect(find.text(row));
        expect(r.top >= 0 && r.bottom <= 360, isTrue, reason: '$row at $r');
      }
      await tester.tap(find.text('Row 7'));
      await tester.pumpAndSettle();
      expect(await picked, 7);
    });
  }
}
