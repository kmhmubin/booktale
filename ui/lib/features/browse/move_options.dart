import 'dart:convert';
import '../../l10n/l10n.dart';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/shelves.dart' show showShelfNameDialog;
import '../more/settings_pages.dart' show SwitchRow;
import 'extensions.dart' show langName;

/// Move Options (Figma 1.45b), saved for the next library-wide Move.
class MoveOptions {
  List<String> order = []; // searched sources, first tried first
  Set<String> off = {}; // sources not searched
  bool choose = false; // Let me choose each one
  bool progress = true, shelves = true, notes = true, cover = true, tracking = true;
  bool deleteOld = false;
  String words = ''; // Extra search words
  bool newer = false; // Only matches with newer chapters
  bool hideMissing = false; // Hide novels with no match

  static MoveOptions load() {
    final o = MoveOptions();
    final raw = appPref(key: 'move_options');
    if (raw == null) return o;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      o
        ..order = List<String>.from(j['order'] as List? ?? const [])
        ..off = Set<String>.from(j['off'] as List? ?? const [])
        ..choose = j['choose'] == true
        ..progress = j['progress'] != false
        ..shelves = j['shelves'] != false
        ..notes = j['notes'] != false
        ..cover = j['cover'] != false
        ..tracking = j['tracking'] != false
        ..deleteOld = j['deleteOld'] == true
        ..words = j['words'] as String? ?? ''
        ..newer = j['newer'] == true
        ..hideMissing = j['hideMissing'] == true;
    } catch (_) {} // an old or broken value: defaults
    return o;
  }

  Future<void> save() => setAppPref(
    key: 'move_options',
    value: jsonEncode({
      'order': order,
      'off': off.toList(),
      'choose': choose,
      'progress': progress,
      'shelves': shelves,
      'notes': notes,
      'cover': cover,
      'tracking': tracking,
      'deleteOld': deleteOld,
      'words': words,
      'newer': newer,
      'hideMissing': hideMissing,
    }),
  );

  /// The sources to search, in order: the saved order first, then any new ones; turned-off ones left out.
  List<SourceInfo> searched(List<SourceInfo> sources) {
    final byId = {for (final s in sources) s.id: s};
    return [
      for (final id in order)
        if (byId[id] != null && !off.contains(id)) byId[id]!,
      for (final s in sources)
        if (!order.contains(s.id) && !off.contains(s.id)) s,
    ];
  }

  MoveChoices get choices =>
      MoveChoices(
    progress: progress,
    shelves: shelves,
    notes: notes,
    cover: cover,
    tracking: tracking,
    deleteOld: deleteOld,
  );
}

/// Move Options (Figma 1.45b). [sources]: every source but the one moving away from.
class MoveOptionsPage extends StatefulWidget {
  const MoveOptionsPage({super.key, required this.sources});

  final List<SourceInfo> sources;

  @override
  State<MoveOptionsPage> createState() => _MoveOptionsPageState();
}

class _MoveOptionsPageState extends State<MoveOptionsPage> {
  final _o = MoveOptions.load();
  late final _on = _o.searched(widget.sources);

  void _set(VoidCallback change) {
    setState(change);
    _o.order = [for (final s in _on) s.id];
    _o.save();
  }

