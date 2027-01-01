import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show LicenseEntry, LicenseEntryWithLineBreaks;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../main.dart' show restartApp;
import '../../src/rust/api/backup.dart';
import '../../src/rust/api/ai.dart';
import '../../src/rust/api/folder.dart' show recentLog;
import '../../l10n/l10n.dart';
import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart' show SourceFailure, SourceProblem;
import '../../src/rust/api/tts.dart';
import '../../src/rust/api/updates.dart' show refreshDetails, refreshTargets;
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../../theme/look.dart' show appLook;
import '../browse/browse.dart' show openInBrowser;
import '../library/folder_books.dart';
import '../library/library_page.dart' show libraryChanged;
import 'booktale_folder.dart' show logLine;
import '../reader/appearance.dart' show ReaderSettingsCopy;
import '../trackers/tracking_sheet.dart' show connectTracker;
import '../trackers/trackers.dart';
import 'settings_parts.dart';
import 'settings_help.dart';
import '../listen/local_voice_page.dart';
import '../listen/listen.dart' show listening;
import '../listen/voice_help.dart' show serviceHelp;
import '../../theme/faq.dart';

const _screen = MethodChannel('booktale/screen');
const repoUrl = 'https://github.com/kmhmubin/booktale';

Widget _valueRow(String label, String value, {Key? key, VoidCallback? onTap, Color? valueColor}) => OptionRow(
  key: key,
  label: label,
  onTap: onTap,
  trailing: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(value, style: Txt.body.copyWith(color: valueColor ?? Paper.fg2)),
      if (onTap != null) ...[const SizedBox(width: 8), BtIcon('chev-right', size: 15, color: Paper.fg2)],
    ],
  ),
);

