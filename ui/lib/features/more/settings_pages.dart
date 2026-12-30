import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/downloads.dart';
import '../../src/rust/api/library.dart';
import '../../src/rust/api/stats.dart' show statsView, StatsRange;
import 'stats_page.dart' show tzOffset;
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/liquid.dart';
import '../../theme/look.dart';
import '../../theme/paper.dart';
import 'settings_extras.dart' show AppIconArt, appIcon, appIcons, einkOn, pickAppIcon, showEinkSheet;
import '../recent/update_settings.dart';
import 'downloads_page.dart' show kickDownloads;
import 'settings_parts.dart';

export 'settings_parts.dart';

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

  // Kept while off, so turning one on again brings its time back, and its row doesn't change while it slides shut.
  var _remindAt = 21 * 60, _quietFrom = 22 * 60;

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
        if (n.reminder >= 0) _remindAt = n.reminder;
        if (n.quietFrom >= 0) _quietFrom = n.quietFrom;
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
    final s = _s, d = _d;
    return TitlePage(
      key: const Key('notifications-page'),
      children: [
        pageTitle(l10n.notifications),
        if (s != null && d != null) ...[
          if (!_systemOn && (s.notify || s.notifyProblems)) ...[
            NotificationsOff(onTurnOn: () => _screen.invokeMethod<void>('notificationSettings').catchError((_) {})),
            cardGap,
          ],
          card([
            SwitchRow(
              key: const Key('notify-new-chapters'),
              label: l10n.newChapters,
              on: s.notify,
              onTap: () => _save(s.copy(notify: !s.notify)),
            ),
            SwitchRow(
              key: const Key('notify-downloads'),
              label: l10n.finishedDownloads,
              on: d.notifyDone,
              onTap: () async {
                final n = d.copy(notifyDone: !d.notifyDone);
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
          ]),
          cardGap,
          card([
            Column(
              children: [
                SwitchRow(
                  key: const Key('notify-reminder'),
                  label: l10n.readingReminder,
                  detail: 'Once a day',
                  on: _n.reminder >= 0,
                  onTap: () => _saveN(_n.copy(reminder: _n.reminder < 0 ? _remindAt : -1)),
                ),
                SlideOpen(
                  open: _n.reminder >= 0,
                  children: [
                    _time('notify-reminder-time', l10n.remindMeAt, NotifyPrefs.reminderTimes, _remindAt, (t) {
                      _remindAt = t;
                      _saveN(_n.copy(reminder: t));
                    }),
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
                  key: const Key('notify-quiet'),
                  label: 'Quiet Hours',
                  detail: 'No sounds or pop-ups',
                  on: _n.quietFrom >= 0,
                  onTap: () => _saveN(_n.copy(quietFrom: _n.quietFrom < 0 ? _quietFrom : -1)),
                ),
                SlideOpen(
                  open: _n.quietFrom >= 0,
                  children: [
                    _time('quiet-from', l10n.from, const [20 * 60, 21 * 60, 22 * 60, 23 * 60, 0], _quietFrom, (t) {
                      _quietFrom = t;
                      _saveN(_n.copy(quietFrom: t));
                    }),
                    _time(
                      'quiet-to',
                      l10n.until,
                      const [5 * 60, 6 * 60, 7 * 60, 8 * 60, 9 * 60],
                      _n.quietTo,
                      (t) => _saveN(_n.copy(quietTo: t)),
                    ),
                  ],
                ),
              ],
            ),
          ]),
        ],
      ],
    );
  }

  Widget _time(String key, String label, List<int> times, int now, ValueChanged<int> onPick) => PickRow<int>(
    key: Key(key),
    label: label,
    options: [for (final t in times) (t, clockTime(t))],
    value: now,
    shown: clockTime(now),
    keys: 'time',
    width: 180,
    onPick: onPick,
  );
}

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

/// Settings › Downloads (Figma 7.50). Where files go is in Storage; which new chapters to get is in New Chapters.
class DownloadSettingsPage extends StatefulWidget {
  const DownloadSettingsPage({super.key});

  @override
  State<DownloadSettingsPage> createState() => _DownloadSettingsPageState();
}

class _DownloadSettingsPageState extends State<DownloadSettingsPage> {
  DownloadPrefs? _p;

  @override
  void initState() {
    super.initState();
    downloadPrefs().then((p) => mounted ? setState(() => _p = p) : null);
  }

  Future<void> _save(DownloadPrefs p) async {
    setState(() => _p = p);
    await setDownloadPrefs(prefs: p);
    await kickDownloads();
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    return TitlePage(
      key: const Key('download-settings-page'),
      children: [
        pageTitle('Downloads'),
        if (p != null)
          card([
            SwitchRow(
              key: const Key('downloads-wifi'),
              label: 'Wi-Fi Only',
              on: p.wifiOnly,
              onTap: () => _save(p.copy(wifiOnly: !p.wifiOnly)),
            ),
            PickRow<int>(
              key: const Key('downloads-parallel'),
              label: 'Novels at Once',
              options: const [(1, '1'), (2, '2'), (3, '3')],
              value: p.parallel,
              onPick: (n) => _save(p.copy(parallel: n)),
            ),
            SwitchRow(
              key: const Key('downloads-delete-read'),
              label: 'Delete Chapters I’ve Read',
              on: p.deleteRead,
              onTap: () => _save(p.copy(deleteRead: !p.deleteRead)),
            ),
          ]),
      ],
    );
  }
}

/// Theme names by id. Night Ink and Golden Pages are streak rewards.
Map<String, String> get themeNames => {
  'paper': l10n.paper,
  'mist': l10n.mist,
  'sage': l10n.sage,
  'harbor': l10n.harbor,
  'nightink': 'Night Ink',
  'golden': 'Golden Pages',
};

/// Settings › Appearance (Figma 7.45): theme with light or dark, app icon, novel pages, accessibility. Every choice is
/// in view; only a theme row with earned themes in it scrolls sideways.
class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key});

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  int _best = 0; // best streak: earned themes show (Figma 7.14)
  final _row = ScrollController();
  final _themes = {for (final id in themeNames.keys) id: GlobalKey()};

  @override
  void initState() {
    super.initState();
    statsView(range: StatsRange.week, offsetMinutes: tzOffset)
        .then((v) {
          if (mounted) setState(() => _best = v.bestStreak);
        })
        .catchError((_) {})
        .whenComplete(() => WidgetsBinding.instance.addPostFrameCallback((_) => _show(Duration.zero)));
  }

  @override
  void dispose() {
    _row.dispose();
    super.dispose();
  }

  /// The chosen theme into the middle of its row; the page itself stays where it is.
  void _show(Duration duration) {
    final theme = _themes[appLook.theme]?.currentContext?.findRenderObject();
    if (!mounted || !_row.hasClients || theme == null) return;
    _row.position.ensureVisible(theme, alignment: 0.5, duration: duration, curve: Motion.curve);
  }

  Future<void> _set({String? theme, String? mode}) async {
    if (theme == appLook.theme || mode == appLook.mode) return;
    fadeLook(context);
    final saved = appLook.set(theme: theme, mode: mode);
    setState(() {});
    if (theme != null) _show(Motion.drop);
    await saved;
  }

  /// Novel page (Figma 7.45): Tint from cover, Show Similar tab; both off for a calmer page.
  Future<void> _novelPref(String key) async {
    await setAppPref(
      key: key,
      value: appPref(key: key) == 'on' ? '' : 'on',
    );
    if (mounted) setState(() {});
  }

  Future<void> _icon(String name) async {
    if (await pickAppIcon(context, name) && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final themes = [
      for (final MapEntry(key: id, value: name) in themeNames.entries)
        if (_best >= (Tokens.rewards[id] ?? 0) || appLook.theme == id) (id, name),
    ];
    final (light, dark) = Tokens.themes[appLook.theme] ?? Tokens.themes['paper']!;
    final alwaysDark = light == dark;
    final modes = [('system', l10n.matchSystem), ('light', l10n.light), ('dark', l10n.dark)];
    // With earned themes in it the row is wider than a phone: larger pictures, the next one peeking in.
    final width = themes.length > 4 ? 80.0 : 68.0; // four fill a 360 wide phone exactly
    return TitlePage(
      key: const Key('appearance-page'),
      glow: true,
      children: [
        pageTitle(l10n.appearance),
        pageHead(l10n.theme),
        Panel(
          indent: 16,
          radius: 20,
          color: Paper.panel.withValues(alpha: 0.86), // the glow reaches into it
          children: [
            LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                controller: _row,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 13),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: box.maxWidth - 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    spacing: themes.length > 4 ? 8 : 0,
                    children: [
                      for (final (id, name) in themes)
                        KeyedSubtree(
                          key: _themes[id],
                          child: PickTile(
                            key: Key('theme-$id'),
                            label: name,
                            on: appLook.theme == id,
                            radius: 14,
                            onTap: () => _set(theme: id),
                            child: ThemePreview(tokens: appLook.tokens(id), width: width),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12), // in line with the themes' rings
              child: IgnorePointer(
                ignoring: alwaysDark,
                child: Opacity(
                  opacity: alwaysDark ? 0.42 : 1,
                  child: Segments(
                    labels: [for (final (_, label) in modes) label],
                    index: alwaysDark ? 2 : modes.indexWhere((m) => m.$1 == appLook.mode),
                    onChanged: (i) => _set(mode: modes[i].$1),
                  ),
                ),
              ),
            ),
            SwitchRow(
              key: const Key('appearance-pure-black'),
              label: l10n.pureBlackWhenDark,
              detail: l10n.savesBatteryOnOledScreens,
              on: appLook.pureBlack,
              onTap: () async {
                if (Paper.t.dark) fadeLook(context);
                await appLook.setPureBlack(!appLook.pureBlack);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
        if (alwaysDark) pageNote(l10n.nightInkIsAlwaysDark),
        pageHead(l10n.appIcon),
        Panel(
          radius: 20,
          children: [
            _Grid(
              children: [
                for (final (icon, label, file) in appIcons)
                  PickTile(
                    key: Key('app-icon-$icon'),
                    label: label,
                    on: appIcon == icon,
                    radius: 16,
                    onTap: () => _icon(icon),
                    child: Container(
                      foregroundDecoration: BoxDecoration(
                        border: Border.all(color: Paper.fg.withValues(alpha: 0.12)),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: AppIconArt(file: file, size: 60),
                    ),
                  ),
              ],
            ),
          ],
        ),
        pageHead(l10n.novelPage),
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
        pageHead(l10n.accessibility),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            SwitchRow(
              key: const Key('appearance-reduce-motion'),
              label: l10n.reduceMotion,
              detail: l10n.reduceMotionDetail,
              on: appLook.reduceMotion,
              onTap: () async {
                await appLook.setReduceMotion(!appLook.reduceMotion);
                if (mounted) setState(() {});
              },
            ),
            SwitchRow(
              key: const Key('appearance-haptics'),
              label: l10n.haptics,
              detail: l10n.hapticsDetail,
              on: appLook.haptics,
              onTap: () async {
                await appLook.setHaptics(!appLook.haptics);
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
      ],
    );
  }
}

/// Choices in even columns, inside a [Panel]; a short last row stays lined up with the ones above.
class _Grid extends StatelessWidget {
  const _Grid({required this.children});

  static const columns = 3;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 12, 8, 14),
    child: Column(
      spacing: 14,
      children: [
        for (var i = 0; i < children.length; i += columns)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var j = i; j < i + columns; j++)
                Expanded(child: j < children.length ? children[j] : const SizedBox()),
            ],
          ),
      ],
    ),
  );
}

/// The app in small, in a theme's own colours: title, covers, a novel's name, the tab bar.
class ThemePreview extends StatelessWidget {
  const ThemePreview({super.key, required this.tokens, required this.width});

  final Tokens tokens;
  final double width;

  @override
  Widget build(BuildContext context) {
    final t = tokens;
    Widget bar(double w, Color c, [double h = 4]) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(h / 2)),
    );
    final inner = width - 16;
    return Container(
      width: width,
      height: width + 56,
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: t.fg.withValues(alpha: 0.14)),
        borderRadius: BorderRadius.circular(14),
      ),
      decoration: BoxDecoration(
        color: t.bg,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.alphaBlend(t.textAccent.withValues(alpha: t.dark ? 0.30 : 0.24), t.bg), t.bg],
          stops: const [0, 0.5],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 20,
            child: Text(
              'Aa',
              textScaler: TextScaler.noScaling, // a picture of text, not text
              style: Txt.novelTitleM.copyWith(fontSize: 19, height: 20 / 19, color: t.fg),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            spacing: 4,
            children: [
              for (final a in [1.0, 0.6, 0.32])
                Container(
                  width: (inner - 8) / 3,
                  height: (inner - 8) / 2,
                  decoration: BoxDecoration(
                    color: t.textAccent.withValues(alpha: a),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 9),
          bar(inner * 0.82, t.fg.withValues(alpha: 0.7)),
          const SizedBox(height: 4),
          bar(inner * 0.54, t.fg2.withValues(alpha: 0.55)),
          const Spacer(),
          Container(
            height: 16,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: t.raised,
              borderRadius: BorderRadius.circular(8),
              boxShadow: const [BoxShadow(color: Color(0x24000000), offset: Offset(0, 1), blurRadius: 3)],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                bar(11, t.textAccent, 5),
                for (var i = 0; i < 3; i++) bar(5, t.fg2.withValues(alpha: 0.6), 5),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
