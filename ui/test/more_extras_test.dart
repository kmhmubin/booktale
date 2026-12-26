import 'dart:convert';

import 'package:booktale/features/more/import_backup.dart';
import 'package:booktale/src/rust/api/backup.dart' show LnreaderBackup;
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
    final b = AppBackup.parse('''{
      "version": 2,
      "library": [
        {"url": "u1", "name": "A", "apiName": "SiteOne", "readingStatus": "READING", "lastReadChapterIndex": 4},
        {"url": "u2", "name": "B", "apiName": "SiteOne", "readingStatus": "COMPLETED", "deletedAt": 5}
      ],
      "bookmarks": [{"novelUrl": "u1", "chapterUrl": "c1", "textSnippet": "a line"}, {"novelUrl": "u1", "chapterUrl": "c2"}],
      "readChapters": [{"chapterUrl": "c1", "novelUrl": "u1", "readAt": 1}, {"chapterUrl": "c2", "novelUrl": "u1", "readAt": 1, "unreadAt": 2}]
    }''');
    expect(b.novels.length, 1);
    expect(b.progressChapters, 5);
    expect(b.notes, 1);
    expect(b.statuses, {'Reading'});
    expect(() => AppBackup.parse('{"x": 1}'), throwsFormatException);
  });

  test('Novery backups read like Kothagolp ones, told apart by file name', () {
    const novery =
        '{"version": 1, "library": [{"url": "https://site-two.example/b/x", "name": "X", "apiName": "SiteTwo"}]}';
    expect(AppBackup.parse(novery, name: 'novery_backup_2026-12-19_1200.novery').app, 'Novery');
    expect(AppBackup.parse(novery, name: 'kothagolp_backup_2026-12-19_1200.kothagolp').app, 'Kothagolp');
  });

  test('QuickNovel: bookmarks and downloads, reading lists and read chapters', () {
    String v(Object o) => jsonEncode(o); // QuickNovel stores each value as JSON text
    final b = AppBackup.parse(
      jsonEncode({
        'datastore': {
          '_String': {
            'result_bookmarked/7': v({
              'source': 'https://www.site-one.example/fiction/1',
              'name': 'A',
              'apiName': 'Site One',
              'id': 7,
            }),
            'result_bookmarked_state/7': '5',
            'downloads_data/9': v({'source': 'https://old.example/b/b', 'name': 'B', 'apiName': 'SiteTwo'}),
            'reader_epub_position/A': '3',
            'reader_epub_position_read/A/0': '100',
            'reader_epub_position_read/A/2': '200',
            'reader_epub_text_size': '14',
          },
        },
        'settings': {'_Bool': {}},
      }),
    );
    expect(b.app, 'QuickNovel');
    final a = b.novels.firstWhere((n) => n['name'] == 'A');
    expect(
      [a['readingStatus'], a['lastReadChapterIndex'], a['readIndexes']],
      [
        'READING',
        3,
        [0, 2],
      ],
    );
    final other = b.novels.firstWhere((n) => n['name'] == 'B');
    expect([other['readingStatus'], other['lastReadChapterIndex']], [null, -1]);
    expect(b.statuses, {'Reading'});
  });

  test('LNReader: library novels with categories, read and bookmarked chapters', () {
    final b = AppBackup.lnreader(
      LnreaderBackup(
        categories: jsonEncode([
          {
            'id': 1,
            'name': 'Default',
            'novelIds': [10, 11],
          },
          {
            'id': 2,
            'name': 'Favourites',
            'novelIds': [10],
          },
        ]),
        novels: [
          jsonEncode({
            'id': 10,
            'path': 'fiction/123',
            'pluginId': 'siteone',
            'name': 'A',
            'inLibrary': true,
            'chapters': [
              {'path': 'c0', 'unread': false, 'readTime': '2026-01-01 10:00:00', 'bookmark': false},
              {'path': 'c1', 'unread': false, 'readTime': '2026-01-03 10:00:00', 'bookmark': true},
              {'path': 'c2', 'unread': true, 'readTime': null, 'bookmark': false},
            ],
          }),
          jsonEncode({
            'id': 11,
            'path': 'novel/b',
            'pluginId': sourceAliases.keys.first,
            'name': 'B',
            'inLibrary': true,
            'chapters': [],
          }),
          jsonEncode({'id': 12, 'path': 'x', 'pluginId': 'local', 'name': 'L', 'isLocal': true}),
          'not json',
        ],
      ),
    );
    expect(b.novels.map((n) => n['name']), ['A', 'B']);
    final a = b.novels.first;
    expect(
      [a['url'], a['readingStatus'], a['lastReadChapterIndex'], a['readIndexes']],
      [
        'fiction/123',
        'Favourites',
        1,
        [0, 1],
      ],
    );
    expect(b.bookmarks, [
      {'novelUrl': 'fiction/123', 'chapterIndex': 1},
    ]);
    expect(sourceKey(b.novels.last['apiName'] as String), sourceAliases.values.first);
  });

  test('a novel on a moved site lands on our copy of it', () {
    expect(onSite('https://old.example/b/slug', 'https://new.example'), 'https://new.example/b/slug');
    expect(onSite('fiction/123', 'https://www.site-one.example/'), 'https://www.site-one.example/fiction/123');
    expect(onSite('/novel/x?p=1', 'https://site.example'), 'https://site.example/novel/x?p=1');
  });
}
