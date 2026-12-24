import 'dart:io' show File;

import '../../l10n/l10n.dart';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show ChapterItem, appPref, setAppPref;
import 'extensions.dart' show langName, langNames;
import '../../src/rust/api/metadata.dart' show LocalBookDetails, localBookDetails, localMetaReset;
import '../../src/rust/api/sources.dart';
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show libraryChanged;
import '../library/metadata_fetch.dart' show MetadataSearchPage;
import '../library/shelves.dart' show showShelfNameDialog;
import '../more/settings_pages.dart' show SwitchRow;

/// Edit Novel (Figma 2.42): cover, title, author, tags, description. Changes stay in the library; updates from
/// the source never overwrite them. Pops true when something changed.
class EditNovelPage extends StatefulWidget {
  const EditNovelPage({
    super.key,
    required this.bookId,
    required this.title,
    this.author,
    this.synopsis,
    this.genres = const [],
    this.coverPath,
    this.coverUrl,
    this.sourceName,
  });

  final int bookId;
  final String title;
  final String? author;
  final String? synopsis;
  final List<String> genres;
  final String? coverPath;
  final String? coverUrl;

  /// null = a local imported book (no source).
  final String? sourceName;

  /// Local mode: loads the saved details, then opens the page. Library refreshes after it pops.
  static Future<void> openLocal(BuildContext context, int bookId) async {
    final LocalBookDetails d;
    try {
      d = await localBookDetails(bookId: bookId);
    } catch (_) {
      if (context.mounted) Toast.show(context, l10n.couldntOpenDetails, icon: 'alert');
      return;
    }
    if (!context.mounted) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => EditNovelPage(
          bookId: bookId,
          title: d.title,
          author: d.author,
          synopsis: d.synopsis,
          genres: d.tags,
          coverPath: d.coverPath,
        ),
      ),
    );
  }

  @override
  State<EditNovelPage> createState() => _EditNovelPageState();
}

class _EditNovelPageState extends State<EditNovelPage> {
  late var _title = widget.title;
  late String? _author = widget.author;
  late String? _synopsis = widget.synopsis;
  late var _tags = [...widget.genres];
  late String? _cover = widget.coverPath;
  var _changed = false;
  var _edited = false;
  var _hasOriginals = false;

  bool get _local => widget.sourceName == null;

  @override
  void initState() {
    super.initState();
    if (_local) {
      _reload(applyDetails: false);
      return;
    }
    novelEdited(bookId: widget.bookId).then((e) {
      if (mounted) setState(() => _edited = e);
    }, onError: (_) {});
  }

