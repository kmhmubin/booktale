import 'package:booktale/spike/reader_spike.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Fling-scrolls ~1 MB of Bengali text and records frame timings.
/// Run with `mise run perf` (profile mode on a real device).
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  testWidgets('Bengali reader scrolls without jank', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ReaderSpike()));
    final list = find.byKey(const Key('reader-list'));
    for (var i = 0; i < 100 && list.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(list, findsOneWidget);

    await binding.traceAction(() async {
      for (var i = 0; i < 6; i++) {
        await tester.fling(list, const Offset(0, -1500), 6000);
        await tester.pumpAndSettle();
      }
      for (var i = 0; i < 3; i++) {
        await tester.fling(list, const Offset(0, 1500), 6000);
        await tester.pumpAndSettle();
      }
    }, reportKey: 'scroll');
  });
}
