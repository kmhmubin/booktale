import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/downloads.dart' show DownloadPrefs, downloadPrefs, setDownloadPrefs;
import '../../src/rust/api/library.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

const _screen = MethodChannel('booktale/screen');
const _intervals = [(6, 'Every 6 Hours'), (12, 'Every 12 Hours'), (24, 'Every Day'), (168, 'Every Week'), (0, 'Never')];

/// Short form for the row ("12 Hours"); the menu says "Every 12 Hours". Figma's 412 pt row fits the long form, a
/// 360 dp phone doesn't.
String intervalLabel(int hours) => switch (hours) {
  0 => 'Never',
  24 => 'Daily',
  168 => 'Weekly',
  _ => '$hours Hours',
};

/// Update Settings (Figma 4.10, 4.30 when notifications are off). ✓ saves and reschedules the background check.
// ponytail: one shelf or All, not several.
Future<void> showUpdateSettings(BuildContext context, {int? checkedAt}) async {
  final shelves = await libraryShelves();
  var s = await updateSettings();
  var notificationsOn = await _screen.invokeMethod<bool>('notificationsOn').catchError((_) => true) ?? true;
  var counts = await updateCounts(settings: s);
  var dl = await downloadPrefs(); // Download New Chapters lives with the download settings (7.16)
  if (!context.mounted) return;

  UpdateSettings copy({
    int? interval,
    bool? wifi,
    bool? charging,
    int? Function()? shelf,
    bool? skipCompleted,
    bool? skipUnstarted,
    bool? notify,
  }) => s.copy(
    interval: interval,
    wifi: wifi,
    charging: charging,
    shelf: shelf,
    skipCompleted: skipCompleted,
    skipUnstarted: skipUnstarted,
    notify: notify,
  );

  await showBtSheet<void>(
    context,
    title: 'Update Settings',
    confirmKey: const Key('update-settings-save'),
    onConfirm: (context) async {
      await setUpdateSettings(settings: s);
      await setDownloadPrefs(prefs: dl);
      await _screen
          .invokeMethod<void>('scheduleUpdates', {
            'hours': s.intervalHours,
            'wifi': s.wifiOnly,
            'charging': s.chargingOnly,
          })
          .catchError((_) {});
      if (context.mounted) Navigator.of(context).pop();
    },
    builder: (context, setState) {
      Future<void> change(UpdateSettings next) async {
        setState(() => s = next);
        final c = await updateCounts(settings: next);
        setState(() => counts = c);
      }

      Future<void> pick<T>(BuildContext row, List<(T, String)> options, T current, void Function(T) onPick) async {
        final v = await showPopover<(T,)>(
          context,
          anchor: rectOf(row),
          width: 220,
          items: (context) => [
            for (final (value, label) in options)
              MenuRow(
                label: label,
                icon: value == current ? 'tick' : null,
                onTap: () => Navigator.of(context).pop((value,)),
              ),
          ],
        );
        if (v != null) onPick(v.$1);
      }

      final p = Palette.of(context);
      final shelf = shelves.where((x) => x.id == s.shelf).firstOrNull;
      Widget value(String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, style: Txt.body.copyWith(color: p.fg2)),
          const SizedBox(width: 8),
          BtIcon('chev-right', size: 15, color: p.fg2),
        ],
      );
      Widget toggle(String key, String label, bool on, UpdateSettings Function(bool) next) => OptionRow(
        key: Key('update-$key'),
        label: label,
        onTap: () => change(next(!on)),
        trailing: BtSwitch(on: on),
      );
      final last = checkedAt == null ? 'Not checked yet' : 'Last checked ${_ago(checkedAt)}';

      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (s.notify && !notificationsOn) ...[
              NotificationsOff(
                onTurnOn: () async {
                  await _screen.invokeMethod<void>('notificationSettings').catchError((_) {});
                  // ponytail: re-read when the sheet is touched next; no lifecycle listener for one card.
                  final on = await _screen.invokeMethod<bool>('notificationsOn').catchError((_) => true) ?? true;
                  setState(() => notificationsOn = on);
                },
              ),
              const SizedBox(height: 14),
            ],
            const MenuLabel('Checking'),
            const SizedBox(height: 14),
            Group(
              children: [
                Builder(
                  builder: (row) => OptionRow(
                    key: const Key('update-interval'),
                    label: 'Check Automatically',
                    onTap: () => pick(row, _intervals, s.intervalHours, (h) => change(copy(interval: h))),
                    trailing: value(intervalLabel(s.intervalHours)),
                  ),
                ),
                toggle('wifi', 'Only on Wi-Fi', s.wifiOnly, (v) => copy(wifi: v)),
                toggle('charging', 'Only While Charging', s.chargingOnly, (v) => copy(charging: v)),
              ],
            ),
            const SizedBox(height: 14),
            const MenuLabel('Which Novels'),
            const SizedBox(height: 14),
            Group(
              children: [
                Builder(
                  builder: (row) => OptionRow(
                    key: const Key('update-shelves'),
                    label: 'Shelves',
                    onTap: () => pick<int?>(
                      row,
                      [(null, 'All'), for (final x in shelves) (x.id, x.name)],
                      s.shelf,
                      (id) => change(copy(shelf: () => id)),
                    ),
                    trailing: value(shelf?.name ?? 'All'),
                  ),
                ),
                toggle('completed', 'Skip Completed Novels', s.skipCompleted, (v) => copy(skipCompleted: v)),
                toggle('unstarted', 'Skip Novels I Haven’t Started', s.skipUnstarted, (v) => copy(skipUnstarted: v)),
              ],
            ),
            const SizedBox(height: 14),
            const MenuLabel('After Checking'),
            const SizedBox(height: 14),
            Group(
              children: [
                toggle('notify', 'Notify About New Chapters', s.notify, (v) => copy(notify: v)),
                OptionRow(
                  key: const Key('update-download'),
                  label: 'Download New Chapters',
                  onTap: () => setState(
                    () => dl = DownloadPrefs(
                      pausedAll: dl.pausedAll,
                      paused: dl.paused,
                      wifiOnly: dl.wifiOnly,
                      parallel: dl.parallel,
                      deleteRead: dl.deleteRead,
                      autoNew: !dl.autoNew,
                      autoShelf: dl.autoShelf,
                      notifyDone: dl.notifyDone,
                    ),
                  ),
                  trailing: BtSwitch(on: dl.autoNew),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '$last · ${counts.$1} of ${counts.$2} novel${counts.$2 == 1 ? '' : 's'} ${counts.$1 == 1 ? 'is' : 'are'} checked.',
                key: const Key('update-counts'),
                style: Txt.caption.copyWith(color: p.fg2),
              ),
            ),
          ],
        ),
      );
    },
  );
}

