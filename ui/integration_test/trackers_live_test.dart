import 'dart:convert';

import 'package:booktale/features/trackers/trackers.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/trackers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'live_trackers.dart';

/// Live round trip on every offered tracker, with the sign-ins already on the phone: account, search, link,
/// update (chapter, status, score), read back, two-way sync, a chapter read in the reader (queued, held through
/// the Undo window, then sent), remove. Titles already on the reader's list are skipped, and whatever the test
/// adds is taken off again, so the lists end as they started. The novels live in a throwaway library.
///
/// Run without wiping the app (flutter test uninstalls it):
///   flutter build apk --debug --target-platform android-arm64 -t integration_test/trackers_live_test.dart
///   adb install -r build/app/outputs/flutter-apk/app-debug.apk && adb shell am start -n app.booktale/.MainActivity
///   adb logcat -s flutter   # `LIVE <service> ok` lines, then the test summary
/// then reinstall the normal debug build.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  var auths = <String, TrackerAuth>{};
  final text = [for (var i = 1; i <= 12; i++) 'Chapter $i\n\nText of chapter $i.\n'].join('\n');

  testWidgets('read the sign-ins', (tester) => tester.runAsync(() async => auths = await openWithSignIns()));

  test('NoviList stays paused', () {
    expect(trackers.map((t) => t.id), isNot(contains('novilist')));
  });

  for (final t in allTrackers.where((t) => !t.paused)) {
    testWidgets('${t.name} live round trip', (tester) => tester.runAsync(() async {
      final auth = auths[t.id];
      expect(auth, isNotNull, reason: '${t.name} is not signed in on this device');
      auth!;
      // A fresh novel per service, nothing read yet (its own text: identical files import as one book).
      final body = text.replaceAll('Text of', '${t.id} test, text of');
      final book = (await importBook(fileName: 'Live Test ${t.id}.txt', bytes: utf8.encode(body))).toInt();
      final me = await trackerMe(service: t.id, auth: auth);
      expect(me.name, isNotEmpty);
      final pick = await freeHit(t.id, auth, book);

      var added = false;
      try {
        final linked = await slow(() => trackerLink(
          bookId: book,
          service: t.id,
          auth: auth,
          remoteId: pick.remoteId,
          title: pick.title,
          private: false,
          today: today,
        ));
        added = true;
        expect(linked.problem, isEmpty);

        final sent = await slow(() => trackerUpdate(
          bookId: book,
          changed: TrackerEntry(
            service: t.id,
            remoteId: pick.remoteId,
            title: linked.title,
            url: linked.url,
            status: 'reading',
            chapter: 5,
            total: linked.total,
            score: 70,
            started: today,
            finished: '',
            private: false,
            pending: false,
            problem: '',
          ),
          auth: auth,
        ));
        expect(sent.problem, isEmpty, reason: 'update was refused');
        expect(sent.pending, isFalse);

        final back = await pullUntil(t.id, auth, book, (e) => e?.chapter == 5);
        expect(back, isNotNull, reason: 'entry not on the list after adding it');
        expect(back!.status, 'reading');
        expect(back.chapter, 5);
        if (me.scale != 'none') expect(back.score, closeTo(70, 10));

        // Two-way: the list is ahead (5), nothing is read here, so chapters 1–5 get marked read.
        var sync = await slow(() => trackerSync(bookId: book, auths: [(t.id, auth)], pull: true));
        for (var i = 0; i < 2 && sync.readTo == 0; i++) {
          // Sync skips a service that said "slow down" (it tries again next time): do that here.
          log('${t.id}: sync got nothing (busy?), trying again in 62 s');
          await Future<void>.delayed(const Duration(seconds: 62));
          sync = await trackerSync(bookId: book, auths: [(t.id, auth)], pull: true);
        }
        expect(sync.signin, isEmpty);
        expect(sync.readTo, 5);
        expect(await trackerLocalChapter(bookId: book), 5);

        // Reading chapter 6 in the reader (3.57): queued, held through the Undo window, then sent.
        expect(await trackerChapterRead(bookId: book, chapter: 6, today: today), [t.id]);
        expect(await trackersDue(), isNot(contains(t.id)), reason: 'sent inside the Undo window');
        await trackerUndo(bookId: book);
        var link = (await bookTrackers(bookId: book)).single;
        expect((link.chapter, link.pending), (5.0, false), reason: 'Undo should put chapter 5 back');
        expect(await trackerChapterRead(bookId: book, chapter: 6, today: today), [t.id]);
        await Future<void>.delayed(const Duration(seconds: 7)); // bt-core UNDO_SECS = 6
        expect(await trackersDue(), contains(t.id));
        expect(await flushDue(t.id, auth, book), isEmpty, reason: 'asked to sign in again');
        link = (await bookTrackers(bookId: book)).single;
        expect((link.chapter, link.pending, link.problem), (6.0, false, ''));
        final sent6 = await pullUntil(t.id, auth, book, (e) => e?.chapter == 6);
        expect(sent6?.chapter, 6, reason: 'the list should show chapter 6 after the queued send');
        log('${t.id} chapter-read queue ok: Undo held it, then chapter 6 reached the list');

        await slow(() => trackerUnlink(bookId: book, service: t.id, remote: true, auth: auth));
        added = false;
        await trackerRestore(bookId: book, entry: entry(t.id, pick), remoteId: pick.remoteId);
        expect(await pullUntil(t.id, auth, book, (e) => e == null), isNull, reason: 'still on the list');
        await trackerUnlink(bookId: book, service: t.id, remote: false, auth: null);
        log('${t.id} ok: ${me.name}, "${pick.title}"');
      } finally {
        if (added) await removeAndConfirm(t.id, auth, book, pick);
        if (t.id == 'hardcover') log('hardcover at the end: ${await hardcoverEntries(auth, pick.remoteId)}');
      }
    }), timeout: const Timeout(Duration(minutes: 6)));
  }
}
