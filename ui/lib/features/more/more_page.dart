import 'backup_page.dart';
import '../../l10n/l10n.dart';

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
  final _edge = ValueNotifier(false); // scrolled past the title (7.1 → scroll edge)

  @override
  void dispose() {
    _edge.dispose();
    super.dispose();
  }

  bool _incognito = false;
  var _toggles = 0; // a load that started before a tap mustn't undo it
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
    final toggles = _toggles;
    final paused = await historyPaused();
    final queue = await downloadQueue();
    final week = await statsView(
      range: StatsRange.week,
      offsetMinutes: tzOffset,
    ).then<StatsView?>((v) => v, onError: (_) => null);
    final ext = await extensionsView().then<ExtensionsView?>((v) => v, onError: (_) => null);
    if (!mounted) return;
    setState(() {
      if (toggles == _toggles) _incognito = paused;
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
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: watchScroll(_edge),
          child: _list(pad),
        ),
        ScrollEdge(shown: _edge, title: l10n.more, top: 12),
      ],
    );
  }

  Widget _list(EdgeInsets pad) {
    return ListView(
      key: const Key('more-page'),
      padding: EdgeInsets.fromLTRB(16, pad.top + 18, 16, pad.bottom + 120),
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 18),
          child: Text(l10n.more, style: Txt.largeTitle),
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
              label: l10n.incognito,
              detail: _incognito ? l10n.onReadingIsntSavedToHistory : l10n.readingWontBeSavedToHistory,
              detailColor: _incognito ? Paper.accent : null,
              trailing: BtSwitch(on: _incognito),
              onTap: () async {
                // The switch answers at once; _load (stats, queue, extensions) can take a moment.
                final on = !_incognito;
                setState(() {
                  _incognito = on;
                  _toggles++;
                });
                await setHistoryPaused(on_: on);
                _load();
              },
            ),
          ],
        ),
        pageLabel(l10n.yourReading),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('more-downloads'),
              icon: 'download',
              label: l10n.downloads,
              badge: _downloading,
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DownloadsPage()));
                _load();
              },
            ),
            IconRow(
              icon: 'note',
              label: l10n.notesHighlights,
              key: const Key('more-notes'),
              onTap: () => _open(const NotesPage()),
            ),
          ],
        ),
        pageLabel(l10n.libraryData),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(icon: 'refresh', label: 'Backup & Sync', onTap: () => _open(const BackupPage())),
            IconRow(
              key: const Key('more-extensions'),
              icon: 'extension',
              label: l10n.extensions,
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
              label: l10n.settings,
              onTap: () => _open(const SettingsPage()),
            ),
            IconRow(
              key: const Key('more-about'),
              icon: 'star',
              label: l10n.about,
              value: 'v$appVersion',
              onTap: () => _open(const AboutPage()),
            ),
          ],
        ),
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
        pageTitle(l10n.settings),
        pageLabel(l10n.general),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-appearance'),
              icon: 'sun',
              label: l10n.appearance,
              value: '${cap(appLook.theme)}${appLook.mode == 'system' ? '' : ' · ${cap(appLook.mode)}'}',
              onTap: () => _open(const AppearancePage()),
            ),
            IconRow(
              key: const Key('settings-language'),
              icon: 'globe',
              label: l10n.language,
              value: l10n.english,
              onTap: () => _open(const LanguagePage()),
            ),
            IconRow(
              key: const Key('settings-notifications'),
              icon: 'notify',
              label: l10n.notifications,
              value: u == null ? null : (u.notify || u.notifyProblems ? l10n.on : l10n.off),
              onTap: () => _open(const NotificationsPage()),
            ),
          ],
        ),
        pageLabel(l10n.library),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-updates'),
              icon: 'refresh',
              label: l10n.updates,
              value: u == null ? null : intervalLabel(u.intervalHours),
              onTap: () async {
                await showUpdateSettings(context);
                _load();
              },
            ),
            IconRow(
              key: const Key('settings-downloads'),
              icon: 'download',
              label: l10n.downloads,
              value: _downloads == null ? null : (_downloads!.wifiOnly ? l10n.wiFiOnly : l10n.anyNetwork),
              onTap: () => _open(const DownloadSettingsPage()),
            ),
          ],
        ),
        pageLabel(l10n.readingListening),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-reader'),
              icon: 'book-open',
              label: l10n.reader,
              value: r == null ? null : '${cap(r.theme)} · ${r.font}',
              onTap: () => _open(const ReaderSettingsPage()),
            ),
            IconRow(
              key: const Key('settings-voice'),
              icon: 'headphones',
              label: l10n.voice,
              value: l == null
                  ? null
                  : '${l.voice.isEmpty ? l10n.system : voiceName(l.voice)} · ${speedLabel(l.speed)}',
              onTap: () => _open(const VoicePage()),
            ),
          ],
        ),
        pageLabel(l10n.services),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-tracking'),
              icon: 'bookmark',
              label: l10n.tracking,
              onTap: () => _open(const TrackingPage()),
            ),
            IconRow(
              key: const Key('settings-ai'),
              icon: 'sparkles',
              label: l10n.aiHelpers,
              value: aiOn ? l10n.on : l10n.off,
              onTap: () => _open(const AiHelpersPage()),
            ),
            IconRow(
              key: const Key('settings-ai-providers'),
              icon: 'key',
              label: l10n.aiProviders,
              value: aiProviders().isEmpty ? null : '${aiProviders().length}',
              onTap: () => _open(const AiProvidersPage()),
            ),
          ],
        ),
        pageLabel(l10n.privacy),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-lock'),
              icon: 'eye',
              label: l10n.appLock,
              value: appLockOn ? l10n.on : l10n.off,
              onTap: () => _open(const AppLockPage()),
            ),
            IconRow(
              key: const Key('settings-hidden-shelf'),
              icon: 'eye-off',
              label: l10n.hiddenShelf,
              value: !hiddenShelfOn() ? l10n.off : (hiddenShelfLocked() ? l10n.locked : l10n.on),
              onTap: () => _open(const HiddenShelfPage()),
            ),
          ],
        ),
        pageLabel(l10n.storage),
        Panel(indent: 56, radius: 20, children: const [CachedPagesRow()]),
        pageNote(l10n.pagesSavedWhileBrowsingSourcesDownloaded),
        // Destructive and alone, last (iOS Settings: Reset sits at the end).
        const SizedBox(height: 24),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('settings-erase'),
              icon: 'delete',
              label: l10n.eraseAllData,
              color: Paper.danger,
              onTap: () => showEraseAll(context),
            ),
          ],
        ),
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
            Text(l10n.booktale, style: Txt.section),
            const SizedBox(height: 6),
            Text('Version $appVersion', style: Txt.footnote),
            const SizedBox(height: 22),
          ],
        ),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            row(l10n.whatsNew, onTap: () => showWhatsNew(context, appVersion)),
            row(
              l10n.appUpdates,
              value: l10n.check,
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
        pageLabel(l10n.community),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            row('Source Code', value: 'GitHub', icon: 'external', onTap: () => openInBrowser(_repo)),
            row(l10n.reportAProblem, onTap: () => showReportProblem(context, appVersion)),
          ],
        ),
        const SizedBox(height: 22),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            row(l10n.privacy, onTap: () => _push(context, PrivacyPage())),
            row(l10n.openSourceLicenses, onTap: () => _push(context, LicensesPage(version: appVersion))),
          ],
        ),
        pageNote(l10n.freeAndOpenSourceMadeBy),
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
        child: Text(l10n.comingInALaterUpdate, style: Txt.subhead.copyWith(color: Paper.fg2)),
      ),
    ],
  );
}
