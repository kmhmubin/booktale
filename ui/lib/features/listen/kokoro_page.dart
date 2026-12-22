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

/// Kokoro (open model, Apache-2.0) on this phone: download once, then free and offline. After the download the
/// page times one sentence and says plainly when this phone is too slow to keep up (it is on entry-level chips).
class KokoroPage extends StatefulWidget {
  const KokoroPage({super.key});

  @override
  State<KokoroPage> createState() => _KokoroPageState();
}

class _KokoroPageState extends State<KokoroPage> {
  Timer? _poll;
  String? _error;
  String _voice = '';
  bool _checking = false;

  bool get _installed => ttsKokoroSize() > BigInt.zero;

  /// Seconds of work per second of speech on this phone, measured once after the download.
  double? get _rtf => double.tryParse(appPref(key: 'kokoro.rtf') ?? '');

  @override
  void initState() {
    super.initState();
    listenSettings().then((s) => mounted ? setState(() => _voice = s.voice) : null);
    if (ttsKokoroProgress().busy) _watch();
    if (_installed && _rtf == null) _measure();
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
      if (!ttsKokoroProgress().busy) _poll?.cancel();
    });
  }

  Future<void> _download() async {
    setState(() => _error = null);
    _watch();
    try {
      await ttsKokoroInstall();
      if (mounted) _measure();
    } catch (e) {
      if (mounted && '$e' != 'cancelled') setState(() => _error = '$e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _measure() async {
    setState(() => _checking = true);
    final rtf = await listening.kokoroSpeed();
    if (rtf > 0) await setAppPref(key: 'kokoro.rtf', value: rtf.toStringAsFixed(2));
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _choose(String id) async {
    setState(() => _voice = id);
    await listening.setVoice(id);
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => BtAlert(
        title: 'Remove Kokoro?',
        message: 'Frees ${_mb(ttsKokoroSize())}. You can download it again any time.',
        action: 'Remove',
        actionKey: const Key('kokoro-remove-confirm'),
        destructive: true,
        onAction: () => Navigator.of(context).pop(true),
      ),
    );
    if (ok != true) return;
    if (_voice.startsWith('kokoro:')) await _choose('');
    await ttsKokoroRemove();
    await setAppPref(key: 'kokoro.rtf', value: '');
    if (mounted) setState(() {});
  }

  Widget _speedNote() {
    final rtf = _rtf;
    if (_checking) return pageNote('Checking how fast Kokoro runs on this phone…');
    if (rtf == null) return const SizedBox();
    if (rtf <= 0.8) return pageNote('Kokoro runs smoothly on this phone.');
    return Padding(
      key: const Key('kokoro-slow'),
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Text(
        'This phone makes Kokoro’s speech about ${rtf.toStringAsFixed(1)}× slower than it’s read aloud, so listening '
        'will pause between sentences. Phone Voices are smoother here.',
        style: Txt.footnote.copyWith(color: Paper.danger),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = ttsKokoroProgress();
    final voices = ttsKokoroVoices();
    return TitlePage(
      key: const Key('kokoro-page'),
      action: helpButton(context, 'About Kokoro', faq: kokoroFaq),
      children: [
        pageTitle('Kokoro', 'A natural-sounding voice that runs on this phone. Free, and nothing you read leaves it.'),
        if (!_installed) ...[
          Panel(
            indent: 56,
            radius: 20,
            children: [
              if (!p.busy)
                IconRow(
                  key: const Key('kokoro-download'),
                  icon: 'cloud-download',
                  label: 'Download Kokoro',
                  color: Paper.accent,
                  detail: '${_mb(ttsKokoroDownloadBytes())} · English · best on Wi-Fi',
                  trailing: const SizedBox(),
                  onTap: _download,
                )
              else
                Padding(
                  key: const Key('kokoro-progress'),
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
                            key: const Key('kokoro-cancel'),
                            onTap: ttsKokoroCancel,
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
                key: const Key('kokoro-error'),
                style: Txt.footnote.copyWith(color: Paper.danger),
              ),
            )
          else
            pageNote('Needs about 350 MB of space. If the connection drops, it carries on where it stopped.'),
          pageLabel('Voices You’ll Get'),
        ] else ...[
          _speedNote(),
          pageLabel('American English'),
        ],
        for (final (i, group) in [
          voices.where((v) => v.lang == 'en-US').toList(),
          voices.where((v) => v.lang == 'en-GB').toList(),
        ].indexed) ...[
          if (i == 1) pageLabel('British English'),
          Panel(
            indent: 44,
            children: [
              for (final v in group)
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
        if (_installed) ...[
          const SizedBox(height: 22),
          Panel(
            indent: 16,
            children: [
              OptionRow(
                key: const Key('kokoro-remove'),
                label: 'Remove Download',
                color: Paper.danger,
                trailing: Text(_mb(ttsKokoroSize()), style: Txt.body.copyWith(color: Paper.fg2)),
                onTap: _remove,
              ),
            ],
          ),
        ],
      ],
    );
  }
}
