import 'package:flutter_test/flutter_test.dart';
import 'package:booktale/features/library/bookshelf.dart';
import 'package:booktale/features/reader/reader_page.dart' show chapterLabel;
import 'package:booktale/src/rust/api/library.dart';

BookItem _book({int? at, int unread = 5}) => BookItem(
  id: 1,
  title: 'T',
  totalChapters: 10,
  currentChapterIndex: at,
  addedAt: 0,
  latestChapterAt: 0,
  unread: unread,
  downloaded: true,
  pdf: false,
  pdfAsText: false,
);

void main() {
  test('a book file says how much is read, not a part number', () {
    expect(readShare(_book(at: 3)), '30% read');
    expect(readShare(_book(at: 0)), '1% read');
    expect(readShare(_book(at: 9, unread: 0)), 'All read');
  });

  test('a chapter goes by its book’s own name, not its place in the list', () {
    expect(chapterLabel(3, 'Chapter 1'), 'Chapter 1');
    expect(chapterLabel(3, 'Ch. 12: The Storm'), 'Chapter 12');
    expect(chapterLabel(2, 'Prologue'), 'Prologue');
    expect(chapterLabel(4, ' '), 'Chapter 5');
  });
}
