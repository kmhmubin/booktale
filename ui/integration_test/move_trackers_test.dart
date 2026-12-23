import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/browse/move_options.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/api/trackers.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Move to New Source keeps the novel's tracker links (Komikku's Track flag): single move (2.14) and the
/// library-wide Move with Move Options (1.45b › Bring along › Tracking). Links are faked in a throwaway
/// library, so no sign-in is needed and nothing is sent.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-move-trackers')).path);
  });

  Future<int> book(String name) async {
    final body = [for (var i = 1; i <= 3; i++) 'Chapter $i\n\n$name, chapter $i.\n'].join('\n');
    return (await importBook(fileName: '$name.txt', bytes: utf8.encode(body))).toInt();
  }

  Future<void> link(int b, String service, String remote, double chapter) => trackerRestore(
    bookId: b,
    remoteId: remote,
    entry: TrackerEntry(
      service: service,
      remoteId: remote,
      title: 'Novel',
      url: '',
      status: 'reading',
      chapter: chapter,
      total: 10,
      score: 0,
      started: '2026-12-01',
      finished: '',
      private: false,
      pending: false,
      problem: '',
    ),
  );

  Future<List<(String, String, double)>> links(int b) async => [
    for (final e in await bookTrackers(bookId: b)) (e.service, await trackerRemoteId(bookId: b, service: e.service), e.chapter),
  ];

  testWidgets('Moving a novel brings its tracker links', (tester) async {
    final a = await book('Old source');
    final b = await book('New source');
    final c = await book('Newer source');
    await link(a, 'anilist', '1', 2);
    await link(a, 'novelupdates', 'nu-1', 2);
    await link(b, 'anilist', '99', 0); // the new copy was linked to something else before

    // Single move (2.14): the old links replace the new copy's own, none stay behind.
    await moveNovel(from: a, to: b);
    expect(await links(b), [('anilist', '1', 2.0), ('novelupdates', 'nu-1', 2.0)]);
    expect(await links(a), isEmpty, reason: 'no orphan on the old copy');

    // Library-wide Move with the saved Move Options (Tracking on by default).
    final opt = MoveOptions.load();
    expect(opt.tracking, isTrue);
    await moveNovelWith(from: b, to: c, choices: opt.choices);
    expect(await links(c), [('anilist', '1', 2.0), ('novelupdates', 'nu-1', 2.0)]);
    expect(await links(b), isEmpty);
    // ignore: avoid_print
    print('MOVE TRACKERS OK');
  });
}
