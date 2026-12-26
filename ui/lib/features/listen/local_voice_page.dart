import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/tts.dart';
import '../../theme/components.dart';
import '../../theme/faq.dart';
import '../../theme/paper.dart';
import 'listen.dart';
import 'voice_help.dart';
import 'voice_page.dart' show VoiceRow;

String _mb(BigInt bytes) => '${(bytes.toDouble() / 1e6).round()} MB';

/// The neural voices that run on this device: ttsLocal…'s model id, name and what the page says about it.
typedef LocalModel = ({String id, String name, String about, String speaks, String needs, List<Faq> faq});

const localModels = <LocalModel>[
  (
    id: 'supertonic',
    name: 'Supertonic',
    about: 'Natural voices that run on this device, in 31 languages. Free and private.',
    speaks: '31 languages',
    needs: 'Needs about 280 MB while it installs, then 145 MB.',
    faq: supertonicFaq,
  ),
  (
    id: 'kokoro',
    name: 'Kokoro',
    about: 'Natural English voices for faster devices. Free and private.',
    speaks: 'English',
    needs: 'Needs about 750 MB while it installs, then 375 MB.',
    faq: kokoroFaq,
  ),
];

/// The downloaded voice [voice] belongs to, or null.
LocalModel? localModelOf(String voice) => localModels.where((m) => voice.startsWith('${m.id}:')).firstOrNull;

bool localInstalled(String id) => ttsLocalSize(model: id) > BigInt.zero;

/// A downloaded voice: one download, then free and offline. After it the page times a sentence and says plainly when
/// this device is too slow to keep up. Supertonic trades quality for speed, so there the reader can choose.
class LocalVoicePage extends StatefulWidget {
  const LocalVoicePage(this.model, {super.key});

  final LocalModel model;

  @override
  State<LocalVoicePage> createState() => _LocalVoicePageState();
}

class _LocalVoicePageState extends State<LocalVoicePage> {
  Timer? _poll;
  String? _error;
  String _voice = '';
  bool _checking = false;

  LocalModel get _m => widget.model;
  bool get _installed => localInstalled(_m.id);

  /// Seconds of work per second of speech here, measured once after the download: [Fast, Best] for Supertonic.
  List<double> get _speed => (appPref(key: '${_m.id}.speed') ?? '').split(',').map(double.tryParse).nonNulls.toList();

  String get _quality => appPref(key: 'supertonic.quality') ?? '';

