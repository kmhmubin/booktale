import 'package:booktale/features/reader/reader_page.dart' show withRead;
import 'package:booktale/src/rust/api/library.dart' show ChapterItem;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a finished chapter turns read and nothing else changes', () {
    ChapterItem ch(int id, {bool read = false}) => ChapterItem(
      id: id,
      index: id - 1,
      title: 'Chapter $id',
      isRead: read,
      downloaded: true,
      words: 900,
      bookmarked: true,
      date: 5,
      url: 'u$id',
    );
    expect(withRead([ch(1, read: true), ch(2), ch(3)], 2), [ch(1, read: true), ch(2, read: true), ch(3)]);
  });
}
