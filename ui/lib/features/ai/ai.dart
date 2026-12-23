import 'dart:io' show File;

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../theme/components.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../../src/rust/api/ai.dart' show aiModels;
import '../more/settings_extras.dart'
    show AiProvidersPage, aiActive, aiModel, aiProvider, aiProviders, aiServiceName, aiTextServices, setAiModel, setAiProvider;
import '../more/settings_pages.dart' show SwitchRow;
import '../reader/chapter_image.dart' show ImageViewer;

/// AI helpers (Figma 2.27–2.41, 7.60). Keys live in AI Providers (settings_extras.dart); calls go through Rust
/// bt-core ai.rs. Recap, Who's Who and images are still screens that take their data (phase 2–4 of the AI spec).
// ponytail: nothing is stored yet; [AiBook.of] is empty and actions end at "isn't set up yet" (2.35, 2.37).

/// More › AI Features switches (7.60). All off by default (2.1b: no ✦ on the novel page).
const aiHelpers = ['recap', 'characters', 'images'];
bool aiHelperOn(String helper) => appPref(key: 'ai.$helper') == 'on';
bool get aiOn => aiHelpers.any(aiHelperOn);

enum AiKind { person, place, term }

/// One Who's Who entry (2.31, 2.32, 2.41).
class AiEntry {
  AiEntry({
    required this.name,
    required this.role,
    this.kind = AiKind.person,
    this.aka = const [],
    this.about = '',
    this.since = 1,
    this.relations = const [],
    this.keep = false,
  });

  String name, role, about;
  AiKind kind;
  List<String> aka;

  /// First chapter they appear in ("Chapter 1 onward").
  int since;

  /// (name, relation) — "Deruth Henituse · Father".
  List<(String, String)> relations;

  /// Keep my changes: the AI won't rewrite this entry.
  bool keep;
}

/// A picture made by the image provider (2.29, 2.38).
class AiImage {
  const AiImage({required this.title, required this.caption, required this.path, this.style = 'Storybook'});

  final String title, caption, path, style;
}

/// What the helpers know about one novel, up to where the reader is.
class AiBook {
  AiBook({this.recap = const [], this.lastChapter, this.whosWho, this.images = const []});

  /// The story so far (2.27), a paragraph each; empty until prepared (2.33).
  final List<String> recap;

  /// Recap of the last chapter read ("Recap only Chapter 507").
  final String? lastChapter;

  /// null until Who's Who is built (2.39).
  List<AiEntry>? whosWho;
  final List<AiImage> images;

  static AiBook of(int bookId) => AiBook(); // ponytail: the AI system fills this in later
}

/// A long job (2.34 recap, 2.40 Who's Who, 2.36 image): done of total, minutes left.
class AiJob {
  const AiJob({required this.done, required this.total, this.found = 0, this.minutesLeft});

  final int done, total, found;
  final int? minutesLeft;
}

/// Why a helper couldn't run (2.35, 2.37). Until providers exist it is always "not set up".
class AiProblem {
  const AiProblem(this.title, this.body);

  final String title, body;

  static const notSetUp = AiProblem('AI isn’t set up yet', 'Add a key in AI Providers to use it.');
  static const noImageProvider = AiProblem(
    'No image provider yet',
    'Image providers arrive in a later update. Try again then, or change the provider.',
  );
}

Widget _sparkleButton(String label, VoidCallback onTap, {Key? key}) => GestureDetector(
  key: key,
  onTap: onTap,
  child: Container(
    height: 48,
    decoration: BoxDecoration(color: Paper.inverse, borderRadius: BorderRadius.circular(24)),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        BtIcon('sparkles', size: 18, color: Paper.onInverse),
        const SizedBox(width: 8),
        Text(label, style: Txt.button.copyWith(color: Paper.onInverse)),
      ],
    ),
  ),
);

Widget _note(String text) => Padding(
  padding: const EdgeInsets.only(top: 12),
  child: Text(text, style: Txt.caption.copyWith(fontWeight: FontWeight.w400)),
);

/// Round initial (Figma "Character avatar"): accent letter on a tint circle.
class Initial extends StatelessWidget {
  const Initial(this.name, {super.key, this.size = 36});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
    child: Text(
      name.characters.firstOrNull?.toUpperCase() ?? '?',
      style: (size > 48 ? Txt.section : Txt.subhead).copyWith(color: Paper.accent, fontWeight: FontWeight.w600),
    ),
  );
}

