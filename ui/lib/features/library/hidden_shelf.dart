import 'package:flutter/services.dart' show MethodChannel;

import '../../src/rust/api/library.dart';

const _screen = MethodChannel('booktale/screen');

/// Settings › Privacy › Hidden Shelf. Off: no Hidden tick, no Library-tab hold.
bool hiddenShelfOn() => appPref(key: 'hidden_shelf') != 'off';

/// Settings › Privacy › Lock Hidden Shelf.
bool hiddenShelfLocked() => appPref(key: 'hidden_unlock') == 'on';

/// Unlock Hidden Shelf (Figma 1.38): Android's own fingerprint / face / screen-lock sheet.
/// True when unlocking isn't required or the person got through.
Future<bool> unlockHiddenShelf() async {
  if (!hiddenShelfLocked()) return true;
  return await _screen.invokeMethod<bool>('unlock', 'Unlock Hidden Shelf').catchError((_) => false) ?? false;
}
