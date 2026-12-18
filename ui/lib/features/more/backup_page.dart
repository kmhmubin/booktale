import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../main.dart' show restartApp;
import '../../src/rust/api/backup.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import 'settings_pages.dart' show SwitchRow;

/// More › Backup & Sync (Figma 7.30, 7.31, 7.36–7.38).
// ponytail: Sync (7.32–7.35) waits for a Google Drive client ID; Import (7.39–7.41) is the next slice.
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
      if (mounted) Toast.show(context, 'Backed up · ${_novels(n)}', icon: 'check-circle');
    } catch (e) {
      if (mounted) Toast.show(context, 'Couldn’t back up. $e');
    }
    _busy = false;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final justNow = s != null && DateTime.now().millisecondsSinceEpoch ~/ 1000 - s.last < 60;
    return TitlePage(
      key: const Key('backup-page'),
      children: [
        pageTitle('Backup & Sync'),
        if (s != null) ...[
          pageLabel('Backup'),
          Panel(
            indent: 16,
            children: [
              SwitchRow(
                key: const Key('backup-auto'),
                label: 'Automatic Backup',
                detail: justNow ? 'Just now · keeps the last 7' : 'Every day · keeps the last 7',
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
                label: 'Restore from Backup…',
                trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
                onTap: () => showRestoreSheet(context),
              ),
            ],
          ),
          pageNote('Your library, progress and notes. Downloaded chapters aren’t included; they download again.'),
        ],
      ],
    );
  }
}

String _novels(int n) => n == 1 ? '1 novel' : '$n novels';

/// "Today, 9:12 AM", "Yesterday, 9:10 AM", "26 Nov, 9:08 AM" (Figma 7.36).
String _when(BuildContext context, int at) {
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
    title: 'Restore',
    confirmKey: const Key('restore-confirm'),
    onConfirm: picked == null
        ? null
        : (sheet) async {
            final b = picked!;
            await _restore(context, b.path, '“${_when(context, b.at.toInt())}”');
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
                label: _when(context, b.at.toInt()),
                detail: '${_novels(b.novels)} · ${_size(b.bytes)}',
                trailing: b == picked ? BtIcon('tick', size: 18, color: Paper.accent) : null,
                onTap: () => setState(() => picked = b),
              ),
            MenuRow(
              key: const Key('restore-file'),
              label: 'From a File…',
              color: Paper.accent,
              onTap: () async {
                final f = (await FilePicker.pickFiles()).firstOrNull;
                if (f?.path == null || !context.mounted) return;
                await _restore(context, f!.path!, '“${f.name}”');
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        pageNote(
          backups.isEmpty
              ? 'No backups on this device yet. Back Up Now makes one.'
              : 'The last 7 backups are kept on this device.',
        ),
      ],
    ),
  );
}

/// Ask, restore, then start the app over on the restored library (which closes this sheet too).
Future<void> _restore(BuildContext context, String path, String name) async {
  final ok = await showDialog<bool>(
    context: context,
    barrierColor: Paper.dim,
    builder: (context) => BtAlert(
      title: 'Replace Your Library?',
      message: 'Restoring $name replaces the novels, progress and notes on this device.',
      action: 'Restore',
      actionKey: const Key('restore-replace'),
      onAction: () => Navigator.of(context).pop(true),
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    final n = await restoreBackup(path: path);
    if (context.mounted) restartApp(context, 'Library restored · ${_novels(n)}');
  } catch (e) {
    if (context.mounted) Toast.show(context, '$e');
  }
}