/// The ✦ sheet (Figma 2.27 Recap, 2.28 Characters, 2.29 Images, states 2.33–2.36).
Future<void> showAiSheet(
  BuildContext context, {
  required int bookId,
  required String title,
  required int chaptersRead,
  required AiBook data,
  VoidCallback? onContinue,
  String continueLabel = 'Continue',
  int tab = 0,

  /// A picture being made (2.36).
  String? making,
}) {
  final tabs = [
    for (final (h, label) in [('recap', 'Recap'), ('characters', 'Characters'), ('images', 'Images')])
      if (aiHelperOn(h)) label,
  ];
  if (tabs.isEmpty) return Future.value();
  var at = tab.clamp(0, tabs.length - 1);
  var recapState = data.recap.isEmpty ? 'first' : 'ready'; // first, failed (2.35)
  return showBtSheet<void>(
    context,
    title: '',
    maxHeight: 0.8,
    header: (context, setState) => Row(
      children: [
        Expanded(
          child: Segments(labels: tabs, index: at, onChanged: (i) => setState(() => at = i)),
        ),
        const SizedBox(width: 10),
        GlassButton(
          key: const Key('ai-close'),
          icon: 'close',
          label: 'Close',
          size: 40,
          iconSize: 18,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    ),
    builder: (context, setState) => SingleChildScrollView(
      child: switch (tabs[at]) {
        'Recap' => _Recap(
          state: recapState,
          data: data,
          chaptersRead: chaptersRead,
          continueLabel: continueLabel,
          onContinue: onContinue == null
              ? null
              : () {
                  Navigator.of(context).pop();
                  onContinue();
                },
          onPrepare: () => setState(() => recapState = 'failed'),
          onNotNow: () => Navigator.of(context).pop(),
        ),
        'Characters' => _Characters(
          data: data,
          chaptersRead: chaptersRead,
          onWhosWho: () {
            Navigator.of(context).pop();
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => WhosWhoPage(title: title, chaptersRead: chaptersRead, data: data),
              ),
            );
          },
        ),
        _ => _Images(
          data: data,
          title: title,
          making: making,
          onCreate: () {
            Navigator.of(context).pop();
            showCreateImage(context, data: data);
          },
        ),
      },
    ),
  );
}

class _Recap extends StatelessWidget {
  const _Recap({
    required this.state,
    required this.data,
    required this.chaptersRead,
    required this.continueLabel,
    required this.onContinue,
    required this.onPrepare,
    required this.onNotNow,
  });

  final String state;
  final AiBook data;
  final int chaptersRead;
  final String continueLabel;
  final VoidCallback? onContinue;
  final VoidCallback onPrepare, onNotNow;

