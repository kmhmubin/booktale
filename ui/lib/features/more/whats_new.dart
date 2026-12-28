// What's New, Version History and the in-app update (Figma 7.68, 7.68b, 7.72–7.72d).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../browse/browse.dart' show openInBrowser;
import 'downloads_page.dart' show sizeOf;
import 'settings_extras.dart' show SvgPictureAppIcon, repoUrl, showPlainSheet;

/// One release's notes: (label, lines) groups — New, Improved, Fixed. A null label is a plain list.
typedef Notes = List<(String?, List<String>)>;

/// Release history, newest first. Add a release here when bumping `appVersion`; [whatsNew] is the newest's
/// three highlights for the What's New sheet.
const releases = <({String version, String? date, Notes notes})>[
  (
    version: '0.1',
    date: null,
    notes: [
      ('New', [
        'First alpha: expect rough edges, and tell us about them in Report a Problem.',
        'Read EPUB, PDF, Kindle (MOBI, AZW3), FB2, DjVu and TXT files from your device, in pages or scroll, on paper themes.',
        'Have any chapter read aloud with Listen; the paragraph being read is highlighted.',
        'Statistics, streaks and daily goals, with widgets for your home screen.',
        'Connect your own Calibre, Kavita, Komga or BookOrbit library and read from it.',
        'Add sources from community repositories you trust.',
      ]),
    ],
  ),
];

const whatsNew = [
  ('clock', 'Statistics, Reimagined', 'See your week at a glance. Tap in for when you read, your genres and records.'),
  ('headphones', 'Listening Counts', 'Time spent listening now adds to your daily goal and streak.'),
  ('star', 'Milestones', 'Celebrate your 10th novel, your 1,000th chapter and more.'),
];

/// After an update, What's New shows once. A fresh install ([firstRun]) counts as seen.
Future<void> showWhatsNewOnce(BuildContext context, String version, {bool firstRun = false}) async {
  final seen = appPref(key: 'whats-new-seen');
  if (seen == version) return;
  await setAppPref(key: 'whats-new-seen', value: version);
  // The update's APK (Figma 7.72c) has done its job.
  getTemporaryDirectory().then((t) => Directory('${t.path}/updates').delete(recursive: true)).catchError((_) => Directory(''));
  if (!firstRun && context.mounted) await showWhatsNew(context, version);
}

/// What's New (Figma 7.68): big centred title, three plain rows, See All Changes, Continue.
Future<void> showWhatsNew(BuildContext context, String version) => showPlainSheet<void>(
  context,
  (context, _) => Padding(
    key: const Key('whats-new'),
    padding: const EdgeInsets.fromLTRB(12, 28, 12, 0),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('What’s New\nin Booktale', textAlign: TextAlign.center, style: Txt.largeTitle),
        const SizedBox(height: 32),
        for (final (icon, title, text) in whatsNew)
          Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 36, child: BtIcon(icon, size: 30, color: Paper.accent)),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Txt.headline),
                      const SizedBox(height: 3),
                      Text(text, style: Txt.subhead.copyWith(fontSize: 15, height: 21 / 15, color: Paper.fg2)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        LinkButton(
          key: const Key('whats-new-all'),
          label: 'See All Changes',
          onTap: () {
            Navigator.of(context).pop();
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VersionHistoryPage(current: version)));
          },
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: PillButton(key: const Key('whats-new-continue'), label: 'Continue', height: 50, onTap: () => Navigator.of(context).pop()),
        ),
      ],
    ),
  ),
);

/// Small grey New / Improved / Fixed labels over bulleted lines (Figma 7.68b, 7.72).
class NotesList extends StatelessWidget {
  const NotesList(this.notes, {super.key});

  final Notes notes;

  @override
  Widget build(BuildContext context) {
    final line = Txt.body.copyWith(fontSize: 15, height: 22 / 15);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, (label, lines)) in notes.indexed) ...[
          if (i > 0) const SizedBox(height: 12),
          if (label != null) ...[
            Text(label, style: Txt.footnote.copyWith(fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)])),
            const SizedBox(height: 4),
          ],
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 18, child: Text('•', style: line)),
                  Expanded(child: Text(l, style: line)),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// Version History (Figma 7.68b): App Store-style plain list, hairlines between releases.
class VersionHistoryPage extends StatelessWidget {
  const VersionHistoryPage({super.key, required this.current});

  final String current;

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('version-history'),
    children: [
      pageTitle('Version History'),
      for (final (i, r) in releases.indexed) ...[
        if (i > 0) Container(height: 1, color: Paper.sep),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(child: Text('Version ${r.version}', style: Txt.headline)),
                  Text(
                    [?r.date, if (r.version == current) 'Installed'].join(' · '),
                    style: Txt.subhead.copyWith(fontSize: 15, color: Paper.fg2),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              NotesList(r.notes),
            ],
          ),
        ),
      ],
      Container(height: 1, color: Paper.sep),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 0),
        child: GestureDetector(
          onTap: () => openInBrowser('$repoUrl/releases'),
          child: Text('Full release notes are on GitHub.', style: Txt.footnote),
        ),
      ),
    ],
  );
}