  @override
  void initState() {
    super.initState();
    listenSettings().then((s) => mounted ? setState(() => _voice = s.voice) : null);
    if (ttsLocalProgress(model: _m.id).busy) _watch();
    if (_installed && _speed.isEmpty) _measure();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _watch() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (!mounted) return;
      setState(() {});
      if (!ttsLocalProgress(model: _m.id).busy) _poll?.cancel();
    });
  }

  Future<void> _download() async {
    setState(() => _error = null);
    _watch();
    try {
      await ttsLocalInstall(model: _m.id);
      if (mounted) _measure();
    } catch (e) {
      if (mounted && '$e' != 'cancelled') setState(() => _error = '$e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _measure() async {
    setState(() => _checking = true);
    final speed = await listening.localSpeed(_m.id);
    if (speed.isNotEmpty) await setAppPref(key: '${_m.id}.speed', value: speed);
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _choose(String id) async {
    setState(() => _voice = id);
    await listening.setVoice(id);
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      animationStyle: einkStyle,
      builder: (context) => BtAlert(
        title: 'Remove ${_m.name}?',
        message: 'Frees ${_mb(ttsLocalSize(model: _m.id))}. You can download it again any time.',
        action: 'Remove',
        actionKey: Key('${_m.id}-remove-confirm'),
        destructive: true,
        onAction: () => Navigator.of(context).pop(true),
      ),
    );
    if (ok != true) return;
    if (_voice.startsWith('${_m.id}:')) await _choose('');
    await ttsLocalRemove(model: _m.id);
    await setAppPref(key: '${_m.id}.speed', value: '');
    if (mounted) setState(() {});
  }

  Future<void> _qualityMenu(Rect anchor) async {
    final q = await showPopover<String>(
      context,
      anchor: anchor,
      width: 200,
      items: (context) => [
        for (final v in const ['', 'best', 'fast'])
          MenuRow(
            key: Key('quality-${v.isEmpty ? 'auto' : v}'),
            label: _qualityLabel(v),
            trailing: v == _quality ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(v),
          ),
      ],
    );
    if (q == null) return;
    await setAppPref(key: 'supertonic.quality', value: q);
    if (mounted) setState(() {});
  }

  static String _qualityLabel(String q) => switch (q) {
    'best' => 'Best',
    'fast' => 'Fast',
    _ => 'Automatic',
  };

  /// Whether this device keeps up, for the quality in use.
  Widget _speedNote() {
    if (_checking) return pageNote('Checking how fast ${_m.name} runs on this device…');
    final speed = _speed;
    if (speed.isEmpty) return const SizedBox();
    final best = _quality == 'best';
    final work = best ? speed.last : speed.first;
    if (work <= 0.9) {
      final auto = _m.id == 'supertonic' && _quality.isEmpty;
      if (auto && speed.last <= 0.8) return pageNote('This device is fast enough for the best quality.');
      return pageNote(
        '${auto ? 'Uses the best quality this device can keep up with.' : '${_m.name} keeps up on this device.'}'
        '${work > 0.6 ? ' At faster reading speeds it may pause between sentences.' : ''}',
      );
    }
    return Padding(
      key: Key('${_m.id}-slow'),
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Text(
        'One minute of speech takes this device about ${_minutes(work)} to make, so it '
        '${work > 1 ? 'pauses' : 'may pause'} between sentences. '
        '${best
            ? 'Automatic is smoother.'
            : _m.id == 'kokoro'
            ? 'Supertonic is faster.'
            : 'Device Voices are smoother.'}',
        style: Txt.footnote.copyWith(color: Paper.danger),
      ),
    );
  }

  static String _minutes(double x) => x < 1.05 ? 'a minute' : '${x.toStringAsFixed(1)} minutes';

  @override
  Widget build(BuildContext context) {
    final p = ttsLocalProgress(model: _m.id);
    final voices = ttsLocalVoices(model: _m.id);
    return TitlePage(
      key: Key('${_m.id}-page'),
      action: helpButton(context, 'About ${_m.name}', faq: _m.faq),
      children: [
        pageTitle(_m.name, _m.about),
        if (!_installed) ...[
          Panel(
            indent: 56,
            radius: 20,
            children: [
              if (!p.busy)
                IconRow(
                  key: Key('${_m.id}-download'),
                  icon: 'cloud-download',
                  label: 'Download ${_m.name}',
                  color: Paper.accent,
                  detail: '${_mb(ttsLocalDownloadBytes(model: _m.id))} · ${_m.speaks} · best on Wi-Fi',
                  trailing: const SizedBox(),
                  onTap: _download,
                )
              else
                Padding(
                  key: Key('${_m.id}-progress'),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              p.done >= p.total && p.total > BigInt.zero ? 'Unpacking…' : 'Downloading…',
                              style: Txt.body,
                            ),
                          ),
                          GestureDetector(
                            key: Key('${_m.id}-cancel'),
                            onTap: ttsLocalCancel,
                            child: Text('Cancel', style: Txt.body.copyWith(color: Paper.accent)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: p.total > BigInt.zero ? p.done.toDouble() / p.total.toDouble() : null,
                          minHeight: 4,
                          color: Paper.accent,
                          backgroundColor: Paper.accentTint,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text('${_mb(p.done)} of ${_mb(p.total)}', style: Txt.footnote),
                    ],
                  ),
                ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                _error!,
                key: Key('${_m.id}-error'),
                style: Txt.footnote.copyWith(color: Paper.danger),
              ),
            )
          else
            pageNote('${_m.needs} Resumes if the connection drops.'),
          pageLabel('Voices You’ll Get'),
        ] else ...[
          if (_m.id == 'supertonic')
            Panel(
              indent: 16,
              children: [
                Builder(
                  builder: (cx) => OptionRow(
                    key: const Key('voice-quality'),
                    label: 'Quality',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_qualityLabel(_quality), style: Txt.body.copyWith(color: Paper.fg2)),
                        const SizedBox(width: 6),
                        BtIcon('chev-right', size: 16, color: Paper.fg2),
                      ],
                    ),
                    onTap: () => _qualityMenu(rectOf(cx)),
                  ),
                ),
              ],
            ),
          _speedNote(),
        ],
        for (final lang in {for (final v in voices) v.lang}) ...[
          if (lang == 'en-GB')
            pageLabel('British English')
          else if (_installed)
            pageLabel(lang.isEmpty ? 'Voices' : 'American English'),
          Panel(
            indent: 44,
            children: [
              for (final v in voices.where((v) => v.lang == lang))
                VoiceRow(
                  key: Key('voice-${v.id}'),
                  label: v.name,
                  detail: v.detail,
                  chosen: _voice == v.id,
                  onTap: _installed ? () => _choose(v.id) : _download,
                  onPreview: _installed ? () => listening.preview(v.id) : null,
                ),
            ],
          ),
        ],
        pageNote('These voices are AI-generated.'),
        if (_installed) ...[
          const SizedBox(height: 22),
          Panel(
            indent: 16,
            children: [
              OptionRow(
                key: Key('${_m.id}-remove'),
                label: 'Remove Download',
                color: Paper.danger,
                trailing: Text(
                  _mb(ttsLocalSize(model: _m.id)),
                  style: Txt.body.copyWith(color: Paper.fg2),
                ),
                onTap: _remove,
              ),
            ],
          ),
        ],
      ],
    );
  }
}
