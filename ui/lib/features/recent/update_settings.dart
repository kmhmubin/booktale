import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/downloads.dart' show DownloadPrefs, downloadPrefs, setDownloadPrefs;
import '../../src/rust/api/library.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../more/settings_pages.dart' show SwitchRow;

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

/// Update Settings (Figma 4.10, 4.30 when notifications are off), from Settings › Updates and Recent's ••• menu.
Future<void> showUpdateSettings(BuildContext context, {int? checkedAt}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => UpdateSettingsPage(checkedAt: checkedAt)));

/// A settings page like the rest of Settings: every change saves at once and reschedules the background check.
// ponytail: one shelf or All, not several.
class UpdateSettingsPage extends StatefulWidget {
  const UpdateSettingsPage({super.key, this.checkedAt});

  final int? checkedAt;

  @override
  State<UpdateSettingsPage> createState() => _UpdateSettingsPageState();
}

class _UpdateSettingsPageState extends State<UpdateSettingsPage> with WidgetsBindingObserver {
  List<ShelfItem> _shelves = const [];
  UpdateSettings? _s;
  DownloadPrefs? _dl; // Download New Chapters lives with the download settings (7.16)
  (int, int) _counts = (0, 0);
  bool _notificationsOn = true;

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

  // Back from Android's notification settings: the card goes once they're on.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _readNotifications();
  }

  Future<void> _readNotifications() async {
    final on = await _screen.invokeMethod<bool>('notificationsOn').catchError((_) => true) ?? true;
    if (mounted) setState(() => _notificationsOn = on);
  }

  Future<void> _load() async {
    final shelves = await libraryShelves();
    final s = await updateSettings();
    final counts = await updateCounts(settings: s);
    final dl = await downloadPrefs();
    await _readNotifications();
    if (!mounted) return;
    setState(() {
      _shelves = shelves;
      _s = s;
      _counts = counts;
      _dl = dl;
    });
  }

  Future<void> _change(UpdateSettings next) async {
    setState(() => _s = next);
    await setUpdateSettings(settings: next);
    await _screen
        .invokeMethod<void>('scheduleUpdates', {
          'hours': next.intervalHours,
          'wifi': next.wifiOnly,
          'charging': next.chargingOnly,
        })
        .catchError((_) {});
    final c = await updateCounts(settings: next);
    if (mounted) setState(() => _counts = c);
  }

  Future<void> _autoDownload() async {
    final d = _dl!;
    final next = DownloadPrefs(
      pausedAll: d.pausedAll,
      paused: d.paused,
      wifiOnly: d.wifiOnly,
      parallel: d.parallel,
      deleteRead: d.deleteRead,
      autoNew: !d.autoNew,
      autoShelf: d.autoShelf,
      notifyDone: d.notifyDone,
    );
    setState(() => _dl = next);
    await setDownloadPrefs(prefs: next);
  }

  Future<void> _pick<T>(Rect anchor, List<(T, String)> options, T current, void Function(T) onPick) async {
    final v = await showPopover<(T,)>(
      context,
      anchor: anchor,
      width: 220,
      items: (context) => [
        for (final (value, label) in options)
          MenuRow(
            label: label,
            trailing: value == current ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop((value,)),
          ),
      ],
    );
    if (v != null) onPick(v.$1);
  }

  Widget _value(String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(text, style: Txt.body.copyWith(color: Paper.fg2)),
      const SizedBox(width: 8),
      BtIcon('chev-right', size: 15, color: Paper.fg2),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final s = _s, dl = _dl;
    if (s == null || dl == null) return const TitlePage(key: Key('update-settings'), children: []);
    final shelf = _shelves.where((x) => x.id == s.shelf).firstOrNull;
    final last = widget.checkedAt == null ? null : 'Last checked ${ago(widget.checkedAt!)}';
    final n = _counts.$2;
    final counted = '${_counts.$1} of $n novel${n == 1 ? '' : 's'} ${_counts.$1 == 1 ? 'is' : 'are'} checked.';
    return TitlePage(
      key: const Key('update-settings'),
      children: [
        pageTitle('Updates', 'Finds new chapters and lists them in Recent.'),
        if (s.notify && !_notificationsOn) ...[
          NotificationsOff(onTurnOn: () => _screen.invokeMethod<void>('notificationSettings').catchError((_) {})),
          const SizedBox(height: 4),
        ],
        pageLabel('Checking'),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            Builder(
              builder: (row) => OptionRow(
                key: const Key('update-interval'),
                label: 'Check Automatically',
                onTap: () => _pick(rectOf(row), _intervals, s.intervalHours, (h) => _change(s.copy(interval: h))),
                trailing: _value(intervalLabel(s.intervalHours)),
              ),
            ),
            SwitchRow(
              key: const Key('update-wifi'),
              label: 'Wi-Fi Only',
              on: s.wifiOnly,
              onTap: () => _change(s.copy(wifi: !s.wifiOnly)),
            ),
            SwitchRow(
              key: const Key('update-charging'),
              label: 'Only While Charging',
              on: s.chargingOnly,
              onTap: () => _change(s.copy(charging: !s.chargingOnly)),
            ),
          ],
        ),
        pageLabel('Which Novels'),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            Builder(
              builder: (row) => OptionRow(
                key: const Key('update-shelves'),
                label: 'Shelves',
                onTap: () => _pick<int?>(
                  rectOf(row),
                  [(null, l10n.allNovels), for (final x in _shelves) (x.id, x.name)],
                  s.shelf,
                  (id) => _change(s.copy(shelf: () => id)),
                ),
                trailing: _value(shelf?.name ?? l10n.allNovels),
              ),
            ),
            SwitchRow(
              key: const Key('update-completed'),
              label: 'Skip Completed Novels',
              on: s.skipCompleted,
              onTap: () => _change(s.copy(skipCompleted: !s.skipCompleted)),
            ),
            SwitchRow(
              key: const Key('update-unstarted'),
              label: 'Skip Novels I Haven’t Started',
              on: s.skipUnstarted,
              onTap: () => _change(s.copy(skipUnstarted: !s.skipUnstarted)),
            ),
          ],
        ),
        if (n > 0 || last != null)
          KeyedSubtree(key: const Key('update-counts'), child: pageNote([?last, if (n > 0) counted].join(' · '))),
        pageLabel('After Checking'),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            SwitchRow(
              key: const Key('update-notify'),
              label: 'Notify About New Chapters',
              on: s.notify,
              onTap: () => _change(s.copy(notify: !s.notify)),
            ),
            SwitchRow(
              key: const Key('update-download'),
              label: 'Download New Chapters',
              on: dl.autoNew,
              onTap: _autoDownload,
            ),
          ],
        ),
      ],
    );
  }
}

/// "just now", "5 min ago", "9h ago", "3d ago".
String ago(int secs) {
  final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(secs * 1000));
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours}h ago';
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
                  'New chapters still show in Recent.',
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
