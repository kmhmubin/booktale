import 'package:material_ui/material_ui.dart';

import 'spike/reader_spike.dart';
import 'src/rust/api/hello.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  await RustLib.init();
  runApp(const BooktaleApp());
}

/// Hello-world shell proving Flutter -> Rust core -> JS sandbox works.
/// Replaced by the real adaptive shell in Phase 1.
class BooktaleApp extends StatelessWidget {
  const BooktaleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Booktale',
      home: Scaffold(
        body: Center(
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
                Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const ReaderSpike()),
                    ),
                    child: const Text('Open Bengali reader spike'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
