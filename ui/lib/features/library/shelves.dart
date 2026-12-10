import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/paper.dart';

/// Ask for a shelf name; [save] runs the Rust call and its error (duplicate, empty) is shown
/// under the field. Returns the saved name, or null on Cancel.
Future<String?> showShelfNameDialog(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  required Future<void> Function(String name) save,
}) {
  final field = TextEditingController(text: initial);
  String? error;
  return showDialog<String>(
    context: context,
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

        return AlertDialog(
          title: Text(title),
          content: TextField(
            key: const Key('shelf-name'),
            controller: field,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: 'Shelf name', errorText: error),
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
            TextButton(key: const Key('shelf-name-save'), onPressed: submit, child: Text(action)),
          ],
        );
      },
    ),
  );
}

Future<String?> showNewShelfDialog(BuildContext context, {void Function(int id)? created}) => showShelfNameDialog(
  context,
  title: 'New Shelf',
  action: 'Create',
  save: (name) async {
    final id = await createShelf(name: name);
    created?.call(id);
  },
);

/// Move to Shelf: tick the shelves this book belongs on. Returns true if saved.
Future<bool> showMoveToShelfSheet(BuildContext context, BookItem book) async {
  var shelves = await libraryShelves();
  final ticked = (await bookShelfIds(bookId: book.id)).map((id) => id.toInt()).toSet();
  if (!context.mounted) return false;
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Paper.panel,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
                const Expanded(
                  child: Text(
                    'Move to Shelf',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  key: const Key('move-to-shelf-done'),
                  onPressed: () async {
                    await setBookShelves(bookId: book.id, shelfIds: Int64List.fromList(ticked.toList()));
                    if (context.mounted) Navigator.of(context).pop(true);
                  },
                  child: const Text('Done'),
                ),
              ],
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final s in shelves)
                    CheckboxListTile(
                      title: Text(s.name),
                      value: ticked.contains(s.id),
                      onChanged: (v) => setState(() => v! ? ticked.add(s.id) : ticked.remove(s.id)),
                    ),
                  ListTile(
                    leading: const Icon(Icons.add),
                    title: const Text('New Shelf'),
                    onTap: () async {
                      await showNewShelfDialog(context, created: ticked.add);
                      final fresh = await libraryShelves();
                      setState(() => shelves = fresh);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  return saved ?? false;
}

/// Edit Shelves: rename (tap), reorder (drag), delete. "All" is not a shelf and isn't listed.
class EditShelvesPage extends StatefulWidget {
  const EditShelvesPage({super.key});

  @override
  State<EditShelvesPage> createState() => _EditShelvesPageState();
}

class _EditShelvesPageState extends State<EditShelvesPage> {
  List<ShelfItem> _shelves = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final shelves = await libraryShelves();
    if (mounted) setState(() => _shelves = shelves);
  }

  Future<void> _delete(ShelfItem s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete “${s.name}”?'),
        content: const Text('The books on this shelf stay in your library.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await deleteShelf(id: s.id);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit Shelves'),
        backgroundColor: Paper.bg,
        actions: [
          IconButton(
            tooltip: 'New Shelf',
            onPressed: () async {
              await showNewShelfDialog(context);
              await _load();
            },
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: _shelves.isEmpty
          ? const Center(
              child: Text('No shelves yet. Tap + to make one.', style: TextStyle(color: Paper.fg2)),
            )
          : ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: _shelves.length,
              onReorderItem: (from, to) {
                setState(() => _shelves.insert(to, _shelves.removeAt(from)));
                reorderShelves(ids: Int64List.fromList([for (final s in _shelves) s.id]));
              },
              itemBuilder: (context, i) {
                final s = _shelves[i];
                return ListTile(
                  key: ValueKey(s.id),
                  title: Text(s.name),
                  subtitle: Text(s.bookCount == 1 ? '1 book' : '${s.bookCount} books'),
                  onTap: () async {
                    await showShelfNameDialog(
                      context,
                      title: 'Rename Shelf',
                      action: 'Save',
                      initial: s.name,
                      save: (name) => renameShelf(id: s.id, name: name),
                    );
                    await _load();
                  },
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Delete Shelf',
                        onPressed: () => _delete(s),
                        icon: const Icon(Icons.delete_outline),
                      ),
                      ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
