import 'dart:io';
import '../../l10n/l10n.dart';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../theme/components.dart';
import '../../theme/paper.dart';

/// Quote card backgrounds (Figma 3.52 swatches): page, cream, navy, black.
const _cards = [
  (Color(0xFFFDFCF9), Color(0xFF1E1A15)),
  (Color(0xFFEFE2C6), Color(0xFF4A3A28)),
  (Color(0xFF1F2A36), Color(0xFFE8E2D6)),
  (Color(0xFF000000), Color(0xFFE9E6DF)),
];

const _screen = MethodChannel('booktale/screen');

/// Share Quote (Figma 3.52, 3.53): the passage as a card image, with Copy Text, Save Image and Share.
Future<void> showShareQuote(
  BuildContext context, {
  required String quote,
  required String book,
  String? author,
  required int chapter,
  required String font,
}) {
  final key = GlobalKey();
  var card = 0;
  final caption = [if (author != null && author.isNotEmpty) author, 'Chapter $chapter'].join(' · ');

  Future<File?> render() async {
    final box = key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (box == null) return null;
    final image = await box.toImage(pixelRatio: 3);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (png == null) return null;
    final f = File('${(await getTemporaryDirectory()).path}/quote-${DateTime.now().millisecondsSinceEpoch}.png');
    return f.writeAsBytes(png.buffer.asUint8List());
  }

  return showBtSheet<void>(
    context,
    title: l10n.shareQuote,
    builder: (context, setSheet) {
      final p = Palette.of(context);
      final (bg, fg) = _cards[card];
      Widget action(String key, String icon, String label, VoidCallback onTap, {bool primary = false}) => Expanded(
        child: Semantics(
          button: true,
          label: label,
          child: GestureDetector(
            key: Key(key),
            onTap: onTap,
            child: Container(
              height: 64,
              decoration: BoxDecoration(
                color: primary ? Paper.inverse : p.fill,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  BtIcon(icon, size: 18, color: primary ? Paper.onInverse : p.fg),
                  const SizedBox(height: 6),
                  Text(label, style: Txt.footnote.copyWith(color: primary ? Paper.onInverse : p.fg)),
                ],
              ),
            ),
          ),
        ),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RepaintBoundary(
            key: key,
            child: Container(
              key: const Key('quote-card'),
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: p.sep, width: 0.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '“',
                    style: Txt.novelTitleL.copyWith(fontSize: 34, height: 1, color: p.accent),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    quote,
                    maxLines: 12,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.reading.copyWith(fontFamily: font, fontSize: 17, height: 1.7, color: fg),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              book,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Txt.novelTitleS.copyWith(fontSize: 14, color: fg),
                            ),
                            Text(caption, style: Txt.caption.copyWith(color: fg.withValues(alpha: 0.7))),
                          ],
                        ),
                      ),
                      Text(l10n.booktale, style: Txt.caption.copyWith(color: fg.withValues(alpha: 0.7))),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              for (var i = 0; i < _cards.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Semantics(
                  button: true,
                  selected: i == card,
                  label: [l10n.light, l10n.cream, l10n.navy, l10n.black][i],
                  child: GestureDetector(
                    key: Key('quote-bg-$i'),
                    onTap: () => setSheet(() => card = i),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: _cards[i].$1,
                        shape: BoxShape.circle,
                        border: Border.all(color: i == card ? p.fg : p.sep, width: i == card ? 2 : 1),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              action('quote-copy', 'note', l10n.copyText, () {
                Clipboard.setData(ClipboardData(text: '“$quote”\n\n$book · $caption'));
                Toast.show(context, 'Copied', icon: 'tick', bottom: 28);
              }),
              const SizedBox(width: 10),
              action('quote-save', 'download', l10n.saveImage, () async {
                final f = await render();
                final ok = f != null && await _screen.invokeMethod<bool>('saveImage', f.path).catchError((_) => false) == true;
                if (!context.mounted) return;
                // Figma 3.53: "Saved to Photos" over the sheet.
                Toast.show(context, ok ? 'Saved to Photos' : 'Couldn’t save the image', icon: ok ? 'tick' : 'alert', bottom: 420);
              }),
              const SizedBox(width: 10),
              action('quote-share', 'share', l10n.share2, () async {
                final f = await render();
                if (f != null) await _screen.invokeMethod<void>('shareImage', f.path).catchError((_) {});
              }, primary: true),
            ],
          ),
        ],
      );
    },
  );
}