  @override
  Widget build(BuildContext context) {
    if (state == 'failed') return const AiUnavailable(problem: AiProblem.notSetUp);
    if (state == 'first' && chaptersRead == 0) {
      return Column(
        key: const Key('ai-recap-nothing'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          Text('Nothing to recap yet', style: Txt.section),
          const SizedBox(height: 8),
          Text(
            'Recaps cover the chapters you’ve read, never past them. Start reading and come back.',
            style: Txt.subhead.copyWith(color: Paper.fg2),
          ),
          if (onContinue != null) ...[const SizedBox(height: 18), PillButton(label: continueLabel, onTap: onContinue)],
        ],
      );
    }
    if (state == 'first') {
      // 2.33 Catch up on N chapters?
      return Column(
        key: const Key('ai-recap-first'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          Text('Catch up on $chaptersRead chapters?', style: Txt.section),
          const SizedBox(height: 8),
          Text(
            'Booktale will summarise the chapters you’ve read, once. After that, recaps are instant and free.',
            style: Txt.subhead.copyWith(color: Paper.fg2),
          ),
          const SizedBox(height: 16),
          Group(
            children: [
              for (final (icon, text) in [
                ('sparkles', 'Uses your AI provider’s free quota'),
                ('timer', 'A few minutes · you can keep reading'),
                ('alert', 'On a paid key, a few cents once'),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  child: Row(
                    children: [
                      BtIcon(icon, size: 18, color: Paper.fg2),
                      const SizedBox(width: 10),
                      Expanded(child: Text(text, style: Txt.subhead)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          _sparkleButton('Prepare Recap', onPrepare, key: const Key('ai-prepare')),
          const SizedBox(height: 6),
          Center(
            child: LinkButton(label: 'Not Now', onTap: onNotNow),
          ),
        ],
      );
    }
    // 2.27 The story so far
    return Column(
      key: const Key('ai-recap'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('The story so far', style: Txt.section),
        const SizedBox(height: 10),
        Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(13)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BtIcon('sparkles', size: 13, color: Paper.accent),
              const SizedBox(width: 6),
              Text('Chapters 1–$chaptersRead · No spoilers', style: Txt.caption.copyWith(color: Paper.accent)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (final p in data.recap)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(p, style: Txt.reading.copyWith(fontSize: 16, height: 24 / 16)),
          ),
        if (data.lastChapter != null)
          GestureDetector(
            key: const Key('ai-recap-last'),
            behavior: HitTestBehavior.opaque,
            onTap: () => showBtSheet<void>(
              context,
              title: 'Chapter $chaptersRead',
              builder: (_, _) => Text(data.lastChapter!, style: Txt.reading.copyWith(fontSize: 16, height: 1.5)),
            ),
            child: Row(
              children: [
                Text('Recap only Chapter $chaptersRead', style: Txt.subhead.copyWith(color: Paper.accent)),
                const SizedBox(width: 4),
                BtIcon('chev-right', size: 14, color: Paper.accent),
              ],
            ),
          ),
        if (onContinue != null) ...[
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: PillButton(label: continueLabel, onTap: onContinue),
          ),
        ],
        _note('Made by your AI provider from chapters you’ve read. It can get details wrong.'),
      ],
    );
  }
}

/// 2.35 Not Available: why, and what to do. 2.34's "Preparing" view is [AiProgress].
class AiUnavailable extends StatelessWidget {
  const AiUnavailable({super.key, required this.problem, this.onRetry});

  final AiProblem problem;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('ai-unavailable'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 4),
      Text(problem.title, style: Txt.section),
      const SizedBox(height: 8),
      Text(problem.body, style: Txt.subhead.copyWith(color: Paper.fg2)),
      const SizedBox(height: 18),
      Row(
        children: [
          PillButton(label: 'Try Again', padding: 22, onTap: onRetry ?? () => Navigator.of(context).pop()),
          const SizedBox(width: 10),
          Expanded(
            child: SoftButton(
              key: const Key('ai-change-provider'),
              label: 'Change Provider',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiHelpersPage())),
            ),
          ),
        ],
      ),
      _note('Other problems look the same: no internet, the service not answering, or a key that stopped working.'),
    ],
  );
}

/// 2.34 Preparing your recap, 2.40 Building Who's Who.
class AiProgress extends StatelessWidget {
  const AiProgress({super.key, required this.title, required this.body, required this.job, required this.onStop});

  final String title, body;
  final AiJob job;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('ai-progress'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: Txt.section, textAlign: TextAlign.center),
      const SizedBox(height: 16),
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: job.total == 0 ? null : job.done / job.total,
          minHeight: 6,
          color: Paper.accent,
          backgroundColor: Paper.selected,
        ),
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          Text('${job.done} of ${job.total} chapters', style: Txt.footnote),
          const Spacer(),
          if (job.minutesLeft case final m?)
            Text('About $m min left', style: Txt.footnote)
          else if (job.found > 0)
            Text('${job.found} names so far', style: Txt.footnote),
        ],
      ),
      const SizedBox(height: 14),
      Text(
        body,
        style: Txt.subhead.copyWith(color: Paper.fg2),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 16),
      Center(
        child: SoftButton(label: 'Stop', onTap: onStop),
      ),
    ],
  );
}

class _Search extends StatelessWidget {
  const _Search({required this.onChanged});

  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 40,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(color: Palette.of(context).fill, borderRadius: BorderRadius.circular(12)),
    child: Row(
      children: [
        BtIcon('search', size: 17, color: Paper.fg2),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            key: const Key('ai-search'),
            style: Txt.body,
            cursorColor: Paper.accent,
            decoration: InputDecoration(
              hintText: 'Search people, places, terms',
              hintStyle: Txt.body.copyWith(color: Paper.fg2),
              border: InputBorder.none,
              isDense: true,
            ),
            onChanged: onChanged,
          ),
        ),
      ],
    ),
  );
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, required this.onTap});

  final AiEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: Key('ai-entry-${entry.name}'),
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: SizedBox(
      height: 58,
      child: Row(
        children: [
          Initial(entry.name),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.name, style: Txt.headline, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(entry.role, style: Txt.footnote, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          BtIcon('chev-right', size: 15, color: Paper.fg2),
        ],
      ),
    ),
  );
}

