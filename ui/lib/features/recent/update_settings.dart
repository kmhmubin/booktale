import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/downloads.dart' show DownloadPrefs, downloadPrefs, setDownloadPrefs;
import '../../src/rust/api/library.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../more/downloads_page.dart' show kickDownloads;
import '../more/settings_extras.dart' show RefreshDetailsRow;
import '../more/settings_parts.dart';

const _screen = MethodChannel('booktale/screen');
const _intervals = [(6, 'Every 6 Hours'), (12, 'Every 12 Hours'), (24, 'Every Day'), (168, 'Every Week'), (0, 'Never')];

/// "Every 12 Hours".
String intervalLabel(int hours) =>
    _intervals.where((i) => i.$1 == hours).firstOrNull?.$2 ?? 'Every $hours Hours';

/// New Chapters (Figma 4.10), from Settings and Recent's ••• menu.
Future<void> showUpdateSettings(BuildContext context, {int? checkedAt}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NewChaptersPage(checkedAt: checkedAt)));

/// Settings › New Chapters: when and which novels to check, and what to do with what's found. Every change saves at
/// once and reschedules the background check.
// ponytail: one shelf or All, not several.
class NewChaptersPage extends StatefulWidget {
  const NewChaptersPage({super.key, this.checkedAt});

  final int? checkedAt;

  @override
  State<NewChaptersPage> createState() => _NewChaptersPageState();
}

class _NewChaptersPageState extends State<NewChaptersPage> {
  List<ShelfItem> _shelves = const [];
  UpdateSettings? _s;
  DownloadPrefs? _dl; // Download Them lives with the download settings (7.16)
  (int, int) _counts = (0, 0);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final shelves = await libraryShelves();
    final s = await updateSettings();
    final counts = await updateCounts(settings: s);
    final dl = await downloadPrefs();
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

  Future<void> _download(DownloadPrefs next) async {
    setState(() => _dl = next);
    await setDownloadPrefs(prefs: next);
    await kickDownloads();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s, dl = _dl;
    const sub = 'New chapters are listed in Recent.';
    if (s == null || dl == null) {
      return TitlePage(key: const Key('update-settings'), children: [pageTitle(l10n.newChapters, sub)]);
    }
    final shelves = [(null, l10n.allNovels), for (final x in _shelves) (x.id, x.name)];
    // A deleted shelf reads as All Novels, which is what then happens.
    int? there(int? id) => shelves.any((x) => x.$1 == id) ? id : null;
    final (checked, all) = _counts;
    final last = widget.checkedAt;
    return TitlePage(
      key: const Key('update-settings'),
      children: [
        pageTitle(l10n.newChapters, sub),
        card([
          PickRow<int>(
            key: const Key('update-interval'),
            label: 'Check Automatically',
            options: _intervals,
            value: s.intervalHours,
            onPick: (h) => _change(s.copy(interval: h)),
          ),
          PickRow<int?>(
            key: const Key('update-shelves'),
            label: 'Shelves to Check',
            options: shelves,
            value: there(s.shelf),
            onPick: (id) => _change(s.copy(shelf: () => id)),
          ),
        ]),
        if (all > 0 || last != null)
          KeyedSubtree(
            key: const Key('update-counts'),
            child: pageNote(
              [
                if (all > 0) 'Checks $checked of your $all novel${all == 1 ? '' : 's'}.',
                if (last != null) 'Last checked ${ago(last)}.',
              ].join(' '),
            ),
          ),
        pageHead('Skip'),
        card([
          SwitchRow(
            key: const Key('update-completed'),
            label: 'Completed Novels',
            on: s.skipCompleted,
            onTap: () => _change(s.copy(skipCompleted: !s.skipCompleted)),
          ),
          SwitchRow(
            key: const Key('update-unstarted'),
            label: 'Novels I Haven’t Started',
            on: s.skipUnstarted,
            onTap: () => _change(s.copy(skipUnstarted: !s.skipUnstarted)),
          ),
        ]),
        pageHead('Check Only'),
        card([
          SwitchRow(
            key: const Key('update-wifi'),
            label: 'On Wi-Fi',
            on: s.wifiOnly,
            onTap: () => _change(s.copy(wifi: !s.wifiOnly)),
          ),
          SwitchRow(
            key: const Key('update-charging'),
            label: 'While Charging',
            on: s.chargingOnly,
            onTap: () => _change(s.copy(charging: !s.chargingOnly)),
          ),
        ]),
        pageHead('When There Are New Chapters'),
        card([
          Column(
            children: [
              SwitchRow(
                key: const Key('update-download'),
                label: 'Download Them',
                on: dl.autoNew,
                onTap: () => _download(dl.copy(autoNew: !dl.autoNew)),
              ),
              SlideOpen(
                open: dl.autoNew,
                children: [
                  PickRow<int?>(
                    key: const Key('update-download-shelf'),
                    label: 'For Shelves',
                    options: shelves,
                    value: there(dl.autoShelf),
                    onPick: (id) => _download(dl.copy(autoShelf: () => id)),
                  ),
                ],
              ),
            ],
          ),
        ]),
        cardGap,
        card(const [RefreshDetailsRow()]),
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
