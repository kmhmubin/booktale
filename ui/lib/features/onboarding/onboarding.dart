import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/updates.dart' show setUpdateSettings, updateSettings;
import '../../theme/components.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../library/found_books_page.dart';
import '../library/library_page.dart' show pickBookFiles;
import '../more/booktale_folder.dart' show chooseBooktaleFolder;
import '../recent/update_settings.dart' show UpdateSettingsCopy;
import 'notify_step.dart';
import 'restore.dart';
import 'step_parts.dart';

// The first launch (docs/superpowers/specs/2027-01-02-onboarding-design.md): Welcome, the folder their books are in, the
// books found there, notifications. Every page can be passed.

const _screen = MethodChannel('booktale/screen');

/// First launch: nothing set up yet. Someone who already has books never sees it.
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
class Onboarding extends StatefulWidget {
  const Onboarding({super.key, required this.onDone});

  final void Function({bool restored}) onDone;

  @override
  State<Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends State<Onboarding> {
  final _nav = GlobalKey<NavigatorState>();

  Future<void> _finish({bool restored = false}) async {
    await setAppPref(key: 'onboarded', value: 'yes');
    widget.onDone(restored: restored);
  }

  void _go(Widget page) => _nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => page));

  void _notify([String? book]) => _go(NotifyStep(book: book, onDone: _finish));

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) async {
      // Android's Back goes back a page here, and out of the app from the first.
      if (!didPop && !await _nav.currentState!.maybePop()) await SystemNavigator.pop();
    },
    child: Navigator(
      key: _nav,
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        builder: (_) => _Welcome(
          onStart: () => _go(
            _WhereStep(
              onSkip: _finish,
              onFiles: _notify,
              onFolder: () => _go(
                FoundBooksPage(
                  step: 2,
                  onDone: ({bool skipped = false, String? first}) => skipped ? _finish() : _notify(first),
                ),
              ),
            ),
          ),
          onRestore: () => _go(RestorePage(done: () => _finish(restored: true))),
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------- Welcome.

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onStart, required this.onRestore});

  final VoidCallback onStart, onRestore;

  @override
  Widget build(BuildContext context) => StepPage(
    key: const Key('ob-welcome'),
    back: false,
    banner: const ExcludeSemantics(child: _Shelf()),
    slivers: const [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(24, 48, 24, 0),
        sliver: SliverToBoxAdapter(
          child: StepWords(
            'A home for the books you own',
            text: 'EPUB, PDF, Kindle and more, together on one shelf. No account, no ads.',
            large: true,
          ),
        ),
      ),
    ],
    foot: [
      PillButton(key: const Key('ob-next'), label: 'Get Started', height: 52, onTap: onStart),
      StepLink('Restore a Backup', key: const Key('ob-restore'), onTap: onRestore),
    ],
  );
}

/// Golpo reading between books on a shelf, which runs past both edges.
class _Shelf extends StatelessWidget {
  const _Shelf();

  static const _paper = Color(0xFFFFF6E3);
  static const _left = [
    ('Middlewood', 0xFF3E4A3A, 170.0, 30.0, _paper, null),
    ('', 0xFF8A6530, 188.0, 38.0, _paper, Color(0xFFE8CF96)),
    ('Hollow Star', 0xFF16305C, 214.0, 40.0, Color(0xFFF4D77A), null),
    ('Letters Home', 0xFF6B7F63, 164.0, 26.0, _paper, null),
    ('Ember', 0xFF9C4128, 196.0, 30.0, _paper, Color(0xFFF0C9A8)),
  ];
  static const _right = [
    ('Tidebreaker', 0xFF2C6E74, 206.0, 38.0, Color(0xFFEAF6F4), null),
    ('Static Bloom', 0xFF571226, 178.0, 30.0, Color(0xFFF0C46A), null),
    ('Almanac', 0xFFE3D9C8, 222.0, 34.0, Color(0xFF1E1A15), Color(0xFF9C4128)),
    ('North', 0xFF465372, 184.0, 28.0, _paper, null),
    ('Paper Moon', 0xFFC07A5A, 200.0, 34.0, _paper, null),
  ];

