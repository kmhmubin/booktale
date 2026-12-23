import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../main.dart' show restartApp;
import '../../src/rust/api/backup.dart';
import '../../src/rust/api/ai.dart';
import '../../src/rust/api/folder.dart' show recentLog;
import '../../src/rust/api/library.dart';
import '../../src/rust/api/tts.dart';
import '../../theme/components.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../../theme/look.dart' show appLook;
import '../browse/browse.dart' show openInBrowser;
import '../reader/appearance.dart' show ReaderSettingsCopy;
import '../trackers/tracking_sheet.dart' show connectTracker;
import '../trackers/trackers.dart';
import 'downloads_page.dart' show sizeOf;
import 'settings_pages.dart' show SwitchRow;
import 'settings_help.dart';
import '../listen/kokoro_page.dart' show KokoroPage;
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

// ── Storage (7.42, 7.43) ──────────────────────────────────────────────

/// Settings › Storage › Cached Pages: size and Clear (Figma 7.42, 7.43).
class CachedPagesRow extends StatefulWidget {
  const CachedPagesRow({super.key});

  @override
  State<CachedPagesRow> createState() => _CachedPagesRowState();
}

class _CachedPagesRowState extends State<CachedPagesRow> {
  int? _bytes;

  @override
  void initState() {
    super.initState();
    cachedBytes().then((b) {
      if (mounted) setState(() => _bytes = b.toInt());
    });
  }

  Future<void> _clear() async {
    final freed = (await clearCached()).toInt();
    final tmp = await getTemporaryDirectory();
    for (final f in tmp.listSync()) {
      try {
        f.deleteSync(recursive: true);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _bytes = 0);
    Toast.show(context, 'Cleared ${sizeOf(freed)}', icon: 'delete');
  }

  @override
  Widget build(BuildContext context) => IconRow(
    key: const Key('settings-cache'),
    icon: 'folder',
    label: 'Cached Pages',
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_bytes == null ? '' : sizeOf(_bytes!), style: Txt.body.copyWith(color: Paper.fg2)),
        const SizedBox(width: 12),
        GestureDetector(
          key: const Key('settings-cache-clear'),
          onTap: (_bytes ?? 0) == 0 ? null : _clear,
          child: Text('Clear', style: Txt.body.copyWith(color: (_bytes ?? 0) == 0 ? Paper.fg2 : Paper.accent)),
        ),
      ],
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
        Text('Erase everything on this phone?', style: Txt.section),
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
            label: 'Make a backup first',
            detail: 'Saved to Downloads so you can restore later',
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
  await eraseAllData();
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
                        Text('System Default', style: Txt.body),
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

String _afterLabel(int s) => switch (s) {
  0 => 'Immediately',
  60 => 'After 1 Minute',
  _ => 'After ${s ~/ 60} Minutes',
};

/// App Lock (Figma 7.65, 7.66 Lock After).
class AppLockPage extends StatefulWidget {
  const AppLockPage({super.key});

  @override
  State<AppLockPage> createState() => _AppLockPageState();
}

class _AppLockPageState extends State<AppLockPage> {
  Future<void> _toggle() async {
    if (!appLockOn && await _screen.invokeMethod<bool>('canUnlock').catchError((_) => false) != true) {
      if (mounted) Toast.show(context, 'Set a screen lock in Android Settings first.');
      return;
    }
    AppLockGate.prompting = true;
    final ok = await _screen.invokeMethod<bool>('unlock', 'App Lock').catchError((_) => false) == true;
    AppLockGate.prompting = false;
    if (!ok) return;
    await setAppPref(key: 'lock.on', value: appLockOn ? 'off' : 'on');
    if (mounted) setState(() {});
  }

