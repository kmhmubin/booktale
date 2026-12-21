import 'package:flutter/services.dart';
import '../../l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/downloads.dart';
import '../../src/rust/api/library.dart';
import '../../src/rust/api/stats.dart' show statsView, StatsRange;
import 'stats_page.dart' show tzOffset;
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/look.dart';
import '../../theme/paper.dart';
import 'settings_extras.dart' show AppIconPage, appIcon, einkOn, showEinkSheet;
import '../reader/appearance.dart' show ReaderSettingsCopy;
import '../recent/update_settings.dart';
import 'booktale_folder.dart';
import 'downloads_page.dart' show kickDownloads, sizeOf;

/// Label (+ one line under it) and a switch; the whole row toggles.
class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.label, required this.on, required this.onTap, this.detail});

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
        for (final (v, label) in [(true, l10n.leftRight), (false, l10n.off)])
          MenuRow(
            label: label,
            trailing: v == _s!.tapEdges ? BtIcon('tick', size: 18, color: Paper.accent) : null,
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
        pageTitle(l10n.reader),
        if (s != null) ...[
          pageLabel(l10n.reading),
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('reader-keep-screen-on'),
                label: l10n.keepScreenOn,
                on: s.keepScreenOn,
                onTap: () => _save(s.copy(keepScreenOn: !s.keepScreenOn)),
              ),
              SwitchRow(
                key: const Key('reader-volume-keys'),
                label: l10n.volumeKeysTurnPages,
                on: s.volumeKeys,
                onTap: () => _save(s.copy(volumeKeys: !s.volumeKeys)),
              ),
              Builder(
                builder: (cx) => OptionRow(
                  key: const Key('reader-tap-zones'),
                  label: l10n.tapZones,
                  onTap: () => _tapZones(rectOf(cx)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.tapEdges ? l10n.leftRight : l10n.off, style: Txt.body.copyWith(color: Paper.fg2)),
                      const SizedBox(width: 6),
                      BtIcon('chev-right', size: 15, color: Paper.fg2),
                    ],
                  ),
                ),
              ),
            ],
          ),
          pageLabel(l10n.whileReading),
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('reader-show-progress'),
                label: l10n.showProgress,
                on: s.showProgress,
                onTap: () => _save(s.copy(showProgress: !s.showProgress)),
              ),
              SwitchRow(
                key: const Key('reader-hide-status-bar'),
                label: l10n.hideStatusBar,
                on: s.hideStatusBar,
                onTap: () => _save(s.copy(hideStatusBar: !s.hideStatusBar)),
              ),
            ],
          ),
          pageNote(l10n.themeFontAndTextSizeAre),
        ],
      ],
    );
  }
}

