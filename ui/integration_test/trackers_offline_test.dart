import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/trackers/trackers.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/trackers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'live_trackers.dart';

/// Tracker updates through a lost connection, on every connected service, with the phone's real network:
/// - offline: chapter 1 read on every novel; the app's send fails, keeps everything queued, signs nobody out,
///   and a lookup fails with a network error, not "sign in again";
/// - back online: the app's own retry sends it all, nobody calling it;
/// - connection lost in the middle of a send: chapter 2 read, the send starts and the phone drops offline
///   under it; once back online everything still lands at chapter 2, nothing lost.
///
/// The phone can't switch its own network: the test prints `LIVE NET off` / `LIVE NET on`, and the host runner
/// (scratchpad runtest-net.sh) flips airplane mode over USB when it sees them. Run it like
/// trackers_live_test.dart otherwise.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Trackers through a lost connection', (tester) => tester.runAsync(() async {
    final auths = await openWithSignIns();
    expect(auths.keys, containsAll(trackers.map((t) => t.id)), reason: 'every service should be signed in');
    Trackers.retryAfter = const Duration(seconds: 10);
    final books = <String, int>{};
    final picks = <String, TrackerHit>{};
    final added = <String>{};
    try {
      for (final t in trackers) {
        final body = [for (var i = 1; i <= 4; i++) 'Chapter $i\n\nOffline test ${t.id}, chapter $i.\n'].join('\n');
        final book = (await importBook(fileName: 'Offline ${t.id}.txt', bytes: utf8.encode(body))).toInt();
        books[t.id] = book;
        picks[t.id] = await freeHit(t.id, auths[t.id]!, book);
        await linkAsOurs(t.id, auths[t.id]!, book, picks[t.id]!);
        added.add(t.id);
      }
      log('linked ${added.length} services: ${[for (final s in added) '$s "${picks[s]!.title}"'].join(', ')}');

      // ── Offline ──
      await network(false);
      for (final t in trackers) {
        expect(await trackerChapterRead(bookId: books[t.id]!, chapter: 1, today: today), [t.id]);
      }
      await Future<void>.delayed(const Duration(seconds: 7)); // past the Undo window
      await Trackers.flush();
      for (final t in trackers) {
        final l = (await bookTrackers(bookId: books[t.id]!)).single;
        expect((l.chapter, l.pending), (1.0, true), reason: '${t.id}: kept in the queue while offline');
        expect(Trackers.login(t.id)?.expired, isFalse, reason: '${t.id}: being offline must not sign anyone out');
      }
      // What a reader sees: plain words, not the HTTP library's or the browser's (NovelUpdates) error codes.
      for (final svc in ['anilist', 'novelupdates']) {
        final err = await trackerPull(bookId: books[svc]!, service: svc, auth: auths[svc]!)
            .then((_) => '', onError: (Object e) => '$e');
        expect(err, contains('No internet connection. Check it and try again.'), reason: '$svc offline said: $err');
      }
      log('offline: everything queued, nobody signed out, lookups say "No internet connection"');

      // ── Back online: the app's own retry sends it ──
      await network(true);
      await allSent(books, 1);
      for (final t in trackers) {
        final e = await pullUntil(t.id, auths[t.id]!, books[t.id]!, (e) => e?.chapter == 1);
        expect(e?.chapter, 1, reason: '${t.id}: chapter 1 should reach the list after reconnecting');
      }
      log('back online: the app resent chapter 1 to all ${trackers.length} by itself');

      // ── Connection lost in the middle of a send ──
      for (final t in trackers) {
        expect(await trackerChapterRead(bookId: books[t.id]!, chapter: 2, today: today), [t.id]);
      }
      await Future<void>.delayed(const Duration(seconds: 7));
      final sending = Trackers.flush();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await network(false);
      await sending;
      final cut = [
        for (final t in trackers)
          if ((await bookTrackers(bookId: books[t.id]!)).single.pending) t.id,
      ];
      log('connection lost mid-send: ${trackers.length - cut.length} sent before the drop, still queued: $cut');
      for (final t in trackers) {
        expect(Trackers.login(t.id)?.expired, isFalse, reason: '${t.id}: the drop must not sign anyone out');
      }
      await network(true);
      await allSent(books, 2);
      for (final t in trackers) {
        final e = await pullUntil(t.id, auths[t.id]!, books[t.id]!, (e) => e?.chapter == 2);
        expect(e?.chapter, 2, reason: '${t.id}: chapter 2 should land after the drop');
        expect(e?.status, 'reading');
      }
      log('after the drop: all ${trackers.length} at chapter 2');
    } finally {
      await network(true);
      for (final s in added) {
        await removeAndConfirm(s, auths[s]!, books[s]!, picks[s]!);
      }
    }
  }), timeout: const Timeout(Duration(minutes: 15)));
}

/// Asks the host runner to switch the phone's network, and waits until the phone really is on or off.
Future<void> network(bool on) async {
  log('NET ${on ? 'on' : 'off'}');
  for (var i = 0; i < 60; i++) {
    if (await online() == on) return;
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  fail('the network never went ${on ? 'on' : 'off'} (is the host runner watching for LIVE NET?)');
}

Future<bool> online() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    final res = await (await client.headUrl(Uri.parse('https://graphql.anilist.co'))).close();
    await res.drain<void>();
    return true;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// Waits for the app's retry to empty the queue (no one calls flush here), up to two minutes.
Future<void> allSent(Map<String, int> books, double chapter) async {
  for (var i = 0; i < 120; i++) {
    final waiting = [
      for (final e in books.entries)
        if ((await bookTrackers(bookId: e.value)).single.pending) e.key,
    ];
    if (waiting.isEmpty) break;
    if (i % 15 == 0) log('waiting for the retry: $waiting');
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  for (final e in books.entries) {
    final l = (await bookTrackers(bookId: e.value)).single;
    expect((l.chapter, l.pending, l.problem), (chapter, false, ''), reason: "${e.key}: the app's retry didn't send it");
  }
}
