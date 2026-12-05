import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/net.dart';

/// Phase 0.5 spike: challenge ladder per site. Rust plain fetch -> WebView solve -> Rust replay.
// ponytail: throwaway; the real flow pauses the source operation and resumes it (spec §9.1).
class ChallengeSpike extends StatefulWidget {
  const ChallengeSpike({super.key});

  static const sites = ['https://www.scribblehub.com/', 'https://www.wuxiabox.com/'];

  @override
  State<ChallengeSpike> createState() => _ChallengeSpikeState();
}

class _ChallengeSpikeState extends State<ChallengeSpike> {
  static const _channel = MethodChannel('booktale/challenge');
  final _log = <String>[];

  void _say(String line) {
    // ignore: avoid_print
    print('LADDER $line');
    setState(() => _log.add(line));
  }

  Future<void> _ladder(String url) async {
    _say(url);
    _say('1 plain: ${await fetchProbe(url: url)}');
    final solved = await _channel.invokeMapMethod<String, Object?>('solve', {'url': url, 'fresh': true});
    if (solved == null) return _say('2 webview: not solved (closed or timed out)');
    final cookie = solved['cookie'] as String;
    final ua = solved['userAgent'] as String;
    _say('2 webview: solved in ${solved['ms']} ms; cookies: ${cookie.split('; ').map((c) => c.split('=').first).join(', ')}');
    _say('  UA: $ua');
    _say('3 replay: ${await fetchProbe(url: url, cookie: cookie, userAgent: ua)}');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in ChallengeSpike.sites)
          TextButton(onPressed: () => _ladder(s), child: Text('Ladder: ${Uri.parse(s).host}')),
        for (final l in _log) Text(l, key: Key('ladder-${_log.indexOf(l)}'), style: const TextStyle(fontSize: 11)),
      ],
    );
  }
}
