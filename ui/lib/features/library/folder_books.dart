import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/found.dart';
import '../../src/rust/api/library.dart' show libraryBooks;
import '../../theme/components.dart';
import '../more/booktale_folder.dart' show logLine;
import '../reader/pdf_import.dart' show addBookFile;
import 'library_page.dart' show libraryChanged;

/// How a run went. [back]: it was for restored books, [missing] of which had no file.
typedef FolderResult = ({int added, int failed, bool back, int missing});

/// Adds the books waiting in the folder the person chose (crates/bt-core/src/found.rs), one at a time, behind whatever
/// is on screen. What waits is kept on the device, so closing the app only pauses it.
abstract final class FolderBooks {
  /// How the last run went, until [tell] has said it.
  static final result = ValueNotifier<FolderResult?>(null);

  /// The first launch is open: nothing is said until the library shows.
  static bool quiet = false;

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
    if (_running case final running?) {
      _again = true;
      return running;
    }
    return _running = _all(look, missing).whenComplete(() => _running = null);
  }

  static Future<void> _all(bool look, int? missing) async {
    var added = 0, failed = 0;
    final skip = <String>{}; // out of reach now: they wait for the next run
    Set<int>? here;
    Timer? soon;
    try {
      do {
        if (_again) look = true;
        _again = false;
        if (look) await foundLook();
        while (true) {
          final rel = (await foundWaiting()).where((r) => !skip.contains(r)).firstOrNull;
          if (rel == null) break;
          final FoundCopy? copy;
          try {
            copy = await foundCopy(rel: rel);
          } catch (e) {
            logLine('Folder: $rel: $e');
            skip.add(rel);
            continue;
          }
          if (copy == null) continue;
          here ??= {
            for (final hidden in [false, true])
              for (final b in await libraryBooks(hidden: hidden)) b.id,
          };
          try {
            if (here.add(await addBookFile(copy.path, rel.split('/').last))) added++;
          } catch (e) {
            logLine('Folder: $rel: $e');
            if ('$e'.contains('No space left')) {
              skip.add(rel); // nothing wrong with the book
              continue;
            }
            failed++;
          }
          await foundDone(rel: rel, sha: copy.sha);
          // Covers turn up as they come, without the shelf being read again for each.
          soon ??= Timer(const Duration(seconds: 1), () {
            soon = null;
            libraryChanged.value++;
          });
        }
      } while (_again);
    } catch (e) {
      logLine('Folder: $e');
    }
    soon?.cancel();
    if (here != null) libraryChanged.value++;
    if (missing != null) added = missing - await missingCount();
    if (added + failed > 0 || missing != null) {
      result.value = (added: added, failed: missing == null ? failed : 0, back: missing != null, missing: missing ?? 0);
    }
  }

  /// Say how the last run went, once.
  static void tell(BuildContext context) {
    final r = result.value;
    if (r == null || quiet) return;
    result.value = null;
    if (words(r) case final text?) Toast.show(context, text, icon: r.added > 0 ? 'check-circle' : 'alert');
  }

  static String? words(FolderResult r) {
    String books(int n) => '$n book${n == 1 ? '' : 's'}';
    if (r.back) {
      return r.added == 0
          ? (r.missing == 1 ? 'Your book isn’t in that folder' : 'None of your ${books(r.missing)} are in that folder')
          : r.added == r.missing
          ? 'Brought back ${books(r.added)}'
          : 'Brought back ${r.added} of ${books(r.missing)}';
    }
    if (r.added == 0) return r.failed == 0 ? null : '${books(r.failed)} couldn’t be added';
    return 'Added ${books(r.added)}${r.failed == 0 ? '' : '. ${r.failed} couldn’t be added.'}';
  }
}
