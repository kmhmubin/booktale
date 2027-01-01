import 'package:booktale/features/reader/session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('time left goes by the reader\'s own pace once there is enough to go on', () {
    final s = ReadingSession();
    expect((s.pace, s.time), (230, '<\u00a01 min'));
    for (var i = 0; i < 120; i++) {
      s.tick(active: true, passed: 5);
    }
    expect((s.words, s.wpm, s.pace, s.time), (600, 300, 300, '2 min'));
    for (var i = 0; i < 600; i++) {
      s.tick(active: true); // left open: hardly reading
    }
    expect((s.wpm, s.pace), (50, 100));
  });
}
