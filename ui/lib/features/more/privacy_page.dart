import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart' show einkStyle;
import '../library/hidden_shelf.dart';
import '../library/library_page.dart' show libraryChanged;
import 'settings_extras.dart' show AppLockGate, appLockAfter, appLockOn;
import 'settings_parts.dart';

const _screen = MethodChannel('booktale/screen');

/// Settings › Privacy: App Lock (Figma 7.65, 7.66) and Hidden Shelf (1.42).
class PrivacySettingsPage extends StatefulWidget {
  const PrivacySettingsPage({super.key});

  @override
  State<PrivacySettingsPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacySettingsPage> {
  bool _on = hiddenShelfOn();
  bool _locked = hiddenShelfLocked();

  /// The device's own unlock, for turning a lock on or off. False when it has none or it wasn't passed.
  Future<bool> _prove(String title, {required bool turningOn}) async {
    if (turningOn && await _screen.invokeMethod<bool>('canUnlock').catchError((_) => false) != true) {
      if (mounted) Toast.show(context, 'Set a screen lock in Android Settings first.');
      return false;
    }
    AppLockGate.prompting = true;
    final ok = await _screen.invokeMethod<bool>('unlock', title).catchError((_) => false) == true;
    AppLockGate.prompting = false;
    return ok;
  }

  Future<void> _toggleAppLock() async {
    if (!await _prove('App Lock', turningOn: !appLockOn)) return;
    await setAppPref(key: 'lock.on', value: appLockOn ? 'off' : 'on');
    if (mounted) setState(() {});
  }

  Future<void> _toggleOn() async {
    if (_on) {
      // Turning it off puts hidden novels back, or they'd be out of reach.
      final hidden = await libraryBooks(hidden: true, shelfId: null);
      if (hidden.isNotEmpty) {
        if (!mounted) return;
        final n = hidden.length == 1 ? '1 book goes' : '${hidden.length} books go';
        final ok = await showDialog<bool>(
          context: context,
          animationStyle: einkStyle,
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

  /// Either way, prove it's you: turning on checks a lock exists, turning off can't be done by someone else.
  Future<void> _toggleLock() async {
    if (!await _prove('Hidden Shelf', turningOn: !_locked) || !mounted) return;
    setState(() => _locked = !_locked);
    await setAppPref(key: 'hidden_unlock', value: _locked ? 'on' : 'off');
  }

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('privacy-page'),
    children: [
      pageTitle('Privacy'),
      card([
        Column(
          children: [
            SwitchRow(
              key: const Key('lock-require'),
              label: 'App Lock',
              detail: 'Fingerprint, face or screen lock',
              on: appLockOn,
              onTap: _toggleAppLock,
            ),
            SlideOpen(
              open: appLockOn,
              children: [
                PickRow<int>(
                  key: const Key('lock-after'),
                  label: 'Lock After',
                  options: const [
                    (0, 'Immediately'),
                    (60, 'After 1 Minute'),
                    (300, 'After 5 Minutes'),
                    (900, 'After 15 Minutes'),
                  ],
                  value: appLockAfter,
                  shown: switch (appLockAfter) { 0 => 'Immediately', 60 => '1 Minute', final s => '${s ~/ 60} Minutes' },
                  keys: 'lock-after',
                  width: 250,
                  onPick: (s) async {
                    await setAppPref(key: 'lock.after', value: '$s');
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ],
        ),
      ]),
      cardGap,
      card([
        Column(
          children: [
            SwitchRow(
              key: const Key('hidden-use'),
              label: 'Hidden Shelf',
              detail: 'Hides books from your library',
              on: _on,
              onTap: _toggleOn,
            ),
            SlideOpen(
              open: _on,
              children: [
                SwitchRow(
                  key: const Key('hidden-require-unlock'),
                  label: 'Lock Hidden Shelf',
                  on: _locked,
                  onTap: _toggleLock,
                ),
              ],
            ),
          ],
        ),
      ]),
      pageNote('To open Hidden Shelf, touch and hold the Library tab.'),
    ],
  );
}