/// Two capsule buttons side by side at the bottom of a centred sheet (Figma 7.44, 7.47, 7.48).
Widget _buttons(BuildContext context, (String, Key, VoidCallback) left, (String, Key, VoidCallback, Color) right) =>
    Row(
      children: [
        Expanded(
          child: GestureDetector(
            key: left.$2,
            onTap: left.$3,
            child: Container(
              height: 50,
              decoration: BoxDecoration(color: Paper.bg, borderRadius: BorderRadius.circular(26)),
              child: Center(child: Text(left.$1, style: Txt.button)),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            key: right.$2,
            onTap: right.$3,
            child: Container(
              height: 50,
              decoration: BoxDecoration(color: right.$4, borderRadius: BorderRadius.circular(26)),
              child: Center(
                child: Text(right.$1, style: Txt.button.copyWith(color: Paper.onInverse)),
              ),
            ),
          ),
        ),
      ],
    );

/// A sheet with a big title instead of the ✕ · title · ✓ header (Figma 7.44, 7.47, 7.48, 7.56, 7.72).
Future<T?> showPlainSheet<T>(BuildContext context, Widget Function(BuildContext, StateSetter) builder) =>
    showBtSheet<T>(context, title: '', header: (_, _) => const SizedBox.shrink(), builder: builder);

// ── Refresh Novel Details ─────────────────────────────────────────────

/// Settings › New Chapters › Refresh Novel Details: every library novel's title, cover, tags and synopsis from its source
/// again, including those update checks skip. Goes on when the page closes; tap again to stop.
class RefreshDetailsRow extends StatelessWidget {
  const RefreshDetailsRow({super.key});

  /// (novel being loaded, novels in all); null when not running.
  static final _progress = ValueNotifier<(int, int)?>(null);

  /// Each start or stop is a new run, so a stopped one that is still waiting for a site leaves the next alone.
  static int _run = 0;

  Future<void> _tap(BuildContext context) async {
    if (_progress.value != null) {
      _run++;
      _progress.value = null;
      return;
    }
    final novels = await refreshTargets();
    if (!context.mounted) return;
    if (novels.isEmpty) return Toast.show(context, 'No novels from sources in your library', icon: 'library');
    final ok = await showBtDialog<bool>(
      context: context,
      barrierColor: Paper.dim,
      builder: (context) => BtAlert(
        title: 'Refresh Novel Details?',
        message:
            'Loads titles, covers, tags and descriptions again for ${novels.length == 1 ? '1 novel' : '${novels.length} novels'}. '
            'Details you edited stay as they are.',
        action: 'Refresh',
        actionKey: const Key('refresh-details-confirm'),
        onAction: () => Navigator.of(context).pop(true),
      ),
    );
    if (ok != true || _progress.value != null) return;
    var failed = 0, offline = false;
    final run = ++_run;
    for (final (i, n) in novels.indexed) {
      if (run != _run) break; // stopped
      _progress.value = (i + 1, novels.length);
      try {
        await refreshDetails(bookId: n.bookId);
      } on SourceFailure catch (e) {
        if (offline = e.problem == SourceProblem.offline) break;
        failed++;
      } catch (_) {
        failed++;
      }
    }
    final stopped = run != _run;
    if (!stopped) _progress.value = null;
    PaintingBinding.instance.imageCache.clear(); // covers keep their file names
    libraryChanged.value++;
    if (stopped || !context.mounted) return;
    Toast.show(
      context,
      offline
          ? 'You’re offline. Try again when you’re connected.'
          : failed > 0
          ? 'Details refreshed. $failed couldn’t be loaded.'
          : 'Details refreshed',
      icon: offline ? 'wifi-off' : 'refresh',
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _progress,
    builder: (context, p, _) => OptionRow(
      key: const Key('settings-refresh-details'),
      label: l10n.refreshNovelDetails,
      detail: p == null ? 'Get the latest covers and descriptions' : '${p.$1} of ${p.$2}',
      trailing: p == null ? const SizedBox() : rowAction('Stop'),
      onTap: () => _tap(context),
    ),
  );
}

// ── Erase All Data (7.44) ─────────────────────────────────────────────

Future<void> showEraseAll(BuildContext context) async {
  var backup = true;
  final go = await showPlainSheet<bool>(
    context,
    (context, setState) => Column(
      key: const Key('erase-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Erase everything on this device?', style: Txt.section),
        const SizedBox(height: 14),
        Text(
          'Booktale goes back to a fresh install. This can’t be undone.',
          style: Txt.body.copyWith(color: Paper.fg2),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(color: Paper.bg, borderRadius: BorderRadius.circular(18)),
          child: Column(
            children: [
              for (final (i, (icon, text)) in const [
                ('library', 'Library, shelves and reading progress'),
                ('note', 'Notes and highlights'),
                ('download', 'Downloaded chapters'),
                ('settings', 'Settings, themes and history'),
              ].indexed) ...[
                if (i > 0) const SizedBox(height: 10),
                Row(
                  children: [
                    BtIcon(icon, size: 18, color: Paper.fg2),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(text, style: Txt.body.copyWith(fontSize: 15, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)])),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(color: Paper.bg, borderRadius: BorderRadius.circular(18)),
          child: SwitchRow(
            key: const Key('erase-backup'),
            label: 'Back Up First',
            detail: 'Saved in your Downloads folder',
            on: backup,
            onTap: () => setState(() => backup = !backup),
          ),
        ),
        const SizedBox(height: 18),
        _buttons(
          context,
          ('Cancel', const Key('erase-cancel'), () => Navigator.of(context).pop(false)),
          ('Erase Everything', const Key('erase-confirm'), () => Navigator.of(context).pop(true), Paper.danger),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  if (backup) {
    try {
      await backupNow();
      final latest = (await backupList()).first;
      final saved = await _screen.invokeMethod<bool>('saveFile', latest.path).catchError((_) => false) == true;
      if (!saved) throw 'Couldn’t save the backup to Downloads';
    } catch (e) {
      if (context.mounted) Toast.show(context, 'Nothing was erased. $e', icon: 'alert');
      return;
    }
  }
  try {
    await FolderBooks.paused(eraseAllData);
  } catch (e) {
    logLine('Erase: $e');
    if (context.mounted) Toast.show(context, 'Some files couldn’t be erased. Try again.', icon: 'alert');
    return;
  }
  final tmp = await getTemporaryDirectory();
  if (tmp.existsSync()) {
    for (final f in tmp.listSync()) {
      try {
        f.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
  if (context.mounted) restartApp(context, backup ? 'Erased · backup saved to Downloads' : 'Erased');
}

// ── Language (7.49) ───────────────────────────────────────────────────

/// Language (Figma 7.49).
// ponytail: only English is translated so far, so it is the only choice; the others join as translations land.
class LanguagePage extends StatelessWidget {
  const LanguagePage({super.key});

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('language-page'),
    children: [
      pageTitle('Language'),
      Panel(
        indent: 16,
        radius: 14,
        children: [
          SizedBox(
            height: 58,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l10n.matchSystem, style: Txt.body),
                        Text('English', style: Txt.footnote),
                      ],
                    ),
                  ),
                  BtIcon('tick', size: 18, color: Paper.accent),
                ],
              ),
            ),
          ),
          OptionRow(label: 'English'),
        ],
      ),
      pageNote('Changes menus and buttons. Novels stay in their own language.'),
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.only(left: 4),
        child: GestureDetector(
          onTap: () => openInBrowser(repoUrl),
          child: Text('Help Translate', style: Txt.subhead.copyWith(color: Paper.accent)),
        ),
      ),
    ],
  );
}

// ── App Lock (7.65, 7.66) ─────────────────────────────────────────────

bool get appLockOn => appPref(key: 'lock.on') == 'on';

/// Seconds in the background before the app locks again.
int get appLockAfter => int.tryParse(appPref(key: 'lock.after') ?? '') ?? 0;

/// Covers the app until the phone's lock says it's you: at start, and on return after "Lock After".
class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  /// True while a system unlock prompt is open, which itself pauses and resumes the app.
  static bool prompting = false;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  late bool _locked = appLockOn;
  DateTime? _left;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_locked) WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (AppLockGate.prompting || !appLockOn) return;
    if (state == AppLifecycleState.paused) _left = DateTime.now();
    if (state == AppLifecycleState.resumed && _left != null) {
      final away = DateTime.now().difference(_left!).inSeconds;
      _left = null;
      if (away >= appLockAfter && !_locked) {
        setState(() => _locked = true);
        _unlock();
      }
    }
  }

  Future<void> _unlock() async {
    if (AppLockGate.prompting) return;
    AppLockGate.prompting = true;
    final ok = await _screen.invokeMethod<bool>('unlock', 'Unlock Booktale').catchError((_) => false) == true;
    // The prompt's own pause/resume arrives just after it closes.
    Timer(const Duration(milliseconds: 600), () => AppLockGate.prompting = false);
    if (ok && mounted) setState(() => _locked = false);
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      if (_locked)
        Positioned.fill(
          child: Material(
            key: const Key('app-locked'),
            color: Paper.bg,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SvgPictureAppIcon(size: 88),
                const SizedBox(height: 18),
                Text('Booktale is locked', style: Txt.section),
                const SizedBox(height: 24),
                PillButton(key: const Key('app-unlock'), label: 'Unlock', onTap: _unlock),
              ],
            ),
          ),
        ),
    ],
  );
}

