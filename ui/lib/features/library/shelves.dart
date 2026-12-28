import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import 'hidden_shelf.dart';
import 'library_page.dart' show BookCover;

String _novels(int n) => n == 1 ? '1 novel' : '$n novels';

/// Shelf name alert (Figma 1.31 / 1.33). [save] runs the Rust call; its error (duplicate,
/// empty) shows under the field. Returns the saved name, or null on Cancel.
Future<String?> showShelfNameDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  String initial = '',
  String hint = 'Shelf name',
  required Future<void> Function(String name) save,
}) {
  final field = TextEditingController(text: initial);
  String? error;
  return showDialog<String>(
    context: context,
    animationStyle: einkStyle,
    barrierColor: Paper.dim,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        Future<void> submit() async {
          try {
            await save(field.text);
            if (context.mounted) Navigator.of(context).pop(field.text);
          } catch (e) {
            setState(() => error = '$e');
          }
        }

        return BtAlert(
          title: title,
          message: message,
          field: AlertField(
            fieldKey: const Key('shelf-name'),
            controller: field,
            hint: hint,
            error: error,
            onSubmitted: (_) => submit(),
          ),
          action: action,
          actionKey: const Key('shelf-name-save'),
          onAction: submit,
        );
      },
    ),
  );
}

Future<String?> showNewShelfDialog(BuildContext context, {void Function(int id)? created}) => showShelfNameDialog(
  context,
  title: 'New Shelf',
  message: 'Enter a name for this shelf.',
  action: 'Create',
  save: (name) async {
    final id = await createShelf(name: name);
    created?.call(id);
  },
);