  Future<void> _reload({bool applyDetails = true}) async {
    final LocalBookDetails d;
    try {
      d = await localBookDetails(bookId: widget.bookId);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _hasOriginals = d.hasOriginals;
      if (!applyDetails) return;
      _title = d.title;
      _author = d.author;
      _synopsis = d.synopsis;
      _tags = [...d.tags];
      _cover = d.coverPath;
    });
  }

  Future<void> _fetch() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MetadataSearchPage(bookId: widget.bookId, title: _title, author: _author),
      ),
    );
    // Reload on any return: a failed apply can still have changed the book.
    await _reload();
    if (ok != true) return;
    libraryChanged.value++;
    _changed = true;
  }

  Future<void> _save() async {
    await editNovel(bookId: widget.bookId, title: _title, author: _author, synopsis: _synopsis, tags: _tags);
    libraryChanged.value++;
    setState(() => _changed = _edited = _hasOriginals = true);
  }

  Future<void> _text(String label, String value, Key key, void Function(String) set, {bool required = false}) =>
      showShelfNameDialog(
        context,
        title: label,
        message: required ? '' : l10n.leaveEmptyToShowNothing,
        action: l10n.save,
        initial: value,
        hint: label,
        save: (v) async {
          if (required && v.trim().isEmpty) throw 'Can’t be empty';
          set(v.trim());
          await _save();
        },
      );

  Future<void> _photo() async {
    final pick = await FilePicker.pickFiles(type: FileType.image);
    final path = pick.firstOrNull?.path;
    if (path == null) return;
    await novelSetCover(bookId: widget.bookId, path: path);
    libraryChanged.value++;
    setState(() {
      _cover = path;
      _changed = _edited = _hasOriginals = true;
    });
  }

  Future<void> _sourceCover() async {
    await novelUseSourceCover(bookId: widget.bookId).catchError((_) {});
    libraryChanged.value++;
    setState(() {
      _cover = null;
      _changed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget value(String? v) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 190),
      child: Text(
        v == null || v.isEmpty ? l10n.none : v,
        textAlign: TextAlign.right,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Txt.body.copyWith(color: Paper.fg2),
      ),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: TitlePage(
        key: const Key('edit-novel'),
        children: [
          pageTitle(_local ? l10n.editDetails : l10n.editNovel),
          Row(
            children: [
              SizedBox(
                width: 84,
                height: 120,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: _cover != null
                      ? Image.file(File(_cover!), fit: BoxFit.cover)
                      : widget.coverUrl != null
                      ? Image.network(widget.coverUrl!, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox())
                      : ColoredBox(color: Paper.selected),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.cover, style: Txt.headline),
                    if (!_local) Text('From ${widget.sourceName}', style: Txt.footnote),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Panel(
            indent: 16,
            children: [
              OptionRow(
                key: const Key('edit-photo'),
                label: l10n.chooseAPhoto,
                trailing: BtIcon('chev-right', size: 16, color: Paper.fg2),
                onTap: _photo,
              ),
              if (!_local)
                OptionRow(
                  key: const Key('edit-source-cover'),
                  label: l10n.useSourceCover,
                  trailing: BtIcon('refresh', size: 16, color: Paper.fg2),
                  onTap: _sourceCover,
                ),
            ],
          ),
          if (_local) ...[
            const SizedBox(height: 16),
            Panel(
              indent: 16,
              children: [
                OptionRow(
                  key: const Key('edit-fetch-metadata'),
                  label: l10n.fetchMetadata,
                  trailing: BtIcon('chev-right', size: 16, color: Paper.fg2),
                  onTap: _fetch,
                ),
              ],
            ),
          ],
          pageLabel(l10n.details),
          Panel(
            indent: 16,
            children: [
              OptionRow(
                key: const Key('edit-title'),
                label: l10n.title,
                trailing: value(_title),
                onTap: () => _text('Title', _title, const Key('edit-title'), (v) => _title = v, required: true),
              ),
              OptionRow(
                key: const Key('edit-author'),
                label: l10n.author,
                trailing: value(_author),
                onTap: () => _text('Author', _author ?? '', const Key('edit-author'), (v) => _author = v),
              ),
              OptionRow(
                key: const Key('edit-tags'),
                label: l10n.tags,
                trailing: value(_tags.isEmpty ? null : '${_tags.length} tag${_tags.length == 1 ? '' : 's'}'),
                onTap: () => _text(
                  l10n.tags,
                  _tags.join(', '),
                  const Key('edit-tags'),
                  (v) => _tags = [
                    for (final t in v.split(','))
                      if (t.trim().isNotEmpty) t.trim(),
                  ],
                ),
              ),
              OptionRow(
                key: const Key('edit-description'),
                label: l10n.description,
                trailing: value(!_local && _synopsis == widget.synopsis && !_edited ? l10n.fromSource : _synopsis),
                onTap: () => _text('Description', _synopsis ?? '', const Key('edit-description'), (v) => _synopsis = v),
              ),
            ],
          ),
          pageNote(_local ? l10n.localChangesNote : l10n.changesOnlyShowInYourLibrary),
          if (_local ? _hasOriginals : _edited) ...[
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _Danger(
                  key: const Key('edit-reset'),
                  label: _local ? l10n.resetToFileInfo : l10n.resetToSourceInfo,
                  onTap: () async {
                    if (_local) {
                      await localMetaReset(bookId: widget.bookId).catchError((_) {});
                    } else {
                      await novelResetInfo(bookId: widget.bookId).catchError((_) {});
                    }
                    libraryChanged.value++;
                    if (context.mounted) Navigator.of(context).pop(true);
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Novel Settings (Figma 2.51): this novel's choices; the rest follow Settings.
class NovelSettingsPage extends StatefulWidget {
  const NovelSettingsPage({
    super.key,
    required this.bookId,
    required this.title,
    required this.sourceName,
    this.onSource,
  });

  final int bookId;
  final String title, sourceName;

  /// The Source row: Source Menu / Move to New Source.
  final VoidCallback? onSource;

  @override
  State<NovelSettingsPage> createState() => _NovelSettingsPageState();
}

class _NovelSettingsPageState extends State<NovelSettingsPage> {
  NovelSettings? _s;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Read-aloud and Translate language; null = the source's.
  String? _lang;

  Future<void> _langMenu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 220,
      items: (context) => [
        for (final (code, label) in [
          ('', 'From Source'),
          for (final e in langNames.entries)
            if (e.key != 'multi') (e.key, e.value),
        ])
          MenuRow(
            key: Key('ns-lang-$code'),
            label: label,
            trailing: code == (_lang ?? '') ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(code),
          ),
      ],
    );
    if (v == null) return;
    await setAppPref(key: 'lang.${widget.bookId}', value: v);
    setState(() => _lang = v.isEmpty ? null : v);
  }

  Future<void> _load() async {
    _lang = appPref(key: 'lang.${widget.bookId}');
    if (_lang?.isEmpty ?? false) _lang = null;
    final s = await novelSettings(bookId: widget.bookId);
    if (mounted) setState(() => _s = s);
  }

  Future<void> _set(NovelSettings s) async {
    setState(() => _s = s);
    await setNovelSettings(bookId: widget.bookId, settings: s);
  }

  NovelSettings _copy({bool? check, bool? notify, bool? auto, bool? delete, bool? numbers, bool? newest, bool? own}) {
    final s = _s!;
    return NovelSettings(
      checkUpdates: check ?? s.checkUpdates,
      notify: notify ?? s.notify,
      autoDownload: auto ?? s.autoDownload,
      deleteRead: delete ?? s.deleteRead,
      numbersOnly: numbers ?? s.numbersOnly,
      newestFirst: newest ?? s.newestFirst,
      ownReader: own ?? s.ownReader,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    Widget radio(String label, bool on, VoidCallback tap, {String? detail, Key? key}) => GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: tap,
      child: SizedBox(
        height: detail == null ? 52 : 66,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: on ? Paper.accent : Paper.fg2, width: on ? 6 : 1.5),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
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
    );
    return TitlePage(
      key: const Key('novel-settings'),
      children: [
        pageTitle(l10n.novelSettings),
        if (s != null) ...[
          pageLabel(l10n.newChapters),
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('ns-check'),
                label: l10n.checkForNewChapters,
                on: s.checkUpdates,
                onTap: () => _set(_copy(check: !s.checkUpdates)),
              ),
              if (s.checkUpdates) ...[
                SwitchRow(
                  key: const Key('ns-notify'),
                  label: l10n.notifyMe,
                  on: s.notify,
                  onTap: () => _set(_copy(notify: !s.notify)),
                ),
                SwitchRow(
                  key: const Key('ns-auto'),
                  label: l10n.downloadThemAutomatically,
                  on: s.autoDownload,
                  onTap: () => _set(_copy(auto: !s.autoDownload)),
                ),
              ],
            ],
          ),
          pageLabel(l10n.reader),
          Panel(
            indent: 48,
            children: [
              radio(
                l10n.sameAsMyOtherNovels,
                !s.ownReader,
                () => _set(_copy(own: false)),
                detail: l10n.fontThemeAndSpacingFromSettings,
                key: const Key('ns-reader-same'),
              ),
              radio(
                l10n.justForThisNovel,
                s.ownReader,
                () => _set(_copy(own: true)),
                detail: l10n.changesInTheReaderStayWith,
                key: const Key('ns-reader-own'),
              ),
            ],
          ),
          pageLabel(l10n.chapterList),
          Panel(
            indent: 48,
            children: [
              radio(
                l10n.showChapterTitles,
                !s.numbersOnly,
                () => _set(_copy(numbers: false)),
                key: const Key('ns-titles'),
              ),
              radio(
                l10n.showChapterNumbersOnly,
                s.numbersOnly,
                () => _set(_copy(numbers: true)),
                key: const Key('ns-numbers'),
              ),
              radio('Newest first', s.newestFirst, () => _set(_copy(newest: true)), key: const Key('ns-newest')),
              radio('Oldest first', !s.newestFirst, () => _set(_copy(newest: false)), key: const Key('ns-oldest')),
              OptionRow(
                key: const Key('ns-sort-all'),
                label: l10n.useThisSortForAllNovels,
                trailing: Text(s.newestFirst ? l10n.newestFirst2 : l10n.oldestFirst2, style: Txt.footnote),
                onTap: () async {
                  await setNovelsNewestFirst(on_: s.newestFirst);
                  if (context.mounted) Toast.show(context, 'Sort saved for all novels', icon: 'sort');
                },
              ),
            ],
          ),
          pageLabel(l10n.afterReading),
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('ns-delete'),
                label: l10n.deleteDownloadedChapters,
                on: s.deleteRead,
                onTap: () => _set(_copy(delete: !s.deleteRead)),
              ),
            ],
          ),
          pageLabel(l10n.linked),
          Panel(
            indent: 16,
            children: [
              OptionRow(
                key: const Key('ns-source'),
                label: l10n.source,
                trailing: Text(widget.sourceName, style: Txt.body.copyWith(color: Paper.fg2)),
                onTap: widget.onSource,
              ),
              Builder(
                builder: (cx) => OptionRow(
                  key: const Key('ns-language'),
                  label: 'Language',
                  trailing: Text(
                    _lang == null ? 'From Source' : langName(_lang!),
                    style: Txt.body.copyWith(color: Paper.fg2),
                  ),
                  onTap: () => _langMenu(rectOf(cx)),
                ),
              ),
            ],
          ),
          pageNote('Only for ${widget.title}. Defaults are in Settings.'),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _Danger(
                key: const Key('ns-reset'),
                label: l10n.resetToDefaults,
                onTap: () async {
                  await resetNovelSettings(bookId: widget.bookId);
                  await setAppPref(key: 'lang.${widget.bookId}', value: '');
                  _lang = null;
                  await _load();
                },
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Go to Chapter (Figma 2.43, 2.43b): by number or by name. Returns the chapter index to open, and whether to
/// open it (Open Chapter) or only show it in the list.
Future<(int, bool)?> showGoToChapter(
  BuildContext context, {
  required List<ChapterItem> chapters,
  required int current,
}) {
  final field = TextEditingController();
  var byName = false;
  final firstUnread = chapters.indexWhere((c) => !c.isRead);
  int? pick() {
    final n = int.tryParse(field.text.trim());
    return n != null && n >= 1 && n <= chapters.length ? n - 1 : null;
  }

  return showBtSheet<(int, bool)>(
    context,
    title: l10n.goToChapter,
    builder: (context, setState) {
      Widget chip(String label, int index) => GestureDetector(
        onTap: () => Navigator.of(context).pop((index, true)),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(18)),
          child: Center(child: Text(label, style: Txt.subhead)),
        ),
      );
      final q = field.text.trim().toLowerCase();
      final named = byName && q.isNotEmpty
          ? [
              for (var i = 0; i < chapters.length; i++)
                if (chapters[i].title.toLowerCase().contains(q)) i,
            ].take(30).toList()
          : const <int>[];
      // Scrolls when the keyboard leaves too little room.
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Segments(
              labels: [l10n.number, l10n.name],
              index: byName ? 1 : 0,
              onChanged: (i) => setState(() {
                byName = i == 1;
                field.clear();
              }),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('goto-field'),
              controller: field,
              autofocus: true,
              keyboardType: byName ? TextInputType.text : TextInputType.number,
              textAlign: byName ? TextAlign.start : TextAlign.center,
              style: byName ? Txt.body : Txt.largeTitle,
              cursorColor: Paper.accent,
              decoration: InputDecoration(
                hintText: byName ? l10n.chapterName : '${current + 1}',
                hintStyle: (byName ? Txt.body : Txt.largeTitle).copyWith(color: Paper.fg2),
                filled: true,
                fillColor: Paper.panel,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (pick() case final i? when !byName) Navigator.of(context).pop((i, true));
              },
            ),
            const SizedBox(height: 10),
            if (byName)
              for (final i in named)
                MenuRow(
                  key: Key('goto-name-$i'),
                  label: chapters[i].title,
                  onTap: () => Navigator.of(context).pop((i, true)),
                )
            else ...[
              Text('Type a number from 1 to ${chapters.length}.', style: Txt.footnote),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  chip('Continue · ${current + 1}', current),
                  if (firstUnread >= 0) chip('First unread · ${firstUnread + 1}', firstUnread),
                  chip('Latest · ${chapters.length}', chapters.length - 1),
                  chip(l10n.first1, 0),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SoftButton(
                      key: const Key('goto-show'),
                      label: l10n.showInList,
                      onTap: pick() == null ? null : () => Navigator.of(context).pop((pick()!, false)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: PillButton(
                      key: const Key('goto-open'),
                      label: l10n.openChapter,
                      padding: 12,
                      onTap: pick() == null ? null : () => Navigator.of(context).pop((pick()!, true)),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// Red text action at the foot of a page (Reset to Source Info, Reset to Defaults).
class _Danger extends StatelessWidget {
  const _Danger({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Text(label, style: Txt.button.copyWith(color: Paper.danger)),
  );
}