  Future<void> _after(Rect anchor) async {
    final pick = await showPopover<int>(
      context,
      anchor: anchor,
      width: 250,
      dim: true,
      items: (context) => [
        for (final s in const [0, 60, 300, 900])
          MenuRow(
            key: Key('lock-after-$s'),
            label: _afterLabel(s),
            trailing: s == appLockAfter ? BtIcon('tick', size: 20, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(s),
          ),
      ],
    );
    if (pick == null) return;
    await setAppPref(key: 'lock.after', value: '$pick');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('app-lock-page'),
    children: [
      pageTitle('App Lock'),
      Panel(
        indent: 16,
        radius: 14,
        children: [
          SwitchRow(key: const Key('lock-require'), label: 'Require Unlock', on: appLockOn, onTap: _toggle),
          if (appLockOn)
            Builder(
              builder: (cx) => _valueRow(
                'Lock After',
                _afterLabel(appLockAfter),
                key: const Key('lock-after'),
                onTap: () => _after(rectOf(cx)),
              ),
            ),
        ],
      ),
      pageNote('Uses your fingerprint, face or screen lock. Booktale never sees it.'),
    ],
  );
}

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

const _trackPrefs = [
  ('track.each', 'Update after each chapter', null, true),
  ('track.toast', 'Show Undo after updates', null, true),
  ('track.complete', 'Mark Completed at last chapter', null, true),
  ('track.ask', 'Ask before updating', null, false),
  ('track.marked', 'Count chapters I mark read', null, true),
  ('track.pull', 'Get progress from trackers', 'When you read elsewhere', true),
  ('track.library', 'Sync when the library updates', null, true),
  ('track.onadd', 'Open Tracking for new novels', null, false),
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
    final go = await showDialog<bool>(
      context: context,
      animationStyle: einkStyle,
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

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('tracking-page'),
    action: helpButton(context, 'About Tracking', faq: trackingFaq),
    children: [
      pageTitle(
        'Tracking',
        'Update your lists on other sites as you read.',
      ),
      pageLabel('Services'),
      Panel(
        indent: 16,
        radius: 20,
        children: [
          for (final tr in trackers)
            Builder(
              builder: (context) {
                final l = Trackers.login(tr.id);
                return GestureDetector(
                  key: Key('tracker-${tr.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _tap(tr),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        TrackerLogo(tr, size: 32),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(tr.name, style: Txt.body),
                              Text(
                                l == null
                                    ? tr.detail
                                    : l.expired
                                    ? 'Sign-in expired'
                                    : 'Connected as ${l.name}',
                                style: Txt.footnote.copyWith(color: l != null && l.expired ? Paper.danger : null),
                              ),
                            ],
                          ),
                        ),
                        // The action, in words; a connected service has none here (tap to disconnect).
                        if (l == null || l.expired)
                          Text(
                            l == null ? 'Connect' : 'Reconnect',
                            key: Key('tracker-action-${tr.id}'),
                            style: Txt.button.copyWith(color: Paper.accent, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)]),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
      pageLabel('When you read'),
      Panel(
        indent: 16,
        radius: 20,
        children: [
          for (final (key, label, detail, def) in _trackPrefs)
            SwitchRow(
              key: Key(key),
              label: label,
              detail: detail,
              on: _pref(key, def),
              onTap: () async {
                await setAppPref(key: key, value: _pref(key, def) ? 'off' : 'on');
                setState(() {});
              },
            ),
        ],
      ),
      pageNote(
        'Only status, chapter, score and dates are sent. Nothing is sent in Incognito.',
      ),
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

const aiServices = [
  ('gemini', 'Gemini', 'Free key from Google AI Studio'),
  ('openrouter', 'OpenRouter', 'Free models with a free key'),
  ('openai', 'OpenAI', 'Your own key'),
  ('claude', 'Claude', 'Your own key'),
  ('ollama', 'Ollama', 'Runs on your own computer, no key'),
  ('other', 'Other', 'Any OpenAI-compatible service'),
  ('eleven', 'ElevenLabs', 'Natural voices · your own key'),
];

/// What each key turns on.
const aiUnlocks = {
  'gemini': 'Text · Voices',
  'openrouter': 'Text',
  'openai': 'Text',
  'claude': 'Text',
  'ollama': 'Text',
  'other': 'Text',
  'eleven': 'Voices',
};

/// Services that answer text (the AI helpers and AI Picks).
const aiTextServices = ['gemini', 'openrouter', 'openai', 'claude', 'ollama', 'other'];

String aiServiceName(String id) => aiServices.firstWhere((s) => s.$1 == id, orElse: () => (id, id, '')).$2;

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

/// When [service] has no key: says so, and offers its key form in AI Providers (7.61). True when a key exists
/// afterwards. [feature] reads in the title: "ElevenLabs voices need your ElevenLabs key".
Future<bool> needKey(BuildContext context, String service, String feature) async {
  if (aiProviders().containsKey(service)) return true;
  final name = aiServiceName(service);
  final go = await showBtSheet<bool>(
    context,
    title: '',
    builder: (context, _) => Column(
      key: const Key('need-key'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$name $feature need your $name key', style: Txt.section, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(
          'Keys live in AI Providers, so you add each one once.',
          style: Txt.subhead.copyWith(color: Paper.fg2),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        PillButton(
          key: const Key('need-key-add'),
          label: 'Add Key in AI Providers',
          onTap: () => Navigator.of(context).pop(true),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return false;
  final done = await Navigator.of(context)
      .push(MaterialPageRoute<String>(builder: (_) => AddProviderPage(service: service)));
  if (done != null && context.mounted) Toast.show(context, done, icon: 'check-circle');
  return aiProviders().containsKey(service);
}

/// AI Providers: every key the app can use, and what each turns on. Features only choose among these.
class AiProvidersPage extends StatefulWidget {
  const AiProvidersPage({super.key});

  @override
  State<AiProvidersPage> createState() => _AiProvidersPageState();
}

class _AiProvidersPageState extends State<AiProvidersPage> {
  Future<void> _open(String service) async {
    final done = await Navigator.of(context)
        .push(MaterialPageRoute<String>(builder: (_) => AddProviderPage(service: service)));
    if (!mounted) return;
    setState(() {});
    if (done != null) Toast.show(context, done, icon: 'check-circle');
  }

  @override
  Widget build(BuildContext context) {
    final saved = aiProviders();
    return TitlePage(
      key: const Key('ai-providers'),
      action: helpButton(context, 'AI Providers', steps: aiSteps['gemini']!, faq: aiFaq),
      children: [
        pageTitle('AI Providers', 'Add each one once. AI features and voices use them.'),
        pageLabel('With Your Own Key'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            for (final (id, label, _) in aiServices)
              IconRow(
                key: Key('ai-provider-$id'),
                icon: 'key',
                label: label,
                detail: aiUnlocks[id],
                value: saved.containsKey(id) ? 'Key saved' : 'Add key',
                onTap: () => _open(id),
              ),
          ],
        ),
        pageLabel('On This Phone'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('ai-provider-kokoro'),
              icon: 'sparkles',
              label: 'Kokoro',
              detail: 'Voices · free, works offline',
              value: ttsKokoroSize() > BigInt.zero ? 'Downloaded' : 'Download',
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const KokoroPage()));
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
        pageLabel('Free'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('ai-provider-horde'),
              icon: 'image',
              label: 'AI Horde',
              detail: 'Images · free, no key',
              trailing: const SizedBox(),
            ),
          ],
        ),
        pageNote('Keys are encrypted on this device and sent only to their own service.'),
      ],
    );
  }
}

/// One provider's key (Figma 7.61, 7.62 checking, 7.64 key not working). Returns a toast line when saved.
/// Without [service] the reader picks the service first.
class AddProviderPage extends StatefulWidget {
  const AddProviderPage({super.key, this.service});

  final String? service;

  @override
  State<AddProviderPage> createState() => _AddProviderPageState();
}

class _AddProviderPageState extends State<AddProviderPage> {
  late var _service = widget.service ?? 'gemini';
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
        pageTitle(
          widget.service == null ? 'Add a Provider' : name,
          widget.service == null ? null : aiUnlocks[_service],
        ),
        if (widget.service == null) ...[
          pageLabel('Service'),
          Panel(
            indent: 16,
            radius: 20,
            children: [
              for (final (id, label, detail) in aiServices)
                GestureDetector(
                  key: Key('provider-$id'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() {
                    _service = id;
                    _error = null;
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    child: Row(
                      children: [
                        Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _service == id ? Paper.accent : null,
                            border: _service == id ? null : Border.all(color: Paper.sep, width: 1.5),
                          ),
                          child: _service == id
                              ? Center(child: BtIcon('tick', size: 12, color: Paper.onInverse))
                              : null,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(label, style: Txt.body),
                              Text(detail, style: Txt.footnote),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (_other) ...[
          pageLabel('Address'),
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
        pageLabel(_ollama ? 'Address' : (saved ? 'Replace key' : (_other ? 'API key (if it needs one)' : 'API key'))),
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
                  SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 1.5, color: Paper.onInverse),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(_checking ? 'Checking…' : 'Check and Save', style: Txt.button.copyWith(color: Paper.onInverse)),
              ],
            ),
          ),
        ),
        if (saved) ...[
          const SizedBox(height: 20),
          Panel(
            indent: 16,
            children: [
              OptionRow(key: const Key('provider-remove'), label: 'Remove Key', color: Paper.danger, onTap: _remove),
            ],
          ),
        ],
        const SizedBox(height: 20),
        Text(
          _ollama
              ? 'Chapters go only to the computer at that address.'
              : 'Your key is sent only to $name.',
          style: Txt.footnote,
        ),
      ],
    );
  }
}

// ── About (7.68–7.72) ─────────────────────────────────────────────────

/// What's New (Figma 7.68).
Future<void> showWhatsNew(BuildContext context, String version) => showBtSheet<void>(
  context,
  title: 'What’s New',
  builder: (context, _) => Column(
    key: const Key('whats-new'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Version $version', style: Txt.footnote),
      const SizedBox(height: 14),
      Panel(
        indent: 46,
        radius: 14,
        color: Paper.selected,
        children: [
          for (final (icon, title, text) in const [
            ('extension', 'Extensions', 'Add sources from community repositories you trust.'),
            ('star', 'For You', 'Picks based on what you read, with the reason shown.'),
            ('headphones', 'Listen', 'Have any chapter read aloud.'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  BtIcon(icon, size: 20, color: Paper.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: Txt.body),
                        Text(text, style: Txt.footnote),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ],
  ),
);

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
            ('user', 'No account', 'You don’t sign up. There’s nothing to sign in to.'),
            ('folder', 'Everything stays on this device', 'Your library, progress and notes live here.'),
            ('refresh', 'Backups are yours', 'Backups are saved on this phone, or where you choose to save them.'),
            ('extension', 'Sources talk to their websites', 'Extensions only contact the sites they read from.'),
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
      pageNote('Crash reports are off. Nothing is sent unless you report a problem.'),
    ],
  );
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
        pageNote('Booktale is licensed under GPL-3.0.'),
      ],
    );
  }
}

/// Newest release on GitHub, or null when this one is newest. Throws when it can't check.
Future<({String version, String notes, String url})?> latestRelease(String current) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(Uri.parse('https://api.github.com/repos/kmhmubin/booktale/releases/latest'));
    req.headers.set('accept', 'application/vnd.github+json');
    final res = await req.close().timeout(const Duration(seconds: 15));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode == 404) return null; // no releases yet
    if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
    final j = jsonDecode(body) as Map;
    final v = '${j['tag_name']}'.replaceFirst(RegExp('^v'), '');
    List<int> parts(String s) => [for (final p in s.split('.')) int.tryParse(p) ?? 0];
    final a = parts(v), b = parts(current);
    for (var i = 0; i < 3; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x > y ? (version: v, notes: '${j['body'] ?? ''}', url: '${j['html_url']}') : null;
    }
    return null;
  } finally {
    client.close();
  }
}

/// Update Available (Figma 7.72).
Future<void> showUpdateAvailable(
  BuildContext context,
  String current,
  ({String version, String notes, String url}) r,
) => showPlainSheet<void>(context, (context, _) {
  final points = [
    for (final l in r.notes.split('\n'))
      if (RegExp(r'^\s*[-*•]\s+').hasMatch(l)) l.replaceFirst(RegExp(r'^\s*[-*•]\s+'), '').trim(),
  ].take(3);
  return Column(
    key: const Key('update-available'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const SvgPictureAppIcon(size: 56),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Booktale ${r.version} is ready', style: Txt.section),
                Text('You have $current', style: Txt.footnote),
              ],
            ),
          ),
        ],
      ),
      if (points.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text('What’s new', style: Txt.footnote),
        const SizedBox(height: 8),
        for (final p in points)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(p, style: Txt.body)),
              ],
            ),
          ),
      ],
      const SizedBox(height: 14),
      SizedBox(
        width: double.infinity,
        child: PillButton(
          key: const Key('update-go'),
          label: 'Update',
          height: 50,
          onTap: () {
            Navigator.of(context).pop();
            openInBrowser(r.url);
          },
        ),
      ),
      const SizedBox(height: 14),
      Center(
        child: GestureDetector(
          onTap: () => Navigator.of(context).pop(),
          child: Text(
            'Later',
            style: Txt.button.copyWith(color: Paper.fg2, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)]),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Text('Opens the official GitHub release. Your library stays as it is.', style: Txt.footnote),
    ],
  );
});

