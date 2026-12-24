import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// Library view options (Figma 1.14–1.18): option values and their menu labels.
const sortLabels = {
  'last_read': 'Last Read',
  'latest_chapter': 'Latest Chapter',
  'unread': 'Unread Chapters',
  'title': 'Title',
  'date_added': 'Date Added',
};
const showLabels = {
  'all': 'All Novels',
  'unread': 'Unread',
  'downloaded': 'Downloaded',
  'started': 'Started',
  'completed': 'Completed',
};
const badgeLabels = {'number': 'Number', 'dot': 'Dot', 'off': 'Off'};
const sizeLabels = {'small': 'Small', 'medium': 'Medium', 'large': 'Large'};

LibrarySettings copyView(
  LibrarySettings v, {
  String? layout,
  String? sort,
  bool? newestFirst,
  String? filter,
  String? badge,
  String? coverSize,
}) => LibrarySettings(
  layout: layout ?? v.layout,
  sort: sort ?? v.sort,
  newestFirst: newestFirst ?? v.newestFirst,
  filter: filter ?? v.filter,
  badge: badge ?? v.badge,
  coverSize: coverSize ?? v.coverSize,
);

/// The books the view shows: Show filter, then Sort By. Books with no date for the chosen sort go last.
List<BookItem> applyView(List<BookItem> books, LibrarySettings v) {
  final kept = books.where((b) {
    final started = b.currentChapterIndex != null;
    return switch (v.filter) {
      'unread' => b.unread > 0,
      'downloaded' => b.downloaded,
      'started' => started,
      'completed' => started && b.unread == 0,
      _ => true,
    };
  }).toList();
  final lower = v.sort == 'title' ? {for (final b in kept) b.id: b.title.toLowerCase()} : const <int, String>{};
  int cmp(BookItem a, BookItem b) => switch (v.sort) {
    'title' => lower[a.id]!.compareTo(lower[b.id]!),
    'latest_chapter' => a.latestChapterAt.compareTo(b.latestChapterAt),
    'unread' => a.unread.compareTo(b.unread),
    'date_added' => a.addedAt.compareTo(b.addedAt),
    _ => (a.lastReadAt ?? 0).compareTo(b.lastReadAt ?? 0),
  };
  // "Newest First" = descending; for Title it reads A–Z (ascending).
  final desc = v.sort == 'title' ? !v.newestFirst : v.newestFirst;
  kept.sort((a, b) {
    if (v.sort == 'last_read' && (a.lastReadAt == null) != (b.lastReadAt == null)) {
      return a.lastReadAt == null ? 1 : -1;
    }
    final c = desc ? cmp(b, a) : cmp(a, b);
    return c != 0 ? c : b.addedAt.compareTo(a.addedAt);
  });
  return kept;
}

/// ••• Library menu (Figma 1.14). Sort By, Show, Unread Badge and Cover Size open in place (1.15–1.18)
/// with a ‹ row back. Options apply at once through [onChanged]; Add and Edit Shelves pop their value.
class LibraryMenu extends StatefulWidget {
  const LibraryMenu({super.key, required this.view, required this.onChanged, required this.extra});

  final LibrarySettings view;
  final ValueChanged<LibrarySettings> onChanged;

  /// Rows after Edit Shelves (debug builds).
  final List<Widget> extra;

  @override
  State<LibraryMenu> createState() => _LibraryMenuState();
}

class _LibraryMenuState extends State<LibraryMenu> {
  late LibrarySettings _v = widget.view;
  String? _page; // sort, show, badge, size

  void _set(LibrarySettings v) {
    setState(() => _v = v);
    widget.onChanged(v);
  }

  Widget _choice(String label, bool on, VoidCallback onTap, {Key? key}) => MenuRow(
    key: key,
    label: label,
    leading: SizedBox(width: 18, child: on ? const BtIcon('tick', size: 18) : null),
    onTap: onTap,
  );

  Widget _sub(String label, String detail, String page) => MenuRow(
    key: Key('menu-$page'),
    label: label,
    detail: detail,
    trailing: BtIcon('chev-right', size: 15, color: Palette.of(context).fg2),
    onTap: () => setState(() => _page = page),
  );

