import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/folder.dart';
import '../../src/rust/api/found.dart';
import '../../theme/components.dart';
import '../library/folder_books.dart';
import '../library/library_page.dart' show libraryChanged;
import '../reader/pdf_import.dart' show PdfText, bringLocalFiles;

/// The Booktale folder (Downloads, Backups, Local, Logs) the person picks with the system folder picker. Kotlin side:
/// android/.../Folder.kt; moving: crates/bt-core/src/folder.rs.
const _channel = MethodChannel('booktale/folder');

/// Where the folder is ("Documents/Booktale"), or null when everything is inside the app.
Future<String?> folderWhere() => _channel.invokeMethod<String>('where').catchError((_) => null);

/// Whether Android took back the access to it; picking it again gives it back.
Future<bool> folderLost() async => await _channel.invokeMethod<bool>('lost').catchError((_) => null) ?? false;

/// Test hook: the name of the folder the system picker would return, already set with `foundDir`.
@visibleForTesting
Future<String?> Function()? pickFolderForTest;
String? _testRoot;

/// The name of the folder that was picked, which the Booktale folder is in.
Future<String?> folderRoot() async => _testRoot ?? await _channel.invokeMethod<String>('root').catchError((_) => null);

/// Pick a folder and move everything there. True when it moved, or when it is the one in use. [say]: with a message on
/// how it went; a problem is always told.
Future<bool> chooseBooktaleFolder(BuildContext context, {bool say = true}) =>
    // From before the picker: Android hands over the folder while it closes.
    FolderBooks.paused(() => _choose(context, say));

Future<bool> _choose(BuildContext context, bool say) async {
  if (pickFolderForTest case final pick?) return (_testRoot = await pick()) != null;
  final r = await _channel.invokeMapMethod<String, String>('pick').catchError((_) => null);
  if (r == null || !context.mounted) return false;
  final where = r['where'];
  if (where == null) {
    Toast.show(context, r['error'] ?? 'Booktale can’t use that folder. Try another.');
    return false;
  }
  if (r['again'] case final again?) {
    logLine('Booktale folder: $where again');
    if (again == 'other') {
      final left = (await foundWaiting()).length;
      await foundMoved();
      if (context.mounted) _tellLeft(context, left);
    }
    if (say && context.mounted) Toast.show(context, 'Booktale folder: $where', icon: 'check-circle');
    bringLocalBooks().ignore();
    return true;
  }
  return _move(context, true, where, say: say);
}

/// Move everything back inside the app (no folder).
Future<bool> keepInsideApp(BuildContext context) => FolderBooks.paused(() => _move(context, false, null));

/// Books ticked in the folder before, and not added yet when it was changed.
void _tellLeft(BuildContext context, int left) {
  if (left == 0) return;
  Toast.show(context, '${left == 1 ? '1 book' : '$left books'} from the other folder weren’t added', icon: 'alert');
}

Future<bool> _move(BuildContext context, bool toPicked, String? where, {bool say = true}) async {
  if (say) Toast.show(context, 'Moving your files…', icon: 'download');
  try {
    final left = (await foundWaiting()).length;
    await folderMove(toPicked: toPicked);
    logLine('Booktale folder: ${where ?? 'inside the app'}');
    if (say && context.mounted) {
      Toast.show(context, where == null ? 'Files are inside the app' : 'Booktale folder: $where', icon: 'check-circle');
    }
    if (context.mounted) _tellLeft(context, left);
    if (toPicked) bringLocalBooks().ignore();
    return true;
  } catch (e) {
    logLine('Moving the Booktale folder failed: $e');
    if (context.mounted) Toast.show(context, 'Couldn’t move your files. They’re still where they were.', icon: 'alert');
    return false;
  }
}

/// Book files dropped in Booktale/Local come into the library, then new ones in the folder around it.
Future<void> bringLocalBooks() async {
  try {
    if (await bringLocalFiles() > 0) libraryChanged.value++;
    PdfText.start(); // and any whose words weren't read before the app closed
  } catch (e) {
    logLine('Local: $e');
  }
  await FolderBooks.resume();
}

/// One line in Booktale/Logs, stamped in the phone's time.
void logLine(String line) => appLog(line: line, offsetMinutes: DateTime.now().timeZoneOffset.inMinutes);

/// Errors go to Booktale/Logs (kept a week) so they can be attached to a report.
void startLogging() {
  logLine('Booktale started');
  final flutter = FlutterError.onError;
  FlutterError.onError = (d) {
    logLine('Error: ${d.exceptionAsString()}\n${d.stack ?? ''}'.trim());
    flutter?.call(d);
  };
  final platform = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (e, s) {
    logLine('Error: $e\n$s');
    return platform?.call(e, s) ?? false;
  };
}
