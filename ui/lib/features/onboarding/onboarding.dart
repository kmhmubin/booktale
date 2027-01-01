import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../more/booktale_folder.dart' show chooseBooktaleFolder;
import '../../src/rust/api/backup.dart';
import '../../src/rust/api/extensions.dart';
import '../../src/rust/api/library.dart';
import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../browse/for_you.dart' show contentOn, mainGenres, setContent, setTaste, tastePicks, webGenres;
import '../more/backup_page.dart' show backupWhen;
import '../more/import_backup.dart';
import '../more/settings_extras.dart' show SvgPictureAppIcon;
import '../more/sync.dart';
import '../recent/update_settings.dart' show UpdateSettingsCopy;
import '../../src/rust/api/updates.dart' show updateSettings, setUpdateSettings;
import '../../src/rust/api/sync.dart';

// Onboarding (Figma 0.1–0.21): Welcome, then Bring From Another App, Restore My Booktale Library or Start Fresh,
// Keep It Safe on every path, and the New Chapters asks after the first novel is added.

const _screen = MethodChannel('booktale/screen');

/// First launch: nothing set up yet. Someone who already has novels never sees onboarding.
Future<bool> needsOnboarding() async {
  if (appPref(key: 'onboarded') == 'yes') return false;
  if ((await libraryBooks(hidden: false)).isNotEmpty) {
    await setAppPref(key: 'onboarded', value: 'yes');
    return false;
  }
  return true;
}

/// The whole flow over the shell; [onDone] runs when it closes (`restored` after a Booktale backup replaced the
/// library, so the shell starts over).
class Onboarding extends StatelessWidget {
  const Onboarding({super.key, required this.onDone});

  final void Function({bool restored}) onDone;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: Navigator(
      onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => _Welcome(done: onDone)),
    ),
  );
}

typedef _Done = void Function({bool restored});

Future<void> _finish(_Done done, {bool restored = false}) async {
  await setAppPref(key: 'onboarded', value: 'yes');
  done(restored: restored);
}

void _go(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

void _swap(BuildContext context, Widget page) =>
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => page));

// ---------------------------------------------------------------- Layout shared by every step.

class _Step extends StatelessWidget {
  const _Step({
    super.key,
    this.art,
    required this.title,
    this.text,
    this.body = const [],
    this.link,
    this.note,
    this.accentLink = false,
    this.onLink,
    this.action,
    this.onAction,
    this.back = true,
    this.top,
    this.centre = false,
  });

  final Widget? art, top;
  final String title;
  final String? text, link, action;

  /// Plain line above the button ("2 picked", "Free and open source…").
  final String? note;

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
                        if (note != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: Text(
                              note!,
                              textAlign: TextAlign.center,
                              style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
                            ),
                          ),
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
          if (top != null) Positioned(top: pad.top + 16, right: 20, child: top!),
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

// ---------------------------------------------------------------- 0A Welcome.

class _Welcome extends StatelessWidget {
  const _Welcome({required this.done});

  final _Done done;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget point(String icon, String title, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LetterTile('', size: 40, tint: true, child: BtIcon(icon, size: 20, color: Paper.accent)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Txt.headline.copyWith(color: p.fg)),
                const SizedBox(height: 2),
                Text(text, style: Txt.subhead.copyWith(color: p.fg2)),
              ],
            ),
          ),
        ],
      ),
    );
    return _Step(
      key: const Key('ob-welcome'),
      back: false,
      art: Padding(
        padding: const EdgeInsets.only(top: 24),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: const SvgPictureAppIcon(size: 64),
        ),
      ),
      title: 'Welcome to Booktale',
      body: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              point(
                'book-open',
                'Every story in one place',
                'Novels from community sources and your own book files, in one calm library.',
              ),
              point('wifi-off', 'Read anywhere', 'Download chapters and keep reading on a plane or the train.'),
              point('user', 'Yours alone', 'No account and no ads. Your library stays on your device.'),
            ],
          ),
        ),
      ],
      note: 'Free and open source. Made by readers, for readers.',
      action: 'Continue',
      onAction: () => _go(context, _Folder(done: done)),
    );
  }
}

/// Where Booktale keeps files people may want to find: a Booktale folder they pick (Documents suggested), or inside
/// the app ("Not Now"; Settings › Downloads changes it later). Picking the old folder after a reinstall brings its
/// backups back for Restore.
class _Folder extends StatelessWidget {
  const _Folder({required this.done});