/// The app icon picture (assets/golpo/app-icon.svg).
class SvgPictureAppIcon extends StatelessWidget {
  const SvgPictureAppIcon({super.key, this.size = 88});

  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset('assets/golpo/app-icon.svg', width: size, height: size);
}

// ── Tracking (7.55–7.59) ──────────────────────────────────────────────

const _whileReading = [
  ('track.each', 'Update After Each Chapter', null, true),
  ('track.ask', 'Ask Before Updating', null, false),
  ('track.toast', 'Show Undo After Updates', null, true),
  ('track.complete', 'Mark Completed at the End', null, true),
];

const _inLibrary = [
  ('track.marked', 'Count Chapters I Mark Read', null, true),
  ('track.pull', 'Get Progress from Your Lists', 'If you also read somewhere else', true),
  ('track.library', 'Sync with Chapter Updates', null, true),
  ('track.onadd', 'Ask to Track New Novels', 'When you add one to your library', false),
];

bool _pref(String key, bool def) => (appPref(key: key) ?? (def ? 'on' : 'off')) == 'on';

/// Tracking (Figma 7.55): connect (7.56), connected (7.57), sign-in expired (7.58), disconnect (7.59).
class TrackingPage extends StatefulWidget {
  const TrackingPage({super.key});

  @override
  State<TrackingPage> createState() => _TrackingPageState();
}

class _TrackingPageState extends State<TrackingPage> {
  @override
  void initState() {
    super.initState();
    Trackers.changed.addListener(_redraw);
  }

  @override
  void dispose() {
    Trackers.changed.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() => mounted ? setState(() {}) : null;

  Future<void> _tap(Tracker t) async {
    final l = Trackers.login(t.id);
    if (l == null || l.expired) {
      await connectTracker(context, t);
      return;
    }
    final go = await showBtDialog<bool>(
      context: context,
      builder: (c) => BtAlert(
        title: 'Disconnect ${t.name}?',
        message: 'Tracking stops for every novel. Your ${t.name} list stays as it is.',
        action: 'Disconnect',
        actionKey: const Key('tracker-disconnect'),
        destructive: true,
        onAction: () => Navigator.of(c).pop(true),
      ),
    );
    if (go != true) return;
    await Trackers.signOut(t.id);
    if (mounted) Toast.show(context, 'Disconnected ${t.name}', icon: 'tick');
  }

  Widget _switches(List<(String, String, String?, bool)> rows) => card([
    for (final (key, label, detail, def) in rows)
      SwitchRow(
        key: Key(key),
        label: label,
        detail: detail,
        on: _pref(key, def),
        onTap: () async {
          await setAppPref(key: key, value: _pref(key, def) ? 'off' : 'on');
          if (mounted) setState(() {});
        },
      ),
  ]);

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('tracking-page'),
    action: helpButton(context, 'About Tracking', faq: trackingFaq),
    children: [
      pageTitle('Tracking', 'Updates your lists on other sites as you read.'),
      card(icons: true, [
        for (final tr in trackers)
          Builder(
            builder: (context) {
              final l = Trackers.login(tr.id);
              return IconRow(
                key: Key('tracker-${tr.id}'),
                icon: 'bookmark',
                logo: TrackerLogo(tr, size: 30),
                label: tr.name,
                detail: l != null && l.expired ? 'Sign-in expired' : null,
                detailColor: Paper.danger,
                value: 'Connected',
                trailing: l != null && !l.expired
                    ? null
                    : rowAction(l == null ? 'Connect' : 'Reconnect', key: Key('tracker-action-${tr.id}')),
                onTap: () => _tap(tr),
              );
            },
          ),
      ]),
      // How tracking behaves only matters once there is somewhere to track.
      if (trackers.any((t) => Trackers.login(t.id) != null)) ...[
        pageHead('As You Read'),
        _switches(_whileReading),
        pageHead('Your Library'),
        _switches(_inLibrary),
      ],
      pageNote('Sends only status, chapter, score and dates. Nothing is sent in Incognito.'),
    ],
  );
}

// ── AI providers (7.60–7.64): every AI and online-voice key, in one place ──────

/// Keys saved on this device: `{service: key or address}`, sealed by the Android Keystore ("ks1:…"). Text AI
/// (gemini, openrouter, openai, claude, ollama) and voices (gemini, eleven) share this one store.
/// An empty or damaged value reads as no keys (never a crash in every AI screen).
Map<String, String> aiProviders() {
  try {
    return (jsonDecode(appPref(key: 'ai.providers') ?? '{}') as Map).cast<String, String>();
  } on Object {
    return {};
  }
}

