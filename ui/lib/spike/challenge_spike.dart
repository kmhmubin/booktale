import 'dart:io';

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
  static const _web = MethodChannel('booktale/webfetch');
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
    _say(
      '2 webview: solved in ${solved['ms']} ms; cookies: ${cookie.split('; ').map((c) => c.split('=').first).join(', ')}',
    );
    _say('  UA: $ua');
    _say('3 replay: ${await fetchProbe(url: url, cookie: cookie, userAgent: ua)}');
  }

  static int _pssMb() {
    final line = File('/proc/self/smaps_rollup').readAsLinesSync().firstWhere((l) => l.startsWith('Pss:'));
    return int.parse(line.split(RegExp(r'\s+'))[1]) ~/ 1024;
  }

  Future<String> _webGet(String url) async {
    final r = await _web.invokeMapMethod<String, Object?>('get', {'url': url});
    if (r == null || r['error'] != null) return 'ERROR ${r?['error']} (${r?['ms']} ms)';
    final body = r['body'] as String;
    final blocked = body.contains('<title>Just a moment');
    final title = RegExp(r'<title>([^<]{0,50})').firstMatch(body)?.group(1)?.trim();
    return '${blocked ? 'CHALLENGE' : 'OK'} ${r['status']} ${body.length ~/ 1024} KB in ${r['ms']} ms, "$title"';
  }

  /// Step 4: requests through the hidden WebView (cold origin, then warm pages), with memory.
  Future<void> _proxy(String home) async {
    _say('proxy $home');
    final pss0 = _pssMb();
    _say('  home (cold): ${await _webGet(home)}');
    final r = await _web.invokeMapMethod<String, Object?>('get', {'url': home});
    final host = Uri.parse(home).host;
    final links = RegExp('(?:https://$host)?/(?:series|novel)/[^"\'#?]+')
        .allMatches(r?['body'] as String? ?? '')
        .map((m) => Uri.parse(home).resolve(m.group(0)!).toString())
        .toSet()
        .take(2);
    for (final l in links) {
      _say('  ${Uri.parse(l).path} (warm): ${await _webGet(l)}');
    }
    final pss1 = _pssMb();
    await _web.invokeMethod('destroy');
    await Future<void>.delayed(const Duration(seconds: 3));
    _say('  PSS: before $pss0 MB, WebView alive $pss1 MB, after destroy ${_pssMb()} MB');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in ChallengeSpike.sites)
          TextButton(onPressed: () => _ladder(s), child: Text('Ladder: ${Uri.parse(s).host}')),
        for (final s in ChallengeSpike.sites)
          TextButton(onPressed: () => _proxy(s), child: Text('Proxy: ${Uri.parse(s).host}')),
        for (final l in _log) Text(l, key: Key('ladder-${_log.indexOf(l)}'), style: const TextStyle(fontSize: 11)),
      ],
    );
  }
}
