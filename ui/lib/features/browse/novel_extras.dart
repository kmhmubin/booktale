import 'dart:io' show File, HttpClient;
import '../../l10n/l10n.dart';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../src/rust/api/library.dart' show ChapterItem, exportEpub;
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover;
import '../more/settings_pages.dart' show SwitchRow;

const _screen = MethodChannel('booktale/screen');

/// The cover on the device: the kept copy, or the source's image fetched into the cache (Share and Save need a
/// file). Null when there is no cover or the fetch fails.
Future<String?> coverFile(String? path, String? url) async {
  if (path != null && File(path).existsSync()) return path;
  if (url == null) return null;
  try {
    final dir = await getTemporaryDirectory();
    final name = 'cover-${url.hashCode.toUnsigned(32)}.${url.split('?').first.split('.').last.toLowerCase()}';
    final out = File('${dir.path}/$name');
    if (out.existsSync()) return out.path;
    final client = HttpClient();
    try {
      final res = await (await client.getUrl(Uri.parse(url))).close();
      if (res.statusCode != 200) return null;
      await res.pipe(out.openWrite());
    } finally {
      client.close();
    }
    return out.path;
  } catch (_) {
    return null;
  }
}

/// Cover Viewer (Figma 2.8): the cover large over its own blur, Share and Save Image.
class CoverViewer extends StatelessWidget {
  const CoverViewer({super.key, required this.title, this.path, this.url});

  final String title;
  final String? path, url;

  Future<void> _save(BuildContext context) async {
    final f = await coverFile(path, url);
    final ok = f != null && await _screen.invokeMethod<bool>('saveImage', f).catchError((_) => false) == true;
    if (!context.mounted) return;
    Toast.show(context, ok ? 'Saved to Photos' : 'Couldn’t save the cover', icon: ok ? 'tick' : 'close');
  }

