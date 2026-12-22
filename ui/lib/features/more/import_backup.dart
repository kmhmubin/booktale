import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/backup.dart' show LnreaderBackup, readLnreaderBackup;
import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../src/rust/api/stats.dart' show statsImport;
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover;

/// Another reading app's backup as Booktale reads it. Every app's file is turned into Kothagolp's shape (Novery's
/// BackupData, which Kothagolp forked): `library` novels with url, apiName, readingStatus, lastReadChapterIndex,
/// `readChapters` and `bookmarks`. Apps that only know chapter positions add `readIndexes` to a novel, and
/// `chapterIndex` to a bookmark, in place of chapter links.
class AppBackup {
  AppBackup(Map<String, dynamic> j, {this.app = 'Kothagolp'})
    : novels = [
        for (final n in (j['library'] as List? ?? const []).cast<Map>())
          if (n['deletedAt'] == null && n['url'] is String) n.cast<String, dynamic>(),
      ],
      bookmarks = (j['bookmarks'] as List? ?? const []).cast<Map>(),
      readingStats = (j['readingStats'] as List? ?? const []).cast<Map>(),
      readChapters = [
        for (final r in (j['readChapters'] as List? ?? const []).cast<Map>())
          if (r['unreadAt'] == null) r,
      ];

  /// Kothagolp, Novery, LNReader or QuickNovel.
  final String app;
  final List<Map<String, dynamic>> novels;
  final List<Map> bookmarks, readChapters;

  /// Kothagolp's reading time per novel and day (`novelUrl`, `date` ms, `readingTimeSeconds`).
  final List<Map> readingStats;

  /// The apps Booktale reads, with where each one makes a backup and what the file is called.
  static const apps = [
    (name: 'Kothagolp', where: 'More › Storage & Backup', button: 'Create Backup', file: '.kothagolp'),
    (name: 'Novery', where: 'More › Storage & Backup', button: 'Create Backup', file: '.novery'),
    (name: 'LNReader', where: 'More › Settings › Backup', button: 'Create backup', file: '.zip'),
    (name: 'QuickNovel', where: 'Settings', button: 'Backup data', file: 'QN_Backup'),
  ];

  /// Read the backup at [path], whichever app made it. Throws FormatException when no app's backup is there.
  static Future<AppBackup> read(String path) async {
    final bytes = await File(path).readAsBytes();
    if (bytes.length > 1 && bytes[0] == 0x50 && bytes[1] == 0x4b) {
      try {
        return lnreader(await readLnreaderBackup(path: path));
      } catch (_) {
        throw const FormatException('Not a backup Booktale reads');
      }
    }
    return parse(utf8.decode(bytes, allowMalformed: true), name: path.split('/').last);
  }

  /// A JSON backup: Kothagolp, Novery or QuickNovel. [name] is the file's name, which tells Novery's apart.
  static AppBackup parse(String text, {String name = ''}) {
    final Object? j;
    try {
      j = jsonDecode(text);
    } on FormatException {
      throw const FormatException('Not a backup Booktale reads');
    }
    if (j is Map<String, dynamic> && j['datastore'] is Map) return quickNovel(j);
    if (j is! Map<String, dynamic> || j['library'] is! List) throw const FormatException('Not a backup Booktale reads');
    final novery = name.toLowerCase().endsWith('.novery') || name.toLowerCase().startsWith('novery');
    return AppBackup(j, app: novery ? 'Novery' : 'Kothagolp');
  }

