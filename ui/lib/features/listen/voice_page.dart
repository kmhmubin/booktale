import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/tts.dart';
import '../../theme/components.dart';
import '../../theme/faq.dart';
import '../../theme/paper.dart';
import '../more/settings_pages.dart' show SwitchRow;
import 'cloud_voices.dart';
import 'listen.dart';
import 'local_voice_page.dart';
import 'voice_help.dart';

/// Voice (Figma 7.53, reworked 22 Dec): what you hear now, then where voices come from — free ones first, then
/// services that need your own key — then how it plays. Each source is one row that opens its own list, so the
/// page stays short however many voices the phone has (HIG: a settings page summarises, detail is one tap away).
class VoicePage extends StatefulWidget {
  const VoicePage({super.key});

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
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

  Future<void> _speedMenu(Rect anchor) async {
    final x = await showPopover<double>(
      context,
      anchor: anchor,
      width: 180,
      items: (context) => [
        for (final v in const [0.8, 1.0, 1.2, 1.5, 1.75, 2.0])
          MenuRow(
            label: speedLabel(v),
            trailing: v == _s?.speed ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(v),
          ),
      ],
    );
    if (x == null) return;
    await listening.setSpeed(x);
    _load();
  }

  Future<void> _pitchMenu(Rect anchor) async {
    final x = await showPopover<double>(
      context,
      anchor: anchor,
      width: 180,
      items: (context) => [
        for (final v in const [0.7, 0.85, 1.0, 1.15, 1.3])
          MenuRow(
            key: Key('pitch-$v'),
            label: _pitchLabel(v),
            trailing: v == _s?.pitch ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(v),
          ),
      ],
    );
    if (x == null) return;
    await listening.setPitch(x);
    _load();
  }

  static String _pitchLabel(double x) => switch (x) {
    0.7 => 'Lowest',
    0.85 => 'Low',
    1.0 => 'Normal',
    1.15 => 'High',
    1.3 => 'Highest',
    _ => speedLabel(x),
  };

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));
    _load();
  }

  /// The language to show first in a list: the chosen voice's, else English.
  String get _language => _all.where((v) => v.name == _s?.voice).firstOrNull?.language ?? l10n.english;

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final voice = s?.voice ?? '';
    final device = _all.where((v) => v.name == voice).firstOrNull;
    final kind = voiceKind(voice, device);
    String? inUse(bool yes) => yes ? 'In use' : null;
    return TitlePage(
      key: const Key('voice-page'),
      action: helpButton(context, 'About Voices', faq: voiceFaq),
      children: [
        pageTitle(
          l10n.voice,
          s == null
              ? null
              : voice.isEmpty
              ? 'Your device’s default voice'
              : '${voiceName(voice, _all)} · $kind',
        ),
        pageLabel('Free'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('voice-src-device'),
              icon: 'phone',
              label: 'Device Voices',
              detail: 'Built in · works offline',
              value: inUse(!voice.contains(':') && !(device?.network ?? false)),
              onTap: () => _open(DeviceVoicesPage(online: false, language: _language)),
            ),
            if (_all.any((v) => v.network))
              IconRow(
                key: const Key('voice-src-online'),
                icon: 'globe',
                label: 'Device Voices Online',
                detail: 'Clearer · needs internet',
                value: inUse(device?.network ?? false),
                onTap: () => _open(DeviceVoicesPage(online: true, language: _language)),
              ),
            for (final m in localModels)
              IconRow(
                key: Key('voice-src-${m.id}'),
                icon: 'sparkles',
                label: m.name,
                detail:
                    '${m.id == 'supertonic' ? 'Natural' : 'Natural, slower'} · '
                    '${localInstalled(m.id) ? 'downloaded' : 'one download'}',
                value: inUse(localModelOf(voice) == m),
                onTap: () => _open(LocalVoicePage(m)),
              ),
          ],
        ),
        pageLabel('With Your Own Key'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            for (final (id, label, detail) in cloudServices)
              IconRow(
                key: Key('voice-cloud-$id'),
                icon: 'key',
                label: label,
                detail: hasCloudKey(id) ? 'Key saved' : cloudShort[id] ?? detail,
                value: inUse(voice.startsWith('$id:')),
                onTap: () => _open(CloudVoicesPage(service: id, language: _language)),
              ),
          ],
        ),
        pageLabel(l10n.listening),
        if (s != null)
          Panel(
            indent: 16,
            children: [
              Builder(
                builder: (cx) => OptionRow(
                  key: const Key('voice-speed'),
                  label: l10n.speed,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(speedLabel(s.speed), style: Txt.body.copyWith(color: Paper.fg2)),
                      const SizedBox(width: 6),
                      BtIcon('chev-right', size: 16, color: Paper.fg2),
                    ],
                  ),
                  onTap: () => _speedMenu(rectOf(cx)),
                ),
              ),
              Builder(
                builder: (cx) => OptionRow(
                  key: const Key('voice-pitch'),
                  label: l10n.pitch,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_pitchLabel(s.pitch), style: Txt.body.copyWith(color: Paper.fg2)),
                      const SizedBox(width: 6),
                      BtIcon('chev-right', size: 16, color: Paper.fg2),
                    ],
                  ),
                  onTap: () => _pitchMenu(rectOf(cx)),
                ),
              ),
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
            ],
          ),
        pageNote(
          voice.contains(':') && localModelOf(voice) == null || (device?.network ?? false)
              ? 'Offline, your device’s own voice takes over.'
              : 'Free voices read on this device. Nothing you read leaves it.',
        ),
      ],
    );
  }
}

