import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../more/settings_pages.dart' show SwitchRow;
import 'library_page.dart' show libraryChanged;

const _screen = MethodChannel('booktale/screen');

/// Settings › Hidden Shelf › Use Hidden Shelf. Off: no Hidden tick, no Library-tab hold.
bool hiddenShelfOn() => appPref(key: 'hidden_shelf') != 'off';

/// Settings › Hidden Shelf › Require Unlock.
bool hiddenShelfLocked() => appPref(key: 'hidden_unlock') == 'on';

/// Unlock Hidden Shelf (Figma 1.38): Android's own fingerprint / face / screen-lock sheet.
/// True when unlocking isn't required or the person got through.
Future<bool> unlockHiddenShelf() async {
  if (!hiddenShelfLocked()) return true;
  return await _screen.invokeMethod<bool>('unlock', 'Unlock Hidden Shelf').catchError((_) => false) ?? false;
}

/// Hidden Shelf Settings (Figma 1.42).
class HiddenShelfPage extends StatefulWidget {
  const HiddenShelfPage({super.key});

  @override
  State<HiddenShelfPage> createState() => _HiddenShelfPageState();
}

class _HiddenShelfPageState extends State<HiddenShelfPage> {
  bool _on = hiddenShelfOn();
  bool _locked = hiddenShelfLocked();

  Future<void> _toggleOn() async {
    if (_on) {
      // Turning it off puts hidden novels back, or they'd be out of reach.
      final hidden = await libraryBooks(hidden: true, shelfId: null);
      if (hidden.isNotEmpty) {
        if (!mounted) return;
        final n = hidden.length == 1 ? '1 novel goes' : '${hidden.length} novels go';
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => BtAlert(
            title: 'Turn Off Hidden Shelf?',
            message: '$n back to your library.',
            action: 'Turn Off',
            actionKey: const Key('hidden-off-confirm'),
            onAction: () => Navigator.of(context).pop(true),
          ),
        );
        if (ok != true) return;
        // Unlock first when it's locked: turning off would show everything.
        if (!await unlockHiddenShelf()) return;
        await setHidden(bookIds: Int64List.fromList([for (final b in hidden) b.id]), hidden: false);
        libraryChanged.value++;
      }
    }
    setState(() => _on = !_on);
    await setAppPref(key: 'hidden_shelf', value: _on ? 'on' : 'off');
  }

  Future<void> _toggleLock() async {
    // Either way, prove it's you: turning on checks a lock exists, turning off can't be done by someone else.
    if (!_locked && await _screen.invokeMethod<bool>('canUnlock').catchError((_) => false) != true) {
      if (mounted) Toast.show(context, 'Set a screen lock in Android Settings first.');
      return;
    }
    if (await _screen.invokeMethod<bool>('unlock', 'Hidden Shelf').catchError((_) => false) != true) return;
    setState(() => _locked = !_locked);
    await setAppPref(key: 'hidden_unlock', value: _locked ? 'on' : 'off');
  }

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('hidden-shelf-page'),
    children: [
      pageTitle('Hidden Shelf'),
      Panel(
        indent: 16,
        children: [
          SwitchRow(key: const Key('hidden-use'), label: 'Use Hidden Shelf', on: _on, onTap: _toggleOn),
          if (_on)
            SwitchRow(
              key: const Key('hidden-require-unlock'),
              label: 'Require Unlock',
              on: _locked,
              onTap: _toggleLock,
            ),
        ],
      ),
      pageNote(
        'Novels on the hidden shelf don’t show in All, Recent, History, Search or For You. To see them, touch '
        'and hold the Library tab, then choose Show Hidden Shelf. They hide again when you leave Library.',
      ),
    ],
  );
}