/// Settings › Notifications (Figma 7.51).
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
  NotifyPrefs _n = const NotifyPrefs();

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
    final n = await NotifyPrefs.load();
    if (mounted) {
      setState(() {
        _s = s;
        _d = d;
        _systemOn = on;
        _n = n;
      });
    }
  }

  Future<void> _saveN(NotifyPrefs n) async {
    final turnedOn = n.reminder >= 0 && _n.reminder < 0;
    setState(() => _n = n);
    await n.save();
    if (turnedOn && !_systemOn) {
      await _screen.invokeMethod<void>('askNotifications').catchError((_) {});
      _load();
    }
  }

  Future<int?> _timeMenu(Rect anchor, List<int> times, int now) => showPopover<int>(
    context,
    anchor: anchor,
    width: 180,
    items: (context) => [
      for (final t in times)
        MenuRow(
          key: Key('time-$t'),
          label: clockTime(t),
          trailing: t == now ? BtIcon('tick', size: 18, color: Paper.accent) : null,
          onTap: () => Navigator.of(context).pop(t),
        ),
    ],
  );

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
        pageTitle(l10n.notifications),
        if (s != null) ...[
          if (!_systemOn && (s.notify || s.notifyProblems)) ...[
            NotificationsOff(onTurnOn: () => _screen.invokeMethod<void>('notificationSettings').catchError((_) {})),
            const SizedBox(height: 4),
          ],
          pageLabel(l10n.tellMeAbout),
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('notify-new-chapters'),
                label: l10n.newChapters,
                detail: l10n.groupedByNovel,
                on: s.notify,
                onTap: () => _save(s.copy(notify: !s.notify)),
              ),
              if (_d case final d?)
                SwitchRow(
                  key: const Key('notify-downloads'),
                  label: l10n.finishedDownloads,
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
              SwitchRow(
                key: const Key('notify-problems'),
                label: l10n.updateProblems,
                detail: l10n.whenASourceStopsWorking,
                on: s.notifyProblems,
                onTap: () => _save(s.copy(notifyProblems: !s.notifyProblems)),
              ),
              SwitchRow(
                key: const Key('notify-backup'),
                label: l10n.backupProblems,
                on: _n.backup,
                onTap: () => _saveN(_n.copy(backup: !_n.backup)),
              ),
              SwitchRow(
                key: const Key('notify-reminder'),
                label: l10n.readingReminder,
                detail: _n.reminder < 0
                    ? l10n.onceADayAtTheTime
                    : 'Every day at ${clockTime(_n.reminder)}',
                on: _n.reminder >= 0,
                onTap: () => _saveN(_n.copy(reminder: _n.reminder < 0 ? 21 * 60 : -1)),
              ),
              if (_n.reminder >= 0)
                Builder(
                  builder: (cx) => OptionRow(
                    key: const Key('notify-reminder-time'),
                    label: l10n.remindMeAt,
                    trailing: _chevValue(clockTime(_n.reminder)),
                    onTap: () async {
                      final t = await _timeMenu(rectOf(cx), NotifyPrefs.reminderTimes, _n.reminder);
                      if (t != null) _saveN(_n.copy(reminder: t));
                    },
                  ),
                ),
            ],
          ),
          pageLabel(l10n.quiet),
          Panel(
            indent: 16,
            children: [
              OptionRow(
                key: const Key('notify-quiet'),
                label: l10n.quietHours,
                trailing: _chevValue(
                  _n.quietFrom < 0 ? l10n.off : '${clockTime(_n.quietFrom)} – ${clockTime(_n.quietTo)}',
                ),
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const QuietHoursPage()));
                  _load();
                },
              ),
            ],
          ),
          pageNote(l10n.noSoundsOrBannersDuringQuiet),
        ],
      ],
    );
  }
}

Widget _chevValue(String value) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Text(value, style: Txt.body.copyWith(color: Paper.fg2)),
    const SizedBox(width: 6),
    BtIcon('chev-right', size: 16, color: Paper.fg2),
  ],
);

/// "9 PM", "7:30 AM" for minutes after midnight.
String clockTime(int m) {
  final h = m ~/ 60 % 24, min = m % 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12${min == 0 ? '' : ':${min.toString().padLeft(2, '0')}'} ${h < 12 ? 'AM' : 'PM'}';
}

/// Backup problems, Reading reminder, Quiet hours (Figma 7.51). Android keeps them: its workers read them
/// without the app open. Minutes after midnight; -1 = off.
class NotifyPrefs {
  const NotifyPrefs({this.backup = true, this.reminder = -1, this.quietFrom = -1, this.quietTo = 7 * 60});

  final bool backup;
  final int reminder, quietFrom, quietTo;

  static const reminderTimes = [7 * 60, 8 * 60, 12 * 60, 18 * 60, 20 * 60, 21 * 60, 22 * 60, 23 * 60];
  static const _channel = MethodChannel('booktale/screen');

  static Future<NotifyPrefs> load() async {
    final m = await _channel.invokeMapMethod<String, Object?>('notifyPrefs').catchError((_) => null);
    if (m == null) return const NotifyPrefs();
    return NotifyPrefs(
      backup: m['backup'] != false,
      reminder: m['reminder'] as int? ?? -1,
      quietFrom: m['quietFrom'] as int? ?? -1,
      quietTo: m['quietTo'] as int? ?? 7 * 60,
    );
  }

  Future<void> save() => _channel
      .invokeMethod<void>('setNotifyPrefs', {
        'backup': backup,
        'reminder': reminder,
        'quietFrom': quietFrom,
        'quietTo': quietTo,
      })
      .catchError((_) {});