  /// QuickNovel keeps everything as SharedPreferences strings, each value itself JSON (BackupUtils.kt, DataStore.kt).
  /// Its library is what's bookmarked (with a reading list) and what's downloaded.
  static AppBackup quickNovel(Map<String, dynamic> j) {
    final strings = ((j['datastore'] as Map)['_String'] as Map? ?? const {}).cast<String, dynamic>();
    Object? value(String key) {
      final v = strings[key];
      if (v is! String) return null;
      try {
        return jsonDecode(v);
      } catch (_) {
        return v;
      }
    }

    // ReadType.kt: 1 plan to read, 2 dropped, 3 completed, 4 on hold, 5 reading.
    const lists = {1: 'PLAN_TO_READ', 2: 'DROPPED', 3: 'COMPLETED', 4: 'ON_HOLD', 5: 'READING'};
    final byUrl = <String, Map<String, dynamic>>{};
    for (final key in strings.keys) {
      final m = RegExp(r'^(result_bookmarked|downloads_data)/(-?\d+)$').firstMatch(key);
      final n = m == null ? null : value(key);
      if (n is! Map || n['source'] is! String || n['name'] is! String) continue;
      final state = m![1] == 'result_bookmarked' ? value('result_bookmarked_state/${m[2]}') : null;
      final novel = byUrl.putIfAbsent(n['source'] as String, () {
        final name = n['name'] as String;
        final read = [
          for (final k in strings.keys)
            if (k.startsWith('reader_epub_position_read/$name/'))
              ?int.tryParse(k.substring('reader_epub_position_read/$name/'.length)),
        ];
        final at = value('reader_epub_position/$name');
        return {
          'url': n['source'],
          'name': name,
          'apiName': n['apiName'] ?? '',
          'lastReadChapterIndex': at is int ? at : (read.isEmpty ? -1 : read.reduce((a, b) => a > b ? a : b)),
          'readIndexes': read,
        };
      });
      if (lists[state is int ? state : int.tryParse('$state')] case final list?) novel['readingStatus'] = list;
    }
    return AppBackup({'library': byUrl.values.toList()}, app: 'QuickNovel');
  }

  /// LNReader writes one `NovelAndChapters/{id}.json` per novel (its NovelInfo plus `chapters`) and `Category.json`
  /// (categories with `novelIds`), see services/backup/utils.ts. A novel's `path` is relative to its plugin's site.
  static AppBackup lnreader(LnreaderBackup b) {
    final categories = <int, String>{};
    try {
      for (final c in (jsonDecode(b.categories.isEmpty ? '[]' : b.categories) as List).cast<Map>()) {
        final name = '${c['name'] ?? ''}';
        if (name.isEmpty || name == 'Default' || name == 'Local') continue;
        for (final id in (c['novelIds'] as List? ?? const [])) {
          if (id is int) categories.putIfAbsent(id, () => name);
        }
      }
    } catch (_) {} // categories are a nicety: the novels still come over
    final library = <Map<String, dynamic>>[], bookmarks = <Map<String, dynamic>>[];
    for (final text in b.novels) {
      final Map n;
      try {
        n = jsonDecode(text) as Map;
      } catch (_) {
        continue;
      }
      if (n['isLocal'] == true || n['inLibrary'] == false || n['path'] is! String || n['pluginId'] is! String) continue;
      final chapters = (n['chapters'] as List? ?? const []).cast<Map>();
      final read = [
        for (final (i, c) in chapters.indexed)
          if (c['unread'] == false || c['unread'] == 0) i,
      ];
      // The last chapter opened is the one read most recently; with no times, the furthest one read.
      var at = read.isEmpty ? -1 : read.last;
      String latest = '';
      for (final (i, c) in chapters.indexed) {
        final t = '${c['readTime'] ?? ''}';
        if (t.compareTo(latest) > 0) (latest, at) = (t, i);
      }
      final url = n['path'] as String;
      library.add({
        'url': url,
        'name': n['name'] ?? '',
        'apiName': n['pluginId'],
        'readingStatus': ?categories[n['id']],
        'lastReadChapterIndex': at,
        'readIndexes': read,
      });
      for (final (i, c) in chapters.indexed) {
        if (c['bookmark'] == true || c['bookmark'] == 1) bookmarks.add({'novelUrl': url, 'chapterIndex': i});
      }
    }
    return AppBackup({'library': library, 'bookmarks': bookmarks}, app: 'LNReader');
  }

