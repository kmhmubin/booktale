import 'dart:convert';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// A Kothagolp backup (BackupData v2 JSON) as Booktale reads it.
class KothagolpBackup {
  KothagolpBackup(Map<String, dynamic> j)
    : novels = [
        for (final n in (j['library'] as List? ?? const []).cast<Map>())
          if (n['deletedAt'] == null && n['url'] is String) n.cast<String, dynamic>(),
      ],
      bookmarks = (j['bookmarks'] as List? ?? const []).cast<Map>(),
      readChapters = [
        for (final r in (j['readChapters'] as List? ?? const []).cast<Map>())
          if (r['unreadAt'] == null) r,
      ];

  final List<Map<String, dynamic>> novels;
  final List<Map> bookmarks, readChapters;

  /// Throws FormatException when it isn't a Kothagolp backup.
  static KothagolpBackup parse(String text) {
    final j = jsonDecode(text);
    if (j is! Map<String, dynamic> || j['library'] is! List) throw const FormatException('Not a Kothagolp backup');
    return KothagolpBackup(j);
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

/// (done, total) while an import runs (Figma 7.40).
final kothagolpProgress = ValueNotifier<(int, int)?>(null);

/// Import Kothagolp backup sheet (Figma 7.39). Starts the import in the background on Import.
Future<void> showKothagolpImport(BuildContext context, String fileName, KothagolpBackup b) async {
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
        Text(fileName, style: Txt.footnote, maxLines: 1, overflow: TextOverflow.ellipsis),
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
  final r = await importKothagolp(b);
  if (!root.mounted) return;
  final missing = r.missingSources.isEmpty
      ? ''
      : ' · ${r.missingSources.length} need sources: ${r.missingSources.join(', ')}';
  final failed = r.failed == 0 ? '' : ' · ${r.failed} couldn’t load';
  Toast.show(root, 'Imported ${r.imported} novel${r.imported == 1 ? '' : 's'}$failed$missing', icon: 'check-circle');
}

/// Bring the backup's novels into the library from their sources, with progress, notes and reading lists.
// ponytail: one novel at a time; fine for a few hundred, parallel fetches if imports feel slow.
/// [stop] ends it early (Cancel, Figma 0.5); novels already brought stay.
Future<({int imported, int failed, List<String> missingSources})> importKothagolp(
  KothagolpBackup b, {
  bool Function()? stop,
}) async {
  final sources = {for (final s in await sourcesList()) _key(s.name): s.id};
  final shelves = <String, int>{for (final s in await libraryShelves()) s.name.toLowerCase(): s.id};
  final missing = <String>{};
  var imported = 0, failed = 0;
  kothagolpProgress.value = (0, b.novels.length);
  for (final (i, n) in b.novels.indexed) {
    if (stop?.call() ?? false) break;
    try {
      final api = '${n['apiName'] ?? ''}';
      final sourceId = sources[_key(api)];
      if (sourceId == null) {
        missing.add(api);
        continue;
      }
      final url = n['url'] as String;
      final info = await sourceNovel(sourceId: sourceId, url: url);
      final id = info.bookId;
      await restoreBooks(bookIds: Int64List.fromList([id]));
      final shelf = shelfName('${n['readingStatus'] ?? ''}');
      if (shelf.isNotEmpty) {
        final sid = shelves[shelf.toLowerCase()] ??= await createShelf(name: shelf);
        final on = [for (final x in await bookShelfIds(bookId: id)) x.toInt()];
        if (!on.contains(sid)) await setBookShelves(bookId: id, shelfIds: Int64List.fromList([...on, sid]));
      }
      final chapters = await bookChapters(bookId: id);
      final byUrl = {for (final c in chapters) c.url: c};
      final readUrls = {
        for (final r in b.readChapters)
          if (r['novelUrl'] == url) r['chapterUrl'],
      };
      var at = n['lastReadChapterIndex'] as int? ?? -1;
      if (byUrl[n['lastChapterUrl']] case final c?) at = c.index;
      final read = [
        for (final c in chapters)
          if (!c.isRead && (readUrls.contains(c.url) || c.index < at)) c.id,
      ];
      if (read.isNotEmpty) await setChaptersRead(chapterIds: Int64List.fromList(read), read: true);
      if (at >= 0 && at < chapters.length && await readingPosition(bookId: id) == null) {
        await saveReadingPosition(
          bookId: id,
          chapterId: chapters[at].id,
          paragraphIndex: 0,
          charOffset: 0,
          fraction: 0,
        );
      }
      for (final m in b.bookmarks.where((m) => m['novelUrl'] == url)) {
        final c = byUrl[m['chapterUrl']];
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
            break;
          }
        } catch (_) {} // chapter didn't load: the novel still imports
      }
      imported++;
    } catch (_) {
      failed++;
    } finally {
      kothagolpProgress.value = (i + 1, b.novels.length);
    }
  }
  kothagolpProgress.value = null;
  return (imported: imported, failed: failed, missingSources: missing.toList()..sort());
}

/// Importing… with a bar (Figma 7.40), shown on Backup & Sync while an import runs.
class KothagolpProgressCard extends StatelessWidget {
  const KothagolpProgressCard({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: kothagolpProgress,
    builder: (context, p, _) => p == null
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
                  Text('Importing', style: Txt.headline),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: p.$2 == 0 ? 0 : p.$1 / p.$2,
                      minHeight: 8,
                      color: Paper.accent,
                      backgroundColor: Paper.selected,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text('${p.$1} of ${p.$2} novels', style: Txt.footnote),
                  const SizedBox(height: 4),
                  Text('You can keep using the app. Importing continues in the background.', style: Txt.footnote),
                ],
              ),
            ),
          ),
  );
}