String _kindLabel(AiKind k) => switch (k) {
  AiKind.person => 'People',
  AiKind.place => 'Places',
  AiKind.term => 'Terms',
};

/// 2.28 Characters tab: search, People / Places / Terms, the first few, See all in Who's Who.
class _Characters extends StatefulWidget {
  const _Characters({required this.data, required this.chaptersRead, required this.onWhosWho});

  final AiBook data;
  final int chaptersRead;
  final VoidCallback onWhosWho;

  @override
  State<_Characters> createState() => _CharactersState();
}

class _CharactersState extends State<_Characters> {
  var _kind = AiKind.person;
  var _q = '';

  @override
  Widget build(BuildContext context) {
    final all = widget.data.whosWho;
    if (all == null) {
      return _NotBuilt(chaptersRead: widget.chaptersRead, onOpen: widget.onWhosWho);
    }
    final q = _q.trim().toLowerCase();
    final shown = all.where((e) => q.isEmpty ? e.kind == _kind : e.name.toLowerCase().contains(q)).take(5).toList();
    return Column(
      key: const Key('ai-characters'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Search(onChanged: (v) => setState(() => _q = v)),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final k in AiKind.values) ...[
              ShelfChip(label: _kindLabel(k), selected: _kind == k, onTap: () => setState(() => _kind = k)),
              const SizedBox(width: 8),
            ],
          ],
        ),
        const SizedBox(height: 6),
        for (final e in shown)
          _EntryRow(
            entry: e,
            onTap: () => showCharacter(context, entry: e, chaptersRead: widget.chaptersRead),
          ),
        const SizedBox(height: 6),
        GestureDetector(
          key: const Key('ai-see-all'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onWhosWho,
          child: Row(
            children: [
              Text('See all ${all.length} in Who’s Who', style: Txt.subhead.copyWith(color: Paper.accent)),
              const SizedBox(width: 4),
              BtIcon('chev-right', size: 14, color: Paper.accent),
            ],
          ),
        ),
        _note('Up to Chapter ${widget.chaptersRead} · updated as you read.'),
      ],
    );
  }
}

/// Characters before Who's Who is built: points at 2.39.
class _NotBuilt extends StatelessWidget {
  const _NotBuilt({required this.chaptersRead, required this.onOpen});

  final int chaptersRead;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('ai-characters-none'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('No Who’s Who yet', style: Txt.section),
      const SizedBox(height: 8),
      Text(
        'Build it once from the chapters you’ve read, and people, places and terms show here.',
        style: Txt.subhead.copyWith(color: Paper.fg2),
      ),
      const SizedBox(height: 18),
      _sparkleButton('Open Who’s Who', onOpen, key: const Key('ai-open-whos-who')),
    ],
  );
}

/// 2.29 Images tab (2.36 while one is being made).
class _Images extends StatelessWidget {
  const _Images({required this.data, required this.title, required this.onCreate, this.making});

  final AiBook data;
  final String title;
  final VoidCallback onCreate;

  /// Name of the picture being made (2.36 "Painting… about 30 s").
  final String? making;

  @override
  Widget build(BuildContext context) {
    Widget card(Widget image, String name, String caption, {VoidCallback? onTap, Key? key}) => GestureDetector(
      key: key,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 0.85,
            child: ClipRRect(borderRadius: BorderRadius.circular(16), child: image),
          ),
          const SizedBox(height: 6),
          Text(name, style: Txt.subhead.copyWith(fontWeight: FontWeight.w600), maxLines: 1),
          Text(caption, style: Txt.caption, maxLines: 1),
        ],
      ),
    );
    final cards = [
      if (making != null)
        card(
          Container(
            color: Paper.selected,
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LoadingDot(),
                const SizedBox(height: 8),
                Text('Painting… about 30 s', style: Txt.caption),
              ],
            ),
          ),
          making!,
          '',
          key: const Key('ai-image-making'),
        ),
      for (final (i, img) in data.images.indexed)
        card(
          Image.file(
            File(img.path),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(color: Paper.selected),
          ),
          img.title,
          img.caption,
          key: Key('ai-image-$i'),
          onTap: () => showAiImage(context, image: img),
        ),
    ];
    return Column(
      key: const Key('ai-images'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (cards.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              'Pictures of characters, places and moments from $title show here.',
              style: Txt.subhead.copyWith(color: Paper.fg2),
            ),
          )
        else
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 0.68,
            children: cards,
          ),
        const SizedBox(height: 12),
        _sparkleButton('Create Image', onCreate, key: const Key('ai-create-image')),
        _note('Made with your image provider · saved on this device only.'),
      ],
    );
  }
}

