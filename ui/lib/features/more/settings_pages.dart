import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../reader/appearance.dart' show ReaderSettingsCopy;
import '../recent/update_settings.dart';

/// Label (+ one line under it) and a switch; the whole row toggles.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({super.key, required this.label, required this.on, required this.onTap, this.detail});

  final String label;
  final String? detail;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    toggled: on,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: detail == null ? 52 : 66,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: Txt.body),
                    if (detail != null) Text(detail!, style: Txt.footnote),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              BtSwitch(on: on),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Settings › Reader (Figma 7.52). The same switches sit in the reader's Customize (3.66).
class ReaderSettingsPage extends StatefulWidget {
  const ReaderSettingsPage({super.key});

  @override
  State<ReaderSettingsPage> createState() => _ReaderSettingsPageState();
}

class _ReaderSettingsPageState extends State<ReaderSettingsPage> {
  ReaderSettings? _s;

  @override
  void initState() {
    super.initState();
    readerSettings().then((s) {
      if (mounted) setState(() => _s = s);
    });
  }

  Future<void> _save(ReaderSettings s) async {
    setState(() => _s = s);
    await setReaderSettings(settings: s);
  }

  Future<void> _tapZones(Rect anchor) async {
    final on = await showPopover<bool>(
      context,
      anchor: anchor,
      width: 220,
      items: (context) => [
        for (final (v, label) in const [(true, 'Left · Right'), (false, 'Off')])
          MenuRow(
            label: label,
            trailing: v == _s!.tapEdges ? const BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(v),
          ),
      ],
    );
    if (on != null) _save(_s!.copy(tapEdges: on));
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return TitlePage(
      key: const Key('reader-settings-page'),
      children: [
        pageTitle('Reader'),
        if (s != null) ...[
          pageLabel('Reading'),
          Panel(
            indent: 16,
            children: [
              _SwitchRow(
                key: const Key('reader-keep-screen-on'),
                label: 'Keep Screen On',
                on: s.keepScreenOn,
                onTap: () => _save(s.copy(keepScreenOn: !s.keepScreenOn)),
              ),
              _SwitchRow(
                key: const Key('reader-volume-keys'),
                label: 'Volume Keys Turn Pages',
                on: s.volumeKeys,
                onTap: () => _save(s.copy(volumeKeys: !s.volumeKeys)),
              ),
              Builder(
                builder: (cx) => OptionRow(
                  key: const Key('reader-tap-zones'),
                  label: 'Tap Zones',
                  onTap: () => _tapZones(rectOf(cx)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.tapEdges ? 'Left · Right' : 'Off', style: Txt.body.copyWith(color: Paper.fg2)),
                      const SizedBox(width: 6),
                      const BtIcon('chev-right', size: 15, color: Paper.fg2),
                    ],
                  ),
                ),
              ),
            ],
          ),
          pageLabel('While Reading'),
          Panel(
            indent: 16,
            children: [
              _SwitchRow(
                key: const Key('reader-show-progress'),
                label: 'Show Progress',
                on: s.showProgress,
                onTap: () => _save(s.copy(showProgress: !s.showProgress)),
              ),
              _SwitchRow(
                key: const Key('reader-hide-status-bar'),
                label: 'Hide Status Bar',
                on: s.hideStatusBar,
                onTap: () => _save(s.copy(hideStatusBar: !s.hideStatusBar)),
              ),
            ],
          ),
          pageNote('Theme, font and text size are changed in the reader. Tap the page, then ••• › Themes & Text.'),
        ],
      ],
    );
  }
}

/// Settings › Notifications (Figma 7.51).
// ponytail: Finished downloads, Backup problems, Reading reminder and Quiet hours join with their features.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> with WidgetsBindingObserver {
  static const _screen = MethodChannel('booktale/screen');
  UpdateSettings? _s;
  bool _systemOn = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from Android's notification settings: show whether they were turned on.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final s = await updateSettings();
    final on = await _screen.invokeMethod<bool>('notificationsOn').catchError((_) => true) ?? true;
    if (mounted) {
      setState(() {
        _s = s;
        _systemOn = on;
      });
    }
  }

  Future<void> _save(UpdateSettings s) async {
    setState(() => _s = s);
    await setUpdateSettings(settings: s);
    // Asking is Android's job; the first switch turned on is the moment it makes sense (Android 13+).
    if ((s.notify || s.notifyProblems) && !_systemOn) {
      await _screen.invokeMethod<void>('askNotifications').catchError((_) {});
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return TitlePage(
      key: const Key('notifications-page'),
      children: [
        pageTitle('Notifications'),
        if (s != null) ...[
          if (!_systemOn && (s.notify || s.notifyProblems)) ...[
            NotificationsOff(onTurnOn: () => _screen.invokeMethod<void>('notificationSettings').catchError((_) {})),
            const SizedBox(height: 4),
          ],
          pageLabel('Tell me about'),
          Panel(
            indent: 16,
            children: [
              _SwitchRow(
                key: const Key('notify-new-chapters'),
                label: 'New chapters',
                detail: 'Grouped by novel',
                on: s.notify,
                onTap: () => _save(s.copy(notify: !s.notify)),
              ),
              _SwitchRow(
                key: const Key('notify-problems'),
                label: 'Update problems',
                detail: 'When a source stops working',
                on: s.notifyProblems,
                onTap: () => _save(s.copy(notifyProblems: !s.notifyProblems)),
              ),
            ],
          ),
          pageNote('Everything also waits in Recent, whether or not it notifies you.'),
        ],
      ],
    );
  }
}
