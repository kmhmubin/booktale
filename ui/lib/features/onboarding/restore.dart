import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/backup.dart';
import '../../src/rust/api/found.dart' show missingCount;
import '../../src/rust/api/sources.dart';
import '../../src/rust/api/sync.dart';
import '../../theme/components.dart';
import '../../theme/golpo.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import '../library/folder_books.dart';
import '../library/library_page.dart' show pickBookFiles;
import '../more/backup_page.dart' show backupWhen;
import '../more/booktale_folder.dart';
import '../more/sync.dart';
import 'step_parts.dart';

/// Restore a Backup, from the first launch: the backup, then the files of books that came back without them.

void _go(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

void _swap(BuildContext context, Widget page) =>
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => page));

/// Test hook: the file the system picker would return.
@visibleForTesting
Future<String?> Function()? pickFileForTest;

Future<String?> _pickFile() async =>
    pickFileForTest != null ? pickFileForTest!() : (await FilePicker.pickFiles()).firstOrNull?.path;

class _Step extends StatelessWidget {
  const _Step({
    super.key,
    this.art,
    required this.title,
    this.text,
    this.body = const [],
    this.link,
    this.accentLink = false,
    this.onLink,
    this.action,
    this.onAction,
    this.back = true,
    this.centre = false,
  });

  final Widget? art;
  final String title;
  final String? text, link, action;

  /// The footer link in accent ("Start Fresh Instead"); grey otherwise ("Not Now", "Set Up Later").
  final bool accentLink;
  final List<Widget> body;
  final VoidCallback? onLink, onAction;
  final bool back;

  /// Waiting and result screens sit lower, like the Figma frames (0.5, 0.9, 0.13).
  final bool centre;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final p = Palette.of(context);
    return Scaffold(
      backgroundColor: Paper.bg,
      body: Stack(
        children: [
          // Tablet (Figma T0.1, T0.2): the same step in a centred column the width of the button.
          Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isTablet(context) ? 400 : double.infinity),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(16, pad.top + (centre ? 110 : 56), 16, 16),
                      children: [
                        if (art != null) Center(child: art),
                        const SizedBox(height: 22),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: Txt.largeTitle.copyWith(color: p.fg, fontSize: 30, height: 36 / 30),
                        ),
                        if (text != null) ...[
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              text!,
                              textAlign: TextAlign.center,
                              style: Txt.body.copyWith(color: p.fg2, fontSize: 15, height: 20 / 15),
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        ...body,
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, pad.bottom + 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (link != null)
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _TextLink(key: const Key('ob-link'), label: link!, onTap: onLink, quiet: !accentLink),
                            ),
                          ),
                        if (action != null)
                          PillButton(key: const Key('ob-next'), label: action!, height: 52, onTap: onAction),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (back)
            Positioned(
              top: pad.top + 6,
              left: 16,
              child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).maybePop()),
            ),
        ],
      ),
    );
  }
}

/// Footer link: accent beside a button ("Start Fresh Instead"), quiet grey alone ("Set Up Later").
class _TextLink extends StatelessWidget {
  const _TextLink({super.key, required this.label, required this.onTap, this.quiet = false});

  final String label;
  final VoidCallback? onTap;
  final bool quiet;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        child: Text(
          label,
          style: Txt.button.copyWith(
            color: quiet ? Palette.of(context).fg2 : Paper.accent,
            fontWeight: quiet ? FontWeight.w500 : FontWeight.w600,
          ),
        ),
      ),
    ),
  );
}

/// A choice card (0.2, 0.10, 0.14): tinted icon, title, one line, chevron.
class _Choice extends StatelessWidget {
  const _Choice({super.key, required this.icon, required this.title, required this.text, required this.onTap});

  final String icon, title, text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Panel(
      radius: 20,
      children: [IconRow(icon: icon, label: title, detail: text, onTap: onTap)],
    ),
  );
}

/// A step that is done, running or still to come (0.5, 0.13, 0.17).
class _Progress extends StatelessWidget {
  const _Progress({required this.label, required this.state});

  final String label;

  /// 1 done, 0 running, -1 waiting.
  final int state;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      height: 52,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: state < 0 ? null : Paper.panel,
        border: state < 0 ? Border.all(color: p.sep) : null,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: state > 0
                  ? Txt.headline.copyWith(color: p.fg)
                  : Txt.subhead.copyWith(color: state < 0 ? p.fg2 : p.fg),
            ),
          ),
          if (state > 0) BtIcon('tick', size: 18, color: Paper.accent),
          if (state == 0)
            LoadingCat.small(color: Paper.accent),
        ],
      ),
    );
  }
}

/// Welcome Back (0.9, 0.13b).
class _WelcomeBack extends StatelessWidget {
  const _WelcomeBack({required this.text, required this.next, required this.done});

  final String text;

  /// Another page first, or straight to the library.
  final Widget Function()? next;
  final VoidCallback done;

