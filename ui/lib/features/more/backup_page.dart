import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../main.dart' show restartApp;
import '../../src/rust/api/backup.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../../src/rust/api/found.dart' show missingCount;
import '../browse/places.dart' show grouped;
import '../library/folder_books.dart';
import '../onboarding/bring.dart';
import '../onboarding/restore.dart' show BringBooksBack;
import 'import_backup.dart';
import 'settings_extras.dart' show showPlainSheet;
import 'settings_pages.dart' show SwitchRow;
import '../../src/rust/api/sync.dart' show SyncStatus;
import 'settings_help.dart';
import 'sync.dart';
import '../../theme/faq.dart';

/// More › Backup & Sync (Figma 7.30–7.38).
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  BackupState? _s;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    Sync.load();
  }

  Future<void> _load() async {
    final s = await backupState();
    if (mounted) setState(() => _s = s);
  }

  Future<void> _backUp() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final n = await backupNow();
      if (mounted) Toast.show(context, 'Backed up · ${_books(n)}', icon: 'check-circle', done: true);
    } catch (e) {
      if (mounted) Toast.show(context, 'Couldn’t back up. $e', icon: 'alert');
    }
    _busy = false;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return TitlePage(
      key: const Key('backup-page'),
      action: helpButton(context, 'About Backup & Sync', faq: backupFaq),
      children: [
        pageTitle('Backup & Sync'),
        if (s != null) ...[
          ListenableBuilder(
            listenable: Listenable.merge([Sync.status, Sync.running]),
            builder: (context, _) => _sync(context, Sync.status.value),
          ),
          pageHead('Backup'),
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('backup-auto'),
                label: 'Automatic Backup',
                detail: s.last == 0 ? 'Once a day' : 'Last backup: ${backupWhen(context, s.last.toInt())}',
                on: s.auto,
                onTap: () async {
                  await setBackupAuto(enabled: !s.auto);
                  _load();
                },
              ),
              OptionRow(
                key: const Key('backup-now'),
                label: 'Back Up Now',
                color: _busy ? Paper.accent.withValues(alpha: 0.4) : Paper.accent,
                onTap: _backUp,
              ),
              OptionRow(
                key: const Key('backup-restore'),
                label: 'Restore from Backup',
                trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
                onTap: () => showRestoreSheet(context),
              ),
            ],
          ),
          pageNote('Saves your library, progress and notes, but not book files or downloads.'),
          pageHead('Import'),
          Panel(
            indent: 16,
            children: [
              OptionRow(
                key: const Key('import-booktale'),
                label: 'Booktale',
                onTap: _importBooktale,
                trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
              ),
              for (final (i, a) in AppBackup.apps.indexed)
                OptionRow(
                  key: Key('import-${a.name.toLowerCase()}'),
                  label: a.name,
                  onTap: () => _importAppBackup(i),
                  trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
                ),
            ],
          ),
          const ImportProgressCard(),
        ],
      ],
    );
  }
}

