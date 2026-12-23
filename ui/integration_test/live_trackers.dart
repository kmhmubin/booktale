// Shared by the live tracker tests: the phone's real sign-ins, and a title that is safe to add to a list.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/trackers/trackers.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/trackers.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';

final today = DateTime.now().toIso8601String().substring(0, 10);

void log(String s) => print('LIVE $s');

/// Opens the real library only to read the sign-ins through the app's own path (unsealed from the Android
/// Keystore, refreshed when about to run out), then switches to a throwaway one. Call inside
/// `tester.runAsync`: platform calls only answer there.
Future<Map<String, TrackerAuth>> openWithSignIns() async {
  await RustLib.init();
  await libraryOpen(dataDir: (await getApplicationSupportDirectory()).path);
  Trackers.installWeb(); // NovelUpdates goes through the app's browser
  final auths = <String, TrackerAuth>{};
  // Refreshed here first, in the real library, so a rotating refresh token is never used twice.
  for (final t in trackers) {
    final a = await Trackers.auth(t.id).timeout(const Duration(seconds: 30));
    if (a != null) auths[t.id] = a;
  }
  // The stored sign-ins, still sealed, go along so the app's own sends work in the throwaway library.
  final keep = {
    for (final id in auths.keys)
      for (final k in ['tracker.$id', 'tracker.$id.token']) k: appPref(key: k) ?? '',
  };
  await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-live')).path);
  for (final e in keep.entries) {
    await setAppPref(key: e.key, value: e.value);
  }
  return auths;
}

/// A search hit for [query] that isn't on the reader's list, so theirs is never touched. A hit this test
/// left behind earlier (see [ours]) is taken off on the way.
Future<TrackerHit> freeHit(String service, TrackerAuth auth, int book, {String query = 'Mushoku Tensei'}) async {
  final hits = await slow(() => trackerSearch(service: service, auth: auth, query: query));
  expect(hits, isNotEmpty, reason: 'search found nothing');
  for (final h in hits.take(8)) {
    await trackerRestore(bookId: book, entry: entry(service, h), remoteId: h.remoteId);
    final there = await slow(() => trackerPull(bookId: book, service: service, auth: auth));
    if (there != null && ours(there)) {
      await slow(() => trackerUnlink(bookId: book, service: service, remote: true, auth: auth));
      log('$service: removed "${h.title}", left over from an earlier run');
      continue;
    }
    await trackerUnlink(bookId: book, service: service, remote: false, auth: null);
    if (there == null) return h;
    log('$service: "${h.title}" is on the list (${there.status}, ch ${there.chapter}), skipped');
  }
  fail('every search hit is already on the list');
}

/// Takes [hit] off the list and says loudly if that can't be confirmed.
Future<void> removeAndConfirm(String service, TrackerAuth auth, int book, TrackerHit hit) async {
  try {
    if ((await bookTrackers(bookId: book)).every((e) => e.service != service)) {
      await trackerRestore(bookId: book, entry: entry(service, hit), remoteId: hit.remoteId);
    }
    await slow(() => trackerUnlink(bookId: book, service: service, remote: true, auth: auth));
    await trackerRestore(bookId: book, entry: entry(service, hit), remoteId: hit.remoteId);
    final left = await pullUntil(service, auth, book, (e) => e == null);
    log('$service: cleanup ${left == null ? 'ok, off the list' : 'LEFT ON LIST: "${hit.title}" (${hit.url})'}');
  } catch (e) {
    log('$service: CLEANUP UNCONFIRMED, check "${hit.title}" (${hit.url}): $e');
  }
  await trackerUnlink(bookId: book, service: service, remote: false, auth: null).catchError((_) {});
}

TrackerEntry entry(String service, TrackerHit h) => TrackerEntry(
  service: service,
  remoteId: h.remoteId,
  title: h.title,
  url: h.url,
  status: 'planning',
  chapter: 0,
  total: h.total,
  score: 0,
  started: '',
  finished: '',
  private: false,
  pending: false,
  problem: '',
);