  @override
  Widget build(BuildContext context) => _Step(
    key: const Key('ob-welcome-back'),
    back: false,
    centre: true,
    art: Golpo('Celebrate', size: 150),
    title: 'Welcome Back',
    text: text,
    action: 'Continue',
    onAction: () => next == null ? done() : _swap(context, next!()),
  );
}

// ---------------------------------------------------------------- 0C Restore My Booktale Library.

class RestorePage extends StatefulWidget {
  const RestorePage({super.key, required this.done});

  final VoidCallback done;

  @override
  State<RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends State<RestorePage> {
  VoidCallback get done => widget.done;

  /// This build has a Dropbox app key (docs/sync.md).
  var dropbox = false;

  @override
  void initState() {
    super.initState();
    Sync.dropboxReady().then((v) {
      if (mounted) setState(() => dropbox = v);
    });
  }

  Future<void> _file(BuildContext context) async {
    final path = await _pickFile();
    if (path == null || !context.mounted) return;
    _go(context, _Restoring.file(path, done));
  }

  /// Google's account sheet (0.11) or Dropbox's sign-in page, then Choose a Backup (0.12).
  Future<void> _fromCloud(BuildContext context, String provider) async {
    try {
      final auth = await Sync.auth(provider, interactive: true);
      if (auth == null || !context.mounted) return;
      final all = await cloudBackups(auth: auth);
      if (!context.mounted) return;
      if (all.isEmpty) {
        Toast.show(context, 'No Booktale backups found in your ${Sync.name(provider)}', icon: 'alert');
        return;
      }
      _go(context, _ChooseBackup(auth: auth, backups: all, done: done, file: () => _file(context)));
    } catch (e) {
      if (context.mounted) Toast.show(context, Sync.problem(e), icon: 'alert');
    }
  }

  @override
  Widget build(BuildContext context) => _Step(
    key: const Key('ob-restore-page'),
    art: Golpo('Backed Up', size: 100),
    title: 'Restore Your Library',
    text: 'Where did you save your backup?',
    body: [
      _Choice(
        key: const Key('ob-drive'),
        icon: 'cloud-download',
        title: 'From Google Drive',
        text: 'If your old device backed up to Drive',
        onTap: () => _fromCloud(context, 'drive'),
      ),
      if (dropbox)
        _Choice(
          key: const Key('ob-dropbox'),
          icon: 'cloud-download',
          title: 'From Dropbox',
          text: 'If your old device synced with Dropbox',
          onTap: () => _fromCloud(context, 'dropbox'),
        ),
      _Choice(
        key: const Key('ob-file'),
        icon: 'folder',
        title: 'From a Backup File',
        text: 'A .booktale file you saved or shared',
        onTap: () => _file(context),
      ),
    ],
  );
}

/// Choose a Backup (0.12): each device's copy in Drive, newest first.
class _ChooseBackup extends StatefulWidget {
  const _ChooseBackup({required this.auth, required this.backups, required this.done, required this.file});

  final CloudAuth auth;
  final List<CloudBackup> backups;
  final VoidCallback done;
  final VoidCallback file;

  @override
  State<_ChooseBackup> createState() => _ChooseBackupState();
}

class _ChooseBackupState extends State<_ChooseBackup> {
  late var _auth = widget.auth;
  late var _backups = widget.backups;
  late var _picked = _backups.first;

  /// Not the right account? Change: sign in again and list that account's backups instead.
  Future<void> _change() async {
    try {
      final auth = await Sync.changeAccount(_auth.provider);
      if (auth == null || !mounted) return;
      final all = await cloudBackups(auth: auth);
      if (!mounted) return;
      if (all.isEmpty) {
        Toast.show(context, 'No Booktale backups found in your ${Sync.name(auth.provider)}', icon: 'alert');
        return;
      }
      setState(() {
        _auth = auth;
        _backups = all;
        _picked = all.first;
      });
    } catch (e) {
      if (mounted) Toast.show(context, Sync.problem(e), icon: 'alert');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    String count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
    return _Step(
      key: const Key('ob-choose-backup'),
      art: Golpo('Backed Up', size: 100),
      title: 'Choose a Backup',
      text: _auth.provider == 'dropbox'
          ? 'Found in your Dropbox.'
          : Sync.email == null
          ? 'Found in your Google Drive.'
          : 'Found in ${Sync.email}’s Google Drive.',
      body: [
        for (final b in _backups)
          GestureDetector(
            key: Key('ob-backup-${b.id}'),
            onTap: () => setState(() => _picked = b),
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
              child: Row(
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: b == _picked ? Paper.accent : null,
                      border: b == _picked ? null : Border.all(color: p.sep, width: 1.5),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${b.device} · ${backupWhen(context, b.at.toInt())}', style: Txt.headline.copyWith(color: p.fg)),
                        Text('${count(b.novels, 'novel')} · ${count(b.notes, 'note')}', style: Txt.footnote),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Center(
            child: GestureDetector(
              key: const Key('ob-change-account'),
              behavior: HitTestBehavior.opaque,
              onTap: _change,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text.rich(
                  TextSpan(
                    text: 'Not the right account? ',
                    children: [TextSpan(text: 'Change', style: TextStyle(color: Paper.accent))],
                  ),
                  style: Txt.footnote,
                ),
              ),
            ),
          ),
        ),
      ],
      link: 'Use a Backup File Instead',
      accentLink: true,
      onLink: widget.file,
      action: 'Restore',
      onAction: () async {
        final device = await Sync.device();
        if (!context.mounted) return;
        _go(
          context,
          _Restoring(
            name: '${_picked.device} · ${Sync.name(_auth.provider)}',
            restore: () async {
              final n = await FolderBooks.paused(() => cloudRestore(auth: _auth, id: _picked.id, device: device));
              // Restoring from a cloud keeps this phone in sync with it (the Keep Safe step is skipped after a
              // restore). A failed first sync leaves the restore as it is; Backup & Sync shows why.
              await Sync.now(provider: _auth.provider).catchError((_) => null);
              return n;
            },
            failed: Sync.problem,
            done: widget.done,
          ),
        );
      },
    );
  }
}

/// Restoring (0.13), then Welcome Back with the backup still on (0.13b).
class _Restoring extends StatefulWidget {
  const _Restoring({required this.name, required this.restore, required this.failed, required this.done});