  final _Done done;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget row(String icon, String name, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LetterTile('', size: 40, tint: true, child: BtIcon(icon, size: 20, color: Paper.accent)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: Txt.headline.copyWith(color: p.fg)),
                const SizedBox(height: 2),
                Text(text, style: Txt.subhead.copyWith(color: p.fg2)),
              ],
            ),
          ),
        ],
      ),
    );
    void next() => _go(context, _Start(done: done));
    return _Step(
      key: const Key('ob-folder'),
      art: Golpo('Moving', size: 110),
      title: 'Choose a Folder',
      text: 'Booktale keeps downloads and backups there, in a folder you can open in Files. It stays even if you uninstall.',
      body: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              row('download', 'Downloads', 'Chapters you save to read offline'),
              row('cloud-download', 'Backups', 'Your library, saved once a day'),
              row('folder', 'Local', 'Drop EPUB, PDF, Kindle and other books here'),
              row('list', 'Logs', 'What went wrong, to attach to a report'),
            ],
          ),
        ),
      ],
      note: 'Documents works well. You can move it later.',
      link: 'Not Now',
      onLink: next,
      action: 'Choose Folder',
      onAction: () async {
        if (await chooseBooktaleFolder(context) && context.mounted) next();
      },
    );
  }
}

class _Start extends StatelessWidget {
  const _Start({required this.done});

  final _Done done;

  @override
  Widget build(BuildContext context) => _Step(
    key: const Key('ob-start'),
    art: Golpo('Welcome', size: 110),
    title: 'Start Your Library',
    body: [
      _Choice(
        key: const Key('ob-bring'),
        icon: 'folder',
        title: 'Bring From Another App',
        text: 'Kothagolp, LNReader and other apps',
        onTap: () => _pickImport(context, done),
      ),
      _Choice(
        key: const Key('ob-restore'),
        icon: 'cloud-download',
        title: 'Restore a Booktale Backup',
        text: 'From Google Drive or a backup file',
        onTap: () => _go(context, _Restore(done: done)),
      ),
      _Choice(
        key: const Key('ob-fresh'),
        icon: 'add',
        title: 'Start Fresh',
        text: 'Pick a few sources and find something new',
        onTap: () => _go(context, _Sources(done: done)),
      ),
      const SizedBox(height: 6),
      Text(
        'Your files are read on this device. Nothing is uploaded.',
        textAlign: TextAlign.center,
        style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
      ),
    ],
    link: 'Set Up Later',
    onLink: () => _finish(done),
  );
}

// ---------------------------------------------------------------- 0B Bring From Another App.

/// Test hook: the file the system picker would return.
@visibleForTesting
Future<String?> Function()? pickFileForTest;

Future<String?> _pickFile() async =>
    pickFileForTest != null ? pickFileForTest!() : (await FilePicker.pickFiles()).firstOrNull?.path;

/// Bring From Another App: what to bring and how (0.4) first, then the system picker (0.3). [ask] false skips the
/// explanation (Choose Another File).
Future<void> _pickImport(BuildContext context, _Done done, {bool ask = true}) async {
  if (ask && await showBringHow(context) != true) return;
  final path = await _pickFile();
  if (path == null || !context.mounted) return;
  AppBackup b;
  try {
    b = await AppBackup.read(path);
  } catch (_) {
    if (context.mounted) _go(context, _CouldntRead(done: done));
    return;
  }
  if (!context.mounted) return;
  final missing = await _missingSources(b);
  if (!context.mounted) return;
  _go(
    context,
    missing.isEmpty ? _Bringing(backup: b, done: done) : _NeedSources(backup: b, missing: missing, done: done),
  );
}