/// Hardcover allows about 60 requests a minute, NovelUpdates fewer: on "slow down", wait and try again.
Future<T> slow<T>(Future<T> Function() call) async {
  for (var i = 0; ; i++) {
    try {
      return await call();
    } catch (e) {
      if (i == 3 || !'$e'.contains('slow down')) rethrow;
      log('slowed down, waiting 30 s');
      await Future<void>.delayed(const Duration(seconds: 30));
    }
  }
}

/// An entry these tests make: Reading, score 70, started today, at one of the chapters they set.
bool ours(TrackerEntry e) =>
    e.status == 'reading' && const [0.0, 1.0, 2.0, 5.0, 6.0].contains(e.chapter) && (e.score - 70).abs() <= 10 && e.started == today;

/// Diagnostics: every Hardcover list entry this account has for [bookId], with its reads (ids, status,
/// progress; never the token).
Future<String> hardcoverEntries(TrackerAuth auth, String bookId) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(Uri.parse('https://api.hardcover.app/v1/graphql'));
    req.headers
      ..set('authorization', 'Bearer ${auth.token}')
      ..contentType = ContentType.json;
    req.write(jsonEncode({
      'query': r'query($u: Int!, $b: Int!) { user_books(where: {user_id: {_eq: $u}, book_id: {_eq: $b}}) '
          r'{ id status_id user_book_reads(order_by: {id: asc}) { id progress_pages finished_at } } }',
      'variables': {'u': int.parse(auth.userId), 'b': int.parse(bookId)},
    }));
    final res = await req.close();
    return (await res.transform(utf8.decoder).join()).replaceAll(RegExp(r'\s+'), ' ');
  } finally {
    client.close();
  }
}

/// Sends what's due for [service], and once more after a wait when the service said "slow down" (the
/// outbox keeps the change with a `busy:` problem, as the app's next send would retry it).
Future<List<String>> flushDue(String service, TrackerAuth auth, int book) async {
  for (var i = 0; ; i++) {
    final signin = await slow(() => trackersFlush(auths: [(service, auth)]));
    final l = (await bookTrackers(bookId: book)).single;
    if (!l.problem.startsWith('busy') || i == 3) return signin;
    log('$service: queue kept the change (${l.problem}), sending again in 62 s');
    await Future<void>.delayed(const Duration(seconds: 62)); // past the wait the service asked for
  }
}

/// The entry as the service shows it, read again a few times while it doesn't match yet: Hardcover can answer
/// with what it had a moment before a write.
Future<TrackerEntry?> pullUntil(String service, TrackerAuth auth, int book, bool Function(TrackerEntry?) ok) async {
  TrackerEntry? e;
  for (var i = 0; i < 4; i++) {
    if (i > 0) await Future<void>.delayed(const Duration(seconds: 2));
    e = await slow(() => trackerPull(bookId: book, service: service, auth: auth));
    if (ok(e)) return e;
  }
  return e;
}

/// Links [hit] to [book] and marks it as this test's own entry (Reading, chapter 0, score 70, started today;
/// see [ours]), so a later run can spot it if cleanup ever fails.
Future<void> linkAsOurs(String service, TrackerAuth auth, int book, TrackerHit hit) async {
  await slow(() => trackerLink(
    bookId: book,
    service: service,
    auth: auth,
    remoteId: hit.remoteId,
    title: hit.title,
    private: false,
    today: today,
  ));
  final l = (await bookTrackers(bookId: book)).single;
  final set = await slow(() => trackerUpdate(
    bookId: book,
    changed: TrackerEntry(
      service: service,
      remoteId: l.remoteId,
      title: l.title,
      url: l.url,
      status: 'reading',
      chapter: 0,
      total: l.total,
      score: 70,
      started: today,
      finished: '',
      private: false,
      pending: false,
      problem: '',
    ),
    auth: auth,
  ));
  expect(set.problem, isEmpty, reason: '$service refused the update');
}