/// "Device voice", "Device voice · online", "Supertonic", "Gemini"…
String voiceKind(String voice, Voice? device) {
  if (localModelOf(voice) case final m?) return m.name;
  for (final (id, label, _) in cloudServices) {
    if (voice.startsWith('$id:')) return label;
  }
  return device?.network ?? false ? 'Device voice · online' : 'Device voice';
}

/// One row of a voice list: name and detail, ✓ when chosen, ▷ to hear it. Tapping the row chooses it.
class VoiceRow extends StatelessWidget {
  const VoiceRow({
    super.key,
    required this.label,
    required this.detail,
    required this.chosen,
    required this.onTap,
    this.onPreview,
  });

  final String label, detail;
  final bool chosen;
  final VoidCallback onTap;
  final VoidCallback? onPreview;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: chosen,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              child: chosen ? Center(child: BtIcon('tick', size: 18, color: Paper.accent)) : null,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: Txt.body),
                    if (detail.isNotEmpty) Text(detail, style: Txt.footnote),
                  ],
                ),
              ),
            ),
            if (onPreview != null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onPreview,
                child: Semantics(
                  button: true,
                  label: 'Hear $label',
                  child: Container(
                    width: 52,
                    height: 56,
                    alignment: Alignment.center,
                    child: Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
                      child: BtIcon('play', size: 14, color: Paper.accent),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Android's own voices: on the phone ([online] false) or Google's clearer network versions ([online] true).
/// One language at a time, picked at the top.
class DeviceVoicesPage extends StatefulWidget {
  const DeviceVoicesPage({super.key, required this.online, required this.language});

  final bool online;
  final String language;

  @override
  State<DeviceVoicesPage> createState() => _DeviceVoicesPageState();
}

class _DeviceVoicesPageState extends State<DeviceVoicesPage> {
  late String _lang = widget.language;
  List<Voice> _all = const [];
  String _voice = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = [
      for (final v in await listening.voices())
        if (v.network == widget.online) v,
    ];
    final s = await listenSettings();
    if (!mounted) return;
    setState(() {
      _all = all;
      _voice = s.voice;
      if (!all.any((v) => v.language == _lang) && all.isNotEmpty) {
        _lang = all.any((v) => v.language == l10n.english) ? l10n.english : all.first.language;
      }
    });
  }

  Future<void> _choose(String name) async {
    setState(() => _voice = name);
    await listening.setVoice(name);
  }

  Future<void> _pickLanguage() async {
    final langs = {for (final v in _all) v.language}.toList()..sort();
    final picked = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (context) => TitlePage(
          key: const Key('voice-languages'),
          children: [
            pageTitle(l10n.language),
            Panel(
              indent: 16,
              children: [
                for (final l in langs)
                  OptionRow(
                    key: Key('voice-lang-$l'),
                    label: l,
                    trailing: l == _lang ? BtIcon('tick', size: 18, color: Paper.accent) : const SizedBox(),
                    onTap: () => Navigator.of(context).pop(l),
                  ),
              ],
            ),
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

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final v in _all)
        if (v.language == _lang) v,
    ]..sort((a, b) => '${_region(a)}${voiceName(a.name, _all)}'.compareTo('${_region(b)}${voiceName(b.name, _all)}'));
    return TitlePage(
      key: Key(widget.online ? 'device-voices-online' : 'device-voices'),
      action: helpButton(context, 'About Voices', faq: voiceFaq),
      children: [
        pageTitle(
          widget.online ? 'Device Voices Online' : 'Device Voices',
          widget.online
              ? 'Clearer versions of your device’s voices. Free, needs internet.'
              : 'Your device’s own voices. Free, and they work offline.',
        ),
        Panel(
          indent: 16,
          children: [
            OptionRow(
              key: const Key('voice-language'),
              label: l10n.language,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_lang, style: Txt.body.copyWith(color: Paper.fg2)),
                  const SizedBox(width: 6),
                  BtIcon('chev-right', size: 16, color: Paper.fg2),
                ],
              ),
              onTap: _all.isEmpty ? null : _pickLanguage,
            ),
          ],
        ),
        for (final region in {for (final v in shown) _region(v)}) ...[
          pageLabel(_regionName(region)),
          Panel(
            indent: 44,
            children: [
              for (final v in shown)
                if (_region(v) == region)
                  VoiceRow(
                    key: Key('voice-${v.name}'),
                    label: voiceName(v.name, _all),
                    detail: '',
                    chosen: _voice == v.name,
                    onTap: () => _choose(v.name),
                    onPreview: () => listening.preview(v.name),
                  ),
            ],
          ),
        ],
        if (!widget.online) ...[
          const SizedBox(height: 22),
          Panel(
            indent: 44,
            children: [
              VoiceRow(
                key: const Key('voice-system'),
                label: l10n.systemVoice,
                detail: 'Whatever your device is set to',
                chosen: _voice.isEmpty,
                onTap: () => _choose(''),
              ),
            ],
          ),
        ],
        if (widget.online) pageNote('Offline, the same voice reads on from your device.'),
      ],
    );
  }
}
