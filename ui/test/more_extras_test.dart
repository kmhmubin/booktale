import 'package:booktale/features/more/import_kothagolp.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Kothagolp statuses become shelf names', () {
    expect(shelfName('READING'), 'Reading');
    expect(shelfName('ON_HOLD'), 'On Hold');
    expect(shelfName('PlanToRead'), 'Plan To Read');
    expect(shelfName('NONE'), '');
    expect(shelfName(''), '');
  });

  test('highlight colours map to the four marks', () {
    expect(markColour(null), 0);
    expect(markColour('yellow'), 0);
    expect(markColour('#FFEB3B'), 0);
    expect(markColour('#F44336'), 1);
    expect(markColour('#FF4CAF50'), 2);
    expect(markColour('blue'), 3);
  });

  test('backup counts skip deleted novels and unread chapters', () {
    final b = KothagolpBackup.parse('''{
      "version": 2,
      "library": [
        {"url": "u1", "name": "A", "apiName": "RoyalRoad", "readingStatus": "READING", "lastReadChapterIndex": 4},
        {"url": "u2", "name": "B", "apiName": "RoyalRoad", "readingStatus": "COMPLETED", "deletedAt": 5}
      ],
      "bookmarks": [{"novelUrl": "u1", "chapterUrl": "c1", "textSnippet": "a line"}, {"novelUrl": "u1", "chapterUrl": "c2"}],
      "readChapters": [{"chapterUrl": "c1", "novelUrl": "u1", "readAt": 1}, {"chapterUrl": "c2", "novelUrl": "u1", "readAt": 1, "unreadAt": 2}]
    }''');
    expect(b.novels.length, 1);
    expect(b.progressChapters, 5);
    expect(b.notes, 1);
    expect(b.statuses, {'Reading'});
    expect(() => KothagolpBackup.parse('{"x": 1}'), throwsFormatException);
  });
}