// ── Something Went Wrong (7.73) ───────────────────────────────────────

/// Something Went Wrong (Figma 7.73): replaces a screen that failed to build.
class ErrorScreen extends StatelessWidget {
  const ErrorScreen({super.key, required this.details});

  final String details;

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
                onTap: () => restartApp(context, 'Restarted'),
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
  ('Halftone', 'Halftone', 'halftone'),
  ('HalftoneDark', 'Halftone Dark', 'halftone-dark'),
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
    Toast.show(context, 'Couldn’t change the icon', icon: 'alert');
    return false;
  }
  await setAppPref(key: 'app.icon', value: name);
  if (context.mounted) Toast.show(context, 'Icon changed · your home screen may take a moment', icon: 'check-circle');
  return true;
}

/// App Icon (Figma 7.46): the launcher icon's colours, switched with Android activity aliases.
class AppIconPage extends StatefulWidget {
  const AppIconPage({super.key});

  @override
  State<AppIconPage> createState() => _AppIconPageState();
}

class _AppIconPageState extends State<AppIconPage> {
  Future<void> _pick(String name) async {
    if (await pickAppIcon(context, name) && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('app-icon-page'),
    children: [
      pageTitle(
        'App Icon',
        'Golpo stays the same. Only the colours change.',
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 12,
        runSpacing: 16,
        alignment: WrapAlignment.spaceBetween,
        children: [
          for (final (name, label, file) in appIcons)
            GestureDetector(
              key: Key('app-icon-$name'),
              onTap: () => _pick(name),
              child: Column(
                children: [
                  Container(
                    width: 104,
                    height: 104,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: name == appIcon ? Paper.accent : Colors.transparent, width: 2.5),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(21),
                      child: AppIconArt(file: file, size: 96),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    label,
                    style: Txt.subhead.copyWith(
                      color: name == appIcon ? Paper.accent : Paper.fg,
                      fontWeight: name == appIcon ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ],
  );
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

/// Set up Booktale for E-ink? (Figma 7.47) and Turn off E-ink mode? (7.48). True when something changed.
Future<bool> showEinkSheet(BuildContext context) async {
  final on = einkOn;
  final pick = await showPlainSheet<String>(
    context,
    (context, _) => Column(
      key: Key(on ? 'eink-off-sheet' : 'eink-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(on ? 'Turn off E-ink mode?' : 'Set up Booktale for E-ink?', style: Txt.section),
        const SizedBox(height: 10),
        Text(
          on
              ? 'You can keep the page turns and quieter motion, or go back to how things were before.'
              : 'Makes pages easy to read on Kindle-style screens. Your current settings are saved first.',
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
                _einkRow('list', 'Page buttons at the edges'),
                _einkRow('pause', 'No page-turn animation'),
              ],
            ),
          ),
        const SizedBox(height: 18),
        on
            ? _buttons(
                context,
                ('Keep Settings', const Key('eink-keep'), () => Navigator.of(context).pop('keep')),
                ('Restore Mine', const Key('eink-restore'), () => Navigator.of(context).pop('restore'), Paper.inverse),
              )
            : _buttons(
                context,
                ('Theme Only', const Key('eink-theme'), () => Navigator.of(context).pop('theme')),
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
