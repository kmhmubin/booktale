import 'backup_page.dart';
import '../../l10n/l10n.dart';

import 'package:flutter/services.dart' show MethodChannel;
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
import '../ai/ai.dart' show AiPage, aiOn;
import '../browse/extensions.dart';
import '../listen/listen.dart';
import '../listen/voice_page.dart';
import '../recent/problems_page.dart' show ProblemsPage;
import '../recent/update_settings.dart';
import '../reader/appearance.dart' show ReaderLook;
import '../reader/fonts.dart' show readerFamily;
import '../reader/reader_settings_page.dart';
import 'downloads_page.dart';
import 'notes_page.dart';
import 'privacy_page.dart';
import 'settings_extras.dart';
import 'stats_page.dart';
import 'storage_page.dart';
import 'whats_new.dart';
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
  int _problems = 0; // novels in Update Problems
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
    final problems = await updateProblems().then((p) => p.length, onError: (_) => 0);
    final ext = await extensionsView().then<ExtensionsView?>((v) => v, onError: (_) => null);
    if (!mounted) return;
    setState(() {
      if (toggles == _toggles) _incognito = paused;
      _extUpdates = ext?.updates.length ?? 0;
      _problems = problems;
      _downloading = queue.length;
      _week = week;
    });
  }

  /// Tablet (Figma T7.1x): list on the left, the picked page on the right; Statistics first.
  final _detail = GlobalKey<NavigatorState>();
  String _picked = 'stats';

  bool get _split => isTablet(context);

  /// Opens [page]: in the detail side when [key] names a row there, else over More (Settings keeps its own split).
  Future<void> _open(Widget page, [String? key]) async {
    if (_split && key != null) {
      setState(() => _picked = key);
      _detail.currentState?.pushAndRemoveUntil(
        PageRouteBuilder<void>(pageBuilder: (_, _, _) => page, transitionDuration: Duration.zero),
        (_) => false,
      );
      _load();
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    _load();
  }

  bool _on(String key) => _split && _picked == key;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final list = Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: watchScroll(_edge),
          child: _list(pad),
        ),
        ScrollEdge(shown: _edge, title: l10n.more, top: 12),
      ],
    );
    if (!_split) return list;
    return Row(
      children: [
        SizedBox(width: wideTablet(context) ? 420 : 300, child: list),
        Padding(
          padding: EdgeInsets.only(top: pad.top + 60, bottom: 12),
          child: Container(width: 1, color: Paper.sep),
        ),
        Expanded(
          child: SplitDetail(
            // Back steps back inside the detail first (a novel opened from Downloads).
            child: NavigatorPopHandler(
              onPopWithResult: (_) => _detail.currentState?.maybePop(),
              child: Navigator(
                key: _detail,
                observers: [_Reload(_load)],
                onGenerateRoute: (_) =>
                    PageRouteBuilder<void>(pageBuilder: (_, _, _) => const StatsPage(), transitionDuration: Duration.zero),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _list(EdgeInsets pad) {
    final tablet = _split;
    final title = Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 18),
      child: Text(l10n.more, style: Txt.largeTitle),
    );
    final (left, right) = _sections();
    return ListView(
      key: const Key('more-page'),
      padding: EdgeInsets.fromLTRB(tablet ? 24 : 16, pad.top + 18, tablet ? 20 : 16, pad.bottom + 120),
      children: [title, ...left, ...right],
    );
  }

  (List<Widget>, List<Widget>) _sections() {
    final left = [
      // Figma 7.1: this week at a glance; opens Statistics (7.3).
      GestureDetector(
        key: const Key('more-stats'),
        onTap: () => _open(const StatsPage(), 'stats'),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
          decoration: BoxDecoration(
            color: _on('stats') ? Color.alphaBlend(Paper.accentTint, Paper.panel) : Paper.panel,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(child: Text('This Week', style: Txt.body)),
                  BtIcon('chev-right', size: 15, color: Paper.fg2),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final (value, label) in [
                    (hoursMinutes(_week?.seconds ?? 0), 'reading'),
                    ('${_week?.chapters ?? 0}', _week?.chapters == 1 ? 'chapter' : 'chapters'),
                    ('${_week?.streak ?? 0}', 'day streak'),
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
                ],
              ),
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
            icon: 'eye-off',
            label: l10n.incognito,
            detail: l10n.readingWontBeSavedToHistory,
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
      const SizedBox(height: 16),
      Panel(
        indent: 56,
        radius: 20,
        children: [
          IconRow(
            key: const Key('more-downloads'),
            icon: 'download',
            label: l10n.downloads,
            badge: _downloading,
            selected: _on('downloads'),
            onTap: () => _open(const DownloadsPage(), 'downloads'),
          ),
          IconRow(
            icon: 'note',
            label: l10n.notesHighlights,
            key: const Key('more-notes'),
            selected: _on('notes'),
            onTap: () => _open(const NotesPage(), 'notes'),
          ),
        ],
      ),
    ];
    final right = [
      const SizedBox(height: 16),
      Panel(
        indent: 56,
        radius: 20,
        children: [
          IconRow(
            key: const Key('more-sources'),
            icon: 'extension',
            label: l10n.sources,
            badge: _extUpdates,
            selected: _on('extensions'),
            onTap: () => _open(const SourcesPage(), 'extensions'),
          ),
          IconRow(
            icon: 'refresh',
            label: 'Backup & Sync',
            selected: _on('backup'),
            onTap: () => _open(const BackupPage(), 'backup'),
          ),
          if (_problems > 0 || _on('problems'))
            IconRow(
              key: const Key('more-problems'),
              icon: 'alert',
              label: l10n.updateProblems,
              badge: _problems,
              selected: _on('problems'),
              onTap: () => _open(const ProblemsPage(), 'problems'),
            ),
        ],
      ),
      const SizedBox(height: 16),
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
            icon: 'info',
            label: l10n.about,
            value: 'v$appVersion',
            selected: _on('about'),
            onTap: () => _open(const AboutPage(), 'about'),
          ),
        ],
      ),
    ];
    return (left, right);
  }
}

/// Settings (Figma 7.42, redesigned 2026-12-30): how it looks, then listening and new books, services, privacy.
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
  int? _bytes;
  var _notifyAllowed = true; // by Android

  /// At first, and on coming back to this tab: books and the folder can change in the others.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (TickerMode.valuesOf(context).enabled) _load();
  }

  Future<void> _load() async {
    final u = await updateSettings();
    final r = await readerSettings();
    final l = await listenSettings();
    await listening.voices(); // so the Voice row can name the voice
    final d = await downloadPrefs();
    final allowed = await const MethodChannel('booktale/screen')
        .invokeMethod<bool>('notificationsOn')
        .catchError((_) => true);
    final use = await storageUse();
    if (!mounted) return;
    setState(() {
      _bytes = use.total;
      _notifyAllowed = allowed ?? true;
      _downloads = d;
      _updates = u;
      _reader = r;
      _listen = l;
    });
  }

  /// Wide tablet (Figma T7.42): pages open in the detail side, Appearance first.
  final _detail = GlobalKey<NavigatorState>();
  String _picked = 'appearance';

  Future<void> _open(Widget page, [String? key]) async {
    if (wideTablet(context) && key != null) {
      setState(() => _picked = key);
      _detail.currentState?.pushAndRemoveUntil(_route(page), (_) => false);
      _load();
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    _load();
  }

  static Route<void> _route(Widget page) =>
      PageRouteBuilder<void>(pageBuilder: (_, _, _) => page, transitionDuration: Duration.zero);

  bool _on(String key) => wideTablet(context) && _picked == key;

  /// List on the left, the picked page on the right; Android back steps back inside the detail first.
  Widget _split(Widget list) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      final d = _detail.currentState;
      if (d != null && d.canPop()) {
        d.pop();
      } else {
        Navigator.of(context).pop();
      }
    },
    child: ColoredBox(
      color: Paper.bg,
      child: Row(
        children: [
          SizedBox(width: 420, child: list),
          Padding(
            padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 60, bottom: 12),
            child: Container(width: 1, color: Paper.sep),
          ),
          Expanded(
            child: SplitDetail(
              // The picked page stays open while it changes settings: refresh the list's values after each touch.
              // ponytail: fixed 300 ms for the page's save to land; a change stream from each page if one is slower.
              child: Listener(
                onPointerUp: (_) => Future.delayed(const Duration(milliseconds: 300), () {
                  if (mounted) _load();
                }),
                child: Navigator(
                  key: _detail,
                  observers: [_Reload(_load)],
                  onGenerateRoute: (_) => _route(const AppearancePage()),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final u = _updates, r = _reader, l = _listen;
    IconRow row(String key, String icon, String label, String? value, Widget page) => IconRow(
      key: Key('settings-$key'),
      icon: icon,
      label: label,
      value: value,
      selected: _on(key),
      onTap: () => _open(page, key),
    );
    final list = TitlePage(
      key: const Key('settings-page'),
      children: [
        pageTitle(l10n.settings),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: _LookTile(
                key: const Key('settings-appearance'),
                label: l10n.appearance,
                value: themeNames[appLook.theme] ?? l10n.paper,
                selected: _on('appearance'),
                onTap: () => _open(const AppearancePage(), 'appearance'),
                art: Positioned(
                  top: 66,
                  right: 14,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: const [BoxShadow(color: Color(0x1A000000), offset: Offset(0, 4), blurRadius: 12)],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: ThemePreview(tokens: appLook.tokens(appLook.theme), width: 88),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _LookTile(
                key: const Key('settings-reader'),
                label: l10n.reader,
                value: r?.font ?? '',
                selected: _on('reader'),
                onTap: () => _open(const ReaderSettingsPage(), 'reader'),
                art: Positioned(
                  top: 66,
                  left: 52,
                  right: -12,
                  bottom: -10,
                  child: r == null ? const SizedBox() : _MiniPage(r),
                ),
              ),
            ),
          ],
        ),
        cardGap,
        card(icons: true, [
          row(
            'listening',
            'headphones',
            'Listening',
            l == null ? null : '${l.voice.isEmpty ? l10n.systemVoice : voiceName(l.voice)} · ${speedLabel(l.speed)}',
            const ListeningPage(),
          ),
          row(
            'chapters',
            'refresh',
            l10n.newChapters,
            u == null ? null : intervalLabel(u.intervalHours),
            const NewChaptersPage(),
          ),
          row(
            'downloads',
            'download',
            'Downloads',
            _downloads == null ? null : (_downloads!.wifiOnly ? l10n.wiFiOnly : l10n.anyNetwork),
            const DownloadSettingsPage(),
          ),
          row(
            'notifications',
            'notify',
            l10n.notifications,
            u == null ? null : (_notifyAllowed && (u.notify || u.notifyProblems) ? l10n.on : l10n.off),
            const NotificationsPage(),
          ),
        ]),
        cardGap,
        card(icons: true, [
          row('tracking', 'bookmark', l10n.tracking, null, const TrackingPage()),
          row(
            'ai',
            'sparkles',
            'AI',
            aiOn || appPref(key: 'ai.picks') == 'on' ? l10n.on : l10n.off,
            const AiPage(),
          ),
        ]),
        cardGap,
        card(icons: true, [
          row('privacy', 'lock', l10n.privacy, null, const PrivacySettingsPage()),
          row('storage', 'folder', l10n.storage, _bytes == null ? null : sizeOf(_bytes!), const StoragePage()),
        ]),
      ],
    );
    return wideTablet(context) ? _split(list) : list;
  }
}

/// How the app or the reader looks, as a picture that opens its page.
class _LookTile extends StatelessWidget {
  const _LookTile({
    super.key,
    required this.label,
    required this.value,
    required this.art,
    required this.onTap,
    required this.selected,
  });

  final String label, value;

  /// A [Positioned]; the tile cuts it off at its edges.
  final Widget art;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '$label, $value',
    excludeSemantics: true,
    onTap: onTap,
    child: Pressable(
      onTap: onTap,
      child: Container(
        height: 164,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: selected ? Color.alphaBlend(Paper.accentTint, Paper.panel) : Paper.panel,
          borderRadius: BorderRadius.circular(20),
        ),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2, // the picture starts right under the words
          child: Stack(
            children: [
              art,
              Positioned(
                left: 16,
                right: 12,
                top: 13,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, maxLines: 1, style: Txt.headline.copyWith(fontSize: 16)),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Txt.subhead.copyWith(color: Paper.fg2),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A corner of the reader's own page: its theme and font.
class _MiniPage extends StatelessWidget {
  const _MiniPage(this.settings);

  final ReaderSettings settings;

  @override
  Widget build(BuildContext context) {
    final look = ReaderLook.of(settings, Paper.t.dark ? Brightness.dark : Brightness.light);
    final font = readerFamily(settings.font);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 22, 0),
      clipBehavior: Clip.antiAlias,
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: look.fg.withValues(alpha: 0.12)),
        borderRadius: BorderRadius.circular(12),
      ),
      decoration: BoxDecoration(
        color: look.bg,
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Color(0x14000000), offset: Offset(0, 4), blurRadius: 12)],
      ),
      child: OverflowBox(
        alignment: Alignment.topLeft,
        maxHeight: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              previewTitle,
              maxLines: 1,
              textScaler: TextScaler.noScaling, // a picture of text, not text
              style: Txt.novelTitleS.copyWith(fontFamily: font, fontSize: 13, height: 16 / 13, color: look.fg),
            ),
            const SizedBox(height: 4),
            Text(
              previewText.first,
              textScaler: TextScaler.noScaling,
              style: Txt.reading.copyWith(fontFamily: font, fontSize: 11, height: 17 / 11, color: look.fg),
            ),
          ],
        ),
      ),
    );
  }
}

/// Detail pages change settings the list shows: reload it as they come and go.
class _Reload extends NavigatorObserver {
  _Reload(this.reload);

  final VoidCallback reload;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => reload();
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
                final d = UpdateDownload.i;
                if (d.release != null && d.phase != UpdatePhase.available) {
                  return showUpdateAvailable(context, appVersion, d.release!); // downloading, ready or failed
                }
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
        pageHead(l10n.community),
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