  _Restoring.file(String path, VoidCallback done)
    : this(
        name: path.split(Platform.pathSeparator).last,
        restore: () => FolderBooks.paused(() => restoreBackup(path: path)),
        failed: (_) => 'That file isn’t a Booktale backup. Choose a .booktale file.',
        done: done,
      );

  /// What's being restored, under the title.
  final String name;

  /// Returns the novels restored.
  final Future<int> Function() restore;
  final String Function(Object error) failed;
  final VoidCallback done;

  @override
  State<_Restoring> createState() => _RestoringState();
}

class _RestoringState extends State<_Restoring> {
  var _step = 0;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    int novels;
    try {
      novels = await widget.restore();
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      Toast.show(context, widget.failed(e), icon: 'alert');
      return;
    }
    if (!mounted) return;
    setState(() => _step = 1);
    final auto = (await backupState()).auto;
    final sources = (await sourcesList()).length;
    if (!mounted) return;
    setState(() => _step = 2);
    final missing = await missingCount().catchError((_) => 0);
    if (!mounted) return;
    _swap(
      context,
      _WelcomeBack(
        text:
            '$novels book${novels == 1 ? '' : 's'}${sources == 0 ? '' : ', $sources source${sources == 1 ? '' : 's'}'} and all '
            'your reading progress are here.${auto ? ' Daily backup is still on.' : ''}',
        next: missing == 0 ? null : () => BringBooksBack(onDone: widget.done),
        done: widget.done,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _Step(
    key: const Key('ob-restoring'),
    back: false,
    centre: true,
    art: Golpo('Backed Up', size: 100),
    title: 'Restoring…',
    text: widget.name,
    body: [
      _Progress(label: 'Library and reading progress', state: _step > 0 ? 1 : 0),
      _Progress(label: 'Notes and highlights', state: _step > 0 ? 1 : -1),
      _Progress(label: 'Themes and settings', state: _step > 1 ? 1 : (_step > 0 ? 0 : -1)),
      const SizedBox(height: 16),
      Text(
        'Downloaded chapters come back as you open them.',
        textAlign: TextAlign.center,
        style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
      ),
    ],
  );
}

/// The books are in the library, and their places, but not their files: a backup doesn't carry them. After a restore in the
/// first launch, and from Backup & Sync. Finding them goes on behind the library.
class BringBooksBack extends StatefulWidget {
  const BringBooksBack({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<BringBooksBack> createState() => _BringBooksBackState();
}

class _BringBooksBackState extends State<BringBooksBack> {
  var _busy = false;

  Future<void> _folder() async {
    if (!await chooseBooktaleFolder(context, say: false) || !mounted) return;
    FolderBooks.bringBack().catchError((Object e) => logLine('Folder: $e'));
    widget.onDone();
  }

  Future<void> _files() async {
    final added = await pickBookFiles(context, onStart: () => setState(() => _busy = true));
    if (!mounted) return;
    setState(() => _busy = false);
    if (added) widget.onDone();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false, // the library behind has been replaced: there is nothing to go back to
    child: StepPage(
      key: const Key('ob-bring-back'),
      back: false,
      skip: 'Not Now',
      onSkip: widget.onDone,
      slivers: const [
        SliverToBoxAdapter(child: FolderArt()),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(24, 28, 24, 0),
          sliver: SliverToBoxAdapter(
            child: StepWords(
              'Bring your books back',
              text:
                  'Your shelf and your place in each book are here. The book files are not part of a backup, so choose '
                  'the folder they’re in.',
            ),
          ),
        ),
      ],
      foot: folderButtons(busy: _busy, onFolder: _folder, onFiles: _files),
    ),
  );
}
