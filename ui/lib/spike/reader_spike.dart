import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/reader.dart';

/// Phase 0.5 spike: ~1 MB of Bengali prose split by Rust, shown in a lazy list.
// ponytail: throwaway screen; the real reader (StreamWindowPlanner, ReaderBlock) replaces it in Phase 1.
class ReaderSpike extends StatefulWidget {
  const ReaderSpike({super.key});

  @override
  State<ReaderSpike> createState() => _ReaderSpikeState();
}

class _ReaderSpikeState extends State<ReaderSpike> {
  static const _targetBytes = 1024 * 1024;

  List<String>? _paras;
  String _stats = 'Loading…';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final chapter = await rootBundle.loadString('assets/spike/gora.txt');
    final copies = (_targetBytes / utf8.encode(chapter).length).ceil();
    final text = List.filled(copies, chapter).join('\n\n');
    final sw = Stopwatch()..start();
    final paras = await paragraphs(text: text);
    sw.stop();
    if (!mounted) return;
    setState(() {
      _paras = paras;
      _stats = '${paras.length} paragraphs · ${utf8.encode(text).length ~/ 1024} KB · '
          'Rust split + transfer ${sw.elapsedMilliseconds} ms';
    });
  }

  @override
  Widget build(BuildContext context) {
    final paras = _paras;
    return Scaffold(
      appBar: AppBar(title: Text(_stats, style: const TextStyle(fontSize: 13))),
      body: paras == null
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              key: const Key('reader-list'),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              itemCount: paras.length,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(paras[i], style: const TextStyle(fontSize: 19, height: 1.6)),
              ),
            ),
    );
  }
}
