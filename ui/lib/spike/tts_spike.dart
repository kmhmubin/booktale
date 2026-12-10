import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/tts.dart';

/// Phase 0.5 spike: Rust queues sentences, the Android service speaks them (works with the UI closed).
// ponytail: throwaway; the real player UI (Figma 3.38) replaces it.
class TtsSpike extends StatefulWidget {
  const TtsSpike({super.key});

  @override
  State<TtsSpike> createState() => _TtsSpikeState();
}

class _TtsSpikeState extends State<TtsSpike> {
  static const _channel = MethodChannel('booktale/tts');
  Timer? _poll;
  String _status = 'Read-aloud idle';

  Future<void> _start() async {
    final book = (await rootBundle.loadString('assets/spike/alice.txt')).replaceAll('\r\n', '\n');
    // Chapter 1 only: skip the front matter and table of contents.
    final chapter1 = book.substring(book.indexOf('CHAPTER I.\n'), book.indexOf('CHAPTER II.\n'));
    final count = ttsLoad(text: chapter1);
    await _channel.invokeMethod('start');
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final p = ttsProgress();
      setState(
        () => _status = p.playing == null
            ? 'Preparing $count sentences…'
            : 'Speaking sentence ${p.playing! + 1} of ${p.total}',
      );
    });
  }

  Future<void> _stop() async {
    _poll?.cancel();
    await _channel.invokeMethod('stop');
    setState(() => _status = 'Read-aloud stopped');
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_status, key: const Key('tts-status')),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(onPressed: _start, child: const Text('Listen')),
            TextButton(onPressed: _stop, child: const Text('Stop')),
          ],
        ),
      ],
    );
  }
}