/// The key (or Ollama address) saved for [service]; null when none, or when it was sealed on another phone.
Future<String?> aiKey(String service) async {
  final v = aiProviders()[service];
  if (v == null || !v.startsWith('ks1:')) return v; // saved before keys were sealed
  try {
    return await _screen.invokeMethod<String>('unseal', v.substring(4));
  } on PlatformException {
    return null;
  }
}

/// Seal and save [key] for [service]; also seals keys saved before sealing existed.
Future<void> saveAiKey(String service, String key) async {
  final all = {...aiProviders(), service: key};
  for (final e in all.entries.toList()) {
    if (!e.value.startsWith('ks1:')) all[e.key] = 'ks1:${await _screen.invokeMethod<String>('seal', e.value)}';
  }
  await setAppPref(key: 'ai.providers', value: jsonEncode(all));
}

Future<void> removeAiKey(String service) async {
  await setAppPref(key: 'ai.providers', value: jsonEncode(aiProviders()..remove(service)));
  if (appPref(key: 'ai.provider') == service) await setAppPref(key: 'ai.provider', value: '');
}

/// Every online or self-hosted service with a key or address of its own: id, name.
const aiServices = [
  ('gemini', 'Gemini'),
  ('openai', 'OpenAI'),
  ('openrouter', 'OpenRouter'),
  ('claude', 'Claude'),
  ('eleven', 'ElevenLabs'),
  ('other', 'Other'),
  ('ollama', 'Ollama'),
];

/// What Booktale can use each provider for, in the order they are named.
// Only what the app really does with them: a service may offer more.
const aiDoes = <String, List<String>>{
  'gemini': ['text', 'voice'],
  'openai': ['text'],
  'openrouter': ['text'],
  'claude': ['text'],
  'eleven': ['voice'],
  'horde': ['images'],
  'other': ['text'],
  'supertonic': ['voice'],
  'kokoro': ['voice'],
  'ollama': ['text'],
};

/// "Text, voice".
String aiDoesLabel(String id) {
  final s = aiDoes[id]!.join(', ');
  return '${s[0].toUpperCase()}${s.substring(1)}';
}

/// Services that answer text (the AI helpers and AI Picks).
const aiTextServices = ['gemini', 'openrouter', 'openai', 'claude', 'ollama', 'other'];

String aiServiceName(String id) => aiServices.firstWhere((s) => s.$1 == id, orElse: () => (id, id)).$2;

/// The text provider the helpers use: the chosen one, else the first saved.
String? get aiProvider {
  final saved = aiProviders();
  final chosen = appPref(key: 'ai.provider');
  if (chosen != null && saved.containsKey(chosen)) return chosen;
  return aiTextServices.where(saved.containsKey).firstOrNull;
}

Future<void> setAiProvider(String service) => setAppPref(key: 'ai.provider', value: service);

const _defaultModels = {
  'gemini': 'gemini-flash-lite-latest',
  'claude': 'claude-haiku-5-5',
  'openrouter': 'openrouter/free',
};

/// The model [service] answers with.
String aiModel(String service) => appPref(key: 'ai.model.$service') ?? _defaultModels[service] ?? '';

Future<void> setAiModel(String service, String model) => setAppPref(key: 'ai.model.$service', value: model);

/// A sensible model from [ids] for a newly saved provider.
String _pickModel(String service, List<String> ids) {
  final d = _defaultModels[service];
  if (d != null && (ids.isEmpty || ids.contains(d))) return d;
  return ids.firstWhere((m) => service == 'openai' && m.contains('mini'), orElse: () => ids.firstOrNull ?? d ?? '');
}

/// Provider, key and model for an AI call; null when nothing is set up or the key can't be opened here.
Future<({String service, String key, String model})?> aiActive() async {
  final s = aiProvider;
  if (s == null) return null;
  final key = await aiKey(s);
  if (key == null) return null;
  return (service: s, key: key, model: aiModel(s));
}

/// What the key can use: model ids, or voice names for ElevenLabs. Throws a sentence to show.
Future<List<String>> _listFor(String service, String key) async => service == 'eleven'
    ? [for (final v in await ttsCloudVoices(service: service, key: key)) v.id]
    : aiModels(service: service, key: key);

/// Ask the service what this key can use. Returns how many it lists; throws a sentence to show.
Future<int> checkAiKey(String service, String key) async => (await _listFor(service, key)).length;

/// A provider's initial on a tile, where a row would have its icon.
class ProviderTile extends StatelessWidget {
  const ProviderTile(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(9)),
    child: ExcludeSemantics(
      child: Text(
        name == 'OpenRouter' ? 'OR' : (name == 'Ollama' ? 'OL' : name[0]),
        textScaler: TextScaler.noScaling, // a mark, not text
        style: Txt.button.copyWith(fontSize: 14, height: 1, color: Paper.accent),
      ),
    ),
  );
}

/// Opens [service]'s key form, then says what came of it.
Future<void> openProvider(BuildContext context, String service) async {
  final local = localModels.where((m) => m.id == service).firstOrNull;
  final done = await Navigator.of(context).push(
    MaterialPageRoute<String>(builder: (_) => local != null ? LocalVoicePage(local) : ProviderKeyPage(service)),
  );
  if (done != null && context.mounted) Toast.show(context, done, icon: 'check-circle', done: true);
}

