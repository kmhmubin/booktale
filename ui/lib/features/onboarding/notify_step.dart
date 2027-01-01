import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show setAppPref;
import '../../src/rust/api/updates.dart';
import '../../theme/components.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../more/settings_extras.dart' show SvgPictureAppIcon;
import '../more/settings_pages.dart' show NotifyPrefs, clockTime;
import '../recent/update_settings.dart' show UpdateSettingsCopy;
import 'step_parts.dart';

const _screen = MethodChannel('booktale/screen');

/// What should we tell you? The main notifications on one page, so Android asks once. Nothing is saved before the
/// button; either answer goes on.
class NotifyStep extends StatefulWidget {
  const NotifyStep({super.key, this.book, required this.onDone});

  /// A book of theirs, for the sample reminder.
  final String? book;
  final VoidCallback onDone;

  @override
  State<NotifyStep> createState() => _NotifyStepState();
}

class _NotifyStepState extends State<NotifyStep> {
  var _reminder = true, _chapters = true, _backup = true;
  var _at = 21 * 60;
  var _busy = false;

  bool get _any => _reminder || _chapters || _backup;

  Future<void> _save() async {
    if (_busy) return;
    _busy = true;
    try {
      final n = await NotifyPrefs.load();
      await n.copy(backup: _backup, reminder: _reminder ? _at : -1).save();
      final u = await updateSettings();
      await setUpdateSettings(settings: u.copy(notify: _chapters));
      final allowed = _any ? await _screen.invokeMethod<bool>('askNotifications').catchError((_) => null) : null;
      // Settled here, the first web novel doesn't ask again; running in the background is still to be asked then.
      if (!_chapters || allowed == true) await setAppPref(key: 'ask.newChapters', value: 'done');
      if (_chapters && allowed == true) await setAppPref(key: 'ask.background', value: 'due');
    } finally {
      if (mounted) widget.onDone();
    }
  }

  Future<void> _pickTime(BuildContext row) async {
    final t = await showPopover<int>(
      context,
      anchor: rectOf(row),
      width: 180,
      items: (context) => [
        for (final t in NotifyPrefs.reminderTimes)
          MenuRow(
            key: Key('time-$t'),
            label: clockTime(t),
            trailing: t == _at ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(t),
          ),
      ],
    );
    if (t != null) setState(() => _at = t);
  }

  @override
  Widget build(BuildContext context) => StepPage(
    key: const Key('ob-notify-step'),
    step: 3,
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        sliver: SliverList.list(
          children: [
            ExcludeSemantics(
              child: Column(
                children: [
                  _Sample(title: widget.book ?? 'Time to read', text: 'Ready when you are.', when: clockTime(_at)),
                  const SizedBox(height: 6),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: _Sample(title: '2 new chapters in 1 novel', text: 'Ember', when: 'now'),
                  ),
                  const SizedBox(height: 10),
                  // Smaller on a small phone, so every switch is in sight.
                  Golpo('Notify', size: MediaQuery.sizeOf(context).height < 820 ? 80 : 116, circle: false),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: StepWords('What should we tell you?')),
            const SizedBox(height: 12),
            Panel(
              radius: 20,
              children: [
                Builder(
                  builder: (row) => _Row(
                    key: const Key('notify-reminder-row'),
                    icon: 'clock',
                    label: 'Reading Reminder',
                    detail: _reminder ? 'Every day at ${clockTime(_at)}' : 'Once a day',
                    switchKey: const Key('notify-reminder'),
                    on: _reminder,
                    onSwitch: () => setState(() => _reminder = !_reminder),
                    textKey: const Key('notify-time'),
                    onText: _reminder ? () => _pickTime(row) : null,
                  ),
                ),
                _Row(
                  icon: 'book',
                  label: 'New Chapters',
                  detail: 'From web novels you follow',
                  switchKey: const Key('notify-chapters'),
                  on: _chapters,
                  onSwitch: () => setState(() => _chapters = !_chapters),
                ),
                _Row(
                  icon: 'cloud-download',
                  label: 'Backup Problems',
                  detail: 'Only if a backup fails',
                  switchKey: const Key('notify-backup'),
                  on: _backup,
                  onSwitch: () => setState(() => _backup = !_backup),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
    foot: [
      PillButton(key: const Key('ob-next'), label: _any ? 'Turn On Notifications' : 'Continue', height: 52, onTap: _save),
      if (_any) StepLink('Not Now', key: const Key('notify-skip'), quiet: true, onTap: () => _busy ? null : widget.onDone()),
    ],
  );
}

/// A notification as Android shows it.
class _Sample extends StatelessWidget {
  const _Sample({required this.title, required this.text, required this.when});

  final String title, text, when;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: Paper.panel,
      borderRadius: BorderRadius.circular(20),
      boxShadow: Paper.glassShadow,
    ),
    child: Row(
      spacing: 12,
      children: [
        ClipRRect(borderRadius: BorderRadius.circular(9), child: const SvgPictureAppIcon(size: 38)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.button),
              Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.footnote),
            ],
          ),
        ),
        Text(when, style: Txt.caption),
      ],
    ),
  );
}

/// Icon, words and a switch. With [onText] the words open something of their own; the switch is then apart.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.label,
    required this.detail,
    required this.switchKey,
    required this.on,
    required this.onSwitch,
    this.textKey,
    this.onText,
  });

  final String icon, label, detail;
  final Key switchKey;
  final Key? textKey;
  final bool on;
  final VoidCallback onSwitch;
  final VoidCallback? onText;

  @override
  Widget build(BuildContext context) {
    final words = Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 8, 11),
      child: Row(
        spacing: 12,
        children: [
          LetterTile('', size: 38, tint: true, child: BtIcon(icon, size: 20, color: Paper.accent)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Txt.body.copyWith(fontWeight: FontWeight.w600)),
                Text(detail, style: Txt.footnote.copyWith(color: onText == null ? null : Paper.accent)),
              ],
            ),
          ),
        ],
      ),
    );
    return Row(
      children: [
        Expanded(
          child: Semantics(
            button: onText != null,
            child: Pressable(key: textKey, onTap: onText ?? onSwitch, child: words),
          ),
        ),
        Semantics(
          label: label,
          toggled: on,
          child: Pressable(
            key: switchKey,
            onTap: onSwitch,
            child: Padding(padding: const EdgeInsets.fromLTRB(6, 16, 14, 16), child: BtSwitch(on: on)),
          ),
        ),
      ],
    );
  }
}
