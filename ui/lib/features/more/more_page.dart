import 'backup_page.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../src/rust/api/downloads.dart';
import '../../src/rust/api/extensions.dart';
import '../../src/rust/api/stats.dart';
import '../../src/rust/api/library.dart';
import '../../src/rust/api/tts.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/look.dart';
import '../../theme/paper.dart';
import '../browse/browse.dart' show openInBrowser;
import '../ai/ai.dart' show AiHelpersPage, aiOn;
import '../browse/extensions.dart';
import '../library/hidden_shelf.dart';
import '../listen/listen.dart';
import '../listen/voice_page.dart';
import '../recent/update_settings.dart';
import 'downloads_page.dart';
import 'notes_page.dart';
import 'settings_extras.dart';
import 'stats_page.dart';
import 'settings_pages.dart';

const appVersion = '0.1'; // ponytail: kept by hand next to pubspec's version; package_info when builds get numbered.
const _repo = 'https://github.com/kmhmubin/booktale';

void _push(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// More tab (Figma 7.1, 7.2 Incognito On). The reading-stats card (7.3) waits for reading time to be recorded.
class MorePage extends StatefulWidget {
  const MorePage({super.key, required this.visible});

  final bool visible;

  @override
  State<MorePage> createState() => _MorePageState();
}

class _MorePageState extends State<MorePage> {
  bool _incognito = false;
  int _extUpdates = 0;
  int _downloading = 0;
  StatsView? _week;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MorePage old) {
    super.didUpdateWidget(old);
    if (widget.visible && !old.visible) _load();
  }

  Future<void> _load() async {
    final paused = await historyPaused();
    final queue = await downloadQueue();
    final week = await statsView(
      range: StatsRange.week,
      offsetMinutes: tzOffset,
    ).then<StatsView?>((v) => v, onError: (_) => null);
    final ext = await extensionsView().then<ExtensionsView?>((v) => v, onError: (_) => null);
    if (!mounted) return;
    setState(() {
      _incognito = paused;
      _extUpdates = ext?.updates.length ?? 0;
      _downloading = queue.length;
      _week = week;
    });
  }

  Future<void> _open(Widget page) async {
    _push(context, page);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return ListView(
      key: const Key('more-page'),
      padding: EdgeInsets.fromLTRB(16, pad.top + 18, 16, pad.bottom + 120),
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 18),
          child: Text('More', style: Txt.largeTitle),
        ),
        // Figma 7.1: this week at a glance; opens Statistics (7.3).
        GestureDetector(
          key: const Key('more-stats'),
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StatsPage()));
            _load();
          },
          child: Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
            decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
            child: Row(
              children: [
                for (final (value, label) in [
                  (hoursMinutes(_week?.seconds ?? 0), 'this week'),
                  ('${_week?.chapters ?? 0}', 'chapters'),
                  ('${_week?.streak ?? 0} day${_week?.streak == 1 ? '' : 's'}', 'in a row'),
                ])
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(value, style: Txt.headline),
                        Text(label, style: Txt.footnote),
                      ],
                    ),
                  ),
                BtIcon('chev-right', size: 15, color: Paper.fg2),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('more-incognito'),
              icon: 'eye',
              label: 'Incognito',
              detail: _incognito ? 'On · Reading isn’t saved to History' : 'Reading won’t be saved to History',
              detailColor: _incognito ? Paper.accent : null,
              trailing: BtSwitch(on: _incognito),
              onTap: () async {
                await setHistoryPaused(on_: !_incognito);
                _load();
              },
            ),
          ],
        ),
        pageLabel('Your Reading'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('more-downloads'),
              icon: 'download',
              label: 'Downloads',
              badge: _downloading,
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DownloadsPage()));
                _load();
              },
            ),
            IconRow(
              icon: 'note',
              label: 'Notes & Highlights',
              key: const Key('more-notes'),
              onTap: () => _open(const NotesPage()),
            ),
          ],
        ),
        pageLabel('Library & Data'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(icon: 'refresh', label: 'Backup & Sync', onTap: () => _open(const BackupPage())),
            IconRow(
              key: const Key('more-extensions'),
              icon: 'extension',
              label: 'Extensions',
              badge: _extUpdates,
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ExtensionsPage()));
                _load();
              },
            ),
          ],
        ),
        const SizedBox(height: 22),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('more-settings'),
              icon: 'settings',
              label: 'Settings',
              onTap: () => _open(const SettingsPage()),
            ),
            IconRow(
              key: const Key('more-about'),
              icon: 'star',
              label: 'About',
              value: 'v$appVersion',
              onTap: () => _open(const AboutPage()),
            ),
          ],
        ),
        pageNote('Booktale is open source. Everything stays on this device unless you turn on sync.'),
      ],
    );
  }
}