extension on _BackupPageState {
  /// Sync (7.32): the switch, Sync Now when on, and Couldn't sync above it (7.33).
  Widget _sync(BuildContext context, SyncStatus? st) {
    final on = st?.enabled == true;
    final where = on ? Sync.name(st!.provider) : 'Google Drive';
    final detail = Sync.running.value
        ? '$where · Syncing…'
        : on && st!.last > 0
        ? '$where · Synced ${backupWhen(context, st.last.toInt())}'
        : 'Uses your own $where';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (on && st!.problem.isNotEmpty)
          SyncBanner(status: st, onFix: () => _syncNow(interactive: true)),
        Panel(
          indent: 16,
          children: [
            SwitchRow(
              key: const Key('sync-toggle'),
              label: 'Sync Across Devices',
              detail: detail,
              on: on,
              onTap: () async {
                if (on) {
                  await Sync.askOff(context);
                } else {
                  final provider = await showSyncSheet(context);
                  if (provider != null && context.mounted) await _syncNow(interactive: true, provider: provider);
                }
              },
            ),
            if (on)
              ListenableBuilder(
                listenable: Sync.schedule,
                builder: (context, _) => OptionRow(
                  key: const Key('sync-settings'),
                  label: 'Sync Settings',
                  onTap: () => showSyncSettings(context),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        syncIntervalLabel(Sync.schedule.value?.every ?? 0),
                        style: Txt.body.copyWith(color: Paper.fg2),
                      ),
                      const SizedBox(width: 8),
                      BtIcon('chev-right', size: 15, color: Paper.fg2),
                    ],
                  ),
                ),
              ),
            if (on)
              OptionRow(
                key: const Key('sync-now'),
                label: 'Sync Now',
                color: Sync.running.value ? Paper.accent.withValues(alpha: 0.4) : Paper.accent,
                onTap: () => _syncNow(interactive: true),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _syncNow({required bool interactive, String? provider}) async {
    final problem = await Sync.now(interactive: interactive, provider: provider);
    if (!mounted) return;
    // A first sign-in that didn't happen leaves sync off and says why; later problems show in the banner.
    if (problem != null && Sync.status.value?.enabled != true) Toast.show(context, problem, icon: 'alert');
  }

  /// A Booktale backup from another device: it replaces the library, so [_restore] asks first.
  Future<void> _importBooktale() async {
    final f = (await FilePicker.pickFiles()).firstOrNull;
    if (f?.path != null && mounted) await _restore(context, f!.path!);
  }

  /// How to make a backup in [app] first (the same sheet as onboarding 0.4), then the picker. Any app's file works.
  Future<void> _importAppBackup(int app) async {
    if (importing) return;
    if (await showBringHow(context, app: app) != true || !mounted) return;
    final f = (await FilePicker.pickFiles()).firstOrNull;
    if (f?.path == null || !mounted) return;
    if (f!.name.endsWith('.booktale')) return _restore(context, f.path!);
    try {
      final b = await AppBackup.read(f.path!);
      if (mounted) await showAppImport(context, f.name, b);
    } on FormatException {
      if (mounted) Toast.show(context, 'That isn’t a Kothagolp, Novery, LNReader or QuickNovel backup', icon: 'alert');
    }
  }
}

/// Sync (Figma 7.34). "drive", "dropbox" (Use Dropbox Instead, when this build has a Dropbox app key) or null.
Future<String?> showSyncSheet(BuildContext context) async {
  final dropbox = await Sync.dropboxReady();
  if (!context.mounted) return null;
  return showPlainSheet<String>(
    context,
    (context, _) => Column(
      key: const Key('sync-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Sync Across Devices', style: Txt.section),
        const SizedBox(height: 10),
        Text(
          'Keeps your library, reading progress and notes the same on all your devices.',
          style: Txt.body.copyWith(color: Paper.fg2),
        ),
        const SizedBox(height: 14),
        for (final (icon, title, text) in const [
          ('folder', 'Saved in your own Google Drive', 'In a private app folder only Booktale can see.'),
          ('eye-off', 'No Booktale account or server', 'Your library goes only to your own Drive.'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BtIcon(icon, size: 20, color: Paper.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Txt.headline),
                      Text(text, style: Txt.footnote),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: PillButton(
            key: const Key('sync-continue'),
            label: 'Continue with Google Drive',
            height: 50,
            onTap: () => Navigator.of(context).pop('drive'),
          ),
        ),
        if (dropbox)
          Center(
            child: TextButton(
              key: const Key('sync-dropbox'),
              onPressed: () => Navigator.of(context).pop('dropbox'),
              child: Text('Use Dropbox Instead', style: Txt.body.copyWith(color: Paper.accent)),
            ),
          ),
        const SizedBox(height: 12),
        Text('You can turn it off any time.', style: Txt.footnote),
      ],
    ),
  );
}

String _books(int n) => '${grouped(n)} book${n == 1 ? '' : 's'}';

/// "Today, 9:12 AM", "Yesterday, 9:10 AM", "26 Nov, 9:08 AM" (Figma 7.36).
String backupWhen(BuildContext context, int at) {
  final t = DateTime.fromMillisecondsSinceEpoch(at * 1000);
  final day = dayLabel(at);
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final d = day == 'Today' || day == 'Yesterday' ? day : '${t.day} ${months[t.month - 1]}';
  return '$d, ${TimeOfDay.fromDateTime(t).format(context)}';
}

String _size(BigInt bytes) {
  final b = bytes.toInt();
  return b < 1 << 20 ? '${(b / 1024).ceil()} KB' : '${(b / (1 << 20)).toStringAsFixed(1)} MB';
}

/// Restore sheet (Figma 7.36) → Replace Your Library? (7.37) → restored (7.38).
Future<void> showRestoreSheet(BuildContext context) async {
  final backups = await backupList();
  if (!context.mounted) return;
  var picked = backups.firstOrNull;
  await showBtSheet<void>(
    context,
    title: 'Choose a Backup',
    confirmKey: const Key('restore-confirm'),
    onConfirm: picked == null
        ? null
        : (sheet) async {
            final b = picked!;
            await _restore(context, b.path);
          },
    builder: (sheet, setState) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Group(
          children: [
            for (final b in backups)
              MenuRow(
                key: Key('restore-${b.at}'),
                label: backupWhen(context, b.at.toInt()),
                detail: '${_books(b.novels)} · ${_size(b.bytes)}',
                trailing: b == picked ? BtIcon('tick', size: 18, color: Paper.accent) : null,
                onTap: () => setState(() => picked = b),
              ),
            MenuRow(
              key: const Key('restore-file'),
              label: 'Choose Backup File',
              color: Paper.accent,
              onTap: () async {
                final f = (await FilePicker.pickFiles()).firstOrNull;
                if (f?.path == null || !context.mounted) return;
                await _restore(context, f!.path!);
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        pageNote(
          backups.isEmpty
              ? 'No backups on this device yet.'
              : 'Booktale keeps your last 7 backups.',
        ),
      ],
    ),
  );
}

/// Ask, restore, then start the app over on the restored library (which closes this sheet too).
Future<void> _restore(BuildContext context, String path) async {
  if (!path.endsWith('.booktale')) {
    return Toast.show(context, 'Choose a Booktale backup. The file name ends in .booktale', icon: 'alert');
  }
  final ok = await showBtDialog<bool>(
    context: context,
    barrierColor: Paper.dim,
    builder: (context) => BtAlert(
      title: 'Replace Your Library?',
      message:
          'This backup takes the place of the books, progress and notes on this device. You can’t undo this.',
      action: 'Replace',
      actionKey: const Key('restore-replace'),
      onAction: () => Navigator.of(context).pop(true),
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    final n = await FolderBooks.paused(() => restoreBackup(path: path));
    final missing = await missingCount().catchError((_) => 0);
    if (!context.mounted) return;
    final nav = Navigator.of(context, rootNavigator: true);
    restartApp(context, 'Library restored · ${_books(n)}');
    // The backup doesn't carry the files of their own books.
    if (missing > 0) {
      nav.push(MaterialPageRoute<void>(builder: (_) => BringBooksBack(onDone: nav.pop))).ignore();
    }
  } catch (e) {
    if (context.mounted) Toast.show(context, '$e');
  }
}
