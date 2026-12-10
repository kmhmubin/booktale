import 'package:material_ui/material_ui.dart';

import '../src/rust/api/hello.dart';
import 'challenge_spike.dart';
import 'reader_spike.dart';
import 'tts_spike.dart';

/// Phase 0.5 spikes, reachable from the Library in debug builds.
class SpikesPage extends StatelessWidget {
  const SpikesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Developer spikes')),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(greet(name: 'Booktale'), key: const Key('rust-greeting')),
              const SizedBox(height: 16),
              FutureBuilder<String>(
                future: jsHello(),
                builder: (context, snap) => Text(
                  snap.hasError ? 'JS error: ${snap.error}' : snap.data ?? 'Running JS…',
                  key: const Key('js-greeting'),
                ),
              ),
              const SizedBox(height: 24),
              const TtsSpike(),
              const ChallengeSpike(),
              const SizedBox(height: 8),
              for (final (label, asset, dir) in const [
                ('Bengali', 'assets/spike/gora.txt', TextDirection.ltr),
                ('English', 'assets/spike/alice.txt', TextDirection.ltr),
                ('Arabic', 'assets/spike/kalila.txt', TextDirection.rtl),
              ])
                Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ReaderSpike(load: repeatedAsset(asset), direction: dir),
                      ),
                    ),
                    child: Text('Open $label reader spike'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
