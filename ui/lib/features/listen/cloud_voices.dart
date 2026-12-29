import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/tts.dart';
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/faq.dart';
import '../../theme/paper.dart';
import '../more/settings_extras.dart' show aiKey, aiProviders, needKey;
import 'listen.dart';
import 'voice_help.dart';

/// Online voices (spec §9.3): official speech services under the reader's own key. Audio is cached on the phone;
/// a sentence the service can't deliver is read by the device voice and the service rests a minute.
/// Gemini shares its key with the AI features (More › AI Providers), so readers who set up AI get these voices with no setup.

/// One line for the Voice page row, where the longer description won't fit.
const cloudShort = {'gemini': 'Natural · paid, small free limit', 'eleven': 'Most natural · paid, small free limit'};

const cloudServices = [
  ('gemini', 'Gemini', 'Google’s natural voices · paid, with a small free limit'),
  ('eleven', 'ElevenLabs', 'The most natural narration · paid, with a small free limit'),
];


/// Online voice keys live with the AI keys (More › AI Providers).
bool hasCloudKey(String service) => aiProviders().containsKey(service);

/// Saved key for [service]; null when none or sealed on another phone.
Future<String?> cloudKey(String service) => aiKey(service);

/// Voice keys used to have their own store (`voice.keys`); move them to AI Providers once. Values are already sealed.
Future<void> migrateVoiceKeys() async {
  final old = appPref(key: 'voice.keys');
  if (old == null || old.isEmpty) return;
  final voice = (jsonDecode(old) as Map).cast<String, String>()..remove('azure')..remove('google');
  // ponytail: a Gemini key saved in both places keeps the AI one (they were shared before; usually the same key).
  final all = {...voice, ...aiProviders()};
  await setAppPref(key: 'ai.providers', value: jsonEncode(all));
  await setAppPref(key: 'voice.keys', value: '');
}

/// Azure Speech and Google Cloud were removed (Dec 2026): their saved keys go, and a reader who used one of their
/// voices is moved back to the phone voice. Run once at start-up.
Future<void> dropRemovedServices() async {
  await migrateVoiceKeys();
  final s = await listenSettings();
  if (s.voice.startsWith('azure:') || s.voice.startsWith('google:')) {
    await setListenSettings(settings: s.copyWith(voice: ''));
  }
}

/// Display name of a chosen cloud voice (ids like ElevenLabs' are opaque), saved when it is picked.
String? cloudVoiceName(String id) {
  final saved = appPref(key: 'voice.cloud.name') ?? '';
  return saved.startsWith('$id\t') ? saved.substring(id.length + 1) : null;
}

/// One service: its key, then its voices in [language] (ElevenLabs voices speak every language).
class CloudVoicesPage extends StatefulWidget {
  const CloudVoicesPage({super.key, required this.service, required this.language});

  final String service;

  /// Language name shown on the Voice page ("English").
  final String language;

  @override
  State<CloudVoicesPage> createState() => _CloudVoicesPageState();
}

class _CloudVoicesPageState extends State<CloudVoicesPage> {
  List<CloudVoice>? _voices;
  var _busy = false;
  String? _error;
  String _chosen = listening.voice;

  (String, String, String) get _info => cloudServices.firstWhere((s) => s.$1 == widget.service);

  @override
  void initState() {
    super.initState();
    if (hasCloudKey(widget.service)) {
      _load();
    } else {
      // No key yet: it's added in AI Providers, then the voices load here.
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final ok = await needKey(context, widget.service, 'voices');
        if (!mounted) return;
        ok ? _load() : Navigator.of(context).pop();
      });
    }
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final key = await cloudKey(widget.service);
      if (key == null) {
        throw 'the saved key can’t be opened on this device. Enter it again in More › AI Providers.';
      }
      final all = await ttsCloudVoices(service: widget.service, key: key);
      if (mounted) setState(() => _voices = all);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pick(CloudVoice v) async {
    await setAppPref(key: 'voice.cloud.name', value: '${v.id}\t${v.name}');
    await listening.setVoice(v.id);
    setState(() => _chosen = v.id);
  }

  @override
  Widget build(BuildContext context) {
    final voices = _voices;
    final shown = voices ?? const <CloudVoice>[];
    final help = serviceHelp[widget.service]!;
    return TitlePage(
      key: Key('cloud-${widget.service}'),
      action: helpButton(context, _info.$2, steps: help.steps, faq: help.faq),
      children: [
        pageTitle(_info.$2, _info.$3),
        if (voices == null) ...[
          if (_busy) const Padding(padding: EdgeInsets.all(24), child: Center(child: LoadingCat())),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 8),
              child: Text(
                'That didn’t work: $_error',
                key: const Key('cloud-error'),
                style: Txt.footnote.copyWith(color: Paper.danger),
              ),
            ),
        ] else ...[
          pageLabel('Voices'),
          Panel(
            indent: 16,
            children: [
              for (final v in shown)
                GestureDetector(
                  key: Key('cloud-voice-${v.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _pick(v),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(v.name, style: Txt.body),
                              Text([v.lang, v.detail].where((x) => x.isNotEmpty).join(' · '), style: Txt.footnote),
                            ],
                          ),
                        ),
                        if (_chosen == v.id) BtIcon('tick', size: 18, color: Paper.accent),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => listening.preview(v.id),
                          child: Semantics(
                            button: true,
                            label: 'Preview ${v.name}',
                            child: Padding(
                              padding: const EdgeInsets.only(left: 14),
                              child: BtIcon('play', size: 18, color: Paper.accent),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (shown.isEmpty) pageNote('Your ${_info.$2} account has no voices yet.'),
          const SizedBox(height: 20),
          pageNote('Uses your ${_info.$2} key from AI Providers.'),
        ],
        pageNote(
          'Listening again is free: audio is kept on this device.',
        ),
      ],
    );
  }
}
