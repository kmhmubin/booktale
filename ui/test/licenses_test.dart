import 'package:booktale/features/more/settings_extras.dart' show bundledLicenses;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the bundled licences parse, with a name and text each', () async {
    final all = await bundledLicenses(rootBundle).toList();
    final names = {for (final e in all) ...e.packages};
    expect(names, containsAll(['Booktale', 'Mihon', 'Inter', 'Newsreader', 'Noto Serif', 'reqwest', 'rquickjs']));
    for (final e in all) {
      expect(e.packages, isNotEmpty);
      expect(e.paragraphs, isNotEmpty, reason: e.packages.join(', '));
    }
  });
}