  Widget _spine((String, int, double, double, Color, Color?) b) {
    final (title, color, height, width, ink, band) = b;
    Widget line() => Container(height: 3, color: band);
    return Container(
      width: width,
      height: height,
      margin: const EdgeInsets.symmetric(horizontal: 1),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
        color: Color(color),
      ),
      foregroundDecoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
        gradient: LinearGradient(
          colors: [Color(0x38000000), Color(0x24FFFFFF), Color(0x00000000), Color(0x33000000)],
          stops: [0, 0.28, 0.55, 1],
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        children: [
          if (band != null) line(),
          Expanded(
            child: RotatedBox(
              quarterTurns: 1,
              child: Center(
                child: Text(
                  title,
                  maxLines: 1,
                  textScaler: TextScaler.noScaling, // a picture
                  style: Txt.novelTitleS.copyWith(color: ink, height: 1),
                ),
              ),
            ),
          ),
          if (band != null) line(),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28),
    child: Column(
      children: [
        SizedBox(
          height: 224,
          child: ClipRect(
            child: LayoutBuilder(builder: (context, box) {
              // The same books again and again, as far as the screen is wide.
              final more = (box.maxWidth / 2 / 160).ceil();
              return OverflowBox(
              maxWidth: double.infinity,
              alignment: Alignment.bottomCenter,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < more; i++)
                    for (final b in i.isEven == more.isOdd ? _left : _right) _spine(b),
                  Transform.translate(
                    offset: const Offset(0, 11),
                    child: const SizedBox(
                      width: 124,
                      height: 158,
                      child: OverflowBox(maxWidth: 158, child: Golpo('Reading', size: 158, circle: false)),
                    ),
                  ),
                  for (var i = 0; i < more; i++)
                    for (final b in i.isEven ? _right : _left) _spine(b),
                ],
              ),
              );
            }),
          ),
        ),
        Container(
          height: 12,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFC9A77A), Color(0xFFC9A77A), Color(0xFFA98457)],
              stops: [0, 0.75, 0.75],
            ),
            boxShadow: [BoxShadow(color: Color(0x553C280F), blurRadius: 16, offset: Offset(0, 10), spreadRadius: -6)],
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------- Where are your books?

class _WhereStep extends StatefulWidget {
  const _WhereStep({required this.onSkip, required this.onFiles, required this.onFolder});

  final VoidCallback onSkip, onFiles, onFolder;

  @override
  State<_WhereStep> createState() => _WhereStepState();
}

class _WhereStepState extends State<_WhereStep> {
  var _busy = false;

  Future<void> _folder() async {
    if (await chooseBooktaleFolder(context, say: false) && mounted) widget.onFolder();
  }

  Future<void> _files() async {
    final added = await pickBookFiles(context, onStart: () => setState(() => _busy = true));
    if (!mounted) return;
    setState(() => _busy = false);
    if (added) widget.onFiles();
  }

  @override
  Widget build(BuildContext context) => StepPage(
    key: const Key('ob-folder'),
    step: 1,
    skip: 'Not Now',
    onSkip: widget.onSkip,
    slivers: [
      const SliverToBoxAdapter(child: FolderArt()),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
        sliver: SliverList.list(
          children: [
            StepWords(
              'Where are your books?',
              text: canPickFolder
                  ? 'Choose the folder they’re in. Booktale finds them, and adds new ones you put there later.'
                  : 'Choose the files to add. Booktale keeps its own copy of each.',
            ),
            if (canPickFolder) ...[
              const SizedBox(height: 18),
              const _Point('eye', 'Sees only the folder you choose'),
              const _Point('cloud-download', 'Keeps a daily backup there too'),
            ],
          ],
        ),
      ),
    ],
    foot: folderButtons(busy: _busy, onFolder: _folder, onFiles: _files),
  );
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.text);

  final String icon, text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      spacing: 12,
      children: [
        BtIcon(icon, size: 20, color: Paper.accent),
        Expanded(child: Text(text, style: Txt.subhead.copyWith(fontSize: 15, height: 20 / 15))),
      ],
    ),
  );
}

// ---------------------------------------------------------------- After the first web novel.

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
            child: StepLink('Not Now', key: Key('$key-no'), onTap: () => Navigator.of(context).pop(false)),
          ),
        ],
      ),
    );
  },
);
