import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/downloads.dart';
import '../../src/rust/api/found.dart';
import '../../src/rust/api/library.dart';
import '../../src/rust/api/tts.dart' show ttsLocalSize;
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../ai/ai.dart' show AiPage;
import '../library/found_books_page.dart' show goOverFolder;
import '../listen/local_voice_page.dart' show localModels;
import 'booktale_folder.dart';
import 'downloads_page.dart' show sizeOf;
import 'settings_extras.dart' show showEraseAll;
import 'settings_pages.dart';

typedef StorageUse = ({int books, int ai, int downloads, int saved});

/// What Booktale keeps on this device, in bytes: the person's own books, downloaded voices, downloaded chapters, pages saved while browsing.
Future<StorageUse> storageUse() async {
  final books = await deviceBooks();
  return (
    books: (await ownBytes()).toInt(),
    ai: localModels.fold(0, (n, m) => n + ttsLocalSize(model: m.id).toInt()),
    downloads: books.fold(0, (n, b) => n + b.bytes.toInt()),
    saved: (await cachedBytes()).toInt(),
  );
}

extension StorageTotal on StorageUse {
  int get total => books + ai + downloads + saved;
}

/// A size that opens nothing.
TextStyle get _plain =>
    Txt.button.copyWith(color: Paper.fg2, fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]);

/// Settings › Storage: what takes the space, where Booktale saves, Erase All Data.
class StoragePage extends StatefulWidget {
  const StoragePage({super.key});

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  StorageUse? _use;
  bool _onCard = false;

  /// The Booktale folder ("Documents/Booktale"); null: inside the app.
  String? _folder;
  var _folderLost = false;

  /// Where the folder sits ("Documents"): the row already says Booktale Folder, and the full path doesn't fit.
  String get _folderPlace {
    final f = _folder;
    if (f == null) return 'Inside the App';
    if (_folderLost) return 'Choose It Again';
    final place = f.replaceFirst(RegExp(r'/?Booktale$'), '');
    return place.isEmpty ? 'Device storage' : place.split('/').last;
  }

  Future<void> _folderMenu(Rect anchor) async {
    final pick = await showPopover<bool>(
      context,
      anchor: anchor,
      width: 250,
      items: (context) => [
        MenuRow(
          key: const Key('folder-choose'),
          label: _folder == null || _folderLost ? 'Choose Folder' : 'Choose Another Folder',
          onTap: () => Navigator.of(context).pop(true),
        ),
        if (_folder != null)
          MenuRow(
            key: const Key('folder-inside'),
            label: 'Keep Inside the App',
            detail: 'Files are removed with the app',
            onTap: () => Navigator.of(context).pop(false),
          ),
      ],
    );
    if (pick == null || !mounted) return;
    final first = _folder == null, watched = foundOn();
    final moved = pick ? await chooseBooktaleFolder(context, say: !first && !watched) : await keepInsideApp(context);
    if (!moved) return;
    await _load();
    // A new folder's books are gone over before any is added.
    if (pick && mounted && (first || watched)) await _goOver();
  }

  /// Phone storage or the SD card; downloaded chapters move with the choice.
  Future<void> _saveToMenu(Rect anchor) async {
    final card = await const MethodChannel('booktale/screen').invokeMethod<String>('sdCard').catchError((_) => null);
    if (!mounted) return;
    final pick = await showPopover<bool>(
      context,
      anchor: anchor,
      width: 230,
      items: (context) => [
        MenuRow(
          key: const Key('save-to-phone'),
          label: l10n.phoneStorage,
          trailing: _onCard ? null : BtIcon('tick', size: 18, color: Paper.accent),
          onTap: () => Navigator.of(context).pop(false),
        ),
        MenuRow(
          key: const Key('save-to-card'),
          label: l10n.sdCard,
          detail: card == null ? l10n.noSdCardInThisPhone : null,
          trailing: _onCard ? BtIcon('tick', size: 18, color: Paper.accent) : null,
          onTap: card == null ? null : () => Navigator.of(context).pop(true),
        ),
      ],
    );
    if (pick == null || pick == _onCard) return;
    if (!mounted) return;
    Toast.show(context, 'Moving downloads…', icon: 'download');
    try {
      await setContentDir(dir: pick ? card : null);
      if (!mounted) return;
      setState(() => _onCard = pick);
      Toast.show(context, pick ? 'Downloads are on the SD card' : 'Downloads are on the device', icon: 'check-circle');
    } catch (_) {
      if (mounted) Toast.show(context, l10n.couldntMoveDownloadsTheyreStillWhere);
    }
  }

  /// Look through the folder; only confirming it turns watching on.
  Future<void> _goOver() async {
    await goOverFolder(context);
    if (mounted) setState(() {});
  }

