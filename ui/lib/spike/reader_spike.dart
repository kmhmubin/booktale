import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/reader.dart';

/// Loads an asset and repeats it until it reaches [targetBytes].
Future<String> Function() repeatedAsset(String asset, {int targetBytes = 1024 * 1024}) => () async {
      final chapter = await rootBundle.loadString(asset);
      final copies = (targetBytes / utf8.encode(chapter).length).ceil();
      return List.filled(copies, chapter).join('\n\n');
    };

/// Phase 0.5 spike: prose split by Rust, shown in a lazy list.
// ponytail: throwaway screen; the real reader (StreamWindowPlanner, ReaderBlock) replaces it in Phase 1.
class ReaderSpike extends StatefulWidget {
  const ReaderSpike({
    super.key,
    required this.load,
    this.direction = TextDirection.ltr,
    this.fontSize = 19,
  });

  final Future<String> Function() load;
  final TextDirection direction;
  final double fontSize;

  @override
  State<ReaderSpike> createState() => _ReaderSpikeState();
}

class _ReaderSpikeState extends State<ReaderSpike> {
  List<String>? _paras;
  String _stats = 'Loading…';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final text = await widget.load();
    final sw = Stopwatch()..start();
    final paras = await paragraphs(text: text);
    sw.stop();
    if (!mounted) return;
    setState(() {
      _paras = paras;
      _stats = '${paras.length} paragraphs · ${utf8.encode(text).length ~/ 1024} KB · '
          'split ${sw.elapsedMilliseconds} ms';
    });
  }

  @override
  Widget build(BuildContext context) {
    final paras = _paras;
    return Scaffold(
      appBar: AppBar(
        title: Text(_stats, key: const Key('reader-stats'), style: const TextStyle(fontSize: 13)),
      ),
      body: paras == null
          ? const Center(child: CircularProgressIndicator())
          : Directionality(
              textDirection: widget.direction,
              child: ListView.builder(
                key: const Key('reader-list'),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                itemCount: paras.length,
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(paras[i], style: TextStyle(fontSize: widget.fontSize, height: 1.6)),
                ),
              ),
            ),
    );
  }
}
