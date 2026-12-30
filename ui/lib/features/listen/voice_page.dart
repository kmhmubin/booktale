import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/library.dart' show setAppPref;
import '../../src/rust/api/tts.dart';
import '../../theme/components.dart';
import '../../theme/faq.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import '../more/settings_extras.dart' show AddProviderPage;
import '../more/settings_parts.dart';
import 'cloud_voices.dart';
import 'listen.dart';
import 'local_voice_page.dart';
import 'voice_help.dart';

/// Settings › Listening (Figma 7.53, redesigned 2026-12-30): the voice you hear, then how it reads.
class ListeningPage extends StatefulWidget {
  const ListeningPage({super.key});

  @override
  State<ListeningPage> createState() => _ListeningPageState();
}

class _ListeningPageState extends State<ListeningPage> {
  ListenSettings? _s;
  List<Voice> _all = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await listenSettings();
    final all = await listening.voices();
    if (mounted) {
      setState(() {
        _s = s;
        _all = all;
      });
    }
  }

  Future<void> _save(ListenSettings s) async {
    setState(() => _s = s);
    await setListenSettings(settings: s);
  }

  static const _pitches = [(0.7, 'Lowest'), (0.85, 'Low'), (1.0, 'Normal'), (1.15, 'High'), (1.3, 'Highest')];

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return TitlePage(
      key: const Key('listening-page'),
      action: helpButton(context, 'About Voices', faq: voiceFaq),
      children: [
        pageTitle('Listening'),
        if (s != null) ...[
          card([
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(voiceTitle(s.voice, _all), key: const Key('listening-voice'), style: Txt.section),
                        const SizedBox(height: 2),
                        Text(
                          '${voiceKind(s.voice, _all)} · ${voiceOffline(s.voice, _all) ? 'works offline' : 'needs internet'}',
                          style: Txt.subhead.copyWith(color: Paper.fg2),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Semantics(
                    button: true,
                    label: 'Play a sample',
                    excludeSemantics: true,
                    child: Pressable(
                      key: const Key('listening-play'),
                      onTap: () => listening.preview(s.voice),
                      child: Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                        child: BtIcon('play', size: 20, color: Paper.onInverse),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            OptionRow(
              key: const Key('listening-voices'),
              label: l10n.voice,
              trailing: rowValue(null),
              onTap: () async {
                await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const VoicePage()));
                _load();
              },
            ),
          ]),
          cardGap,
          card([
            PickRow<double>(
              key: const Key('voice-speed'),
              label: l10n.speed,
              options: [for (final v in const [0.8, 1.0, 1.2, 1.5, 1.75, 2.0]) (v, speedLabel(v))],
              value: s.speed,
              shown: speedLabel(s.speed),
              width: 180,
              onPick: (v) async {
                await listening.setSpeed(v);
                _load();
              },
            ),
            PickRow<double>(
              key: const Key('voice-pitch'),
              label: l10n.pitch,
              options: _pitches,
              value: s.pitch,
              shown: _pitches.where((p) => p.$1 == s.pitch).firstOrNull?.$2 ?? speedLabel(s.pitch),
              keys: 'pitch',
              width: 180,
              onPick: (v) async {
                await listening.setPitch(v);
                _load();
              },
            ),
          ]),
          cardGap,
          card([
            SwitchRow(
              key: const Key('voice-keep-playing'),
              label: l10n.keepPlayingNextChapters,
              on: s.keepPlaying,
              onTap: () => _save(s.copyWith(keepPlaying: !s.keepPlaying)),
            ),
            SwitchRow(
              key: const Key('voice-read-titles'),
              label: l10n.readChapterTitles,
              on: s.readTitles,
              onTap: () => _save(s.copyWith(readTitles: !s.readTitles)),
            ),
          ]),
        ],
      ],
    );
  }
}

Voice? _device(String voice, List<Voice> all) => all.where((v) => v.name == voice).firstOrNull;

/// The voice's own name; "System Voice" for whatever the device is set to.
String voiceTitle(String voice, List<Voice> all) => voice.isEmpty ? l10n.systemVoice : voiceName(voice, all);

/// Who makes [voice]: "Supertonic", "Gemini", "Device", "Device Online".
String voiceKind(String voice, List<Voice> all) => _providerName(voiceProvider(voice, all));

/// [voiceKind]'s id: a downloaded model, an online service, 'device' or 'online'.
String voiceProvider(String voice, List<Voice> all) =>
    localModelOf(voice)?.id ??
    cloudServices.where((s) => voice.startsWith('${s.$1}:')).firstOrNull?.$1 ??
    (_device(voice, all)?.network ?? false ? 'online' : 'device');

bool voiceOffline(String voice, List<Voice> all) {
  final id = voiceProvider(voice, all);
  return id == 'device' || localModels.any((m) => m.id == id);
}

String _providerName(String id) => switch (id) {
  'device' => 'Device',
  'online' => 'Device Online',
  _ =>
    localModels.where((m) => m.id == id).firstOrNull?.name ??
        cloudServices.where((s) => s.$1 == id).firstOrNull?.$2 ??
        id,
};