// ── Update ─────────────────────────────────────────────────────────────

typedef Release = ({String version, Notes notes, String url, String? apk, int size});

/// GitHub release notes in Markdown: `### New` style headings over `- ` bullets.
Notes parseNotes(String body) {
  final notes = <(String?, List<String>)>[];
  for (final raw in const LineSplitter().convert(body)) {
    final l = raw.trim();
    if (l.startsWith('#')) {
      notes.add((l.replaceFirst(RegExp(r'^#+\s*'), ''), []));
    } else if (RegExp(r'^[-*•]\s+').hasMatch(l)) {
      if (notes.isEmpty) notes.add((null, []));
      notes.last.$2.add(l.replaceFirst(RegExp(r'^[-*•]\s+'), '').replaceAll('**', ''));
    }
  }
  return [for (final g in notes) if (g.$2.isNotEmpty) g];
}

/// Newest release on GitHub, or null when this one is newest. Throws when it can't check.
Future<Release?> latestRelease(String current) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(Uri.parse('https://api.github.com/repos/kmhmubin/booktale/releases/latest'));
    req.headers.set('accept', 'application/vnd.github+json');
    final res = await req.close().timeout(const Duration(seconds: 15));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode == 404) return null; // no releases yet
    if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
    final j = jsonDecode(body) as Map;
    final v = '${j['tag_name']}'.replaceFirst(RegExp('^v'), '');
    if (!isNewer(v, current)) return null;
    // ponytail: arm64 build first, then any APK; a per-ABI pick would need the device's ABI from Android.
    final apks = [for (final a in (j['assets'] as List? ?? const [])) if ('${a['name']}'.endsWith('.apk')) a as Map];
    apks.sort((a, b) => ('${b['name']}'.contains('arm64') ? 1 : 0) - ('${a['name']}'.contains('arm64') ? 1 : 0));
    final apk = apks.firstOrNull;
    return (
      version: v,
      notes: parseNotes('${j['body'] ?? ''}'),
      url: '${j['html_url']}',
      apk: apk == null ? null : '${apk['browser_download_url']}',
      size: apk == null ? 0 : (apk['size'] as num).toInt(),
    );
  } finally {
    client.close();
  }
}

bool isNewer(String a, String b) {
  List<int> parts(String s) => [for (final p in s.split('.')) int.tryParse(p) ?? 0];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
    if (p != q) return p > q;
  }
  return false;
}

enum UpdatePhase { available, downloading, ready, failed }

/// The one update download; it keeps going when its sheet is hidden, and reopening the sheet shows where it is.
class UpdateDownload extends ChangeNotifier {
  UpdateDownload._();
  static final i = UpdateDownload._();
  static const _screen = MethodChannel('booktale/screen');

  Release? release;
  UpdatePhase phase = UpdatePhase.available;
  int got = 0, total = 0;
  File? _file;
  HttpClient? _client;
  DateTime _start = DateTime.now();

  double get progress => total > 0 ? got / total : 0;

  /// Seconds left from the rate so far; null in the first second.
  int? get secondsLeft {
    final s = DateTime.now().difference(_start).inMilliseconds / 1000;
    if (s < 1 || got == 0 || total == 0) return null;
    return ((total - got) / (got / s)).ceil();
  }

  void offer(Release r) {
    if (release?.version == r.version && phase != UpdatePhase.available) return; // already downloading or downloaded
    release = r;
    phase = UpdatePhase.available;
    notifyListeners();
  }

  Future<void> start() async {
    final r = release;
    if (r?.apk == null) return;
    phase = UpdatePhase.downloading;
    got = 0;
    total = r!.size;
    _start = DateTime.now();
    notifyListeners();
    final client = _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
      if (dir.existsSync()) dir.deleteSync(recursive: true); // older downloads
      dir.createSync(recursive: true);
      final file = _file = File('${dir.path}/booktale-${r.version}.apk');
      final res = await (await client.getUrl(Uri.parse(r.apk!))).close();
      if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
      if (res.contentLength > 0) total = res.contentLength;
      final sink = file.openWrite();
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          got += chunk.length;
          notifyListeners();
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) throw 'short download';
      phase = UpdatePhase.ready;
    } catch (_) {
      if (_client == null) return; // cancelled
      phase = UpdatePhase.failed;
    } finally {
      _client = null;
      client.close(force: true);
    }
    notifyListeners();
  }

  void cancel() {
    final c = _client;
    _client = null;
    c?.close(force: true);
    phase = UpdatePhase.available;
    notifyListeners();
  }

  /// Hands the APK to Android's installer. False when Booktale may not install apps yet: Android's
  /// "Install unknown apps" page opens instead.
  Future<bool> install() async => await _screen.invokeMethod<bool>('installApk', _file!.path) ?? false;
}

