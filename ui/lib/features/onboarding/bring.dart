import 'package:material_ui/material_ui.dart';

import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../more/import_backup.dart';
import 'step_parts.dart';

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
                child: StepLink(
                  'Not Now',
                  key: const Key('ob-where-no'),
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