/// Everything that can be added, by where it runs. [show] opens it on one use: text, voice or images.
class AddProviderPage extends StatefulWidget {
  const AddProviderPage({super.key, this.show = 'all'});

  final String show;

  @override
  State<AddProviderPage> createState() => _AddProviderPageState();
}

class _AddProviderPageState extends State<AddProviderPage> {
  static const _uses = ['all', 'text', 'voice', 'images'];
  late var _show = widget.show;

  static const _groups = [
    ('Online', ['gemini', 'openai', 'openrouter', 'claude', 'eleven', 'horde', 'other']),
    ('On Your Devices', ['supertonic', 'kokoro', 'ollama']),
  ];

  Widget _row(String id, Set<String> saved) {
    final local = localModels.where((m) => m.id == id).firstOrNull;
    final added = saved.contains(id) || (local != null && localInstalled(id));
    final name = local?.name ?? (id == 'horde' ? 'AI Horde' : aiServiceName(id));
    final about = switch (id) {
      'horde' => 'free',
      'other' => 'OpenAI-compatible',
      'ollama' => 'on your computer',
      _ => local == null ? null : megabytes(ttsLocalDownloadBytes(model: id)),
    };
    return IconRow(
      key: Key('ai-provider-$id'),
      icon: 'sparkles',
      logo: ProviderTile(name),
      label: name,
      detail: [aiDoesLabel(id), ?about].join(' · '),
      value: 'Added',
      trailing: id == 'horde'
          ? Text('Included', style: Txt.button.copyWith(color: Paper.fg2, fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]))
          : added
          ? null
          : rowAction(local != null ? 'Download' : (id == 'ollama' ? 'Set Up' : 'Add Key')),
      onTap: id == 'horde'
          ? null
          : () async {
              await openProvider(context, id);
              if (mounted) setState(() {});
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final saved = aiProviders().keys.toSet();
    return TitlePage(
      key: const Key('ai-providers'),
      action: helpButton(context, 'Add Provider', steps: aiSteps['gemini']!, faq: aiFaq),
      children: [
        pageTitle('Add Provider'),
        Segments(
          labels: const ['All', 'Text', 'Voice', 'Images'],
          index: _uses.indexOf(_show),
          onChanged: (i) => setState(() => _show = _uses[i]),
        ),
        for (final (place, ids) in _groups)
          if ([for (final id in ids) if (_show == 'all' || aiDoes[id]!.contains(_show)) id] case final shown
              when shown.isNotEmpty) ...[
            pageHead(place),
            card(icons: true, [for (final id in shown) _row(id, saved)]),
          ],
        pageNote('Keys are encrypted on this device and sent only to their own service.'),
      ],
    );
  }
}

/// One provider's key (Figma 7.61, 7.62 checking, 7.64 key not working). Returns a toast line when saved.
class ProviderKeyPage extends StatefulWidget {
  const ProviderKeyPage(this.service, {super.key});

  final String service;

  @override
  State<ProviderKeyPage> createState() => _ProviderKeyPageState();
}

class _ProviderKeyPageState extends State<ProviderKeyPage> {
  String get _service => widget.service;
  final _key = TextEditingController();
  final _base = TextEditingController(); // Other: the API address
  var _checking = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    _base.dispose();
    super.dispose();
  }

  bool get _ollama => _service == 'ollama';
  bool get _other => _service == 'other';
  List<SetupStep> get _steps => aiSteps[_service] ?? serviceHelp['eleven']!.steps;

