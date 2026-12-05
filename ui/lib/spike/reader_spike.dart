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
  State<ReaderSpike> createState() => ReaderSpikeState();
}

class ReaderSpikeState extends State<ReaderSpike> {
  List<String>? _paras;
  int _anchor = 0;

  /// Jump by paragraph index: rebuild the list anchored at [index] (centre sliver), so the
  /// paragraphs before it are never laid out. Jumping by scroll offset lays out everything in between.
  void jumpToParagraph(int index) => setState(() => _anchor = index.clamp(0, (_paras?.length ?? 1) - 1));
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

  Widget _para(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Text(text, style: TextStyle(fontSize: widget.fontSize, height: 1.6)),
      );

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
              child: KeyedSubtree(
                key: const Key('reader-list'),
                child: CustomScrollView(
                  key: ValueKey(_anchor), // new anchor = fresh scroll position at that paragraph
                  center: const ValueKey('anchor'),
                  slivers: [
                    // Paragraphs before the anchor grow upwards, built only when scrolled into view.
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      sliver: SliverList.builder(
                        itemCount: _anchor,
                        itemBuilder: (context, i) => _para(paras[_anchor - 1 - i]),
                      ),
                    ),
                    SliverPadding(
                      key: const ValueKey('anchor'),
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                      sliver: SliverList.builder(
                        itemCount: paras.length - _anchor,
                        itemBuilder: (context, i) => _para(paras[_anchor + i]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