/// Update Available (Figma 7.72) and its download, ready and failed states (7.72b–d).
Future<void> showUpdateAvailable(BuildContext context, String current, Release r) async {
  final d = UpdateDownload.i..offer(r);
  await showPlainSheet<void>(context, (context, _) => _UpdateSheet(current: current));
  if (d.phase != UpdatePhase.downloading) return;
  // Hidden while downloading: a toast when it's ready. ponytail: only while the About page is still open;
  // elsewhere the next App Updates tap shows it ready.
  void done() {
    if (d.phase == UpdatePhase.downloading) return;
    d.removeListener(done);
    if (d.phase == UpdatePhase.ready && context.mounted) {
      Toast.show(context, 'Booktale ${r.version} is ready to install', action: 'Install', undo: () => showUpdateAvailable(context, current, r));
    }
  }

  d.addListener(done);
}

class _UpdateSheet extends StatelessWidget {
  const _UpdateSheet({required this.current});

  final String current;

  @override
  Widget build(BuildContext context) {
    final d = UpdateDownload.i;
    return ListenableBuilder(
      listenable: d,
      builder: (context, _) {
        final r = d.release!;
        void close() => Navigator.of(context).pop();
        Widget primary(String label, VoidCallback onTap, Key key, {String? icon}) =>
            SizedBox(width: double.infinity, child: PillButton(key: key, label: label, icon: icon, height: 50, onTap: onTap));
        Widget later(String label, VoidCallback onTap) => Center(
          child: GestureDetector(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Text(label, style: Txt.button.copyWith(color: Paper.fg2, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)])),
            ),
          ),
        );
        Widget head(String title, String sub) => Row(
          children: [
            const SvgPictureAppIcon(size: 56),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Text(title, style: Txt.section), const SizedBox(height: 2), Text(sub, style: Txt.footnote)],
              ),
            ),
          ],
        );
        final pct = '${(d.progress * 100).floor()}%';
        final children = switch (d.phase) {
          UpdatePhase.available => [
            head('Booktale ${r.version} is ready', ['You have $current', if (r.size > 0) sizeOf(r.size)].join(' · ')),
            if (r.notes.isNotEmpty) ...[const SizedBox(height: 16), NotesList(r.notes.take(3).toList())],
            const SizedBox(height: 10),
            LinkButton(label: 'See full changelog', onTap: () => openInBrowser(r.url)),
            const SizedBox(height: 16),
            primary('Download Update', () {
              if (r.apk != null) {
                d.start();
                return;
              }
              close();
              openInBrowser(r.url); // no APK attached to the release
            }, const Key('update-go'), icon: 'download'),
            const SizedBox(height: 6),
            later('Later', close),
          ],
          UpdatePhase.downloading => [
            head(
              'Downloading Booktale ${r.version}',
              [
                if (d.total > 0) '${(d.got / (1 << 20)).toStringAsFixed(1)} of ${sizeOf(d.total)}',
                if (d.secondsLeft case final s?) 'about ${s < 60 ? '$s s' : '${(s / 60).ceil()} min'} left',
              ].join(' · '),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(value: d.progress, minHeight: 6, backgroundColor: Paper.selected, color: Paper.accent),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 38, // steady bar while the number grows
                  child: Text(pct, textAlign: TextAlign.end, style: Txt.footnote.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text('Keep reading — we’ll let you know when it’s ready to install.', style: Txt.footnote),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(child: SoftButton(label: 'Hide', onTap: close)),
                const SizedBox(width: 12),
                Expanded(child: SoftButton(key: const Key('update-cancel'), label: 'Cancel', onTap: d.cancel)),
              ],
            ),
          ],
          UpdatePhase.ready => [
            head('Ready to install', 'Booktale ${r.version} is downloaded and checked.'),
            const SizedBox(height: 20),
            primary('Install Now', () async {
              if (!await d.install() && context.mounted) {
                Toast.show(context, 'Allow Booktale to install updates, then tap Install Now again.');
              }
            }, const Key('update-install')),
            const SizedBox(height: 6),
            later('Later', close),
            const SizedBox(height: 8),
            Text('Android will ask you to confirm. Your library, settings and downloads stay as they are.', style: Txt.footnote),
          ],
          UpdatePhase.failed => [
            head('Download didn’t finish', 'The connection dropped at $pct. Nothing on your phone was changed.'),
            const SizedBox(height: 20),
            primary('Try Again', d.start, const Key('update-retry')),
            const SizedBox(height: 6),
            later('Download from GitHub', () {
              close();
              openInBrowser(r.url);
            }),
          ],
        };
        return Column(
          key: Key('update-${d.phase.name}'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        );
      },
    );
  }
}