  Future<void> _save() async {
    // Other is stored as "<address> <key>" (bt-core ai.rs other_parts); its key may be empty.
    final key = _other ? '${_base.text.trim()} ${_key.text.trim()}'.trim() : _key.text.trim();
    if (key.isEmpty || _checking || (_other && _base.text.trim().isEmpty)) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final ids = await _listFor(_service, key);
      await saveAiKey(_service, key);
      if (aiTextServices.contains(_service)) {
        if (appPref(key: 'ai.model.$_service') == null) await setAiModel(_service, _pickModel(_service, ids));
        if (aiProvider == _service || appPref(key: 'ai.provider')?.isNotEmpty != true) await setAiProvider(_service);
      }
      if (!mounted) return;
      final n = ids.length;
      final what = _service == 'eleven' ? 'voice' : 'model';
      Navigator.of(context).pop('${aiServiceName(_service)} is working · $n $what${n == 1 ? '' : 's'} found');
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _remove() async {
    await removeAiKey(_service);
    if (_service == 'gemini' || _service == 'eleven') {
      if (listening.voice.startsWith('$_service:')) await listening.setVoice('');
    }
    if (mounted) Navigator.of(context).pop('${aiServiceName(_service)} key removed');
  }

  @override
  Widget build(BuildContext context) {
    final name = aiServiceName(_service);
    final saved = aiProviders().containsKey(_service);
    return TitlePage(
      key: const Key('add-provider'),
      action: helpButton(context, name, steps: _steps, faq: aiFaq),
      children: [
        pageTitle(name, _other ? 'Any OpenAI-compatible service' : aiDoesLabel(_service)),
        if (_other) ...[
          pageHead('Address'),
          Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
            child: TextField(
              key: const Key('provider-base'),
              controller: _base,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              style: Txt.body,
              decoration: InputDecoration.collapsed(
                hintText: 'https://api.groq.com/openai/v1',
                hintStyle: Txt.body.copyWith(color: Paper.fg2),
              ),
            ),
          ),
        ],
        pageHead(_ollama ? 'Address' : (saved ? 'Replace Key' : (_other ? 'API Key (If Needed)' : 'API Key'))),
        Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: Paper.panel,
            borderRadius: BorderRadius.circular(16),
            border: _error == null ? null : Border.all(color: Paper.danger),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('provider-key'),
                  controller: _key,
                  obscureText: !_ollama,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: Txt.body,
                  decoration: InputDecoration.collapsed(
                    hintText: _ollama
                        ? '192.168.1.20:11434'
                        : (saved ? 'Key saved · paste a new one' : 'Paste your key'),
                    hintStyle: Txt.body.copyWith(color: Paper.fg2),
                  ),
                ),
              ),
              GestureDetector(
                onTap: () async {
                  final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
                  if (t != null) setState(() => _key.text = t);
                },
                child: Text(
                  'Paste',
                  style: Txt.button.copyWith(color: Paper.accent, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)]),
                ),
              ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              _error!,
              key: const Key('provider-error'),
              style: Txt.footnote.copyWith(color: Paper.danger),
            ),
          ),
        ],
        helpLink(
          context,
          _ollama ? 'How do I set up Ollama?' : 'Don’t have a key? Get one in ${_steps.length} steps',
          name,
          key: const Key('provider-how'),
          steps: _steps,
          faq: aiFaq,
        ),
        const SizedBox(height: 20),
        GestureDetector(
          key: const Key('provider-save'),
          onTap: _save,
          child: Container(
            height: 50,
            decoration: BoxDecoration(color: Paper.inverse, borderRadius: BorderRadius.circular(26)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_checking) ...[
                  LoadingCat.small(color: Paper.onInverse),
                  const SizedBox(width: 8),
                ],
                Text(_checking ? 'Checking' : 'Check and Save', style: Txt.button.copyWith(color: Paper.onInverse)),
              ],
            ),
          ),
        ),
        pageNote(_ollama ? 'Chapters go only to the computer at that address.' : 'Your key is sent only to $name.'),
        if (saved) ...[
          deleteGap,
          card([
            OptionRow(
              key: const Key('provider-remove'),
              label: _ollama ? 'Remove Ollama' : 'Remove Key',
              color: Paper.danger,
              onTap: _remove,
            ),
          ]),
        ],
      ],
    );
  }
}

// ── About (7.68–7.72) ─────────────────────────────────────────────────

/// The issue link for Report a Problem: what happened, then (with [log]) the version, Android and recent app logs,
/// folded away. The issue is public, so file names (Local lines name the person's books) become "a file" and links
/// keep only their site. The oldest log lines go first until the link fits GitHub's limit.
Uri reportUrl(String text, String version, String? log) {
  Uri url(String body) => Uri.parse('$repoUrl/issues/new').replace(queryParameters: {'body': body});
  if (log == null) return url(text);
  final details = '$text\n\n---\nBooktale $version · ${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
  var lines = [
    for (final l in const LineSplitter().convert(log))
      l
          .replaceAllMapped(RegExp(r"Local: .+ isn't a readable"), (_) => "Local: a file isn't a readable")
          .replaceAllMapped(RegExp(r'(https?://[^/\s]+)[^\s]*'), (m) => '${m[1]}/…'),
  ];
  // ponytail: GitHub refuses issue links much past 8 KB; a log too long for that would need a file attachment.
  while (true) {
    final logs = lines.isEmpty ? '' : '\n\n<details><summary>App logs</summary>\n\n```\n${lines.join('\n')}\n```\n</details>';
    final u = url('$details$logs');
    if (lines.isEmpty || u.toString().length <= 7500) return u;
    lines = lines.sublist(lines.length > 10 ? lines.length ~/ 10 : 1);
  }
}

/// Report a Problem (Figma 7.69): opens a prefilled GitHub issue to review before posting.
Future<void> showReportProblem(BuildContext context, String version) async {
  final text = TextEditingController();
  var logs = true;
  final go = await showBtSheet<bool>(
    context,
    title: 'Report a Problem',
    confirmKey: const Key('report-next'),
    onConfirm: (context) async => Navigator.of(context).pop(true),
    builder: (context, setState) => Column(
      key: const Key('report-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 120,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(14)),
          child: TextField(
            key: const Key('report-text'),
            controller: text,
            maxLines: null,
            expands: true,
            style: Txt.body,
            decoration: InputDecoration.collapsed(
              hintText: 'What happened?',
              hintStyle: Txt.body.copyWith(color: Paper.fg2),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(14)),
          child: SwitchRow(
            key: const Key('report-logs'),
            label: 'Include App Logs',
            detail: 'Helps fix the problem. Logs never include your library or notes.',
            on: logs,
            onTap: () => setState(() => logs = !logs),
          ),
        ),
        const SizedBox(height: 14),
        Text('Opens GitHub so you can review it before posting.', style: Txt.footnote),
      ],
    ),
  );
  final body = text.text.trim();
  if (go != true) return;
  final log = logs ? await recentLog(maxLines: 200).catchError((_) => '') : null;
  openInBrowser(reportUrl(body, version, log).toString());
}