  NotifyPrefs copy({bool? backup, int? reminder, int? quietFrom, int? quietTo}) => NotifyPrefs(
    backup: backup ?? this.backup,
    reminder: reminder ?? this.reminder,
    quietFrom: quietFrom ?? this.quietFrom,
    quietTo: quietTo ?? this.quietTo,
  );
}

/// Settings › Notifications › Quiet hours: on, from, until.
class QuietHoursPage extends StatefulWidget {
  const QuietHoursPage({super.key});

  @override
  State<QuietHoursPage> createState() => _QuietHoursPageState();
}

class _QuietHoursPageState extends State<QuietHoursPage> {
  NotifyPrefs? _n;
  var _from = 22 * 60; // kept while off, so turning on again restores it

  @override
  void initState() {
    super.initState();
    NotifyPrefs.load().then((n) {
      if (!mounted) return;
      setState(() {
        _n = n;
        if (n.quietFrom >= 0) _from = n.quietFrom;
      });
    });
  }

  Future<void> _save(NotifyPrefs n) async {
    setState(() => _n = n);
    await n.save();
  }

  Future<void> _pick(Rect anchor, List<int> times, int now, NotifyPrefs Function(int) apply) async {
    final t = await showPopover<int>(
      context,
      anchor: anchor,
      width: 180,
      items: (context) => [
        for (final t in times)
          MenuRow(
            key: Key('time-$t'),
            label: clockTime(t),
            trailing: t == now ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(t),
          ),
      ],
    );
    if (t != null) _save(apply(t));
  }

  @override
  Widget build(BuildContext context) {
    final n = _n;
    return TitlePage(
      key: const Key('quiet-page'),
      children: [
        pageTitle(l10n.quietHours2),
        if (n != null)
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('quiet-on'),
                label: l10n.quietHours,
                on: n.quietFrom >= 0,
                onTap: () => _save(n.copy(quietFrom: n.quietFrom >= 0 ? -1 : _from)),
              ),
              if (n.quietFrom >= 0) ...[
                Builder(
                  builder: (cx) => OptionRow(
                    key: const Key('quiet-from'),
                    label: l10n.from,
                    trailing: _chevValue(clockTime(n.quietFrom)),
                    onTap: () => _pick(rectOf(cx), const [20 * 60, 21 * 60, 22 * 60, 23 * 60, 0], n.quietFrom, (t) {
                      _from = t;
                      return n.copy(quietFrom: t);
                    }),
                  ),
                ),
                Builder(
                  builder: (cx) => OptionRow(
                    key: const Key('quiet-to'),
                    label: l10n.until,
                    trailing: _chevValue(clockTime(n.quietTo)),
                    onTap: () => _pick(
                      rectOf(cx),
                      const [5 * 60, 6 * 60, 7 * 60, 8 * 60, 9 * 60],
                      n.quietTo,
                      (t) => n.copy(quietTo: t),
                    ),
                  ),
                ),
              ],
            ],
          ),
        pageNote(l10n.noSoundsOrBannersDuringQuiet),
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
  bool _onCard = false;

  /// The Booktale folder ("Documents/Booktale"); null: inside the app.
  String? _folder;

  /// Where the folder sits ("Documents"): the row already says Booktale Folder, and the full path doesn't fit.
  String get _folderPlace {
    final f = _folder;
    if (f == null) return 'Inside the App';
    final place = f.replaceFirst(RegExp(r'/?Booktale$'), '');
    return place.isEmpty ? 'Phone storage' : place;
  }

  Future<void> _folderMenu(Rect anchor) async {
    final pick = await showPopover<bool>(
      context,
      anchor: anchor,
      width: 250,
      items: (context) => [
        MenuRow(
          key: const Key('folder-choose'),
          label: _folder == null ? 'Choose Folder…' : 'Choose Another Folder…',
          onTap: () => Navigator.of(context).pop(true),
        ),
        if (_folder != null)
          MenuRow(
            key: const Key('folder-inside'),
            label: 'Keep Inside the App',
            detail: 'Files are removed with the app',
            onTap: () => Navigator.of(context).pop(false),
          ),
      ],
    );
    if (pick == null || !mounted) return;
    final moved = pick ? await chooseBooktaleFolder(context) : await keepInsideApp(context);
    if (moved) _load();
  }

