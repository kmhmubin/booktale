import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import 'shelves.dart' show showShelfNameDialog;

const _splits = {
  'headings': 'Chapter headings',
  'blank': 'Blank-line breaks',
  'lines': 'Every N lines…',
  'pattern': 'Your own pattern…',
  'whole': 'One long chapter',
};

/// Encodings to pick from (WHATWG labels); the detected one is marked "(found)".
const _encodings = ['UTF-8', 'UTF-16LE', 'GBK', 'Big5', 'EUC-KR', 'Shift_JIS', 'windows-1251', 'windows-1252'];

/// Text File — Find Chapters (Figma 1.52): how a TXT file splits, before it's added. Returns the new book id,
/// or null on Cancel.
Future<int?> showFindChapters(BuildContext context, String fileName, Uint8List bytes) async {
  var split = 'headings';
  var lines = 200; // for 'lines'
  var pattern = ''; // for 'pattern': a line starting this way begins a chapter
  String arg() => switch (split) {
    'lines' => 'lines:$lines',
    'pattern' => 'pattern:$pattern',
    _ => split,
  }; // bt-ffi's split names
  String? encoding; // null = the found one
  var p = await txtPreview(fileName: fileName, bytes: bytes, split: arg());
  var title = p.title;
  if (!context.mounted) return null;

  Future<void> reload(StateSetter setState) async {
    final next = await txtPreview(fileName: fileName, bytes: bytes, split: arg(), encoding: encoding);
    setState(() => p = next);
  }

  String found() => switch (split) {
    'headings' when p.heading != null => 'Found ${p.count} chapters by their “${p.heading}” headings',
    'headings' => 'No chapter headings found, so it’s cut into ${p.count} parts',
    'pattern' when p.heading != null => 'Found ${p.count} chapters by lines starting “${p.heading}”',
    'pattern' => 'No lines start with “$pattern”, so it’s cut into ${p.count} parts',
    'blank' => 'Found ${p.count} chapters at blank-line breaks',
    'lines' => 'Cut into ${p.count} parts of $lines lines',
    _ => 'One long chapter',
  };

  return showBtSheet<int>(
    context,
    title: fileName,
    maxHeight: 0.9,
    confirmKey: const Key('find-chapters-add'),
    onConfirm: (sheet) async {
      try {
        final id = await importTxt(fileName: fileName, bytes: bytes, title: title, split: arg(), encoding: encoding);
        if (sheet.mounted) Navigator.of(sheet).pop(id.toInt());
      } catch (e) {
        if (sheet.mounted) Toast.show(sheet, 'Couldn’t add $fileName: $e');
      }
    },
    builder: (sheet, setState) {
      Future<String?> pick(BuildContext row, Map<String, String> options, String current) => showPopover<String>(
        sheet,
        anchor: rectOf(row),
        width: 240,
        items: (menu) => [
          for (final MapEntry(:key, value: label) in options.entries)
            MenuRow(
              label: label,
              trailing: key == current ? BtIcon('tick', size: 18, color: Paper.accent) : null,
              onTap: () => Navigator.of(menu).pop(key),
            ),
        ],
      );
      final more = p.count - p.first.length;
      return ListView(
        shrinkWrap: true,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(14)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BtIcon((split == 'headings' || split == 'pattern') && p.heading == null ? 'alert' : 'tick', size: 16, color: Paper.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    found(),
                    key: const Key('find-chapters-found'),
                    style: Txt.subhead.copyWith(color: Paper.accent),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Panel(
            indent: 14,
            children: [
              for (final (i, t) in p.first.indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 22,
                        child: Text('${i + 1}', style: Txt.subhead.copyWith(color: Paper.fg2)),
                      ),
                      Expanded(
                        child: Text(t, style: Txt.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ),
              if (more > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Text('…  and $more more', style: Txt.subhead.copyWith(color: Paper.fg2)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Panel(
            indent: 14,
            children: [
              Builder(
                builder: (row) => _Option(
                  key: const Key('find-chapters-split'),
                  label: 'Split chapters by',
                  value: switch (split) {
                    'lines' => 'Every $lines lines',
                    'pattern' => '“$pattern”',
                    _ => _splits[split]!,
                  },
                  onTap: () async {
                    final v = await pick(row, _splits, split);
                    if (v == null || (v == split && v != 'lines' && v != 'pattern')) return;
                    if (v == 'lines') {
                      if (!sheet.mounted) return;
                      final n = await showShelfNameDialog(
                        sheet,
                        title: 'Every N Lines',
                        message: 'How many lines go in each chapter?',
                        action: 'Split',
                        initial: '$lines',
                        hint: 'Lines',
                        save: (t) async {
                          if ((int.tryParse(t.trim()) ?? 0) < 1) throw 'Enter a number, like 200.';
                        },
                      );
                      if (n == null) return;
                      lines = int.parse(n.trim());
                    }
                    if (v == 'pattern') {
                      if (!sheet.mounted) return;
                      final t = await showShelfNameDialog(
                        sheet,
                        title: 'Your Own Pattern',
                        message: 'How does each chapter’s first line start? Like “Kapitel” or “Episode \\d+”.',
                        action: 'Split',
                        initial: pattern,
                        hint: 'Chapter heading',
                        save: (t) async {
                          if (t.trim().isEmpty) throw 'Enter how a chapter’s first line starts.';
                        },
                      );
                      if (t == null) return;
                      pattern = t.trim();
                    }
                    split = v;
                    await reload(setState);
                  },
                ),
              ),
              Builder(
                builder: (row) => _Option(
                  key: const Key('find-chapters-encoding'),
                  label: 'Text encoding',
                  value: p.encoding == p.foundEncoding ? '${p.encoding} (found)' : p.encoding,
                  onTap: () async {
                    final names = {p.foundEncoding, ..._encodings};
                    final v = await pick(row, {
                      for (final n in names) n: n == p.foundEncoding ? '$n (found)' : n,
                    }, p.encoding);
                    if (v == null || v == p.encoding) return;
                    encoding = v == p.foundEncoding ? null : v;
                    await reload(setState);
                  },
                ),
              ),
              _Option(
                key: const Key('find-chapters-title'),
                label: 'Title',
                value: title,
                onTap: () async {
                  final v = await showShelfNameDialog(
                    sheet,
                    title: 'Title',
                    message: 'The name this book shows in your library.',
                    action: 'Save',
                    initial: title,
                    hint: 'Title',
                    save: (name) async {
                      if (name.trim().isEmpty) throw 'Enter a title.';
                    },
                  );
                  if (v != null) setState(() => title = v.trim());
                },
              ),
            ],
          ),
          pageNote(
            'Other options: every N lines, blank-line breaks, or one long chapter. Chinese, Korean and Russian '
            'encodings are found for you.',
          ),
        ],
      );
    },
  );
}

/// Label, then the value (cut short when long) and a chevron: the label always shows in full.
class _Option extends StatelessWidget {
  const _Option({super.key, required this.label, required this.value, required this.onTap});

  final String label, value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Text(label, style: Txt.body),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: Txt.subhead.copyWith(color: Paper.fg2),
            ),
          ),
          const SizedBox(width: 4),
          BtIcon('chev-right', size: 15, color: Paper.fg2),
        ],
      ),
    ),
  );
}
