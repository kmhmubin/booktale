import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/tts.dart';
import '../../theme/components.dart';
import '../../theme/faq.dart';
import '../../theme/paper.dart';
import '../more/settings_extras.dart' show aiKey, aiProviders;
import 'listen.dart';
import 'voice_help.dart';

/// Online voices (spec §9.3): official speech services under the reader's own key. Audio is cached on the phone;
/// a sentence the service can't deliver is read by the device voice and the service rests a minute.
/// Gemini shares its key with the AI features (More › AI), so readers who set up AI get these voices with no setup.

/// One line for the Voice page row, where the longer description won't fit.
const cloudShort = {'gemini': 'Natural · paid; short free try', 'eleven': 'Most natural · paid'};

const cloudServices = [
  ('gemini', 'Gemini', 'Google’s natural voices · paid, with a short free try'),
  ('eleven', 'ElevenLabs', 'The most natural narration · paid; a short free try'),
];

const _screen = MethodChannel('booktale/screen');

Map<String, String> _keys() => (jsonDecode(appPref(key: 'voice.keys') ?? '{}') as Map).cast<String, String>();

/// Gemini's key may come from the AI settings instead of being saved here.
bool _sharedGemini(String service) =>
    service == 'gemini' && !_keys().containsKey(service) && aiProviders().containsKey(service);

bool hasCloudKey(String service) => _keys().containsKey(service) || _sharedGemini(service);

/// Saved key for [service]; null when none or sealed on another phone.
Future<String?> cloudKey(String service) async {
  if (_sharedGemini(service)) return aiKey(service);
  final v = _keys()[service];
  if (v == null || !v.startsWith('ks1:')) return v;
  return _screen.invokeMethod<String>('unseal', v.substring(4));
}

/// Azure Speech and Google Cloud were removed (Dec 2026): their saved keys go, and a reader who used one of their
/// voices is moved back to the phone voice. Run once at start-up.
Future<void> dropRemovedServices() async {
  final all = _keys();
  final dropped = [all.remove('azure'), all.remove('google')].nonNulls;
  if (dropped.isNotEmpty) {
    await setAppPref(key: 'voice.keys', value: jsonEncode(all));
  }
  final s = await listenSettings();
  if (s.voice.startsWith('azure:') || s.voice.startsWith('google:')) {
    await setListenSettings(settings: s.copyWith(voice: ''));
  }
}

Future<void> _saveKey(String service, String? key) async {
  final all = _keys();
  if (key == null) {
    all.remove(service);
  } else {
    all[service] = 'ks1:${await _screen.invokeMethod<String>('seal', key)}';
  }
  await setAppPref(key: 'voice.keys', value: jsonEncode(all));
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
  final _key = TextEditingController();
  List<CloudVoice>? _voices;
  var _busy = false;
  String? _error;
  String _chosen = listening.voice;

  (String, String, String) get _info => cloudServices.firstWhere((s) => s.$1 == widget.service);

  @override
  void initState() {
    super.initState();
    if (hasCloudKey(widget.service)) _load();
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _load([String? typed]) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final key = typed ?? await cloudKey(widget.service);
      if (key == null) {
        throw 'the saved key can’t be opened on this phone. Enter it again.';
      }
      final all = await ttsCloudVoices(service: widget.service, key: key);
      if (typed != null) await _saveKey(widget.service, typed);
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

  Future<void> _removeKey() async {
    await _saveKey(widget.service, null);
    if (_chosen.startsWith('${widget.service}:')) await listening.setVoice('');
    if (mounted) Navigator.of(context).pop();
  }

  Widget _field(TextEditingController c, String hint, Key key, {bool secret = false}) => Container(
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
            key: key,
            controller: c,
            obscureText: secret,
            autocorrect: false,
            enableSuggestions: false,
            style: Txt.body,
            decoration: InputDecoration.collapsed(
              hintText: hint,
              hintStyle: Txt.body.copyWith(color: Paper.fg2),
            ),
          ),
        ),
        if (secret)
          GestureDetector(
            onTap: () async {
              final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
              if (t != null) setState(() => c.text = t);
            },
            child: Text(
              'Paste',
              style: Txt.button.copyWith(color: Paper.accent, fontWeight: FontWeight.w500),
            ),
          ),
      ],
    ),
  );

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
          pageLabel('API key'),
          _field(_key, 'Paste your key', const Key('cloud-key'), secret: true),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                'That didn’t work: $_error',
                key: const Key('cloud-error'),
                style: Txt.footnote.copyWith(color: Paper.danger),
              ),
            ),
          ],
          // The question the empty field raises, answered right under it (steps in the Help sheet).
          helpLink(
            context,
            'Don’t have a key? Get one in ${help.steps.length} steps',
            _info.$2,
            key: const Key('cloud-how'),
            steps: help.steps,
            faq: help.faq,
          ),
          const SizedBox(height: 20),
          GestureDetector(
            key: const Key('cloud-save'),
            onTap: () {
              final k = _key.text.trim();
              if (k.isEmpty || _busy) return;
              _load(k);
            },
            child: Container(
              height: 50,
              decoration: BoxDecoration(color: Paper.inverse, borderRadius: BorderRadius.circular(26)),
              alignment: Alignment.center,
              child: Text(_busy ? 'Checking…' : 'Check and Save', style: Txt.button.copyWith(color: Paper.onInverse)),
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
          if (_sharedGemini(widget.service))
            pageNote('Uses the Gemini key from More › AI. Remove it there.')
          else
            Panel(
              indent: 16,
              children: [
                OptionRow(
                  key: const Key('cloud-remove-key'),
                  label: 'Remove Key',
                  trailing: const SizedBox(),
                  onTap: _removeKey,
                ),
              ],
            ),
        ],
        pageNote(
          voices == null
              ? 'Your key stays on this phone and is only sent to ${_info.$2}.'
              : 'Listening again is free: audio is kept on this phone.',
        ),
      ],
    );
  }
}
