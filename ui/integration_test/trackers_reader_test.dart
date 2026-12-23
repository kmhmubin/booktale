import 'dart:convert';

import 'package:booktale/features/reader/reader_page.dart';
import 'package:booktale/features/trackers/trackers.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/trackers.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'live_trackers.dart';

/// The real reader driving each real tracker (3.57). For every connected service, a novel linked to it is
/// read by scrolling:
/// - through chapter 1: "Trackers set to chapter 1" shows and the app sends it by itself;
/// - through chapter 2 with "Show a note when trackers update" off: no toast, still sent;
/// - through chapter 3 with "Update after each chapter" off: nothing queued.
/// The title is taken off the list again. Run it like trackers_live_test.dart (adb install -r, then read
/// `adb logcat -s flutter`).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  var auths = <String, TrackerAuth>{};

  testWidgets('read the sign-ins', (tester) => tester.runAsync(() async => auths = await openWithSignIns()));

  for (final t in trackers) {
    testWidgets('Reader → ${t.name}', (tester) async {
      Golpo.animate = false;
      final auth = auths[t.id];
      expect(auth, isNotNull, reason: '${t.name} is not signed in on this phone');
      auth!;
      late int book;
      late TrackerHit pick;
      late BookItem item;
      await tester.runAsync(() async {
        await setAppPref(key: 'track.each', value: 'on');
        await setAppPref(key: 'track.toast', value: 'on');
        book = await novel(t.id, chapters: 4);
        item = (await libraryBooks(hidden: false)).firstWhere((b) => b.id == book);
        pick = await freeHit(t.id, auth, book);
      });

      var added = false;
      try {
        await tester.runAsync(() async {
          await linkAsOurs(t.id, auth, book, pick);
          added = true;
        });
        await tester.pumpWidget(MaterialApp(theme: Paper.theme(), home: ReaderPage(book: item)));
        await settle(tester, 3000);
        await tester.tapAt(tester.getCenter(find.byType(ReaderPage))); // the pinch coach, first time only
        await settle(tester, 600);

        // Chapter 1, note on.
        await readUntil(tester, find.text('Trackers set to chapter 1'));
        await sentByApp(tester, book, 1);
        await tester.runAsync(() async {
          expect((await pullUntil(t.id, auth, book, (e) => e?.chapter == 1))?.chapter, 1);
          await setAppPref(key: 'track.toast', value: 'off');
        });
        log('${t.id} reader: chapter 1 with the note, sent by the app');

        // Chapter 2, note off: no toast, still sent.
        await readUntil(tester, find.text('Chapter 3'), extra: 4); // its heading up to the top
        await settle(tester, 800);
        expect(find.text('Trackers set to chapter 2'), findsNothing, reason: 'the note is switched off');
        await sentByApp(tester, book, 2);
        await tester.runAsync(() async {
          expect((await pullUntil(t.id, auth, book, (e) => e?.chapter == 2))?.chapter, 2);
          await setAppPref(key: 'track.each', value: 'off');
        });
        log('${t.id} reader: chapter 2 without the note, still sent');

        // Chapter 3, updates off: nothing queued.
        await readUntil(tester, find.text('Chapter 4'), extra: 4);
        await settle(tester, 1500);
        expect(find.text('Trackers set to chapter 3'), findsNothing);
        await tester.runAsync(() async {
          final l = (await bookTrackers(bookId: book)).single;
          expect((l.chapter, l.pending), (2.0, false), reason: 'nothing queued with updates off');
          expect(await trackersDue(), isEmpty);
        });
        log('${t.id} reader: chapter 3 with updates off, nothing queued');
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await setAppPref(key: 'track.each', value: 'on');
          await setAppPref(key: 'track.toast', value: 'on');
          if (added) await removeAndConfirm(t.id, auth, book, pick);
        });
      }
    }, timeout: const Timeout(Duration(minutes: 8)));
  }
}

/// Waits (frames pumping, as the app's own timer needs under the test binding) until the app has sent the
/// queued chapter by itself: its timer, its sign-in, its outbox.
Future<void> sentByApp(WidgetTester tester, int book, double chapter) async {
  var l = await tester.runAsync(() async => (await bookTrackers(bookId: book)).single);
  expect(l!.chapter, chapter, reason: 'the reader should have queued chapter $chapter');
  for (var i = 0; i < 90 && l!.pending; i++) {
    await settle(tester, 1000);
    l = await tester.runAsync(() async => (await bookTrackers(bookId: book)).single);
  }
  expect((l!.pending, l.problem), (false, ''), reason: "the app didn't send chapter $chapter by itself");
}

/// Pumps real time in small steps (the reader never fully settles while it loads).
Future<void> settle(WidgetTester tester, int ms) async {
  for (var t = 0; t < ms; t += 100) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
  }
}

/// Scrolls the reader down until [target] shows (then [extra] more screens), as a reader's thumb would.
Future<void> readUntil(WidgetTester tester, Finder target, {int extra = 0}) async {
  for (var i = 0; i < 150 && target.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await settle(tester, 300);
  }
  expect(target, findsWidgets);
  for (var i = 0; i < extra; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await settle(tester, 300);
  }
}

/// A novel of its own for [tag] (identical files import as one book), at the top of chapter 1.
Future<int> novel(String tag, {required int chapters}) async {
  final text = StringBuffer();
  for (var c = 1; c <= chapters; c++) {
    text.write('Chapter $c\n\n');
    for (var i = 0; i < 30; i++) {
      text.write('Chapter $c paragraph $i of the $tag test. The reader turned the page and the lamp hissed '
          'quietly beside the window while the rain kept time on the glass.\n\n');
    }
  }
  final book = (await importBook(fileName: 'Reader $tag.txt', bytes: utf8.encode(text.toString()))).toInt();
  final first = (await bookChapters(bookId: book)).first;
  await saveReadingPosition(bookId: book, chapterId: first.id, paragraphIndex: 0, charOffset: 0, fraction: 0);
  return book;
}
