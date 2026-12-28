import 'package:booktale/theme/components.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('a toast stays as long as its message needs', () {
    int ms(String t, {bool problem = false, bool button = false}) =>
        Toast.stay(t, problem: problem, button: button).inMilliseconds;
    expect(ms('Copied'), 2500);
    expect(ms('Cookies cleared for Royal Road'), 3300);
    expect(ms('a' * 200), 5000);
    expect(ms('Offline', problem: true), 5000);
    expect(ms('Removed', button: true), 6000);
    expect(ms('a' * 200, problem: true, button: true), 8000);
  });

  testWidgets('it leaves on time, or later when Android asks for longer', (t) async {
    int? longer;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('booktale/screen'),
      (c) async => longer,
    );
    late BuildContext context;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    Future<void> shows(int ms) async {
      Toast.show(context, 'Copied');
      await t.pump();
      await t.pump(Duration(milliseconds: ms - 100));
      expect(find.text('Copied'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 200));
      await t.pumpAndSettle();
      expect(find.text('Copied'), findsNothing);
    }

    await shows(2500);
    longer = 10000;
    await shows(10000);
  });
}