/// Privacy (Figma 7.70).
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('privacy-page'),
    children: [
      pageTitle('Privacy'),
      Panel(
        indent: 52,
        radius: 14,
        children: [
          for (final (icon, title, text) in const [
            ('user', 'No account', 'You never sign up or sign in to use Booktale.'),
            ('folder', 'Your library stays on this device', 'It’s sent only to services you turn on, like Sync, Tracking or AI.'),
            ('refresh', 'Backups are yours', 'Backups are saved on this device, or where you choose to save them.'),
            ('extension', 'Sources talk to their websites', 'Novel sources only contact the sites they read from. Catalogues only contact your own server.'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  BtIcon(icon, size: 22, color: Paper.accent),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: Txt.headline),
                        const SizedBox(height: 2),
                        Text(text, style: Txt.subhead.copyWith(color: Paper.fg2)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      pageNote('Booktale never sends crash reports by itself. You choose when to report a problem.'),
    ],
  );
}

/// What Flutter's own list leaves out: Booktale's notices, the fonts and the Rust crates (tools/licenses.py).
Stream<LicenseEntry> bundledLicenses(AssetBundle bundle) async* {
  final all = await bundle.loadString('assets/licenses.txt', cache: false);
  for (final entry in all.split('\n${'-' * 80}\n')) {
    final gap = entry.indexOf('\n\n');
    yield LicenseEntryWithLineBreaks(entry.substring(0, gap).split('\n'), entry.substring(gap + 2));
  }
}

/// Open-Source Licenses (Figma 7.71): the main parts, then every package's full text.
class LicensesPage extends StatelessWidget {
  const LicensesPage({super.key, required this.version});

  final String version;

  @override
  Widget build(BuildContext context) {
    void all() => showLicensePage(context: context, applicationName: 'Booktale', applicationVersion: version);
    return TitlePage(
      key: const Key('licenses-page'),
      children: [
        pageTitle('Licenses'),
        Panel(
          indent: 16,
          radius: 14,
          children: [
            for (final (name, license) in const [
              ('Flutter', 'BSD-3-Clause'),
              ('Rust', 'MIT / Apache-2.0'),
              ('flutter_rust_bridge', 'MIT'),
              ('Mihon (trackers)', 'Apache-2.0'),
              ('sherpa-onnx', 'Apache-2.0'),
              ('Supertonic voices', 'OpenRAIL-M'),
              ('Kokoro voices', 'Apache-2.0'),
              ('Hugeicons', 'MIT'),
              ('SQLite', 'Public Domain'),
              ('Inter, Newsreader', 'OFL-1.1'),
            ])
              _valueRow(name, license, onTap: all),
            OptionRow(
              key: const Key('licenses-all'),
              label: 'All Packages',
              onTap: all,
              trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
            ),
          ],
        ),
        pageNote('Booktale is licensed under Apache-2.0.'),
      ],
    );
  }
}

// ── Something Went Wrong (7.73) ───────────────────────────────────────

/// Something Went Wrong (Figma 7.73): replaces a screen that failed to build.
class ErrorScreen extends StatelessWidget {
  const ErrorScreen({super.key, required this.details, this.onRestart});

  final String details;
  final VoidCallback? onRestart;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Material(
      key: const Key('error-screen'),
      color: Paper.bg,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, pad.top + 40, 16, pad.bottom + 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(child: Golpo('No Connection', size: 200)),
            const SizedBox(height: 18),
            Text('Booktale ran into a problem', style: Txt.largeTitle),
            const SizedBox(height: 12),
            Text(
              'Your library is safe. Restarting usually fixes it.',
              style: Txt.body.copyWith(color: Paper.fg2),
            ),
            const Spacer(),
            SizedBox(
              width: double.infinity,
              child: PillButton(
                key: const Key('error-restart'),
                label: 'Restart Booktale',
                height: 54,
                onTap: onRestart ?? () => restartApp(context, 'Restarted'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: GestureDetector(
                onTap: () => _screen.invokeMethod<void>('share', details).catchError((_) {}),
                child: Container(
                  height: 54,
                  decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(28)),
                  child: Center(child: Text('Share Report', style: Txt.button)),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Center(
              child: GestureDetector(
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: details));
                  if (context.mounted) Toast.show(context, 'Copied', icon: 'tick');
                },
                child: Text(
                  'Copy Details',
                  style: Txt.button.copyWith(color: Paper.accent, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)]),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'No novel text or personal details. You see it before it’s sent.',
              style: Txt.footnote,
            ),
          ],
        ),
      ),
    );
  }
}

// ── App Icon (7.46) ───────────────────────────────────────────────────

/// Launcher icon styles: (alias name in AndroidManifest, label, picture in assets/app-icons). Drawn by
/// tool/app_icons.py, which also writes the Android drawables.
const appIcons = [
  ('Paper', 'Paper', 'paper'),
  ('Ember', 'Ember', 'ember'),
  ('Halftone', 'Dots', 'halftone'),
  ('HalftoneDark', 'Dots Dark', 'halftone-dark'),
  ('Night', 'Night', 'night'),
  ('Ink', 'Ink', 'ink'),
];