/// 2.30 Create Image (2.37 when it fails).
Future<void> showCreateImage(BuildContext context, {required AiBook data, AiEntry? subject}) {
  var kind = 0; // Character, Place, Moment
  var style = 'Storybook';
  var who = subject ?? data.whosWho?.firstOrNull;
  final about = TextEditingController(text: who?.about ?? '');
  AiProblem? problem;
  return showBtSheet<void>(
    context,
    title: '',
    header: (context, _) => Row(
      children: [
        Expanded(child: Text('Create Image', style: Txt.section)),
        GlassButton(icon: 'close', label: 'Close', size: 40, iconSize: 18, onTap: () => Navigator.of(context).pop()),
      ],
    ),
    builder: (context, setState) {
      final choices = [
        for (final e in data.whosWho ?? <AiEntry>[])
          if (e.kind == (kind == 1 ? AiKind.place : AiKind.person)) e,
      ];
      return SingleChildScrollView(
        child: Column(
          key: const Key('ai-create'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Segments(
              labels: const ['Character', 'Place', 'Moment'],
              index: kind,
              onChanged: (i) => setState(() => kind = i),
            ),
            const SizedBox(height: 12),
            if (kind < 2 && who != null)
              Builder(
                builder: (row) => GestureDetector(
                  onTap: choices.length < 2
                      ? null
                      : () async {
                          final e = await showPopover<AiEntry>(
                            context,
                            anchor: rectOf(row),
                            items: (c) => [
                              for (final e in choices) MenuRow(label: e.name, onTap: () => Navigator.of(c).pop(e)),
                            ],
                          );
                          if (e != null) {
                            setState(() {
                              who = e;
                              about.text = e.about;
                            });
                          }
                        },
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Palette.of(context).fill, borderRadius: BorderRadius.circular(16)),
                    child: Row(
                      children: [
                        Initial(who!.name),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(who!.name, style: Txt.headline),
                              Text('From Who’s Who', style: Txt.caption),
                            ],
                          ),
                        ),
                        BtIcon('chev-down', size: 16, color: Paper.fg2),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Text('Description', style: Txt.footnote),
            const SizedBox(height: 6),
            _Field(controller: about, lines: 3, fieldKey: const Key('ai-create-about')),
            const SizedBox(height: 12),
            Text('Style', style: Txt.footnote),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in ['Storybook', 'Watercolour', 'Ink sketch', 'Anime'])
                  ShelfChip(label: s, selected: style == s, onTap: () => setState(() => style = s)),
              ],
            ),
            const SizedBox(height: 16),
            if (problem != null) ...[
              Container(
                key: const Key('ai-create-failed'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(14)),
                child: Text(problem!.body, style: Txt.subhead),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: SoftButton(
                      label: 'Change Provider', // "Change Image Provider" in Figma; cut off on 360 dp phones
                      onTap: () =>
                          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiHelpersPage())),
                    ),
                  ),
                  const SizedBox(width: 10),
                  PillButton(label: 'Try Again', padding: 20, onTap: () => setState(() => problem = null)),
                ],
              ),
            ] else
              _sparkleButton(
                'Create',
                () => setState(() => problem = AiProblem.noImageProvider),
                key: const Key('ai-create-go'),
              ),
            _note('Only this description is sent to your image provider, never chapter text.'),
          ],
        ),
      );
    },
  ); // ponytail: controllers left to GC; disposing on close breaks the sheet's exit animation
}

class _Field extends StatelessWidget {
  const _Field({required this.controller, this.lines = 1, this.fieldKey});

  final TextEditingController controller;
  final int lines;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(color: Palette.of(context).fill, borderRadius: BorderRadius.circular(14)),
    child: TextField(
      key: fieldKey,
      controller: controller,
      minLines: lines,
      maxLines: lines + 3,
      style: Txt.body,
      cursorColor: Paper.accent,
      decoration: const InputDecoration(border: InputBorder.none, isDense: true),
    ),
  );
}