  /// Phone storage or the SD card; downloaded chapters move with the choice.
  Future<void> _saveToMenu(Rect anchor) async {
    final card = await const MethodChannel('booktale/screen').invokeMethod<String>('sdCard').catchError((_) => null);
    if (!mounted) return;
    final pick = await showPopover<bool>(
      context,
      anchor: anchor,
      width: 230,
      items: (context) => [
        MenuRow(
          key: const Key('save-to-phone'),
          label: l10n.phoneStorage,
          trailing: _onCard ? null : BtIcon('tick', size: 18, color: Paper.accent),
          onTap: () => Navigator.of(context).pop(false),
        ),
        MenuRow(
          key: const Key('save-to-card'),
          label: l10n.sdCard,
          detail: card == null ? l10n.noSdCardInThisPhone : null,
          trailing: _onCard ? BtIcon('tick', size: 18, color: Paper.accent) : null,
          onTap: card == null ? null : () => Navigator.of(context).pop(true),
        ),
      ],
    );
    if (pick == null || pick == _onCard) return;
    if (!mounted) return;
    Toast.show(context, 'Moving downloads…', icon: 'download');
    try {
      await setContentDir(dir: pick ? card : null);
      if (!mounted) return;
      setState(() => _onCard = pick);
      Toast.show(context, pick ? 'Downloads are on the SD card' : 'Downloads are on the phone', icon: 'check-circle');
    } catch (_) {
      if (mounted) Toast.show(context, l10n.couldntMoveDownloadsTheyreStillWhere);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await downloadPrefs();
    final shelves = await libraryShelves();
    final books = await deviceBooks();
    final card = await contentDir();
    final folder = await folderWhere();
    if (!mounted) return;
    setState(() {
      _p = p;
      _shelves = shelves;
      _using = sizeOf(books.fold(0, (n, b) => n + b.bytes.toInt()));
      _onCard = card != null;
      _folder = folder;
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
          trailing: v == current ? BtIcon('tick', size: 18, color: Paper.accent) : null,
          onTap: () => Navigator.of(context).pop(v),
        ),
    ],
  );

  Widget _value(String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(text, style: Txt.body.copyWith(color: Paper.fg2)),
      const SizedBox(width: 6),
      BtIcon('chev-right', size: 15, color: Paper.fg2),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final shelfName = p?.autoShelf == null
        ? l10n.allNovels
        : _shelves.where((s) => s.id == p!.autoShelf).firstOrNull?.name ?? l10n.allNovels;
    return TitlePage(
      key: const Key('download-settings-page'),
      children: [
        pageTitle(l10n.downloads),
        if (p != null) ...[
          pageLabel(l10n.newChapters),
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('downloads-auto-new'),
                label: l10n.downloadNewChapters,
                detail: l10n.onlyForNovelsOnTheShelves,
                on: p.autoNew,
                onTap: () => _save(_copy(autoNew: !p.autoNew)),
              ),
              if (p.autoNew)
                Builder(
                  builder: (row) => OptionRow(
                    key: const Key('downloads-auto-shelf'),
                    label: l10n.shelves,
                    trailing: _value(shelfName),
                    onTap: () async {
                      final v = await _menu<int>(row, [
                        (-1, l10n.allNovels),
                        for (final s in _shelves) (s.id, s.name),
                      ], p.autoShelf ?? -1);
                      if (v != null) _save(_copy(autoShelf: () => v < 0 ? null : v));
                    },
                  ),
                ),
            ],
          ),
          pageNote(l10n.offByDefaultDownloadsStayManual),
          pageLabel(l10n.whileDownloading),
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('downloads-wifi'),
                label: l10n.onlyOnWiFi,
                on: p.wifiOnly,
                onTap: () => _save(_copy(wifiOnly: !p.wifiOnly)),
              ),
              Builder(
                builder: (row) => OptionRow(
                  key: const Key('downloads-parallel'),
                  label: l10n.atTheSameTime,
                  trailing: _value('${p.parallel} novel${p.parallel == 1 ? '' : 's'}'),
                  onTap: () async {
                    final v = await _menu<int>(row, [(1, '1 novel'), (2, '2 novels'), (3, '3 novels')], p.parallel);
                    if (v != null) _save(_copy(parallel: v));
                  },
                ),
              ),
            ],
          ),
          pageLabel(l10n.afterReading),
          Panel(
            indent: 16,
            children: [
              Builder(
                builder: (row) => OptionRow(
                  key: const Key('downloads-delete-read'),
                  label: l10n.deleteReadChapters,
                  trailing: _value(p.deleteRead ? l10n.afterReading2 : l10n.never),
                  onTap: () async {
                    final v = await _menu<bool>(row, [(false, l10n.never), (true, l10n.afterReading2)], p.deleteRead);
                    if (v != null) _save(_copy(deleteRead: v));
                  },
                ),
              ),
            ],
          ),
          pageLabel(l10n.storage),
          Panel(
            indent: 16,
            children: [
              Builder(
                builder: (cx) => OptionRow(
                  key: const Key('booktale-folder'),
                  label: 'Booktale Folder',
                  trailing: _chevValue(_folderPlace),
                  onTap: () => _folderMenu(rectOf(cx)),
                ),
              ),
              // With a Booktale folder, its place (phone or SD card) is where downloads go.
              if (_folder == null)
                Builder(
                  builder: (cx) => OptionRow(
                    key: const Key('downloads-save-to'),
                    label: l10n.saveTo,
                    trailing: _chevValue(_onCard ? l10n.sdCard : l10n.phoneStorage),
                    onTap: () => _saveToMenu(rectOf(cx)),
                  ),
                ),
              OptionRow(
                label: l10n.using,
                trailing: Text(_using, style: Txt.body.copyWith(color: Paper.fg2)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Settings › Appearance (Figma 7.45): Light / Dark / Match System, the four themes, text and motion, and how
/// novel pages look.
class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key});

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  static const _modes = ['light', 'dark', 'system'];
  int _best = 0; // best streak: earned themes show (Figma 7.14)

  @override
  void initState() {
    super.initState();
    statsView(range: StatsRange.week, offsetMinutes: tzOffset).then((v) {
      if (mounted) setState(() => _best = v.bestStreak);
    }).catchError((_) {});
  }

  static Map<String, (String, String)> get _names => {
    'paper': (l10n.paper, l10n.midnight),
    'mist': (l10n.mist, l10n.mistDark),
    'sage': (l10n.sage, l10n.sageDark),
    'harbor': (l10n.harbor, l10n.harborDark),
    'nightink': ('Night Ink', ''),
    'golden': ('Golden Pages', 'Golden Dark'),
  };

  Future<void> _set({String? theme, String? mode}) async {
    await appLook.set(theme: theme, mode: mode);
    if (mounted) setState(() {});
  }

  Future<void> _textSizeMenu(Rect anchor) async {
    final picked = await showPopover<(double?,)>(
      context,
      anchor: anchor,
      width: 220,
      items: (context) => [
        for (final MapEntry(key: x, value: label) in AppLook.textScales.entries)
          MenuRow(
            key: Key('text-size-${x ?? 'phone'}'),
            label: label,
            trailing: x == appLook.textScale ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop((x,)),
          ),
      ],
    );
    if (picked == null) return;
    await appLook.setTextScale(picked.$1);
    if (mounted) setState(() {});
  }

  /// Novel page (Figma 7.45): Tint from cover, Show Similar tab; both off for a calmer page.
  Future<void> _novelPref(String key) async {
    await setAppPref(
      key: key,
      value: appPref(key: key) == 'on' ? '' : 'on',
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('appearance-page'),
    children: [
      pageTitle(l10n.appearance),
      Segments(
        key: const Key('appearance-mode'),
        labels: [l10n.light, l10n.dark, l10n.matchSystem],
        index: _modes.indexOf(appLook.mode),
        onChanged: (i) => _set(mode: _modes[i]),
      ),
      pageLabel(l10n.theme),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 14,
        crossAxisSpacing: 12,
        childAspectRatio: 0.98,
        children: [
          for (final MapEntry(key: id, value: (name, dark)) in _names.entries)
            if (_best >= (Tokens.rewards[id] ?? 0) || appLook.theme == id)
              _ThemeCard(
                key: Key('theme-$id'),
                tokens: Paper.t.dark ? Tokens.themes[id]!.$2 : Tokens.themes[id]!.$1,
                name: name,
                detail: dark.isEmpty ? 'Always dark' : '$dark when dark',
                on: appLook.theme == id,
                onTap: () => _set(theme: id),
              ),
        ],
      ),
      const SizedBox(height: 22),
      Panel(
        indent: 16,
        radius: 20,
        children: [
          OptionRow(
            key: const Key('appearance-icon'),
            label: l10n.appIcon,
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AppIconPage()));
              if (mounted) setState(() {});
            },
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(appIcon, style: Txt.body.copyWith(color: Paper.fg2)),
                const SizedBox(width: 8),
                BtIcon('chev-right', size: 15, color: Paper.fg2),
              ],
            ),
          ),
          Builder(
            builder: (cx) => OptionRow(
              key: const Key('appearance-text-size'),
              label: l10n.textSize,
              onTap: () => _textSizeMenu(rectOf(cx)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(AppLook.textScales[appLook.textScale]!, style: Txt.body.copyWith(color: Paper.fg2)),
                  const SizedBox(width: 8),
                  BtIcon('chev-right', size: 15, color: Paper.fg2),
                ],
              ),
            ),
          ),
          SwitchRow(
            key: const Key('appearance-reduce-motion'),
            label: l10n.reduceMotion,
            on: appLook.reduceMotion,
            onTap: () async {
              await appLook.setReduceMotion(!appLook.reduceMotion);
              if (mounted) setState(() {});
            },
          ),
          SwitchRow(
            key: const Key('appearance-pure-black'),
            label: l10n.pureBlackWhenDark,
            detail: l10n.savesBatteryOnOledScreens,
            on: appLook.pureBlack,
            onTap: () async {
              await appLook.setPureBlack(!appLook.pureBlack);
              if (mounted) setState(() {});
            },
          ),
          SwitchRow(
            key: const Key('appearance-eink'),
            label: l10n.eInkScreen,
            detail: l10n.blackAndWhitePageTurnsNo,
            on: einkOn,
            onTap: () async {
              if (await showEinkSheet(context) && mounted) setState(() {});
            },
          ),
        ],
      ),
      pageLabel(l10n.novelPage),
      Panel(
        indent: 16,
        radius: 20,
        children: [
          SwitchRow(
            key: const Key('appearance-tint'),
            label: l10n.tintFromCover,
            detail: l10n.coloursEachNovelPageFromIts,
            on: appPref(key: 'novel.tint') == 'on',
            onTap: () => _novelPref('novel.tint'),
          ),
          SwitchRow(
            key: const Key('appearance-similar'),
            label: l10n.showSimilarTab,
            detail: l10n.similarNovelsUnderTheDescription,
            on: appPref(key: 'novel.similar') == 'on',
            onTap: () => _novelPref('novel.similar'),
          ),
        ],
      ),
      pageNote(l10n.bothAreOffForACalmer),
    ],
  );
}

/// A small picture of a theme: a card with two lines, a pill and the accent dot.
class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    super.key,
    required this.tokens,
    required this.name,
    required this.detail,
    required this.on,
    required this.onTap,
  });

  final Tokens tokens;
  final String name, detail;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = tokens;
    Widget bar(double w, Color c) => Container(
      width: w,
      height: 5,
      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
    );
    return Semantics(
      button: true,
      selected: on,
      label: name,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: t.bg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: on ? Paper.accent : Paper.sep, width: on ? 2 : 1),
                ),
                child: Stack(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(10)),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              bar(70, t.fg.withValues(alpha: 0.7)),
                              const SizedBox(height: 5),
                              bar(46, t.fg2.withValues(alpha: 0.5)),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                height: 22,
                                decoration: BoxDecoration(color: t.inverse, borderRadius: BorderRadius.circular(11)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (on)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Container(
                          width: 20,
                          height: 20,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                          child: BtIcon('tick', size: 13, color: Paper.onInverse),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(name, style: Txt.headline),
            Text(detail, style: Txt.footnote),
          ],
        ),
      ),
    );
  }
}