  Widget _tile(SourceInfo s) => Container(
    width: 34,
    height: 34,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: Paper.accent, borderRadius: BorderRadius.circular(9)),
    child: Text(
      s.name.characters.firstOrNull?.toUpperCase() ?? '?',
      style: Txt.headline.copyWith(color: Paper.onInverse),
    ),
  );

  Widget _choice(bool on, String label, String detail, VoidCallback onTap) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: on ? Paper.accent : null,
              border: on ? null : Border.all(color: Paper.fg2.withValues(alpha: 0.5), width: 1.5),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Txt.body),
                Text(detail, style: Txt.footnote),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final o = _o;
    final rest = [
      for (final s in widget.sources)
        if (!_on.contains(s)) s,
    ];
    return TitlePage(
      key: const Key('move-options-page'),
      children: [
        pageTitle(l10n.moveOptions),
        pageLabel(l10n.searchTheseSourcesInOrder),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
          child: ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: _on.length,
            proxyDecorator: (child, _, _) => Material(color: Paper.panel, elevation: 4, child: child),
            onReorderStart: (_) => holdTap(), // the row lifts
            onReorderEnd: (_) => Haptic.tick(), // and lands
            onReorderItem: (from, to) => _set(() => _on.insert(to, _on.removeAt(from))),
            itemBuilder: (context, i) {
              final s = _on[i];
              return Column(
                key: ValueKey(s.id),
                children: [
                  if (i > 0) Container(height: 1, margin: const EdgeInsets.only(left: 62), color: Paper.sep),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    // Tap takes it out of the search; one source always stays.
                    onTap: _on.length == 1
                        ? null
                        : () => _set(() {
                            _on.removeAt(i);
                            o.off.add(s.id);
                          }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          _tile(s),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(s.name, style: Txt.body),
                                Text(langName(s.lang), style: Txt.footnote),
                              ],
                            ),
                          ),
                          ReorderableDragStartListener(
                            index: i,
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: BtIcon('list', color: Paper.fg2),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        pageNote(l10n.dragToReorderBooktaleTriesThe),
        if (rest.isNotEmpty) ...[
          pageLabel(l10n.notSearched),
          Panel(
            indent: 14,
            children: [
              for (final s in rest)
                GestureDetector(
                  key: Key('move-options-add-${s.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _set(() {
                    o.off.remove(s.id);
                    _on.add(s);
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.name, style: Txt.body),
                              Text(l10n.notSearchedTapToAdd, style: Txt.footnote),
                            ],
                          ),
                        ),
                        BtIcon('chev-right', size: 15, color: Paper.fg2),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
        pageLabel(l10n.choosingAMatch),
        Panel(
          indent: 48,
          children: [
            _choice(
              !o.choose,
              l10n.pickTheBestMatchForMe,
              l10n.takesTheSourceFurthestAheadIn,
              () => _set(() => o.choose = false),
            ),
            _choice(
              o.choose,
              l10n.letMeChooseEachOne,
              l10n.showsEveryResultSoYouDecide,
              () => _set(() => o.choose = true),
            ),
          ],
        ),
        pageLabel(l10n.bringAlong),
        Panel(
          indent: 16,
          children: [
            SwitchRow(label: l10n.readingProgress, on: o.progress, onTap: () => _set(() => o.progress = !o.progress)),
            SwitchRow(label: l10n.shelves, on: o.shelves, onTap: () => _set(() => o.shelves = !o.shelves)),
            SwitchRow(label: l10n.notesAndHighlights, on: o.notes, onTap: () => _set(() => o.notes = !o.notes)),
            SwitchRow(label: l10n.customCover, on: o.cover, onTap: () => _set(() => o.cover = !o.cover)),
            SwitchRow(label: l10n.tracking, on: o.tracking, onTap: () => _set(() => o.tracking = !o.tracking)),
          ],
        ),
        pageLabel(l10n.afterMoving),
        Panel(
          indent: 16,
          children: [
            SwitchRow(
              key: const Key('move-options-delete-old'),
              label: l10n.deleteOldDownloads,
              detail: l10n.chaptersDownloadAgainWhenYouRead,
              on: o.deleteOld,
              onTap: () => _set(() => o.deleteOld = !o.deleteOld),
            ),
          ],
        ),
        pageLabel(l10n.fineTuneSearch),
        Panel(
          indent: 16,
          children: [
            OptionRow(
              key: const Key('move-options-words'),
              label: l10n.extraSearchWords,
              onTap: () async {
                final v = await showShelfNameDialog(
                  context,
                  title: l10n.extraSearchWords2,
                  message: l10n.addedToEachTitleWhenSearching,
                  action: l10n.save,
                  initial: o.words,
                  hint: l10n.words,
                  save: (_) async {},
                );
                if (v != null) _set(() => o.words = v.trim());
              },
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(
                      o.words.isEmpty ? l10n.optional : o.words,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Txt.body.copyWith(color: Paper.fg2),
                    ),
                  ),
                  const SizedBox(width: 6),
                  BtIcon('chev-right', size: 15, color: Paper.fg2),
                ],
              ),
            ),
            SwitchRow(
              label: l10n.onlyMatchesWithNewerChapters,
              on: o.newer,
              onTap: () => _set(() => o.newer = !o.newer),
            ),
            SwitchRow(
              label: l10n.hideNovelsWithNoMatch,
              on: o.hideMissing,
              onTap: () => _set(() => o.hideMissing = !o.hideMissing),
            ),
          ],
        ),
      ],
    );
  }
}
