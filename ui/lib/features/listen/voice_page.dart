import 'package:material_ui/material_ui.dart';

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
  List<({String name, String lang, bool network})> _voices = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await listenSettings();
    // ponytail: English voices on the device; other languages come with per-book language.
    final v = [
      for (final x in await listening.voices())
        if (x.lang.startsWith('en') && !x.network) x,
    ];
    if (!mounted) return;
    setState(() {
      _s = s;
      _voices = v;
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
            trailing: v == _s?.speed ? const BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(v),
          ),
      ],
    );
    if (x == null) return;
    await listening.setSpeed(x);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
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
            if (s?.voice == name) const BtIcon('tick', size: 18, color: Paper.accent),
          ],
        ),
      ),
    );
    return TitlePage(
      key: const Key('voice-page'),
      children: [
        pageTitle('Voice'),
        pageLabel('Voice'),
        Panel(
          indent: 16,
          children: [
            for (final v in _voices) voice(v.name, voiceName(v.name), voiceDetail(v.lang, v.network)),
            voice('', 'System Voice', 'Uses your phone’s text-to-speech'),
          ],
        ),
        pageLabel('Listening'),
        if (s != null)
          Panel(
            indent: 16,
            children: [
              Builder(
                builder: (cx) => OptionRow(
                  key: const Key('voice-speed'),
                  label: 'Speed',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(speedLabel(s.speed), style: Txt.body.copyWith(color: Paper.fg2)),
                      const SizedBox(width: 6),
                      const BtIcon('chev-right', size: 16, color: Paper.fg2),
                    ],
                  ),
                  onTap: () => _speedMenu(rectOf(cx)),
                ),
              ),
              OptionRow(
                key: const Key('voice-keep-playing'),
                label: 'Keep Playing Next Chapters',
                trailing: BtSwitch(on: s.keepPlaying),
                onTap: () => _save(
                  ListenSettings(speed: s.speed, voice: s.voice, keepPlaying: !s.keepPlaying, readTitles: s.readTitles),
                ),
              ),
              OptionRow(
                key: const Key('voice-read-titles'),
                label: 'Read Chapter Titles',
                trailing: BtSwitch(on: s.readTitles),
                onTap: () => _save(
                  ListenSettings(speed: s.speed, voice: s.voice, keepPlaying: s.keepPlaying, readTitles: !s.readTitles),
                ),
              ),
            ],
          ),
        pageNote('Voices run on this device. Nothing you listen to is sent anywhere.'),
      ],
    );
  }
}