  int get progressChapters =>
      novels.fold(0, (s, n) => s + ((n['lastReadChapterIndex'] as int? ?? -1) + 1)).clamp(readChapters.length, 1 << 30);
  int get notes => bookmarks.where((b) => '${b['textSnippet'] ?? ''}'.trim().isNotEmpty).length;
  Set<String> get statuses => {for (final n in novels) shelfName('${n['readingStatus'] ?? ''}')}..remove('');
}

/// READING / ON_HOLD / PlanToRead → "Reading", "On Hold", "Plan To Read". "None" and "" → "".
String shelfName(String status) {
  final words = status
      .replaceAllMapped(RegExp('([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .split(RegExp(r'[_\s]+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
      .join(' ');
  return words == 'None' ? '' : words;
}

/// Kothagolp's highlight colour (a name or hex) → Booktale's 0 yellow, 1 red, 2 green, 3 blue.
int markColour(String? c) {
  final s = (c ?? '').toLowerCase();
  if (s.contains('red') || s.contains('pink') || s.contains('orange')) return 1;
  if (s.contains('green')) return 2;
  if (s.contains('blue') || s.contains('purple')) return 3;
  final hex = RegExp(r'#?(?:ff)?([0-9a-f]{6})$').firstMatch(s)?[1];
  if (hex == null) return 0;
  final v = int.parse(hex, radix: 16), r = v >> 16, g = (v >> 8) & 255, b = v & 255;
  if (r > 200 && g > 180) return 0;
  if (r >= g && r >= b) return 1;
  return g >= b ? 2 : 3;
}

String _key(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

/// Other apps' names for a source, as Booktale's. LNReader's FreeWebNovel plugin is "FWN.com".
const _aliases = {'fwncom': 'freewebnovel'};

/// A source name or id from another app, comparable with [_key] of Booktale's source names and ids.
String sourceKey(String api) => _aliases[_key(api)] ?? _key(api);

/// [url]'s path on [site]: the same novel on Booktale's copy of a site that moved, or a relative LNReader path.
String onSite(String url, String site) {
  final u = Uri.tryParse(url);
  final path = u != null && u.hasScheme ? u.path + (u.hasQuery ? '?${u.query}' : '') : '/$url';
  return site.replaceFirst(RegExp(r'/+$'), '') + path.replaceFirst(RegExp('^/+'), '/');
}

String _path(String url) => (Uri.tryParse(url)?.path ?? url).replaceAll(RegExp(r'^/+|/+$'), '');

/// One import as it runs: the novels arrived so far and what came with them. Null when no import is showing.
class ImportRun {
  const ImportRun({required this.total, this.done = 0, this.arrived = const [], this.chapters = 0, this.notes = 0})
    : finished = false;
  const ImportRun._finished(this.total, this.done, this.arrived, this.chapters, this.notes) : finished = true;

  /// Backup novels looked at so far, of [total].
  final int done, total;

  /// Novels in the library so far, oldest first; the shelf shows their covers.
  final List<NovelInfo> arrived;

  /// Chapters read and notes or highlights that came over.
  final int chapters, notes;
  final bool finished;

  ImportRun add(NovelInfo? novel, {int chapters = 0, int notes = 0}) => ImportRun(
    total: total,
    done: done + 1,
    arrived: novel == null ? arrived : [...arrived, novel],
    chapters: this.chapters + chapters,
    notes: this.notes + notes,
  );

  ImportRun finish() => ImportRun._finished(total, done, arrived, chapters, notes);

  /// "45 novels · 1,203 chapters read · 1 note".
  String get summary {
    String n(int v, String one, [String? many]) => '${_thousands(v)} ${v == 1 ? one : many ?? '${one}s'}';
    return [
      n(arrived.length, 'novel'),
      if (chapters > 0) n(chapters, 'chapter read', 'chapters read'),
      if (notes > 0) n(notes, 'note'),
    ].join(' · ');
  }
}

String _thousands(int v) => v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

/// The import running now or just finished (Figma 7.40, onboarding 0.5).
final importProgress = ValueNotifier<ImportRun?>(null);

/// An import is running (a finished one still showing doesn't count).
bool get importing => importProgress.value?.finished == false;

/// Import another app's backup sheet (Figma 7.39). Starts the import in the background on Import.
Future<void> showAppImport(BuildContext context, String fileName, AppBackup b) async {
  final go = await showBtSheet<bool>(
    context,
    title: 'Import',
    confirmKey: const Key('kg-import'),
    onConfirm: (context) async => Navigator.of(context).pop(true),
    builder: (context, _) => Column(
      key: const Key('kg-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${b.app} · $fileName', style: Txt.footnote, maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 10),
        Panel(
          indent: 16,
          radius: 14,
          color: Paper.selected,
          children: [
            for (final (label, value) in [
              ('Novels', '${b.novels.length}'),
              ('Reading Progress', '${b.progressChapters} chapters'),
              ('Notes & Highlights', '${b.notes}'),
              if (b.statuses.isNotEmpty) ('Reading Lists', '${b.statuses.length} → Shelves'),
            ])
              OptionRow(
                label: label,
                trailing: Text(value, style: Txt.body.copyWith(color: Paper.fg2)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Novels already in your library are merged, not duplicated. Novels from sources you don’t have yet are '
          'listed after import.',
          style: Txt.footnote,
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  final root = Navigator.of(context, rootNavigator: true).context;
  final r = await importAppBackup(b);
  if (!root.mounted) return;
  // Close titles to check first (0.8); the ones picked come in too.
  final joined = r.checks.isEmpty
      ? 0
      : await Navigator.of(root).push<int>(
              MaterialPageRoute(
                builder: (_) => MatchesPage(backup: b, checks: r.checks),
              ),
            ) ??
            0;
  if (!root.mounted) return;
  final missing = r.missingSources.isEmpty
      ? ''
      : ' · ${r.missingSources.length} need sources: ${r.missingSources.join(', ')}';
  final failed = r.failed == 0 ? '' : ' · ${r.failed} couldn’t load';
  final all = r.imported + joined;
  Toast.show(root, 'Imported $all novel${all == 1 ? '' : 's'}$failed$missing', icon: 'check-circle');
}

/// Bring the backup's novels into the library from their sources, with progress, notes and reading lists.
// ponytail: one novel at a time; fine for a few hundred, parallel fetches if imports feel slow.
/// [stop] ends it early (Cancel, Figma 0.5); novels already brought stay.
Future<({int imported, int failed, List<String> missingSources, List<MatchCheck> checks})> importAppBackup(
  AppBackup b, {
  bool Function()? stop,
}) async {
  final sources = {
    for (final s in await sourcesList()) ...{_key(s.name): s, _key(s.id): s},
  };
  final shelves = <String, int>{for (final s in await libraryShelves()) s.name.toLowerCase(): s.id};
  final missing = <String>{};
  final checks = <MatchCheck>[];
  var imported = 0, failed = 0;
  var run = importProgress.value = ImportRun(total: b.novels.length);
  for (final n in b.novels) {
    if (stop?.call() ?? false) break;
    NovelInfo? arrived;
    var brought = (chapters: 0, notes: 0);
    try {
      final api = '${n['apiName'] ?? ''}';
      final source = sources[sourceKey(api)];
      if (source == null) {
        missing.add(api);
        continue;
      }
      final url = n['url'] as String;
      // The other app's link first; when its site moved (or LNReader's path is relative), the same path on ours.
      // Then the title on that source: the same title joins; a close one waits for Check These Matches (0.8).
      NovelInfo info;
      try {
        try {
          if (!url.startsWith('http')) throw const FormatException('relative');
          info = await sourceNovel(sourceId: source.id, url: url);
        } catch (_) {
          final here = onSite(url, source.baseUrl);
          if (here == url) rethrow;
          info = await sourceNovel(sourceId: source.id, url: here);
        }
      } catch (_) {
        final title = '${n['name'] ?? ''}'.trim();
        if (title.isEmpty) rethrow;
        final found = (await sourceNovels(sourceId: source.id, query: _bare(title), picked: const [], page: 1)).novels;
        final same = found.where((c) => _plain(c.title) == _plain(title)).firstOrNull;
        if (same == null) {
          final close = found.where((c) => closeTitles(c.title, title)).firstOrNull;
          if (close == null) rethrow;
          checks.add((novel: n, source: source, found: close));
          continue;
        }
        info = await sourceNovel(sourceId: source.id, url: same.url);
      }
      brought = await _bring(b, n, info, shelves);
      arrived = info;
      imported++;
    } catch (e) {
      debugPrint(
        'import ${n['apiName']} ${n['url']}: ${e is SourceFailure ? '${e.problem} ${e.url} ${e.message}' : e}',
      );
      failed++;
    } finally {
      run = importProgress.value = run.add(arrived, chapters: brought.chapters, notes: brought.notes);
    }
  }
  final last = importProgress.value = run.finish();
  // The finished shelf, with its check mark, stays a few seconds; a new import replaces it.
  Future.delayed(const Duration(seconds: 6), () {
    if (identical(importProgress.value, last)) importProgress.value = null;
  });
  return (imported: imported, failed: failed, missingSources: missing.toList()..sort(), checks: checks);
}

/// Bring the matches picked as the same novel (Check These Matches, Figma 0.8). Returns how many came in.
Future<int> joinMatches(AppBackup b, List<MatchCheck> same) async {
  final shelves = <String, int>{for (final s in await libraryShelves()) s.name.toLowerCase(): s.id};
  var joined = 0;
  for (final m in same) {
    try {
      await _bring(b, m.novel, await sourceNovel(sourceId: m.source.id, url: m.found.url), shelves);
      joined++;
    } catch (e) {
      debugPrint('join ${m.found.url}: $e');
    }
  }
  return joined;
}

/// A backup novel whose link didn't open, and a novel with a close title on its source (Figma 0.8).
typedef MatchCheck = ({Map<String, dynamic> novel, SourceInfo source, NovelCard found});

/// [t] without asides like "(Web Novel)" or "[Remastered]": what a site's search finds.
String _bare(String t) => t.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String _plain(String t) => t.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

/// Close enough to ask about (0.8): most words shared, leaving out asides like "(Web Novel)" and little words.
bool closeTitles(String a, String b) {
  Set<String> words(String t) =>
      _plain(_bare(t)).split(' ').where((w) => w.isNotEmpty && !const {'the', 'a', 'an', 'of'}.contains(w)).toSet();
  final x = words(a), y = words(b);
  if (x.isEmpty || y.isEmpty) return false;
  return x.intersection(y).length / x.union(y).length >= 0.5;
}

/// One backup novel into the library from [info]: reading list, read chapters, place, bookmarks and notes.
/// Returns the novel's read chapters and the notes that landed.
Future<({int chapters, int notes})> _bring(AppBackup b, Map<String, dynamic> n, NovelInfo info, Map<String, int> shelves) async {
  final url = n['url'] as String;
  final id = info.bookId;
  await restoreBooks(bookIds: Int64List.fromList([id]));
  final shelf = shelfName('${n['readingStatus'] ?? ''}');
  if (shelf.isNotEmpty) {
    final sid = shelves[shelf.toLowerCase()] ??= await createShelf(name: shelf);
    final on = [for (final x in await bookShelfIds(bookId: id)) x.toInt()];
    if (!on.contains(sid)) await setBookShelves(bookId: id, shelfIds: Int64List.fromList([...on, sid]));
  }
  final chapters = await bookChapters(bookId: id);
  // By path, so a chapter still matches when the other app reads the site from another domain.
  final byPath = {for (final c in chapters) _path(c.url ?? ''): c};
  final readPaths = {
    for (final r in b.readChapters)
      if (r['novelUrl'] == url) _path('${r['chapterUrl']}'),
  };
  final readIndexes = {...(n['readIndexes'] as List? ?? const []).whereType<int>()};
  var at = n['lastReadChapterIndex'] as int? ?? -1;
  if (byPath[_path('${n['lastChapterUrl'] ?? ''}')] case final c?) at = c.index;
  final read = [
    for (final c in chapters)
      if (!c.isRead && (readPaths.contains(_path(c.url ?? '')) || readIndexes.contains(c.index) || c.index < at)) c.id,
  ];
  final chaptersRead = chapters.where((c) => c.isRead).length + read.length;
  var notes = 0;
  if (read.isNotEmpty) await setChaptersRead(chapterIds: Int64List.fromList(read), read: true);
  if (at >= 0 && at < chapters.length && await readingPosition(bookId: id) == null) {
    await saveReadingPosition(bookId: id, chapterId: chapters[at].id, paragraphIndex: 0, charOffset: 0, fraction: 0);
  }
  // Reading time, so Statistics and the streak keep their history. Noon of the day it was kept for.
  final offset = DateTime.now().timeZoneOffset.inMinutes;
  for (final r in b.readingStats.where((r) => r['novelUrl'] == url)) {
    final (date, secs) = (r['date'], r['readingTimeSeconds']);
    if (date is! int || secs is! int || secs <= 0) continue;
    await statsImport(bookId: id, at: date ~/ 1000 + 12 * 3600, seconds: secs.clamp(0, 86400), offsetMinutes: offset);
  }
  for (final m in b.bookmarks.where((m) => m['novelUrl'] == url)) {
    final i = m['chapterIndex'];
    final c = i is int ? chapters.where((c) => c.index == i).firstOrNull : byPath[_path('${m['chapterUrl']}')];
    if (c == null) continue;
    final snippet = '${m['textSnippet'] ?? ''}'.trim();
    if (snippet.isEmpty) {
      await setChaptersBookmarked(chapterIds: Int64List.fromList([c.id]), on_: true);
      continue;
    }
    // Find the line in the chapter (fetched now if needed) so the highlight lands on it.
    try {
      final blocks = await chapterBlocks(chapterId: c.id);
      for (final (p, bl) in blocks.indexed) {
        final s = bl.text.indexOf(snippet);
        if (s < 0) continue;
        await addMark(
          bookId: id,
          chapterId: c.id,
          paragraphIndex: p,
          start: s,
          end: s + snippet.length,
          colour: markColour(m['color'] as String?),
          note: '${m['note'] ?? ''}'.trim(),
          text: snippet,
          media: '',
        );
        notes++;
        break;
      }
    } catch (_) {} // chapter didn't load: the novel still imports
  }
  return (chapters: chaptersRead, notes: notes);
}

/// One close match (Figma 0.8): the backup's title, the source's, Same novel | Different.
class MatchCard extends StatelessWidget {
  const MatchCard({super.key, required this.check, required this.same, required this.onChanged});

  final MatchCheck check;
  final bool same;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
    decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(22)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('From your backup', style: Txt.footnote),
        Text('${check.novel['name'] ?? ''}', style: Txt.headline),
        const SizedBox(height: 10),
        Text('On ${check.source.name}', style: Txt.footnote),
        Text(check.found.title, style: Txt.headline),
        const SizedBox(height: 12),
        Segments(labels: const ['Same novel', 'Different'], index: same ? 0 : 1, onChanged: (i) => onChanged(i == 0)),
      ],
    ),
  );
}

/// Check These Matches (Figma 0.8) after an import from Backup & Sync. Pops with how many novels it joined.
class MatchesPage extends StatefulWidget {
  const MatchesPage({super.key, required this.backup, required this.checks});

  final AppBackup backup;
  final List<MatchCheck> checks;

  @override
  State<MatchesPage> createState() => _MatchesPageState();
}

class _MatchesPageState extends State<MatchesPage> {
  late final _same = List.filled(widget.checks.length, true);
  var _busy = false;

  @override
  Widget build(BuildContext context) {
    final n = widget.checks.length;
    return TitlePage(
      key: const Key('matches-page'),
      children: [
        pageTitle('Check $n match${n == 1 ? '' : 'es'}'),
        pageNote('These look like the same novel under a slightly different name. We only join them if you say so.'),
        const SizedBox(height: 12),
        for (final (i, c) in widget.checks.indexed) ...[
          MatchCard(key: Key('match-$i'), check: c, same: _same[i], onChanged: (v) => setState(() => _same[i] = v)),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 12),
        PillButton(
          key: const Key('matches-done'),
          label: _busy ? 'Joining…' : 'Done',
          height: 52,
          onTap: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  final joined = await joinMatches(widget.backup, [
                    for (final (i, c) in widget.checks.indexed)
                      if (_same[i]) c,
                  ]);
                  if (context.mounted) Navigator.of(context).pop(joined);
                },
        ),
      ],
    );
  }
}

/// Importing on Backup & Sync (Figma 7.40): the shelf filling in while an import runs, and a moment after.
class ImportProgressCard extends StatelessWidget {
  const ImportProgressCard({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: importProgress,
    builder: (context, run, _) => run == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Container(
              key: const Key('kg-progress'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(run.finished ? 'Imported' : 'Importing', style: Txt.headline)),
                      if (!run.finished) Text('${run.done} of ${run.total}', style: Txt.footnote),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ImportShelf(run: run),
                  if (!run.finished) ...[
                    const SizedBox(height: 4),
                    Text('You can keep using the app. Importing continues in the background.', style: Txt.footnote),
                  ],
                ],
              ),
            ),
          ),
  );
}

/// Covers filling a shelf as novels arrive, with a running count and a check mark when done. The shelf keeps
/// the newest [slots] covers; empty slots wait for the novels still to come.
class ImportShelf extends StatelessWidget {
  const ImportShelf({super.key, required this.run, this.slots = 15});

  final ImportRun run;
  final int slots;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final arrived = run.arrived, left = run.total - run.done;
    final shown = arrived.skip((arrived.length - slots).clamp(0, arrived.length)).toList();
    // Empty slots for novels on the way; none once done (missing or failed novels never arrive).
    final empty = run.finished ? 0 : (left).clamp(0, slots - shown.length);
    final first = arrived.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GridView.count(
          key: const Key('import-shelf'),
          crossAxisCount: 5,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 2 / 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            for (final (i, n) in shown.indexed)
              _Arrive(
                // Keyed by arrival, so only the new cover animates when the shelf moves along.
                key: ValueKey(first + i),
                still: still,
                child: BookCover(title: n.title, path: n.coverPath, url: n.cover, radius: 4),
              ),
            for (var i = 0; i < empty; i++)
              DecoratedBox(
                decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(4)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            AnimatedSwitcher(
              duration: still ? Duration.zero : const Duration(milliseconds: 300),
              transitionBuilder: (child, a) => ScaleTransition(
                scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack),
                child: FadeTransition(opacity: a, child: child),
              ),
              child: run.finished
                  ? Container(
                      key: const Key('import-done'),
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                      child: Center(child: BtIcon('tick', size: 12, color: Paper.bg)),
                    )
                  : SizedBox.square(
                      dimension: 20,
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: CircularProgressIndicator(strokeWidth: 1.6, color: Paper.accent),
                      ),
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                run.summary,
                key: const Key('import-count'),
                style: Txt.subhead.copyWith(color: Paper.fg, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A cover dropping onto the shelf: fades in and settles from slightly large.
class _Arrive extends StatelessWidget {
  const _Arrive({super.key, required this.child, required this.still});

  final Widget child;
  final bool still;

  @override
  Widget build(BuildContext context) => still
      ? child
      : TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => Opacity(
            opacity: t,
            child: Transform.scale(scale: 1.12 - 0.12 * t, child: child),
          ),
          child: child,
        );
}