/// The chosen style; an older build's colour names fall back to Paper.
String get appIcon {
  final v = appPref(key: 'app.icon');
  return appIcons.any((i) => i.$1 == v) ? v! : 'Paper';
}

/// Keep the launcher entry on the saved choice. A choice from an older build (its style is gone) would leave no
/// entry on at all: it becomes Paper. Re-enabling an enabled entry changes nothing.
void syncAppIcon() {
  if (appPref(key: 'app.icon') == null) return;
  _screen.invokeMethod<bool>('setAppIcon', appIcon).then((_) => setAppPref(key: 'app.icon', value: appIcon)).ignore();
}

/// An app icon style, cropped the way a launcher shows it.
class AppIconArt extends StatelessWidget {
  const AppIconArt({super.key, required this.file, required this.size});

  final String file;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset('assets/app-icons/$file.svg', width: size, height: size);
}

/// Switch the launcher icon (Android activity aliases). True when it changed.
Future<bool> pickAppIcon(BuildContext context, String name) async {
  if (name == appIcon) return false;
  final ok = await _screen.invokeMethod<bool>('setAppIcon', name).catchError((_) => false) == true;
  if (!context.mounted) return false;
  if (!ok) {
    Toast.show(context, 'Couldn’t change the app icon', icon: 'alert');
    return false;
  }
  await setAppPref(key: 'app.icon', value: name);
  if (context.mounted) Toast.show(context, 'App icon changed. It may take a moment to show', icon: 'check-circle', done: true);
  return true;
}

// ── E-ink (7.47, 7.48) ────────────────────────────────────────────────

bool get einkOn => appPref(key: 'eink') == 'on';

Widget _einkRow(String icon, String text) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: Row(
    children: [
      BtIcon(icon, size: 18, color: Paper.fg2),
      const SizedBox(width: 10),
      Expanded(
        child: Text(text, style: Txt.body.copyWith(fontSize: 15, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)])),
      ),
    ],
  ),
);

/// Turn On E-ink Mode? (Figma 7.47) and Turn Off E-ink Mode? (7.48). True when something changed.
Future<bool> showEinkSheet(BuildContext context) async {
  final on = einkOn;
  final pick = await showPlainSheet<String>(
    context,
    (context, _) => Column(
      key: Key(on ? 'eink-off-sheet' : 'eink-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(on ? 'Turn Off E-ink Mode?' : 'Turn On E-ink Mode?', style: Txt.section),
        const SizedBox(height: 10),
        Text(
          on
              ? 'Go back to the reader settings you had before, or keep the ones you have now.'
              : 'Makes Booktale easier to read on E-ink screens, like a Kindle’s. You can go back to your own settings later.',
          style: Txt.body.copyWith(color: Paper.fg2),
        ),
        const SizedBox(height: 14),
        if (!on)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            decoration: BoxDecoration(color: Paper.bg, borderRadius: BorderRadius.circular(18)),
            child: Column(
              children: [
                _einkRow('moon', 'Black-and-white pages'),
                _einkRow('book-open', 'Turn pages instead of scrolling'),
                _einkRow('list', 'Tap the edges to turn pages'),
                _einkRow('pause', 'No animations'),
              ],
            ),
          ),
        const SizedBox(height: 18),
        on
            ? _buttons(
                context,
                ('Keep Current', const Key('eink-keep'), () => Navigator.of(context).pop('keep')),
                ('Restore Previous', const Key('eink-restore'), () => Navigator.of(context).pop('restore'), Paper.inverse),
              )
            : _buttons(
                context,
                ('Colours Only', const Key('eink-theme'), () => Navigator.of(context).pop('theme')),
                ('Turn On', const Key('eink-on'), () => Navigator.of(context).pop('on'), Paper.inverse),
              ),
      ],
    ),
  );
  if (pick == null) return false;
  final s = await readerSettings();
  switch (pick) {
    case 'theme' || 'on':
      await setAppPref(
        key: 'eink.saved',
        value: jsonEncode({
          'theme': s.theme,
          'night': s.nightInDarkMode,
          'paged': s.paged,
          'turn': s.pageTurn,
          'edges': s.tapEdges,
        }),
      );
      await setReaderSettings(
        settings: pick == 'theme'
            ? s.copy(theme: 'focus', nightInDarkMode: false)
            : s.copy(theme: 'focus', nightInDarkMode: false, paged: true, pageTurn: 'none', tapEdges: true),
      );
      await setAppPref(key: 'eink', value: 'on');
      appLook.setEink(true);
    case 'restore':
      final j = jsonDecode(appPref(key: 'eink.saved') ?? '{}') as Map;
      await setReaderSettings(
        settings: s.copy(
          theme: j['theme'] as String?,
          nightInDarkMode: j['night'] as bool?,
          paged: j['paged'] as bool?,
          pageTurn: j['turn'] as String?,
          tapEdges: j['edges'] as bool?,
        ),
      );
      await setAppPref(key: 'eink', value: 'off');
      appLook.setEink(false);
    case 'keep':
      await setAppPref(key: 'eink', value: 'off');
      appLook.setEink(false);
  }
  return true;
}
