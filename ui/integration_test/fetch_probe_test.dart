import 'package:booktale/src/rust/api/net.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Challenge ladder step 1 from the phone: plain Rust fetch (rustls + bundled roots on Android).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  testWidgets('plain fetch from the device', (t) async {
    for (final url in [
      'https://example.com/',
      'https://www.scribblehub.com/',
      'https://www.wuxiabox.com/',
      'https://www.royalroad.com/',
    ]) {
      final r = await t.runAsync(() => fetchProbe(url: url, cookie: null, userAgent: null));
      // ignore: avoid_print
      print('PROBE $url -> $r');
      if (url.contains('example.com')) expect(r, startsWith('OK 200'));
    }
  });
}