/// 2.38 Image viewer: Save, Set as Cover, For Character, Create Again, Delete.
Future<void> showAiImage(BuildContext context, {required AiImage image}) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    opaque: false,
    pageBuilder: (_, _, _) => ImageViewer(
      path: image.path,
      title: image.title,
      subtitle: '${image.style} · made with your image provider',
      actions: [
        // ponytail: Set as Cover / For Character / Create Again / Delete wait for the AI system's image store.
        ('cover', 'book', 'Set as Cover', null),
        ('character', 'users', 'For Character', null),
        ('again', 'sparkles', 'Create Again', null),
        ('delete', 'delete', 'Delete', null),
      ],
    ),
  ),
);

/// 2.32 Character sheet; Edit opens 2.41.
Future<void> showCharacter(BuildContext context, {required AiEntry entry, required int chaptersRead}) =>
    showBtSheet<void>(
      context,
      title: '',
      maxHeight: 0.8,
      header: (context, setState) => Row(
        children: [
          const Spacer(),
          LinkButton(
            label: 'Edit',
            onTap: () async {
              await showEditCharacter(context, entry: entry);
              setState(() {});
            },
          ),
          const SizedBox(width: 8),
          GlassButton(icon: 'close', label: 'Close', size: 40, iconSize: 18, onTap: () => Navigator.of(context).pop()),
        ],
      ),
      builder: (context, _) => SingleChildScrollView(
        child: Column(
          key: const Key('ai-character'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Initial(entry.name, size: 56),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.name, style: Txt.novelTitleL.copyWith(fontSize: 24)),
                      Text('${entry.role} · Chapter ${entry.since} onward', style: Txt.footnote),
                    ],
                  ),
                ),
              ],
            ),
            if (entry.aka.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Also called ${entry.aka.map((a) => a.contains(' ') ? '“$a”' : a).join(', ')}', style: Txt.footnote),
            ],
            if (entry.about.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(entry.about, style: Txt.reading.copyWith(fontSize: 16, height: 24 / 16)),
            ],
            if (entry.relations.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Relationships', style: Txt.footnote),
              const SizedBox(height: 8),
              Group(
                children: [
                  for (final (name, rel) in entry.relations)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          Initial(name, size: 28),
                          const SizedBox(width: 10),
                          Expanded(child: Text(name, style: Txt.subhead)),
                          Text(rel, style: Txt.caption),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(13)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BtIcon('eye', size: 13, color: Paper.accent),
                  const SizedBox(width: 6),
                  Text('Only what you know by Chapter $chaptersRead', style: Txt.caption.copyWith(color: Paper.accent)),
                ],
              ),
            ),
          ],
        ),
      ),
    );