String _key(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

/// Sources the backup's novels come from that aren't installed but can be (0.7), with their novel counts.
Future<List<(ExtensionRow, int)>> _missingSources(AppBackup b) async {
  final have = {
    for (final s in await sourcesList()) ...{_key(s.name), _key(s.id)},
  };
  final counts = <String, int>{};
  for (final n in b.novels) {
    final k = sourceKey('${n['apiName'] ?? ''}');
    if (!have.contains(k)) counts[k] = (counts[k] ?? 0) + 1;
  }
  if (counts.isEmpty) return [];
  final view = await extensionsView().catchError(
    (_) => const ExtensionsView(updates: [], installed: [], available: []),
  );
  return [
    for (final e in view.available)
      if (counts[_key(e.name)] ?? counts[_key(e.id)] case final n?) (e, n),
  ];
}

/// Make a Backup in Your Old App (0.4), before the picker opens: the apps Booktale reads, and how to make a backup in
/// the one picked. Also More › Backup & Sync › Import, for the [app] tapped there
/// (an index in [AppBackup.apps]). True: Choose Backup File.
Future<bool?> showBringHow(BuildContext context, {int? app}) {
  var at = app ?? 0;
  final title = app == null ? 'Bring Your Library' : 'Import from ${AppBackup.apps[app].name}';
  return showBtSheet<bool>(
    context,
    title: title,
    header: (context, _) => Padding(
      padding: const EdgeInsets.only(left: 16, top: 4),
      child: Text(title, style: Txt.section.copyWith(color: Palette.of(context).fg)),
    ),
    builder: (context, _) => StatefulBuilder(
      builder: (context, setState) {
        final p = Palette.of(context);
        final a = AppBackup.apps[at];
        Widget step(int n, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
                child: Text('$n', style: Txt.caption.copyWith(color: Paper.accent)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(text, style: Txt.subhead.copyWith(color: p.fg)),
              ),
            ],
          ),
        );
        return Padding(
          key: const Key('ob-where'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (app == null) ...[
                Text(
                  'Pick your app to see how to make a backup.',
                  style: Txt.subhead.copyWith(color: p.fg2),
                ),
                const SizedBox(height: 12),
                // Chips, not Segments: four app names don't fit equal segments on a phone.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (i, a) in AppBackup.apps.indexed)
                      OptionChip(
                        key: Key('ob-app-${a.name.toLowerCase()}'),
                        label: a.name,
                        on: i == at,
                        onTap: () => setState(() => at = i),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              Container(
                key: Key('ob-where-${a.name.toLowerCase()}'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
                child: Column(
                  children: [
                    step(1, 'Open ${a.name}, then ${a.where}'),
                    step(2, 'Tap ${a.button} and save the file'),
                    step(3, 'Come back here and choose that file'),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                a.file.startsWith('.')
                    ? 'The file ends in ${a.file}.'
                    : 'The file starts with ${a.file}.',
                style: Txt.footnote,
              ),
              const SizedBox(height: 16),
              PillButton(
                key: const Key('ob-where-ok'),
                label: 'Choose Backup File',
                height: 52,
                onTap: () => Navigator.of(context).pop(true),
              ),
              Center(
                child: _TextLink(
                  key: const Key('ob-where-no'),
                  label: 'Not Now',
                  quiet: true,
                  onTap: () => Navigator.of(context).pop(false),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Couldn't Read File (0.6).
class _CouldntRead extends StatelessWidget {
  const _CouldntRead({required this.done});

  final _Done done;

  @override
  Widget build(BuildContext context) => _Step(
    key: const Key('ob-unreadable'),
    centre: true,
    art: Golpo('No Connection', size: 110),
    title: 'File Not Supported',
    text: 'Choose a backup from Kothagolp, Novery, LNReader or QuickNovel.',
    link: 'Start Fresh Instead',
    accentLink: true,
    onLink: () => _swap(context, _Sources(done: done)),
    action: 'Choose Another File',
    onAction: () {
      Navigator.of(context).pop();
      _pickImport(context, done, ask: false);
    },
  );
}

/// Some Novels Need Sources (0.7).
class _NeedSources extends StatefulWidget {
  const _NeedSources({required this.backup, required this.missing, required this.done});

  final AppBackup backup;
  final List<(ExtensionRow, int)> missing;
  final _Done done;

  @override
  State<_NeedSources> createState() => _NeedSourcesState();
}

class _NeedSourcesState extends State<_NeedSources> {
  final _installed = <String>{};
  final _busy = <String>{};

  Future<void> _install(ExtensionRow e) async {
    setState(() => _busy.add(e.id));
    try {
      await extensionInstall(id: e.id);
      _installed.add(e.id);
    } catch (_) {
      if (mounted) Toast.show(context, 'Couldn’t install ${e.name}', icon: 'alert');
    }
    if (mounted) setState(() => _busy.remove(e.id));
  }

  void _next() => _swap(context, _Bringing(backup: widget.backup, done: widget.done));

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final left = [
      for (final (e, _) in widget.missing)
        if (!_installed.contains(e.id)) e,
    ];
    final count = widget.missing.fold(0, (s, m) => s + m.$2);
    return _Step(
      key: const Key('ob-need-sources'),
      back: false,
      art: Golpo('Add Source', size: 90),
      title: '${widget.backup.novels.length} novels are here',
      text: '$count of them use sources you haven’t installed yet.',
      body: [
        Panel(
          indent: 16,
          radius: 20,
          children: [
            for (final (e, n) in widget.missing)
              OptionRow(
                key: Key('ob-need-${e.id}'),
                label: '${e.name} · $n novel${n == 1 ? '' : 's'}',
                trailing: _installed.contains(e.id)
                    ? BtIcon('tick', size: 18, color: Paper.accent)
                    : _busy.contains(e.id)
                    ? LoadingCat.small(color: Paper.accent)
                    : _TextLink(label: 'Install', onTap: () => _install(e)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Novels from missing sources stay behind until you install them.',
          textAlign: TextAlign.center,
          style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)], color: p.fg2),
        ),
      ],
      link: left.isEmpty ? null : 'Not Now',
      onLink: _next,
      action: left.isEmpty ? 'Continue' : (left.length == 1 ? 'Install' : 'Install All'),
      onAction: () async {
        for (final e in left) {
          await _install(e);
        }
        if (mounted) _next();
      },
    );
  }
}

/// Bringing Your Library (0.5), then Welcome Back (0.9).
class _Bringing extends StatefulWidget {
  const _Bringing({required this.backup, required this.done});

  final AppBackup backup;
  final _Done done;

  @override
  State<_Bringing> createState() => _BringingState();
}

class _BringingState extends State<_Bringing> {
  var _stop = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final r = await importAppBackup(widget.backup, stop: () => _stop);
    if (!mounted || _stop) return;
    // A beat on the full shelf and its check mark before Welcome Back.
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted || _stop) return;
    final sources = {for (final n in widget.backup.novels) '${n['apiName']}'}.length - r.missingSources.length;
    _swap(
      context,
      r.checks.isEmpty
          ? _welcomeBack(r.imported, sources, widget.done)
          : _Matches(
              backup: widget.backup,
              checks: r.checks,
              imported: r.imported,
              sources: sources,
              done: widget.done,
            ),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: importProgress,
    builder: (context, v, _) {
      final run = v ?? ImportRun(total: widget.backup.novels.length);
      return _Step(
        key: const Key('ob-bringing'),
        back: false,
        art: Golpo('Moving', size: 72),
        title: run.finished ? 'Your library is here' : 'Bringing your library…',
        text: run.finished
            ? 'From your ${widget.backup.app} backup'
            : '${run.done} of ${run.total} · ${widget.backup.app} backup',
        body: [ImportShelf(run: run)],
        link: run.finished ? null : 'Cancel',
        onLink: () {
          _stop = true;
          Navigator.of(context).pop();
        },
      );
    },
  );
}

Widget _welcomeBack(int imported, int sources, _Done done) => _WelcomeBack(
  text:
      '$imported novel${imported == 1 ? '' : 's'}, $sources source${sources == 1 ? '' : 's'} and all your '
      'reading progress are here.',
  next: () => _KeepSafe(done: done),
);

/// Check These Matches (0.8): close titles found on the backup's sources; only "Same novel" ones are joined.
class _Matches extends StatefulWidget {
  const _Matches({
    required this.backup,
    required this.checks,
    required this.imported,
    required this.sources,
    required this.done,
  });

  final AppBackup backup;
  final List<MatchCheck> checks;
  final int imported, sources;
  final _Done done;

  @override
  State<_Matches> createState() => _MatchesState();
}

class _MatchesState extends State<_Matches> {
  late final _same = List.filled(widget.checks.length, true);
  var _busy = false;

  @override
  Widget build(BuildContext context) {
    final n = widget.checks.length;
    return _Step(
      key: const Key('ob-matches'),
      back: false,
      title: 'Check $n Match${n == 1 ? '' : 'es'}',
      text: 'These may be the same novel under another name. They’re joined only if you say so.',
      body: [
        for (final (i, c) in widget.checks.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: MatchCard(
              key: Key('match-$i'),
              check: c,
              same: _same[i],
              onChanged: (v) => setState(() => _same[i] = v),
            ),
          ),
      ],
      action: _busy ? 'Joining…' : 'Done',
      onAction: _busy
          ? null
          : () async {
              setState(() => _busy = true);
              final joined = await joinMatches(widget.backup, [
                for (final (i, c) in widget.checks.indexed)
                  if (_same[i]) c,
              ]);
              if (mounted) _swap(this.context, _welcomeBack(widget.imported + joined, widget.sources, widget.done));
            },
    );
  }
}

/// Welcome Back (0.9, 0.13b).
class _WelcomeBack extends StatelessWidget {
  const _WelcomeBack({required this.text, required this.next});

  final String text;
  final Widget Function() next;

  @override
  Widget build(BuildContext context) => _Step(
    key: const Key('ob-welcome-back'),
    back: false,
    centre: true,
    art: Golpo('Celebrate', size: 150),
    title: 'Welcome Back',
    text: text,
    action: 'Continue',
    onAction: () => _swap(context, next()),
  );
}

// ---------------------------------------------------------------- 0C Restore My Booktale Library.

class _Restore extends StatefulWidget {
  const _Restore({required this.done});

  final _Done done;

  @override
  State<_Restore> createState() => _RestoreState();
}

class _RestoreState extends State<_Restore> {
  _Done get done => widget.done;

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
  final _Done done;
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
              final n = await cloudRestore(auth: _auth, id: _picked.id, device: device);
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

  _Restoring.file(String path, _Done done)
    : this(
        name: path.split(Platform.pathSeparator).last,
        restore: () async => restoreBackup(path: path),
        failed: (_) => 'That file isn’t a Booktale backup. Choose a .booktale file.',
        done: done,
      );

  /// What's being restored, under the title.
  final String name;

  /// Returns the novels restored.
  final Future<int> Function() restore;
  final String Function(Object error) failed;
  final _Done done;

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
    _swap(
      context,
      _WelcomeBack(
        text:
            '$novels novel${novels == 1 ? '' : 's'}, $sources source${sources == 1 ? '' : 's'} and all your reading '
            'progress are here.${auto ? ' Daily backup is still on.' : ''}',
        next: () => auto ? _Closing(done: widget.done, restored: true) : _KeepSafe(done: widget.done, restored: true),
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

/// Closes onboarding from a pushed page (no Keep It Safe needed).
class _Closing extends StatefulWidget {
  const _Closing({required this.done, this.restored = false});

  final _Done done;
  final bool restored;

  @override
  State<_Closing> createState() => _ClosingState();
}

class _ClosingState extends State<_Closing> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _finish(widget.done, restored: widget.restored));
  }

  @override
  Widget build(BuildContext context) => ColoredBox(color: Paper.bg);
}

// ---------------------------------------------------------------- 0D Start Fresh.

/// Where Do Novels Come From (0.14). Booktale provides no sources: lists come from the community, by link.
class _Sources extends StatelessWidget {
  const _Sources({required this.done});

  final _Done done;

  @override
  Widget build(BuildContext context) => _Step(
    key: const Key('ob-sources'),
    art: Golpo('Add Source', size: 100),
    title: 'Add Novel Sources',
    text:
        'Booktale comes without novels. Sources are community add-ons, each reading one website.',
    body: [
      _Choice(
        key: const Key('ob-by-link'),
        icon: 'globe',
        title: 'Add a Source List',
        text: 'Paste a link to a list someone shared',
        onTap: () => _go(context, _ListByLink(done: done)),
      ),
      const SizedBox(height: 6),
      Text(
        'Booktale doesn’t make, check or host community sources.',
        textAlign: TextAlign.center,
        style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
      ),
    ],
    link: 'Not Now',
    onLink: () => _go(context, _Taste(done: done)),
  );
}

/// Add a Source List by Link (0.15).
class _ListByLink extends StatefulWidget {
  const _ListByLink({required this.done});

  final _Done done;

  @override
  State<_ListByLink> createState() => _ListByLinkState();
}

class _ListByLinkState extends State<_ListByLink> {
  final _field = TextEditingController();
  RepoRow? _repo;
  String? _error;
  var _busy = false;

  Future<void> _add() async {
    if (_repo case final r?) {
      await repoTrust(url: r.url);
      if (mounted) _swap(context, _PickSources(repo: r, done: widget.done));
      return;
    }
    if (_field.text.trim().isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await repoAdd(link: _field.text);
      setState(() {
        _repo = r;
        _error = null;
      });
    } catch (_) {
      setState(
        () => _error =
            'No source list at that link. Paste the link to the list’s folder or its index.json.',
      );
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return _Step(
      key: const Key('ob-link-page'),
      art: Golpo('Add Source', size: 100),
      title: 'Add a Source List',
      text:
          'Paste a source list link. You’ll see what’s in it before anything is installed.',
      body: [
        Container(
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
          alignment: Alignment.centerLeft,
          child: TextField(
            key: const Key('ob-link-field'),
            controller: _field,
            enabled: _repo == null,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            style: Txt.body,
            onSubmitted: (_) => _add(),
            decoration: InputDecoration.collapsed(
              hintText: 'https://github.com/owner/repo',
              hintStyle: Txt.body.copyWith(color: p.fg2),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
            child: Text(_error!, style: Txt.footnote.copyWith(color: Paper.danger)),
          ),
        if (_repo case final r?) ...[
          const SizedBox(height: 10),
          Panel(
            radius: 20,
            children: [
              IconRow(
                key: const Key('ob-link-preview'),
                icon: 'alert',
                label: '${r.name} · ${r.count} source${r.count == 1 ? '' : 's'}',
                detail: 'Run by its owner, not by Booktale',
                trailing: const SizedBox(),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        Text(
          'Add only lists you trust. A source only reads the website it’s made for. It can’t see your library, notes or files.',
          textAlign: TextAlign.center,
          style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
        ),
      ],
      action: _repo != null
          ? 'Trust and Add List'
          : _busy
          ? 'Looking…'
          : 'Find List',
      onAction: _add,
    );
  }
}

/// Pick a Few Sources (0.16), Installing (0.17).
class _PickSources extends StatefulWidget {
  const _PickSources({required this.repo, required this.done});

  final RepoRow repo;
  final _Done done;

  @override
  State<_PickSources> createState() => _PickSourcesState();
}

class _PickSourcesState extends State<_PickSources> {
  List<ExtensionRow>? _rows;
  Set<String> _have = {};
  final _on = <String>{};

  @override
  void initState() {
    super.initState();
    () async {
      final rows = await repoExtensions(url: widget.repo.url).catchError((_) => <ExtensionRow>[]);
      final have = (await installedIds()).toSet();
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _have = have;
        // Installed ones stay on; on a list where none are, the first two English ones are on (Figma 0.16).
        _on.addAll(rows.where((r) => have.contains(r.id)).map((r) => r.id));
        if (_on.isEmpty) _on.addAll(rows.where((r) => r.lang == 'en').take(2).map((r) => r.id));
      });
    }();
  }

  Future<void> _next() async {
    final rows = _rows ?? [];
    final add = rows.where((r) => _on.contains(r.id) && !_have.contains(r.id)).toList();
    for (final r in rows.where((r) => !_on.contains(r.id) && _have.contains(r.id))) {
      await extensionUninstall(id: r.id).catchError((_) {});
    }
    if (!mounted) return;
    if (add.isEmpty) return _go(context, _Taste(done: widget.done));
    _go(context, _Installing(rows: add, from: widget.repo.name, done: widget.done));
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final n = _on.length;
    return _Step(
      key: const Key('ob-pick-sources'),
      art: Golpo('Add Source', size: 100),
      title: 'Pick a Few Sources',
      text: 'From ${widget.repo.name}. You can add more any time in Browse › Sources.',
      body: [
        if (rows == null) const Center(child: LoadingCat()),
        if (rows != null && rows.isNotEmpty)
          Panel(
            radius: 20,
            children: [
              for (final r in rows)
                IconRow(
                  key: Key('ob-source-${r.id}'),
                  icon: 'extension',
                  label: r.name,
                  detail: r.lang == 'en' ? 'English' : r.lang.toUpperCase(),
                  trailing: BtSwitch(on: _on.contains(r.id)),
                  onTap: () => setState(() => _on.contains(r.id) ? _on.remove(r.id) : _on.add(r.id)),
                ),
            ],
          ),
      ],
      action: rows == null
          ? 'Continue'
          : n == 0
          ? 'Continue Without Sources'
          : 'Continue With $n Source${n == 1 ? '' : 's'}',
      onAction: rows == null ? null : _next,
    );
  }
}

class _Installing extends StatefulWidget {
  const _Installing({required this.rows, required this.from, required this.done});

  final List<ExtensionRow> rows;
  final String from;
  final _Done done;

  @override
  State<_Installing> createState() => _InstallingState();
}

class _InstallingState extends State<_Installing> {
  var _at = 0;

  @override
  void initState() {
    super.initState();
    () async {
      for (final r in widget.rows) {
        await extensionInstall(id: r.id).catchError((_) {});
        if (mounted) setState(() => _at++);
      }
      if (mounted) _swap(context, _Taste(done: widget.done));
    }();
  }

  @override
  Widget build(BuildContext context) => _Step(
    key: const Key('ob-installing'),
    back: false,
    centre: true,
    art: Golpo('Moving', size: 110),
    title: 'Installing…',
    text: '${widget.rows.length} source${widget.rows.length == 1 ? '' : 's'} from ${widget.from}',
    body: [
      for (final (i, r) in widget.rows.indexed) _Progress(label: r.name, state: i < _at ? 1 : (i == _at ? 0 : -1)),
      const SizedBox(height: 10),
      Text(
        'Takes a few seconds.',
        textAlign: TextAlign.center,
        style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
      ),
    ],
  );
}

/// What Do You Like to Read (0.18): liked genres go to For You's Your Taste.
class _Taste extends StatefulWidget {
  const _Taste({required this.done});

  final _Done done;

  @override
  State<_Taste> createState() => _TasteState();
}

class _TasteState extends State<_Taste> {
  final _picked = {
    for (final e in tastePicks().entries)
      if (e.value > 0) e.key,
  };
  var _mature = contentOn('mature');

  Future<void> _next() async {
    for (final g in [...mainGenres, ...webGenres]) {
      final now = tastePicks()[g] ?? 0;
      if (_picked.contains(g) && now != 1) await setTaste(g, 1);
      if (!_picked.contains(g) && now == 1) await setTaste(g, 0);
    }
    await setContent('mature', _mature);
    if (mounted) _go(context, _KeepSafe(done: widget.done));
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return _Step(
      key: const Key('ob-taste'),
      art: Golpo('Search', size: 90),
      top: _TextLink(
        key: const Key('ob-skip'),
        label: 'Skip',
        quiet: true,
        onTap: () => _go(context, _KeepSafe(done: widget.done)),
      ),
      title: 'Pick Your Genres',
      text: 'Pick a few. They shape what For You suggests.',
      body: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 10,
          children: [
            for (final g in [...mainGenres, ...webGenres])
              _GenreChip(
                key: Key('ob-genre-$g'),
                label: g,
                on: _picked.contains(g),
                onTap: () => setState(() => _picked.contains(g) ? _picked.remove(g) : _picked.add(g)),
              ),
          ],
        ),
        const SizedBox(height: 22),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            OptionRow(
              key: const Key('ob-mature'),
              label: 'Show Mature Novels',
              trailing: BtSwitch(on: _mature),
              onTap: () => setState(() => _mature = !_mature),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            'Change it any time in For You › Your Taste.',
            style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)], color: p.fg2),
          ),
        ),
      ],
      note: _picked.isEmpty ? null : '${_picked.length} picked',
      action: 'Continue',
      onAction: _next,
    );
  }
}

/// Dark when picked, white when not (Figma 0.18).
class _GenreChip extends StatelessWidget {
  const _GenreChip({super.key, required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      selected: on,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: Motion.quick,
          curve: Motion.curve,
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(color: on ? Paper.inverse : Paper.panel, borderRadius: BorderRadius.circular(20)),
          child: Center(
            widthFactor: 1,
            child: Text(label, style: Txt.subhead.copyWith(color: on ? Paper.onInverse : p.fg)),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 0E Keep It Safe.

class _KeepSafe extends StatefulWidget {
  const _KeepSafe({required this.done, this.restored = false});

  final _Done done;
  final bool restored;

  @override
  State<_KeepSafe> createState() => _KeepSafeState();
}

class _KeepSafeState extends State<_KeepSafe> {
  var _drive = false;

  Future<void> _set(bool on) async {
    await setBackupAuto(enabled: on);
    if (on && _drive) {
      // Google's sheet (0.11); a sign-in that doesn't happen leaves sync off and says why.
      final problem = await Sync.now(interactive: true);
      if (problem != null && mounted) Toast.show(context, problem, icon: 'alert');
    }
    await _finish(widget.done, restored: widget.restored);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget option(String key, String icon, String title, String text, bool on, {bool enabled = true}) => Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Container(
        key: Key(key),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: Paper.panel,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: on ? Paper.accent : Colors.transparent, width: 1.5),
        ),
        child: Row(
          children: [
            LetterTile('', size: 36, tint: true, child: BtIcon(icon, size: 18, color: Paper.accent)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Txt.headline.copyWith(color: p.fg)),
                  Text(text, style: Txt.footnote),
                ],
              ),
            ),
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? Paper.accent : null,
                border: on ? null : Border.all(color: p.sep, width: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
    return _Step(
      key: const Key('ob-keep-safe'),
      back: false,
      art: Golpo('Backed Up', size: 100),
      title: 'Keep Your Library Safe',
      text:
          'There’s no Booktale account, so a backup is the only way to get your library back on a new device.',
      body: [
        option('ob-backup-daily', 'clock', 'Back Up Every Day', 'On this device · keeps the last 7 · recommended', true),
        GestureDetector(
          onTap: () => setState(() => _drive = !_drive),
          child: option(
            'ob-backup-drive',
            'cloud-download',
            'Back Up to Google Drive',
            'Also syncs with your other devices',
            _drive,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Change it any time in More › Backup & Sync.',
          textAlign: TextAlign.center,
          style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
        ),
      ],
      link: 'Not Now',
      onLink: () => _set(false),
      action: 'Turn On Backup',
      onAction: () => _set(true),
    );
  }
}

// ---------------------------------------------------------------- 0F After the First Novel.

/// New Chapters (0.20), then Keep Checking in the Background on Android (0.21). Once, after the first Add; what was
/// settled at the first launch ([NotifyStep]) isn't asked again.
Future<void> askAfterFirstAdd(BuildContext context) async {
  final settled = appPref(key: 'ask.newChapters') == 'done';
  if (settled && appPref(key: 'ask.background') != 'due') return;
  await setAppPref(key: 'ask.newChapters', value: 'done');
  await setAppPref(key: 'ask.background', value: 'done');
  if (!context.mounted) return;
  if (!settled) {
    final on = await _ask(
      context,
      key: 'ob-notify',
      art: 'Notify',
      title: 'New Chapter Alerts',
      text: 'Only for novels in your library. No ads, ever.',
      action: 'Turn On Notifications',
    );
    if (on != true) return;
    final u = await updateSettings();
    if (!u.notify) await setUpdateSettings(settings: u.copy(notify: true));
    final allowed = await _screen.invokeMethod<bool>('askNotifications').catchError((_) => false);
    // Refused before: Android doesn't ask any more, only its settings can turn them on.
    if (allowed == null) return _screen.invokeMethod<void>('notificationSettings').catchError((_) {});
    if (!allowed) return;
  }
  if (!Platform.isAndroid || !context.mounted) return;
  final limited = await _screen.invokeMethod<bool>('batteryLimited').catchError((_) => false) ?? false;
  if (!limited || !context.mounted) return;
  final allow = await _ask(
    context,
    key: 'ob-battery',
    art: 'Rest',
    title: 'Allow Background Checks',
    text:
        'Android pauses apps to save battery. Let Booktale run without limits so it can check while you’re away.',
    points: const [
      ('timer', 'Checks every 12 hours, only for novels in your library'),
      ('wifi-off', 'Skips checks on mobile data if you ask it to'),
      ('settings', 'Change it any time in Settings › New Chapters'),
    ],
    action: 'Allow in Android Settings',
  );
  if (allow == true) await _screen.invokeMethod<void>('allowBackground').catchError((_) {});
}

Future<bool?> _ask(
  BuildContext context, {
  required String key,
  required String art,
  required String title,
  required String text,
  required String action,
  List<(String, String)> points = const [],
}) => showBtSheet<bool>(
  context,
  title: '',
  header: (_, _) => const SizedBox(height: 8),
  builder: (context, _) {
    final p = Palette.of(context);
    return Padding(
      key: Key(key),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: Golpo(art, size: 90)),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Txt.section.copyWith(color: p.fg),
          ),
          const SizedBox(height: 8),
          Text(
            text,
            textAlign: TextAlign.center,
            style: Txt.subhead.copyWith(color: p.fg2),
          ),
          if (points.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: Paper.accentTint.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                children: [
                  for (final (icon, line) in points)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        children: [
                          BtIcon(icon, size: 16, color: p.fg),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(line, style: Txt.footnote.copyWith(color: p.fg)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),
          PillButton(key: Key('$key-yes'), label: action, height: 52, onTap: () => Navigator.of(context).pop(true)),
          const SizedBox(height: 4),
          Center(
            child: _TextLink(key: Key('$key-no'), label: 'Not Now', onTap: () => Navigator.of(context).pop(false)),
          ),
        ],
      ),
    );
  },
);
