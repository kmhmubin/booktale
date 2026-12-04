import 'package:booktale/main.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  testWidgets('Flutter reaches the Rust core and the JS sandbox', (tester) async {
    await tester.pumpWidget(const BooktaleApp());
    expect(find.textContaining('Hello, Booktale! Booktale core v0.1.0'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('Hello from the JS sandbox: 6 x 7 = 42'), findsOneWidget);
  });
}