  /// At first, and on coming back to this tab: books and the folder can change in the others.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (TickerMode.valuesOf(context).enabled) _load();
  }

  Future<void> _load() async {
    final use = await storageUse();
    final card = await contentDir();
    final folder = await folderWhere();
    final lost = await folderLost();
    if (!mounted) return;
    setState(() {
      _use = use;
      _onCard = card != null;
      _folder = folder;
      _folderLost = lost;
    });
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    _load();
  }

  Future<void> _clear() async {
    final freed = (await clearCached()).toInt();
    final tmp = await getTemporaryDirectory();
    for (final f in tmp.listSync()) {
      try {
        f.deleteSync(recursive: true);
      } catch (_) {}
    }
    await _load();
    if (mounted) Toast.show(context, 'Cleared ${sizeOf(freed)}', icon: 'delete');
  }

  @override
  Widget build(BuildContext context) {
    final use = _use;
    return TitlePage(
      key: const Key('storage-page'),
      children: [
        pageTitle(l10n.storage),
        if (use != null) ...[
          card([
            _Used(use),
            _Part(
              key: const Key('storage-books'),
              label: 'Your Books',
              shade: _Used.shades[0],
              trailing: Text(sizeOf(use.books), style: _plain),
            ),
            _Part(
              key: const Key('storage-ai'),
              label: 'AI',
              shade: _Used.shades[1],
              trailing: rowValue(sizeOf(use.ai)),
              onTap: () => _open(const AiPage()),
            ),
            _Part(
              key: const Key('storage-downloads'),
              label: 'Downloads',
              shade: _Used.shades[2],
              trailing: rowValue(sizeOf(use.downloads)),
              onTap: () => _open(const DownloadSettingsPage()),
            ),
            _Part(
              key: const Key('storage-saved'),
              label: 'Saved Pages',
              shade: _Used.shades[3],
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(sizeOf(use.saved), style: _plain),
                  if (use.saved > 0)
                    Semantics(
                      button: true,
                      label: 'Clear Saved Pages',
                      excludeSemantics: true,
                      child: Pressable(
                        key: const Key('storage-clear'),
                        onTap: _clear,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
                          child: rowAction('Clear'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ]),
          pageNote('Clearing Saved Pages keeps your downloaded chapters.'),
          pageHead('Where Booktale Saves'),
          card([
            Builder(
              builder: (cx) => OptionRow(
                key: const Key('booktale-folder'),
                label: 'Booktale Folder',
                trailing: rowValue(_folderPlace, menu: true),
                onTap: () => _folderMenu(rectOf(cx)),
              ),
            ),
            if (_folder != null && !_folderLost)
              SwitchRow(
                key: const Key('folder-watch'),
                label: 'Add New Books From This Folder',
                on: foundOn(),
                onTap: () async {
                  if (!foundOn()) return _goOver();
                  await setFoundOn(watch: false);
                  if (mounted) setState(() {});
                },
              ),
            // With a Booktale folder, its place (device or SD card) is where downloads go.
            if (_folder == null)
              Builder(
                builder: (cx) => OptionRow(
                  key: const Key('downloads-save-to'),
                  label: 'Save Downloads To',
                  trailing: rowValue(_onCard ? l10n.sdCard : l10n.phoneStorage, menu: true),
                  onTap: () => _saveToMenu(rectOf(cx)),
                ),
              ),
          ]),
          // Deletes everything, so alone and last.
          deleteGap,
          card([
            OptionRow(
              key: const Key('settings-erase'),
              label: l10n.eraseAllData,
              color: Paper.danger,
              onTap: () => showEraseAll(context),
            ),
          ]),
        ],
      ],
    );
  }
}

/// The total, and a bar of its parts in the shades their rows carry.
class _Used extends StatelessWidget {
  const _Used(this.use);

  static const shades = [1.0, 0.68, 0.42, 0.22];
  final StorageUse use;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(sizeOf(use.total), key: const Key('storage-total'), style: Txt.largeTitle),
        Text('Used by Booktale', style: Txt.subhead.copyWith(color: Paper.fg2)),
        const SizedBox(height: 14),
        ExcludeSemantics(
          child: SizedBox(
            height: 12,
            child: use.total == 0
                ? _bit(1, Paper.accentTint)
                : LayoutBuilder(
                    builder: (context, box) {
                      final parts = [
                        for (final (i, b) in [use.books, use.ai, use.downloads, use.saved].indexed)
                          if (b > 0) (b, shades[i]),
                      ];
                      // The smallest part stays wide enough to see; the others share what is left.
                      final room = box.maxWidth - 3 * (parts.length - 1) - 8 * parts.length;
                      return Row(
                        spacing: 3,
                        children: [
                          for (final (b, shade) in parts)
                            _bit(8 + room * b / use.total, Paper.accent.withValues(alpha: shade)),
                        ],
                      );
                    },
                  ),
          ),
        ),
      ],
    ),
  );

  Widget _bit(double w, Color c) => Container(
    width: w == 1 ? null : w,
    height: 12,
    decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)),
  );
}

/// One part of the space: its shade in the bar, name and size.
class _Part extends StatelessWidget {
  const _Part({super.key, required this.label, required this.shade, required this.trailing, this.onTap});

  final String label;
  final double shade;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: onTap != null,
    child: Pressable(
      onTap: onTap,
      highlight: Paper.selected,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: Paper.accent.withValues(alpha: shade), shape: BoxShape.circle),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(label, style: Txt.body)),
              trailing,
            ],
          ),
        ),
      ),
    ),
  );
}
