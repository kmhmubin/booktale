import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/found.dart';
import '../../src/rust/api/library.dart' show libraryBooks;
import '../../theme/components.dart';
import '../browse/places.dart' show grouped;
import '../more/booktale_folder.dart' show logLine;
import '../reader/pdf_import.dart' show addBookFile;
import 'library_page.dart' show libraryChanged;

/// How a run went. [back]: it was for restored books, [missing] of which had no file. [cut]: one that couldn't be, for
/// its text had been split into chapters by hand.
typedef FolderResult = ({int added, int failed, bool back, int missing, String? cut});

/// Adds the books waiting in the folder the person chose (crates/bt-core/src/found.rs), a few at a time, behind whatever
/// is on screen. What waits is kept on the device, so closing the app only pauses it.
abstract final class FolderBooks {
  /// How the last run went, until [tell] has said it.
  static final result = ValueNotifier<FolderResult?>(null);

  /// The first launch is open: nothing is said until the library shows.
  static bool quiet = false;

  static DateTime? _looked;
  static var _took = Duration.zero;

  /// Coming back to the app again and again doesn't look through a big folder each time: looking is at most a tenth of
  /// what the app does. A small one is looked through at once.
  static bool get _justLooked => _looked != null && DateTime.now().difference(_looked!) < _took * 10;

  @visibleForTesting
  static void lookAgain() => _looked = null;

  /// Do [work] with nothing being added: moving the folder, erasing or replacing the library. What waits goes on
  /// waiting, unless [work] did away with it, and is gone on with afterwards.
  static Future<T> paused<T>(Future<T> Function() work) async {
    _held++;
    try {
      await _running;
      return await work();
    } finally {
      _looked = null;
      if (--_held == 0) resume().ignore();
    }
  }

  static var _held = 0;

  static Future<void>? _running;
  static var _again = false;

  /// What the person ticked, and what they left out.
  static Future<void> confirm(List<String> add, List<String> leave) async {
    await foundConfirm(add: add, leave: leave);
    await _run(look: false);
  }

  /// At start and on coming back: new books in the folder, and any still waiting.
  static Future<void> resume() => _run(look: true);

  /// Find the files of restored books.
  static Future<void> bringBack() async {
    await _running;
    final missing = await missingCount();
    if (missing == 0) return;
    await foundMissing();
    await _run(look: false, missing: missing);
  }

  /// One run at a time: asked again meanwhile, it goes round once more, and says how all of it went at the end.
  static Future<void> _run({required bool look, int? missing}) {
    if (_held > 0) return Future.value(); // it is run again afterwards
    if (_running case final running?) {
      _again = true;
      return running;
    }
    return _running = _all(look, missing).whenComplete(() => _running = null);
  }

  static Future<void> _all(bool look, int? missing) async {
    var added = 0, failed = 0, came = false;
    String? cut;
    final skip = <String>{}; // out of reach now: they wait for the next run
    Set<int>? here;
    Timer? soon;
    var done = <(String, String)>[];
    Future<void> save() {
      final d = done;
      done = [];
      return foundDone(done: d);
    }

    Future<void> one(FoundWaiting w) async {
      final FoundCopy? copy;
      try {
        copy = await foundCopy(rel: w.rel, auto: w.auto);
      } catch (e) {
        logLine('Folder: ${w.rel}: $e');
        skip.add(w.rel);
        return;
      }
      if (copy == null) return;
      final (path, name) = (copy.path, w.rel.split('/').last);
      try {
        if (here!.add(await _inTurn(path, name, () => addBookFile(path, name)))) added++;
      } catch (e) {
        logLine('Folder: ${w.rel}: $e');
        if ('$e'.contains('No space left')) {
          skip.add(w.rel); // nothing wrong with the book
          return;
        }
        if ('$e'.contains('another way')) cut ??= name.replaceFirst(RegExp(r'\.[^.]*$'), '');
        failed++;
      }
      came = true;
      done.add((w.rel, copy.sha));
      // ponytail: closed before this is saved, up to 25 are read again next time and found to be in the library.
      if (done.length >= 25) await save();
      // Covers turn up as they come, without the shelf being read again for each.
      soon ??= Timer(const Duration(seconds: 1), () {
        soon = null;
        libraryChanged.value++;
      });
    }

    try {
      do {
        if (_again) look = true;
        _again = false;
        if (look && !_justLooked) {
          final t = Stopwatch()..start();
          await foundLook();
          _took = t.elapsed;
          _looked = DateTime.now();
        }
        final waiting = [
          for (final w in await foundWaiting())
            if (!skip.contains(w.rel)) w,
        ];
        if (waiting.isEmpty) continue;
        here ??= {
          for (final hidden in [false, true])
            for (final b in await libraryBooks(hidden: hidden)) b.id,
        };
        // Three at a time: each waits for the disk more than it works.
        final next = waiting.iterator;
        Future<void> lane() async {
          while (_held == 0 && next.moveNext()) {
            await one(next.current);
          }
        }

        await Future.wait([lane(), lane(), lane()]);
        await save();
      } while (_again && _held == 0);
    } catch (e) {
      logLine('Folder: $e');
    }
    soon?.cancel();
    if (came) libraryChanged.value++;
    if (missing != null) added = missing - await missingCount();
    // Not told yet, as when going back in the first launch and adding again: told as one. The same file can fail twice.
    if (result.value case final before? when !before.back && missing == null && added + failed > 0) {
      added += before.added;
      if (before.failed > failed) failed = before.failed;
    }
    if (added + failed > 0 || missing != null) {
      result.value = (added: added, failed: missing == null ? failed : 0, back: missing != null, missing: missing ?? 0, cut: cut);
    }
  }

  static Future<void> _last = Future.value();

  /// Big files, and those drawn page by page, go one after another: several at once would fill a small phone's memory.
  static Future<int> _inTurn(String path, String name, Future<int> Function() add) async {
    final pages = RegExp(r'\.(pdf|djvu?)$', caseSensitive: false).hasMatch(name);
    if (!pages && await File(path).length() < 20 << 20) return add();
    final mine = _last.then((_) => add());
    _last = mine.then((_) {}, onError: (_) {});
    return mine;
  }

  /// Say how the last run went, once.
  static void tell(BuildContext context) {
    final r = result.value;
    if (r == null || quiet) return;
    result.value = null;
    if (words(r) case final text?) Toast.show(context, text, icon: r.added > 0 ? 'check-circle' : 'alert');
  }

  static String? words(FolderResult r) {
    String books(int n) => '${grouped(n)} book${n == 1 ? '' : 's'}';
    if (r.back) {
      final back = r.added == 0
          ? (r.missing == 1 ? 'Your book isn’t in that folder' : 'None of your ${books(r.missing)} are in that folder')
          : r.added == r.missing
          ? 'Brought back ${books(r.added)}'
          : 'Brought back ${grouped(r.added)} of ${books(r.missing)}';
      return r.cut == null ? back : '$back. Remove “${r.cut}” and add it again: its chapters were split by hand.';
    }
    if (r.added == 0) return r.failed == 0 ? null : '${books(r.failed)} couldn’t be added';
    return 'Added ${books(r.added)}${r.failed == 0 ? '' : '. ${r.failed} couldn’t be added.'}';
  }
}
