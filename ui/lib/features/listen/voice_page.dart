import 'package:material_ui/material_ui.dart';
import '../../l10n/l10n.dart';

import '../../src/rust/api/tts.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import 'listen.dart';

/// Voice (Figma 7.53): device voices, Speed, Keep Playing Next Chapters, Read Chapter Titles.
class VoicePage extends StatefulWidget {
  const VoicePage({super.key});

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  ListenSettings? _s;
  List<Voice> _all = const [];
  String? _lang; // the language shown: the chosen voice's, else English

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await listenSettings();
    final all = [
      for (final x in await listening.voices())
        if (!x.network) x,
    ];
    if (!mounted) return;
    setState(() {
      _s = s;
      _all = all;
      _lang ??= all.where((v) => v.name == s.voice).firstOrNull?.language ?? l10n.english;
    });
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

  /// Every language with a voice on this phone (Figma 7.53 Language row).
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

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final shown = [
      for (final v in _all)
        if (v.language == _lang) v,
    ];
    Widget voice(String name, String label, String detail) => GestureDetector(
      key: Key('voice-${name.isEmpty ? 'system' : name}'),
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        await listening.setVoice(name);
        _load();
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Txt.body),
                  Text(detail, style: Txt.footnote),
                ],
              ),
            ),
            if (s?.voice == name) BtIcon('tick', size: 18, color: Paper.accent),
            if (name.isNotEmpty)
              GestureDetector(
                key: Key('voice-preview-$name'),
                behavior: HitTestBehavior.opaque,
                onTap: () => listening.preview(name),
                child: Semantics(
                  button: true,
                  label: 'Preview $label',
                  child: Padding(
                    padding: const EdgeInsets.only(left: 14),
                    child: BtIcon('play', size: 18, color: Paper.accent),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return TitlePage(
      key: const Key('voice-page'),
      children: [
        pageTitle(l10n.voice),
        pageLabel(l10n.voice),
        Panel(
          indent: 16,
          children: [
            OptionRow(
              key: const Key('voice-language'),
              label: l10n.language,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_lang ?? '', style: Txt.body.copyWith(color: Paper.fg2)),
                  const SizedBox(width: 6),
                  BtIcon('chev-right', size: 16, color: Paper.fg2),
                ],
              ),
              onTap: _all.isEmpty ? null : _pickLanguage,
            ),
            for (final v in shown) voice(v.name, voiceName(v.name, _all), voiceDetail(v)),
            voice('', l10n.systemVoice, l10n.usesYourPhonesTextToSpeech),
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
              OptionRow(
                key: const Key('voice-keep-playing'),
                label: l10n.keepPlayingNextChapters,
                trailing: BtSwitch(on: s.keepPlaying),
                onTap: () => _save(
                  ListenSettings(speed: s.speed, voice: s.voice, keepPlaying: !s.keepPlaying, readTitles: s.readTitles),
                ),
              ),
              OptionRow(
                key: const Key('voice-read-titles'),
                label: l10n.readChapterTitles,
                trailing: BtSwitch(on: s.readTitles),
                onTap: () => _save(
                  ListenSettings(speed: s.speed, voice: s.voice, keepPlaying: s.keepPlaying, readTitles: !s.readTitles),
                ),
              ),
            ],
          ),
        pageNote(l10n.voicesRunOnThisDeviceNothing),
      ],
    );
  }
}
