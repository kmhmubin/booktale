import 'package:flutter_test/flutter_test.dart';
import 'package:booktale/theme/paper.dart';

void main() {
  test('springs settle at the end, bounce overshoots a little', () {
    for (final s in [const Spring(), Motion.pop]) {
      expect(s.transform(0), 0);
      expect(s.transform(1), 1);
      expect((s.transformInternal(0.999) - 1).abs(), lessThan(0.01)); // no jump in the last frame
    }
    final peak = [for (var i = 0; i <= 100; i++) Motion.pop.transform(i / 100)].reduce((a, b) => a > b ? a : b);
    expect(peak, inInclusiveRange(1.005, 1.05));
    final smooth = [for (var i = 0; i <= 100; i++) const Spring().transform(i / 100)];
    expect(smooth.every((v) => v <= 1), isTrue);
    expect(smooth[30], greaterThan(0.6)); // mostly there by a third, like an ease-out
  });
}