  List<Widget> _options(Map<String, String> labels, String current, LibrarySettings Function(String) pick) => [
    for (final e in labels.entries)
      _choice(e.value, e.key == current, () => _set(pick(e.key)), key: Key('option-${e.key}')),
  ];

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final v = _v;
    final page = _page;
    final List<Widget> rows;
    if (page == null) {
      rows = [
        MenuRow(
          key: const Key('menu-add-book'),
          label: 'Add a Book File…',
          icon: 'add',
          onTap: () => Navigator.of(context).pop('add'),
        ),
        const MenuGap(),
        MenuRow(
          key: const Key('menu-select'),
          label: 'Select',
          icon: 'check-circle',
          onTap: () => Navigator.of(context).pop('select'),
        ),
        const MenuGap(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              for (final (id, label, icon) in [
                ('grid', 'Grid', 'grid'),
                ('compact', 'Compact', 'grid'),
                ('list', 'List', 'list'),
              ])
                Expanded(
                  child: _LayoutButton(
                    key: Key('layout-$id'),
                    label: label,
                    icon: icon,
                    on: v.layout == id,
                    onTap: () => _set(copyView(v, layout: id)),
                  ),
                ),
            ],
          ),
        ),
        const MenuGap(),
        _sub('Sort By', sortLabels[v.sort]!, 'sort'),
        _sub('Show', showLabels[v.filter]!, 'show'),
        const MenuGap(),
        _sub('Unread Badge', badgeLabels[v.badge]!, 'badge'),
        _sub('Cover Size', sizeLabels[v.coverSize]!, 'size'),
        const MenuGap(),
        MenuRow(
          key: const Key('menu-edit-shelves'),
          label: 'Edit Shelves',
          icon: 'folder',
          onTap: () => Navigator.of(context).pop('edit'),
        ),
        ...widget.extra,
      ];
    } else {
      final title = {'sort': 'Sort By', 'show': 'Show', 'badge': 'Unread Badge', 'size': 'Cover Size'}[page]!;
      rows = [
        MenuRow(
          key: const Key('menu-back'),
          label: title,
          leading: BtIcon('back', size: 18, color: p.accent),
          onTap: () => setState(() => _page = null),
        ),
        const MenuGap(),
        ...switch (page) {
          'sort' => [
            ..._options(sortLabels, v.sort, (k) => copyView(v, sort: k)),
            const MenuGap(),
            _choice(
              v.sort == 'title' ? 'A to Z' : 'Newest First',
              v.newestFirst,
              () => _set(copyView(v, newestFirst: true)),
            ),
            _choice(
              v.sort == 'title' ? 'Z to A' : 'Oldest First',
              !v.newestFirst,
              () => _set(copyView(v, newestFirst: false)),
            ),
          ],
          'show' => _options(showLabels, v.filter, (k) => copyView(v, filter: k)),
          'badge' => _options(badgeLabels, v.badge, (k) => copyView(v, badge: k)),
          _ => _options(sizeLabels, v.coverSize, (k) => copyView(v, coverSize: k)),
        },
      ];
    }
    return animatedSize(
      duration: Motion.quick,
      alignment: Alignment.topCenter,
      child: Column(key: ValueKey(page), mainAxisSize: MainAxisSize.min, children: rows),
    );
  }
}

/// Grid · Compact · List segment in the Library menu (Figma 1.14 "Layout").
class _LayoutButton extends StatelessWidget {
  const _LayoutButton({super.key, required this.label, required this.icon, required this.on, required this.onTap});

  final String label, icon;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final color = on ? p.accent : p.fg;
    return Semantics(
      button: true,
      selected: on,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(color: on ? p.fill : null, borderRadius: BorderRadius.circular(14)),
          child: Column(
            children: [
              BtIcon(icon, size: 22, color: color),
              const SizedBox(height: 4),
              Text(label, style: Txt.label.copyWith(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Unread badge on a cover (Figma "Cover" › Unread badge, 1.6 dot): count pill or a dot with a light ring.
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key, required this.count, required this.style});

  final int count;

  /// number or dot; anything else draws nothing.
  final String style;

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    if (style == 'dot') {
      return Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: Paper.accent,
          shape: BoxShape.circle,
          border: Border.all(color: Paper.onInverse, width: 2, strokeAlign: BorderSide.strokeAlignOutside),
        ),
      );
    }
    if (style != 'number') return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: Paper.accent,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [BoxShadow(color: Color(0x40000000), offset: Offset(0, 2), blurRadius: 6)],
      ),
      child: Text(
        '$count',
        style: Txt.caption.copyWith(
          color: Paper.onInverse,
          fontWeight: FontWeight.w700,
          fontVariations: const [FontVariation.weight(700)],
        ),
      ),
    );
  }
}
