import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/downloads.dart';
import '../../src/rust/api/library.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../reader/appearance.dart' show ReaderSettingsCopy;
import '../recent/update_settings.dart';
import 'downloads_page.dart' show kickDownloads, sizeOf;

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
  DownloadPrefs? _d;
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
    final d = await downloadPrefs();
    final on = await _screen.invokeMethod<bool>('notificationsOn').catchError((_) => true) ?? true;
    if (mounted) {
      setState(() {
        _s = s;
        _d = d;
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
              if (_d case final d?)
                _SwitchRow(
                  key: const Key('notify-downloads'),
                  label: 'Finished downloads',
                  on: d.notifyDone,
                  onTap: () async {
                    final n = DownloadPrefs(
                      pausedAll: d.pausedAll,
                      paused: d.paused,
                      wifiOnly: d.wifiOnly,
                      parallel: d.parallel,
                      deleteRead: d.deleteRead,
                      autoNew: d.autoNew,
                      autoShelf: d.autoShelf,
                      notifyDone: !d.notifyDone,
                    );
                    setState(() => _d = n);
                    await setDownloadPrefs(prefs: n);
                  },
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

/// Settings › Downloads (Figma 7.50).
class DownloadSettingsPage extends StatefulWidget {
  const DownloadSettingsPage({super.key});

  @override
  State<DownloadSettingsPage> createState() => _DownloadSettingsPageState();
}

class _DownloadSettingsPageState extends State<DownloadSettingsPage> {
  DownloadPrefs? _p;
  List<ShelfItem> _shelves = const [];
  String _using = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await downloadPrefs();
    final shelves = await libraryShelves();
    final books = await deviceBooks();
    if (!mounted) return;
    setState(() {
      _p = p;
      _shelves = shelves;
      _using = sizeOf(books.fold(0, (n, b) => n + b.bytes.toInt()));
    });
  }

  Future<void> _save(DownloadPrefs p) async {
    setState(() => _p = p);
    await setDownloadPrefs(prefs: p);
    await kickDownloads();
  }

  DownloadPrefs _copy({bool? wifiOnly, int? parallel, bool? deleteRead, bool? autoNew, int? Function()? autoShelf}) {
    final p = _p!;
    return DownloadPrefs(
      pausedAll: p.pausedAll,
      paused: p.paused,
      wifiOnly: wifiOnly ?? p.wifiOnly,
      parallel: parallel ?? p.parallel,
      deleteRead: deleteRead ?? p.deleteRead,
      autoNew: autoNew ?? p.autoNew,
      autoShelf: autoShelf != null ? autoShelf() : p.autoShelf,
      notifyDone: p.notifyDone,
    );
  }

  Future<T?> _menu<T>(BuildContext row, List<(T, String)> options, T current) => showPopover<T>(
    context,
    anchor: rectOf(row),
    width: 220,
    items: (context) => [
      for (final (v, label) in options)
        MenuRow(
          label: label,
          trailing: v == current ? const BtIcon('tick', size: 18, color: Paper.accent) : null,
          onTap: () => Navigator.of(context).pop(v),
        ),
    ],
  );

  Widget _value(String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(text, style: Txt.body.copyWith(color: Paper.fg2)),
      const SizedBox(width: 6),
      const BtIcon('chev-right', size: 15, color: Paper.fg2),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final shelfName = p?.autoShelf == null
        ? 'All Novels'
        : _shelves.where((s) => s.id == p!.autoShelf).firstOrNull?.name ?? 'All Novels';
    return TitlePage(
      key: const Key('download-settings-page'),
      children: [
        pageTitle('Downloads'),
        if (p != null) ...[
          pageLabel('New chapters'),
          Panel(
            indent: 16,
            children: [
              _SwitchRow(
                key: const Key('downloads-auto-new'),
                label: 'Download new chapters',
                detail: 'Only for novels on the shelves you pick',
                on: p.autoNew,
                onTap: () => _save(_copy(autoNew: !p.autoNew)),
              ),
              if (p.autoNew)
                Builder(
                  builder: (row) => OptionRow(
                    key: const Key('downloads-auto-shelf'),
                    label: 'Shelves',
                    trailing: _value(shelfName),
                    onTap: () async {
                      final v = await _menu<int>(row, [
                        (-1, 'All Novels'),
                        for (final s in _shelves) (s.id, s.name),
                      ], p.autoShelf ?? -1);
                      if (v != null) _save(_copy(autoShelf: () => v < 0 ? null : v));
                    },
                  ),
                ),
            ],
          ),
          pageNote('Off by default. Downloads stay manual unless you turn this on.'),
          pageLabel('While downloading'),
          Panel(
            indent: 16,
            children: [
              _SwitchRow(
                key: const Key('downloads-wifi'),
                label: 'Only on Wi-Fi',
                on: p.wifiOnly,
                onTap: () => _save(_copy(wifiOnly: !p.wifiOnly)),
              ),
              Builder(
                builder: (row) => OptionRow(
                  key: const Key('downloads-parallel'),
                  label: 'At the same time',
                  trailing: _value('${p.parallel} novel${p.parallel == 1 ? '' : 's'}'),
                  onTap: () async {
                    final v = await _menu<int>(row, [(1, '1 novel'), (2, '2 novels'), (3, '3 novels')], p.parallel);
                    if (v != null) _save(_copy(parallel: v));
                  },
                ),
              ),
            ],
          ),
          pageLabel('After reading'),
          Panel(
            indent: 16,
            children: [
              Builder(
                builder: (row) => OptionRow(
                  key: const Key('downloads-delete-read'),
                  label: 'Delete read chapters',
                  trailing: _value(p.deleteRead ? 'After Reading' : 'Never'),
                  onTap: () async {
                    final v = await _menu<bool>(row, [(false, 'Never'), (true, 'After Reading')], p.deleteRead);
                    if (v != null) _save(_copy(deleteRead: v));
                  },
                ),
              ),
            ],
          ),
          pageLabel('Storage'),
          Panel(
            indent: 16,
            children: [
              OptionRow(
                label: 'Save to',
                trailing: Text('Phone storage', style: Txt.body.copyWith(color: Paper.fg2)),
              ),
              OptionRow(
                label: 'Using',
                trailing: Text(_using, style: Txt.body.copyWith(color: Paper.fg2)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
