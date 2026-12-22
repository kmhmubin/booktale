// Runs an integration test from a prebuilt APK (flutter drive --use-application-binary), so the phone can get an
// arm64-only build when it lacks room for flutter test's all-ABI one.
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