/// One row of a voice list: name and detail, ✓ when chosen, ▷ to hear it. Tapping the row chooses it.
class VoiceRow extends StatelessWidget {
  const VoiceRow({
    super.key,
    required this.label,
    this.detail = '',
    required this.chosen,
    required this.onTap,
    required this.onPreview,
  });

  final String label, detail;
  final bool chosen;
  final VoidCallback onTap, onPreview;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          button: true,
          selected: chosen,
          child: Pressable(
            onTap: onTap,
            highlight: Paper.selected,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: detail.isEmpty ? 52 : 62),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 0, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label, style: Txt.body),
                          if (detail.isNotEmpty) Text(detail, style: Txt.footnote),
                        ],
                      ),
                    ),
                    if (chosen) BtIcon('tick', color: Paper.accent),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      Semantics(
        button: true,
        label: 'Hear $label',
        excludeSemantics: true,
        child: Pressable(
          onTap: onPreview,
          child: SizedBox(
            width: 60,
            height: 52,
            child: Center(
              child: Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
                child: BtIcon('play', size: 14, color: Paper.accent),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

/// Every voice in one place, for Listening and AI: a chip for each provider you have, its voices under it. Choosing a
/// voice chooses its provider too.
class VoicePage extends StatefulWidget {
  const VoicePage({super.key});

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  List<Voice>? _all;
  var _voice = listening.voice;
  String? _shown; // the provider whose voices are listed
  String _lang = l10n.english;

  /// Voices of an online service, once asked for; a String is why it didn't work.
  final _cloud = <String, Object>{};
  final _allOf = <String>{}; // services showing every voice

  static const _first = 9;

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<String> get _providers => [
    for (final m in localModels)
      if (localInstalled(m.id)) m.id,
    for (final (id, _, _) in cloudServices)
      if (hasCloudKey(id)) id,
    'device',
    if (_all?.any((v) => v.network) ?? false) 'online', // Google's network voices
  ];

  Future<void> _load() async {
    final all = await listening.voices();
    final s = await listenSettings();
    if (!mounted) return;
    setState(() {
      _all = all;
      _voice = s.voice;
      _lang = _device(s.voice, all)?.language ?? _lang;
    });
    final now = voiceProvider(s.voice, all);
    _show(_providers.contains(now) ? now : _providers.first);
  }

  void _show(String id) {
    setState(() => _shown = id);
    if (cloudServices.any((s) => s.$1 == id) && _cloud[id] is! List) _loadCloud(id);
  }

  Future<void> _loadCloud(String id) async {
    setState(() => _cloud.remove(id));
    Object got;
    try {
      final key = await cloudKey(id);
      if (key == null) throw 'The saved key can’t be opened on this device. Add it again in Settings › AI.';
      got = await ttsCloudVoices(service: id, key: key);
    } catch (e) {
      got = '$e';
    }
    if (mounted) setState(() => _cloud[id] = got);
  }

  Future<void> _choose(String id, [String? cloudName]) async {
    setState(() => _voice = id);
    if (cloudName != null) await setAppPref(key: 'voice.cloud.name', value: '$id\t$cloudName');
    await listening.setVoice(id);
  }

  Future<void> _add() async {
    final before = _providers;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const AddProviderPage(show: 'voice')),
    );
    if (!mounted) return;
    final s = await listenSettings(); // removing a provider there gives up its voice
    if (!mounted) return;
    setState(() => _voice = s.voice);
    final added = _providers.where((p) => !before.contains(p)).firstOrNull;
    if (added != null || !_providers.contains(_shown)) _show(added ?? _providers.first);
  }

  Future<void> _pickLanguage(List<Voice> voices) async {
    final langs = {for (final v in voices) v.language}.toList()..sort();
    final picked = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (context) => TitlePage(
          key: const Key('voice-languages'),
          children: [
            pageTitle(l10n.language),
            card([
              for (final l in langs)
                OptionRow(
                  key: Key('voice-lang-$l'),
                  label: l,
                  trailing: l == _lang ? BtIcon('tick', color: Paper.accent) : const SizedBox(),
                  onTap: () => Navigator.of(context).pop(l),
                ),
            ]),
          ],
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _lang = picked);
  }

  /// "US" / "UK" / "India" from the tag, for telling same-language voices apart.
  String _region(Voice v) {
    final r = v.lang.contains('-') ? v.lang.split('-').last.toUpperCase() : '';
    return switch (r) {
      'GB' => 'UK',
      'IN' => 'India',
      'AU' => 'Australia',
      'NG' => 'Nigeria',
      _ => r.length <= 3 ? r : '',
    };
  }

  String _regionName(String r) => switch (r) {
    'US' => 'United States',
    'UK' => 'United Kingdom',
    '' => 'Voices',
    _ => r,
  };

  static String _about(String id) => switch (id) {
    'device' => 'Built in, works offline.',
    'online' => 'Clearer, needs internet. Offline, the same voice reads on from your device.',
    'supertonic' || 'kokoro' => 'Natural, works offline.',
    _ => 'Natural, needs internet. Uses your key.',
  };

  VoiceRow _row(String id, String label, {String detail = '', String? cloudName}) => VoiceRow(
    key: Key('voice-$id'),
    label: label,
    detail: detail,
    chosen: _voice == id,
    onTap: () => _choose(id, cloudName),
    onPreview: () => listening.preview(id),
  );

  /// The voices grouped by place, headed only when there is more than one.
  List<Widget> _grouped(List<(String place, Widget row)> rows) {
    final places = {for (final r in rows) r.$1};
    return [
      for (final (i, place) in places.indexed) ...[
        if (places.length > 1) pageHead(place, top: i == 0 ? 0 : 16),
        card([
          for (final r in rows)
            if (r.$1 == place) r.$2,
        ]),
      ],
    ];
  }

  List<Widget> _voices(String id) {
    if (localModels.any((m) => m.id == id)) {
      return _grouped([
        for (final v in ttsLocalVoices(model: id))
          (v.lang == 'en-GB' ? 'British English' : 'American English', _row(v.id, v.name, detail: v.detail)),
      ]);
    }
    if (id == 'device' || id == 'online') {
      final voices = [for (final v in _all ?? const <Voice>[]) if (v.network == (id == 'online')) v];
      if (!voices.any((v) => v.language == _lang) && voices.isNotEmpty) _lang = voices.first.language;
      final shown = [for (final v in voices) if (v.language == _lang) v]
        ..sort((a, b) => '${_region(a)}${voiceName(a.name, _all!)}'.compareTo('${_region(b)}${voiceName(b.name, _all!)}'));
      return [
        if (id == 'device') ...[
          card([
            VoiceRow(
              key: const Key('voice-system'),
              label: l10n.systemVoice,
              detail: 'Whatever your device is set to',
              chosen: _voice.isEmpty,
              onTap: () => _choose(''),
              onPreview: () => listening.preview(''),
            ),
          ]),
          if (voices.isNotEmpty) cardGap,
        ],
        if (voices.isNotEmpty) ...[
          card([
            OptionRow(
              key: const Key('voice-language'),
              label: l10n.language,
              trailing: rowValue(_lang),
              onTap: () => _pickLanguage(voices),
            ),
          ]),
          cardGap,
          ..._grouped([for (final v in shown) (_regionName(_region(v)), _row(v.name, voiceName(v.name, _all!)))]),
        ],
      ];
    }
    final got = _cloud[id];
    if (got == null) return const [Padding(padding: EdgeInsets.all(24), child: Center(child: LoadingCat()))];
    if (got is String) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(got, key: const Key('cloud-error'), style: Txt.footnote.copyWith(color: Paper.danger)),
        ),
        const SizedBox(height: 14),
        card([OptionRow(label: 'Try Again', color: Paper.accent, onTap: () => _loadCloud(id))]),
      ];
    }
    final voices = got as List<CloudVoice>;
    if (voices.isEmpty) return [pageNote('Your ${_providerName(id)} account has no voices yet.')];
    // A long list opens short, with the chosen voice always in it.
    final short = voices.length > _first + 3 && !_allOf.contains(id);
    final shown = !short
        ? voices
        : [
            ...voices.take(_first),
            ...voices.skip(_first).where((v) => v.id == _voice),
          ];
    return [
      card([
        for (final v in shown)
          _row(
            v.id,
            v.name,
            detail: [v.lang, v.detail].where((x) => x.isNotEmpty).join(' · '),
            cloudName: v.name,
          ),
        if (short)
          OptionRow(
            key: const Key('voice-show-all'),
            label: 'Show All ${voices.length} Voices',
            color: Paper.accent,
            onTap: () => setState(() => _allOf.add(id)),
          ),
      ]),
      pageNote('Listening again is free: audio is kept on this device.'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final all = _all, shown = _shown;
    return TitlePage(
      key: const Key('voice-page'),
      action: helpButton(context, 'About Voices', faq: voiceFaq),
      children: [
        pageTitle(l10n.voice, all == null ? null : '${voiceTitle(_voice, all)} · ${voiceKind(_voice, all)}'),
        if (all != null && shown != null) ...[
          EdgeToEdge(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                spacing: 8,
                children: [
                  for (final id in _providers)
                    Semantics(
                      button: true,
                      selected: id == shown,
                      child: Pressable(
                        key: Key('voice-src-$id'),
                        onTap: () => _show(id),
                        child: AnimatedContainer(
                          duration: Motion.quick,
                          height: 44,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            color: id == shown ? Paper.accent : Paper.panel,
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: Text(
                            _providerName(id),
                            style: Txt.button.copyWith(
                              color: id == shown ? Paper.onInverse : Paper.fg,
                              fontWeight: FontWeight.w500,
                              fontVariations: const [FontVariation.weight(500)],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 14), child: Text(_about(shown), style: Txt.footnote)),
          ..._voices(shown),
          cardGap,
          card(icons: true, [
            IconRow(key: const Key('voice-add'), icon: 'add', label: 'Add Provider', onTap: _add),
          ]),
        ],
      ],
    );
  }
}