/// 2.41 Edit Character. Changes stay on [entry]; Delete pops 'delete'.
Future<String?> showEditCharacter(BuildContext context, {required AiEntry entry}) {
  final name = TextEditingController(text: entry.name);
  final aka = TextEditingController(text: entry.aka.join(', '));
  final about = TextEditingController(text: entry.about);
  var kind = entry.kind;
  var keep = entry.keep;
  return showBtSheet<String>(
    context,
    title: 'Edit Character',
    maxHeight: 0.9,
    confirmKey: const Key('ai-edit-done'),
    onConfirm: (context) async {
      if (name.text.trim().isEmpty) return;
      entry
        ..name = name.text.trim()
        ..aka = [
          for (final a in aka.text.split(','))
            if (a.trim().isNotEmpty) a.trim(),
        ]
        ..about = about.text.trim()
        ..kind = kind
        ..keep = keep;
      Navigator.of(context).pop('saved');
    },
    builder: (context, setState) => SingleChildScrollView(
      child: Column(
        key: const Key('ai-edit'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Name', style: Txt.footnote),
          const SizedBox(height: 6),
          _Field(controller: name, fieldKey: const Key('ai-edit-name')),
          const SizedBox(height: 12),
          Text('Also called', style: Txt.footnote),
          const SizedBox(height: 6),
          _Field(controller: aka),
          const SizedBox(height: 12),
          Text('Type', style: Txt.footnote),
          const SizedBox(height: 6),
          Segments(
            labels: const ['Person', 'Place', 'Term'],
            index: kind.index,
            onChanged: (i) => setState(() => kind = AiKind.values[i]),
          ),
          const SizedBox(height: 12),
          Text('Description', style: Txt.footnote),
          const SizedBox(height: 6),
          _Field(controller: about, lines: 3),
          const SizedBox(height: 12),
          Group(
            children: [
              SwitchRow(
                label: 'Keep my changes',
                detail: 'The AI won’t change this entry',
                on: keep,
                onTap: () => setState(() => keep = !keep),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              key: const Key('ai-edit-delete'),
              onPressed: () => Navigator.of(context).pop('delete'),
              child: Text('Delete Character', style: Txt.body.copyWith(color: Paper.danger)),
            ),
          ),
        ],
      ),
    ),
  ); // controllers left to GC, as in showCreateImage
}

/// 2.31 Who's Who (2.39 not built yet, 2.40 building).
class WhosWhoPage extends StatefulWidget {
  const WhosWhoPage({super.key, required this.title, required this.chaptersRead, required this.data, this.building});

  final String title;
  final int chaptersRead;
  final AiBook data;

  /// 2.40, while the AI reads.
  final AiJob? building;

  @override
  State<WhosWhoPage> createState() => _WhosWhoPageState();
}

class _WhosWhoPageState extends State<WhosWhoPage> {
  AiKind? _kind; // null = All
  var _q = '';
  var _failed = false;

  @override
  Widget build(BuildContext context) {
    final all = widget.data.whosWho;
    final q = _q.trim().toLowerCase();
    final shown = [
      for (final e in all ?? <AiEntry>[])
        if ((_kind == null || e.kind == _kind) && (q.isEmpty || e.name.toLowerCase().contains(q))) e,
    ];
    final sub = '${widget.title} · up to Chapter ${widget.chaptersRead}';
    return TitlePage(
      key: const Key('whos-who'),
      children: [
        pageTitle('Who’s Who', sub),
        if (widget.building case final job?)
          Padding(
            padding: const EdgeInsets.only(top: 60),
            child: AiProgress(
              title: 'Building Who’s Who',
              body: 'Reading your finished chapters for people, places and terms. Nothing past where you are.',
              job: job,
              onStop: () => Navigator.of(context).pop(),
            ),
          )
        else if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: AiUnavailable(problem: AiProblem.notSetUp, onRetry: () => setState(() => _failed = false)),
          )
        else if (all == null) ...[
          // 2.39
          const SizedBox(height: 24),
          const Center(child: Golpo('Search', size: 120)),
          const SizedBox(height: 16),
          Text('Build Who’s Who', style: Txt.section, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(
            'Booktale reads the chapters you’ve finished and keeps a list of people, places and terms. '
            'Nothing past where you are.',
            style: Txt.subhead.copyWith(color: Paper.fg2),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          _sparkleButton(
            'Build from ${widget.chaptersRead} Chapters',
            () => setState(() => _failed = true),
            key: const Key('whos-who-build'),
          ),
          const SizedBox(height: 10),
          Text(
            'Uses your AI provider once. A few cents on a paid key, or your free quota.',
            style: Txt.caption.copyWith(fontWeight: FontWeight.w400),
            textAlign: TextAlign.center,
          ),
        ] else ...[
          _Search(onChanged: (v) => setState(() => _q = v)),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ShelfChip(
                  label: 'All · ${all.length}',
                  selected: _kind == null,
                  onTap: () => setState(() => _kind = null),
                ),
                for (final k in AiKind.values) ...[
                  const SizedBox(width: 8),
                  ShelfChip(
                    label: '${_kindLabel(k)} · ${all.where((e) => e.kind == k).length}',
                    selected: _kind == k,
                    onTap: () => setState(() => _kind = k),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 6),
          for (final e in shown)
            _EntryRow(
              entry: e,
              onTap: () async {
                await showCharacter(context, entry: e, chaptersRead: widget.chaptersRead);
                if (mounted) setState(() {});
              },
            ),
          pageNote('Up to Chapter ${widget.chaptersRead} · updated as you read. Tap a name to edit it.'),
        ],
      ],
    );
  }
}

/// More › AI Features (Figma 7.60): helper and AI Picks switches, and which provider and model they use.
class AiHelpersPage extends StatefulWidget {
  const AiHelpersPage({super.key});

  @override
  State<AiHelpersPage> createState() => _AiHelpersPageState();
}

/// More › AI (7.60): which helpers are on and what they use. Keys live in AI Providers.
class _AiHelpersPageState extends State<AiHelpersPage> {
  Future<void> _flip(String key) async {
    await setAppPref(key: key, value: appPref(key: key) == 'on' ? 'off' : 'on');
    if (mounted) setState(() {});
  }

  Future<void> _providers() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiProvidersPage()));
    if (mounted) setState(() {});
  }

  Future<void> _chooseProvider() async {
    final saved = aiTextServices.where(aiProviders().containsKey).toList();
    final v = await showBtSheet<String>(
      context,
      title: 'Provider',
      builder: (context, _) => Panel(
        indent: 16,
        children: [
          for (final id in saved)
            OptionRow(
              key: Key('ai-use-$id'),
              label: aiServiceName(id),
              trailing: id == aiProvider ? BtIcon('tick', color: Paper.accent) : const SizedBox(),
              onTap: () => Navigator.of(context).pop(id),
            ),
          OptionRow(
            key: const Key('ai-use-add'),
            label: 'Add Key in AI Providers',
            color: Paper.accent,
            onTap: () => Navigator.of(context).pop(''),
          ),
        ],
      ),
    );
    if (v == null || !mounted) return;
    v.isEmpty ? await _providers() : await setAiProvider(v);
    if (mounted) setState(() {});
  }

  Future<void> _chooseModel() async {
    final a = await aiActive();
    if (!mounted) return;
    if (a == null) return _providers();
    List<String> ids;
    try {
      ids = await aiModels(service: a.service, key: a.key);
    } catch (e) {
      if (mounted) Toast.show(context, '$e', icon: 'alert');
      return;
    }
    if (!mounted) return;
    final v = await showBtSheet<String>(
      context,
      title: 'Model',
      maxHeight: 0.8,
      builder: (context, _) => SingleChildScrollView(
        child: Panel(
          indent: 16,
          children: [
            for (final m in ids)
              OptionRow(
                key: Key('ai-model-$m'),
                label: m,
                trailing: m == a.model ? BtIcon('tick', color: Paper.accent) : const SizedBox(),
                onTap: () => Navigator.of(context).pop(m),
              ),
          ],
        ),
      ),
    );
    if (v == null) return;
    await setAiModel(a.service, v);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final provider = aiProvider;
    return TitlePage(
      key: const Key('ai-helpers'),
      children: [
        pageTitle('AI Features', 'Optional help, chosen by you. Off until you turn it on, and never shows anything past where you are.'),
        pageLabel('Features'),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            for (final (key, label, detail) in [
              ('ai.recap', 'Recap', 'The story so far and chapter recaps'),
              ('ai.characters', 'Characters', 'People, places and terms as you meet them'),
              ('ai.images', 'Images', 'Pictures of characters, places and moments'),
              ('ai.picks', 'AI Picks', 'Extra picks on For You'),
            ])
              SwitchRow(
                key: Key('ai-helper-${key.substring(3)}'),
                label: label,
                detail: detail,
                on: appPref(key: key) == 'on',
                onTap: () => _flip(key),
              ),
          ],
        ),
        pageLabel('Uses'),
        Panel(
          indent: 16,
          radius: 20,
          children: [
            OptionRow(
              key: const Key('ai-uses-provider'),
              label: 'Provider',
              trailing: Text(provider == null ? 'None' : aiServiceName(provider), style: Txt.body.copyWith(color: Paper.fg2)),
              onTap: provider == null ? _providers : _chooseProvider,
            ),
            if (provider != null)
              OptionRow(
                key: const Key('ai-uses-model'),
                label: 'Model',
                trailing: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: Text(aiModel(provider), overflow: TextOverflow.ellipsis, style: Txt.body.copyWith(color: Paper.fg2)),
                ),
                onTap: _chooseModel,
              ),
            OptionRow(
              key: const Key('ai-uses-images'),
              label: 'Images',
              trailing: Text('AI Horde', style: Txt.body.copyWith(color: Paper.fg2)),
            ),
          ],
        ),
        pageNote(
          'AI Picks sends the titles and genres of novels in your library. Recap and Characters send the text of chapters '
          'you’ve read. Images send only the picture’s description to AI Horde. Keys stay on this device.',
        ),
      ],
    );
  }
}