/// Move to Shelf (Figma 1.24): tick the shelves this novel belongs on; Hidden is one more tick.
/// Returns true if saved.
/// Several books (select mode, Figma 1.26): ticks start on the shelves they all share, and Done puts
/// every book on exactly the ticked shelves.
Future<bool> showMoveToShelfSheet(BuildContext context, List<BookItem> books) async {
  final book = books.first;
  var shelves = await libraryShelves();
  Set<int>? shared;
  for (final b in books) {
    final ids = (await bookShelfIds(bookId: b.id)).map((id) => id.toInt()).toSet();
    shared = shared == null ? ids : shared.intersection(ids);
  }
  final ticked = shared!;
  final ids = Int64List.fromList([for (final b in books) b.id]);
  var hide = false;
  if (!context.mounted) return false;
  Widget tick(bool on) => on ? BtIcon('tick', size: 18, color: Paper.accent) : const SizedBox(width: 18);
  final saved = await showBtSheet<bool>(
    context,
    title: 'Move to Shelf',
    confirmKey: const Key('move-to-shelf-done'),
    onConfirm: (context) async {
      for (final b in books) {
        await setBookShelves(bookId: b.id, shelfIds: Int64List.fromList(ticked.toList()));
      }
      if (hide) await setHidden(bookIds: ids, hidden: true);
      if (context.mounted) Navigator.of(context).pop(true);
    },
    builder: (context, setState) => ListView(
      shrinkWrap: true,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                height: 42,
                child: BookCover(title: book.title, path: book.coverPath, url: book.coverUrl, radius: 3),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  books.length == 1 ? book.title : '${books.length} novels',
                  style: Txt.novelTitleS,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        if (shelves.isNotEmpty)
          Group(
            children: [
              for (final s in shelves)
                MenuRow(
                  label: s.name,
                  trailing: tick(ticked.contains(s.id)),
                  onTap: () => setState(() => ticked.contains(s.id) ? ticked.remove(s.id) : ticked.add(s.id)),
                ),
            ],
          ),
        if (hiddenShelfOn()) ...[
          const SizedBox(height: 14),
          Group(
            children: [
              MenuRow(
                label: 'Hidden',
                leading: BtIcon('eye-off', size: 18, color: Paper.accent),
                trailing: tick(hide),
                onTap: () => setState(() => hide = !hide),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        Group(
          children: [
            MenuRow(
              label: 'New Shelf…',
              color: Paper.accent,
              leading: BtIcon('add', size: 18, color: Paper.accent),
              onTap: () async {
                await showNewShelfDialog(context, created: ticked.add);
                final fresh = await libraryShelves();
                setState(() => shelves = fresh);
              },
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text('A novel can be on more than one shelf.', style: Txt.caption),
      ],
    ),
  );
  return saved ?? false;
}

/// Shelves (Figma 1.32): make one, tap to rename, drag to reorder, bin to delete, Hidden row opens the
/// Hidden Shelf. Returns true when the Hidden row was chosen.
Future<bool> showEditShelvesSheet(BuildContext context) async {
  var shelves = await libraryShelves();
  var hiddenTotal = (await hiddenCount()).toInt();
  final all = (await libraryBooks(hidden: false, shelfId: null)).length;
  if (!context.mounted) return false;

  final result = await showBtSheet<bool>(
    context,
    title: 'Shelves',
    onConfirm: (context) async => Navigator.of(context).pop(false),
    builder: (context, setState) {
      Future<void> reload() async {
        final fresh = await libraryShelves();
        final hidden = (await hiddenCount()).toInt();
        setState(() {
          shelves = fresh;
          hiddenTotal = hidden;
        });
      }

      Future<void> delete(ShelfItem s) async {
        final ok = await showDialog<bool>(
          context: context,
          animationStyle: einkStyle,
          barrierColor: Paper.dim,
          builder: (context) => BtAlert(
            title: 'Delete “${s.name}”?',
            message: 'The novels on this shelf stay in your library.',
            action: 'Delete',
            destructive: true,
            onAction: () => Navigator.of(context).pop(true),
          ),
        );
        if (ok == true) {
          await deleteShelf(id: s.id);
          await reload();
        }
      }

      Widget row(ShelfItem s, int i) => MenuRow(
        label: s.name,
        detail: _novels(s.bookCount),
        leading: Semantics(
          button: true,
          label: 'Delete ${s.name}',
          child: GestureDetector(
            onTap: () => delete(s),
            child: BtIcon('delete', color: Paper.danger),
          ),
        ),
        trailing: ReorderableDragStartListener(
          index: i,
          child: Padding(
            padding: EdgeInsets.all(4),
            child: BtIcon('list', color: Paper.fg2),
          ),
        ),
        onTap: () async {
          await showShelfNameDialog(
            context,
            title: 'Rename Shelf',
            message: 'Enter a new name for this shelf.',
            action: 'Save',
            initial: s.name,
            save: (name) => renameShelf(id: s.id, name: name),
          );
          await reload();
        },
      );

      return ListView(
        shrinkWrap: true,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(18)),
            child: Column(
              children: [
                MenuRow(label: 'All', detail: '${_novels(all)} · Always first', leading: const SizedBox(width: 20)),
                ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: shelves.length,
                  proxyDecorator: (child, _, _) => Material(color: Paper.panel, elevation: 4, child: child),
                  onReorderStart: (_) => holdTap(), // the row lifts
                  onReorderEnd: (_) => Haptic.tick(), // and lands
                  onReorderItem: (from, to) {
                    setState(() => shelves.insert(to, shelves.removeAt(from)));
                    reorderShelves(ids: Int64List.fromList([for (final s in shelves) s.id]));
                  },
                  itemBuilder: (context, i) => Column(
                    key: ValueKey(shelves[i].id),
                    children: [
                      Container(height: 1, margin: const EdgeInsets.only(left: 14), color: Paper.sep),
                      row(shelves[i], i),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (hiddenShelfOn()) ...[
            const SizedBox(height: 14),
            Group(
              children: [
                MenuRow(
                  key: const Key('edit-shelves-hidden'),
                  label: 'Hidden · ${_novels(hiddenTotal)}',
                  leading: BtIcon('eye-off', size: 18, color: Paper.accent),
                  trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
                  onTap: () => Navigator.of(context).pop(true),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Group(
            children: [
              MenuRow(
                key: const Key('new-shelf'),
                label: 'New Shelf…',
                color: Paper.accent,
                leading: BtIcon('add', size: 18, color: Paper.accent),
                onTap: () async {
                  await showNewShelfDialog(context);
                  await reload();
                },
              ),
            ],
          ),
          if (shelves.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Tap to rename. Drag to reorder.', style: Txt.caption),
          ],
        ],
      );
    },
  );
  return result ?? false;
}