  Future<void> _share() async {
    final f = await coverFile(path, url);
    if (f != null) await _screen.invokeMethod<void>('shareImage', f).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final image = path != null ? FileImage(File(path!)) as ImageProvider : (url != null ? NetworkImage(url!) : null);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        key: const Key('cover-viewer'),
        color: const Color(0xFF1A1613),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image != null)
              Opacity(
                opacity: 0.55,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40, tileMode: TileMode.clamp),
                  child: Image(
                    image: ResizeImage(image, width: 120),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox(),
                  ),
                ),
              ),
            const ColoredBox(color: Color(0x59000000)),
            GestureDetector(
              onTap: () => Navigator.of(context).pop(),
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).pop();
              },
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(52, 0, 52, 120),
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Hero(
                        tag: 'novel-cover',
                        child: BookCover(title: title, path: path, url: url),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: pad.top + 6,
              left: 16,
              child: GestureDetector(
                key: const Key('cover-close'),
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), shape: BoxShape.circle),
                  child: const Center(child: BtIcon('close', size: 18, color: Colors.white)),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: pad.bottom + 150,
              child: Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(27),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: Container(
                      height: 54,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      color: Colors.white.withValues(alpha: 0.16),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (key, icon, label, onTap) in [
                            ('cover-share', 'share', l10n.share, _share),
                            ('cover-save', 'download', l10n.saveImage, () => _save(context)),
                          ])
                            GestureDetector(
                              key: Key(key),
                              behavior: HitTestBehavior.opaque,
                              onTap: onTap,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                child: Row(
                                  children: [
                                    BtIcon(icon, size: 18, color: Colors.white),
                                    const SizedBox(width: 6),
                                    Text(label, style: Txt.subhead.copyWith(color: Colors.white)),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "4.6", "4"; ratings arrive as stars out of 5.
String ratingText(double r) => r.toStringAsFixed(1).replaceAll('.0', '');

String _count(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

/// Ratings & Reviews (Figma 2.15): the source's score. Sources give no written reviews yet.
// ponytail: review cards (2.15) wait for a source that hands them out; none of today's do.
Future<void> showRatings(BuildContext context, {required double rating, int? count, required String source}) =>
    showBtSheet<void>(
      context,
      title: l10n.ratingsReviews,
      builder: (context, _) => Column(
        key: const Key('ratings'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(ratingText(rating), style: Txt.largeTitle.copyWith(fontSize: 34, height: 1)),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('out of 5', style: Txt.body),
                  Text(count == null ? 'Rated on $source' : '${_count(count)} ratings on $source', style: Txt.footnote),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            '$source doesn’t share written reviews. Other sources may rate it differently.',
            style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
          ),
        ],
      ),
    );

/// Export as EPUB (Figma 2.48), then 2.49's "Saved to Downloads · N chapters · Share". [selected] adds a
/// "Selected chapters" choice (from select mode); [onChoose] opens select mode for Choose chapters….
Future<void> showExportEpub(
  BuildContext context, {
  required int bookId,
  required List<ChapterItem> chapters,
  required int readUpTo,
  List<ChapterItem>? selected,
  VoidCallback? onChoose,
}) async {
  final downloaded = [
    for (final c in chapters)
      if (c.downloaded) c,
  ];
  final read = chapters.take(readUpTo).toList();
  final options = [
    if (selected != null)
      (l10n.selectedChapters, '${selected.length} chapter${selected.length == 1 ? '' : 's'}', selected),
    (l10n.chaptersIveDownloaded, '${downloaded.length} chapter${downloaded.length == 1 ? '' : 's'}', downloaded),
    if (readUpTo > 0) ('Chapters 1 – $readUpTo', l10n.everythingIveRead, read),
    if (onChoose != null) (l10n.chooseChapters, null, null),
  ];
  var pick = 0;
  var cover = true;
  var notes = false;
  final go = await showBtSheet<List<ChapterItem>>(
    context,
    title: l10n.exportAsEpub,
    builder: (context, setState) => Column(
      key: const Key('export-epub'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Group(
          children: [
            for (final (i, (label, detail, _)) in options.indexed)
              GestureDetector(
                key: Key('export-option-$i'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (options[i].$3 == null) {
                    Navigator.of(context).pop();
                    onChoose!();
                    return;
                  }
                  setState(() => pick = i);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: pick == i ? Paper.accent : null,
                          border: pick == i ? null : Border.all(color: Paper.sep, width: 1.5),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(label, style: Txt.body),
                            if (detail != null) Text(detail, style: Txt.footnote),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Group(
          children: [
            SwitchRow(
              key: const Key('export-cover'),
              label: l10n.includeCover,
              on: cover,
              onTap: () => setState(() => cover = !cover),
            ),
            SwitchRow(
              key: const Key('export-notes'),
              label: l10n.includeMyNotesAndHighlights,
              on: notes,
              onTap: () => setState(() => notes = !notes),
            ),
          ],
        ),
        const SizedBox(height: 16),
        GestureDetector(
          key: const Key('export-go'),
          onTap: (options[pick].$3?.isEmpty ?? true) ? null : () => Navigator.of(context).pop(options[pick].$3),
          child: Opacity(
            opacity: (options[pick].$3?.isEmpty ?? true) ? 0.4 : 1,
            child: Container(
              height: 50,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Paper.inverse, borderRadius: BorderRadius.circular(25)),
              child: Text(l10n.export, style: Txt.button.copyWith(color: Paper.onInverse)),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          l10n.makesOneEpubFileYouCan,
          style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
        ),
      ],
    ),
  );
  if (go == null || !context.mounted) return;
  final String path;
  final int n;
  try {
    final r = await exportEpub(
      bookId: bookId,
      chapterIds: Int64List.fromList([for (final c in go) c.id]),
      cover: cover,
      notes: notes,
    );
    (path, n) = (r.$1, r.$2);
  } catch (_) {
    if (context.mounted) {
      Toast.show(context, 'Nothing to export: download the chapters first', icon: 'alert');
    }
    return;
  }
  final saved = await _screen.invokeMethod<bool>('saveFile', path).catchError((_) => false) == true;
  if (!context.mounted) return;
  Toast.show(
    context,
    saved ? 'Saved to Downloads · $n chapter${n == 1 ? '' : 's'}' : 'Exported $n chapter${n == 1 ? '' : 's'}',
    icon: 'tick',
    action: l10n.share,
    undo: () => _screen.invokeMethod<void>('shareFile', path).catchError((_) {}),
  );
}
