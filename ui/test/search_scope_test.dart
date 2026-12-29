import 'package:booktale/features/search/search_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('where Search looks is kept, and forgets sources that are gone', () {
    const all = ['a', 'b', 'c'];
    for (final scope in <Set<String>?>[null, {}, {'a'}, {'a', 'c'}]) {
      expect(scopeOf(scopeText(scope), all), scope);
    }
    expect(scopeOf(null, all), null);
    expect(scopeOf('a,gone', all), {'a'});
    expect(scopeOf('gone', all), null); // nothing left of the choice: everywhere, not the library alone
    expect(scopeOf('a,b,c', all), null);
    expect(scopeOf('library', []), isEmpty);
  });
}