String _ago(int secs) {
  final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(secs * 1000));
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} hr ago';
  return '${d.inDays}d ago';
}

/// Figma 4.30: the app checks but Android won't show the notification.
class NotificationsOff extends StatelessWidget {
  const NotificationsOff({super.key, required this.onTurnOn});

  final VoidCallback onTurnOn;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      key: const Key('notifications-off'),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          BtIcon('notify', size: 20, color: p.fg2),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Notifications are off', style: Txt.headline.copyWith(color: p.fg)),
                const SizedBox(height: 1),
                Text(
                  'You won’t hear about new chapters. Booktale still checks and shows them here.',
                  style: Txt.footnote.copyWith(color: p.fg2),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          PillButton(label: 'Turn On', height: 36, padding: 16, onTap: onTurnOn),
        ],
      ),
    );
  }
}

extension UpdateSettingsCopy on UpdateSettings {
  UpdateSettings copy({
    int? interval,
    bool? wifi,
    bool? charging,
    int? Function()? shelf,
    bool? skipCompleted,
    bool? skipUnstarted,
    bool? notify,
    bool? notifyProblems,
  }) => UpdateSettings(
    intervalHours: interval ?? intervalHours,
    wifiOnly: wifi ?? wifiOnly,
    chargingOnly: charging ?? chargingOnly,
    shelf: shelf != null ? shelf() : this.shelf,
    skipCompleted: skipCompleted ?? this.skipCompleted,
    skipUnstarted: skipUnstarted ?? this.skipUnstarted,
    notify: notify ?? this.notify,
    notifyProblems: notifyProblems ?? this.notifyProblems,
  );
}