/// Settings (Figma 7.42). Rows whose page isn't built yet open [SoonPage]; docs/later.md lists them.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  UpdateSettings? _updates;
  ReaderSettings? _reader;
  ListenSettings? _listen;
  DownloadPrefs? _downloads;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final u = await updateSettings();
    final r = await readerSettings();
    final l = await listenSettings();
    await listening.voices(); // so the Voice row can name the voice
    final d = await downloadPrefs();
    if (!mounted) return;
    setState(() {
      _downloads = d;
      _updates = u;
      _reader = r;
      _listen = l;
    });
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final u = _updates, r = _reader, l = _listen;
    String cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
    return TitlePage(
      key: const Key('settings-page'),
      children: [
        pageTitle('Settings'),
        pageLabel('General'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-appearance'),
              icon: 'sun',
              label: 'Appearance',
              value: '${cap(appLook.theme)}${appLook.mode == 'system' ? '' : ' · ${cap(appLook.mode)}'}',
              onTap: () => _open(const AppearancePage()),
            ),
            IconRow(
              key: const Key('settings-language'),
              icon: 'globe',
              label: 'Language',
              value: 'English',
              onTap: () => _open(const LanguagePage()),
            ),
          ],
        ),
        pageLabel('Library'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-updates'),
              icon: 'refresh',
              label: 'Updates',
              value: u == null ? null : intervalLabel(u.intervalHours),
              onTap: () async {
                await showUpdateSettings(context);
                _load();
              },
            ),
            IconRow(
              key: const Key('settings-downloads'),
              icon: 'download',
              label: 'Downloads',
              value: _downloads == null ? null : (_downloads!.wifiOnly ? 'Wi-Fi only' : 'Any network'),
              onTap: () => _open(const DownloadSettingsPage()),
            ),
            IconRow(
              key: const Key('settings-notifications'),
              icon: 'notify',
              label: 'Notifications',
              value: u == null ? null : (u.notify || u.notifyProblems ? 'On' : 'Off'),
              onTap: () => _open(const NotificationsPage()),
            ),
            IconRow(
              key: const Key('settings-hidden-shelf'),
              icon: 'eye-off',
              label: 'Hidden Shelf',
              value: !hiddenShelfOn() ? 'Off' : (hiddenShelfLocked() ? 'Locked' : 'On'),
              onTap: () => _open(const HiddenShelfPage()),
            ),
          ],
        ),
        pageLabel('Reading & Listening'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-reader'),
              icon: 'book-open',
              label: 'Reader',
              value: r == null ? null : '${cap(r.theme)} · ${r.font}',
              onTap: () => _open(const ReaderSettingsPage()),
            ),
            IconRow(
              key: const Key('settings-voice'),
              icon: 'headphones',
              label: 'Voice',
              value: l == null ? null : '${l.voice.isEmpty ? 'System' : voiceName(l.voice)} · ${speedLabel(l.speed)}',
              onTap: () => _open(const VoicePage()),
            ),
          ],
        ),
        pageLabel('Services'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-tracking'),
              icon: 'bookmark',
              label: 'Tracking',
              onTap: () => _open(const TrackingPage()),
            ),
            IconRow(
              key: const Key('settings-ai'),
              icon: 'sparkles',
              label: 'AI Helpers',
              value: aiOn ? 'On' : 'Off',
              onTap: () => _open(const AiHelpersPage()),
            ),
          ],
        ),
        pageLabel('Privacy'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-lock'),
              icon: 'eye',
              label: 'App Lock',
              value: appLockOn ? 'On' : 'Off',
              onTap: () => _open(const AppLockPage()),
            ),
            IconRow(
              key: const Key('settings-erase'),
              icon: 'delete',
              label: 'Erase All Data',
              color: Paper.danger,
              onTap: () => showEraseAll(context),
            ),
          ],
        ),
        pageLabel('Storage'),
        Panel(indent: 56, radius: 20, children: const [CachedPagesRow()]),
        pageNote('Pages saved while browsing sources. Downloaded chapters aren’t affected.'),
      ],
    );
  }
}

/// About (Figma 7.67).
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    Widget row(String label, {String? value, String icon = 'chev-right', VoidCallback? onTap}) => OptionRow(
      label: label,
      onTap: onTap,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null) Text(value, style: Txt.body.copyWith(color: Paper.fg2)),
          if (value != null && onTap != null) const SizedBox(width: 8),
          if (onTap != null) BtIcon(icon, size: 15, color: Paper.fg2),
        ],
      ),
    );
    return TitlePage(
      key: const Key('about-page'),
      children: [
        Column(
          children: [
            const SizedBox(height: 8),
            SvgPicture.asset('assets/golpo/app-icon.svg', width: 88, height: 88),
            const SizedBox(height: 6),
            Text('Booktale', style: Txt.section),
            const SizedBox(height: 6),
            Text('Version $appVersion', style: Txt.footnote),
            const SizedBox(height: 22),
          ],
        ),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            row('What’s New', onTap: () => showWhatsNew(context, appVersion)),
            row(
              'App Updates',
              value: 'Check',
              onTap: () async {
                try {
                  final r = await latestRelease(appVersion);
                  if (!context.mounted) return;
                  if (r == null) {
                    Toast.show(context, 'Booktale is up to date', icon: 'check-circle');
                  } else {
                    await showUpdateAvailable(context, appVersion, r);
                  }
                } catch (_) {
                  if (context.mounted) Toast.show(context, 'Couldn’t check for updates', icon: 'wifi-off');
                }
              },
            ),
          ],
        ),
        pageLabel('Community'),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            row('Source Code', value: 'GitHub', icon: 'external', onTap: () => openInBrowser(_repo)),
            row('Report a Problem', onTap: () => showReportProblem(context, appVersion)),
          ],
        ),
        const SizedBox(height: 22),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            row('Privacy', onTap: () => _push(context, const PrivacyPage())),
            row('Open-Source Licenses', onTap: () => _push(context, const LicensesPage(version: appVersion))),
          ],
        ),
        pageNote('Free and open source. Made by readers, for readers.'),
      ],
    );
  }
}

/// A page whose Figma screen isn't built yet. docs/later.md lists them.
class SoonPage extends StatelessWidget {
  const SoonPage(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => TitlePage(
    children: [
      pageTitle(title),
      const SizedBox(height: 160),
      Center(
        child: Text('Coming in a later update.', style: Txt.subhead.copyWith(color: Paper.fg2)),
      ),
    ],
  );
}
