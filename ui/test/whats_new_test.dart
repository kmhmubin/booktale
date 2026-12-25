import 'package:flutter_test/flutter_test.dart';
import 'package:booktale/features/more/whats_new.dart';

void main() {
  test('release notes group under headings', () {
    expect('${parseNotes('Intro\n### New\n- **Stats** page\n* Listen\n## Fixed\n- Sidebar\n### Empty')}', '[(New, [Stats page, Listen]), (Fixed, [Sidebar])]');
    expect('${parseNotes('- one\n- two')}', '[(null, [one, two])]');
  });
  test('version compare', () {
    expect(isNewer('0.2', '0.1'), true);
    expect(isNewer('0.1.1', '0.1'), true);
    expect(isNewer('0.1', '0.1.0'), false);
    expect(isNewer('0.10', '0.9'), true);
  });
}
