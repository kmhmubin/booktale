import 'dart:io' show File;
import 'dart:typed_data' show Uint32List;

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../src/rust/api/sources.dart' show novelSetCover;
import '../../theme/components.dart';
import '../../theme/faq.dart';
import '../more/settings_help.dart' show aiFaq;
import '../../theme/loading_cat.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../../src/rust/api/ai.dart'
    show
        AiJobState,
        LoreEntry,
        aiBook,
        aiBuild,
        aiForget,
        aiImageCreate,
        aiImageDelete,
        aiImageFor,
        aiJob,
        aiLoreDelete,
        aiLoreSave,
        aiModels,
        aiStop;
import '../more/settings_extras.dart'
    show
        AddProviderPage,
        ProviderTile,
        aiActive,
        aiModel,
        aiProvider,
        aiDoesLabel,
        aiProviders,
        aiServiceName,
        aiServices,
        openProvider,
        aiTextServices,
        setAiModel,
        setAiProvider;
import '../../src/rust/api/tts.dart' show listenSettings;
import '../listen/listen.dart' show listening;
import '../listen/local_voice_page.dart' show localInstalled, localModels;
import '../listen/voice_page.dart' show VoicePage, voiceKind;
import '../more/settings_parts.dart';
import '../reader/chapter_image.dart' show ImageViewer;

/// AI helpers (Figma 2.27–2.41, 7.60). Keys live in settings_extras.dart; text calls go through
/// Rust bt-core ai.rs, what they make is kept by lore.rs (bt-ffi api/ai.rs runs the building job), pictures come
/// from AI Horde (horde.rs). Everything is bounded by the chapters read so far.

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
    this.id = 0,
    this.bookId = 0,
    this.kind = AiKind.person,
    this.aka = const [],
    this.about = '',
    this.since = 1,
    this.relations = const [],
    this.chapters = const [],
    this.keep = false,
    this.picture,
  });

  factory AiEntry.of(int bookId, LoreEntry e, String? picture) => AiEntry(
    id: e.id,
    bookId: bookId,
    name: e.name,
    role: e.role,
    kind: AiKind.values.firstWhere((k) => k.name == e.kind, orElse: () => AiKind.person),
    aka: e.aka,
    about: e.about,
    since: e.since,
    relations: [for (final r in e.relations) (r.name, r.relation)],
    chapters: e.chapters,
    keep: e.keep,
    picture: picture,
  );

  final int id, bookId;
  String name, role, about;
  AiKind kind;
  List<String> aka;

  /// First chapter they appear in ("Chapter 1 onward").
  int since;

  /// Appears with: (name, "12 chapters together"), worked out from shared chapters, never written by the AI.
  List<(String, String)> relations;

  /// Chapters it appears in (Who's Who's graph links), in order.
  final List<int> chapters;

  /// Keep my changes: the AI won't rewrite this entry.
  bool keep;

  /// Portrait picked with "For Character" (2.38).
  final String? picture;

  /// Saved as edited; the reader's edits are what Keep my changes protects.
  Future<void> save() => aiLoreSave(
    bookId: bookId,
    entry: LoreEntry(
      id: id,
      name: name,
      kind: kind.name,
      role: role,
      aka: aka,
      about: about,
      since: since,
      chapters: Uint32List.fromList(chapters),
      relations: const [],
      keep: keep,
    ),
  );
}

/// A picture made by the image provider (2.29, 2.38).
class AiImage {
  const AiImage({
    required this.title,
    required this.caption,
    required this.path,
    this.id = 0,
    this.style = 'Storybook',
    this.subject,
  });

  final int id;
  final String title, caption, path, style;
  final String? subject;
}

/// What the helpers know about one novel, up to where the reader is.
class AiBook {
  AiBook({
    this.bookId = 0,
    this.chaptersRead = 0,
    this.recap = const [],
    this.recapUpto = 0,
    this.pending = 0,
    this.earlier = 0,
    this.fromChapter = 0,
    this.toUnlock = 0,
    this.lastChapter,
    this.whosWho,
    this.images = const [],
  });

  final int bookId;

  /// Chapters the helpers may use: read so far (bt-core lore.rs ai_read_chapters).
  final int chaptersRead;

  /// The story so far (2.27), a paragraph each; empty until prepared (2.33).
  final List<String> recap;

  /// Chapters [recap] covers; behind [chaptersRead] once the reader reads on.
  final int recapUpto;

  /// Recent read chapters not summarised yet; [earlier] read ones before the first build's window (lore.rs WINDOW).
  final int pending, earlier;

  /// First chapter summarised: recaps cover [fromChapter]–[recapUpto].
  final int fromChapter;

  /// Chapters left to read before Recap and Who's Who start (lore.rs MIN_READ: 5, or the whole novel if shorter).
  final int toUnlock;

  /// Recap of the last chapter read ("Recap only Chapter 507").
  final String? lastChapter;

  /// null until Who's Who is built (2.39).
  List<AiEntry>? whosWho;
  final List<AiImage> images;

  static AiBook of(int bookId) {
    try {
      final d = aiBook(bookId: bookId);
      final images = [
        for (final p in d.images)
          AiImage(id: p.id, title: p.title, caption: p.caption, path: p.path, style: p.style, subject: p.subject),
      ];
      String? portrait(String name) => images.where((i) => i.subject == name).firstOrNull?.path;
      return AiBook(
        bookId: bookId,
        chaptersRead: d.chaptersRead,
        recap: d.recap,
        recapUpto: d.recapUpto,
        pending: d.pending,
        earlier: d.earlier,
        fromChapter: d.fromChapter,
        toUnlock: d.toUnlock,
        lastChapter: d.lastChapter?.isEmpty ?? true ? null : d.lastChapter,
        whosWho: d.whosWho == null ? null : [for (final e in d.whosWho!) AiEntry.of(bookId, e, portrait(e.name))],
        images: images,
      );
    } on Object {
      return AiBook(bookId: bookId); // library not open (tests) or the book is gone
    }
  }
}

/// A long job (2.34 recap, 2.40 Who's Who, 2.36 image): done of total, minutes left.
class AiJob {
  const AiJob({required this.done, required this.total, this.found = 0, this.minutesLeft});

  AiJob.of(AiJobState s) : this(done: s.done, total: s.total, found: s.found);

  final int done, total, found;
  final int? minutesLeft;
}

/// Why a helper couldn't run (2.35, 2.37).
class AiProblem {
  const AiProblem(this.title, this.body);

  final String title, body;

  static const notSetUp = AiProblem('AI isn’t set up yet', 'Add a provider in Settings › AI to use it.');
}

/// Run the building job for [bookId] (summaries, Who's Who, the story so far) and report progress until it ends.
/// Returns why it stopped, or null when it finished (or was stopped). A job already running is joined, not
/// restarted, so closing and reopening a sheet just watches it again.
/// [earlier] also reads chapters before the latest 30 ("Read Earlier Chapters").
Future<AiProblem?> runAiBuild(int bookId, String title, void Function(AiJob) onProgress, {bool earlier = false}) async {
  if (aiJob(bookId: bookId)?.running != true) {
    final a = await aiActive();
    if (a == null) return AiProblem.notSetUp;
    aiBuild(bookId: bookId, title: title, service: a.service, key: a.key, model: a.model, earlier: earlier).ignore();
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
  while (true) {
    final s = aiJob(bookId: bookId);
    if (s == null) return null;
    onProgress(AiJob.of(s));
    if (!s.running) return s.error == null ? null : AiProblem('Couldn’t finish', s.error!);
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

final _catchUpFailed = <int, DateTime>{};

/// Quiet update as you read: once [BATCH] or more read chapters wait, summarise them in the background (one small
/// request per 5 chapters). Only with Recap or Characters on, only after the reader built once themselves (the first
/// build is their choice), and not within 30 minutes of a failure.
Future<void> aiCatchUp(int bookId, String title) async {
  if (!aiHelperOn('recap') && !aiHelperOn('characters')) return;
  if (aiJob(bookId: bookId)?.running == true) return;
  final failed = _catchUpFailed[bookId];
  if (failed != null && DateTime.now().difference(failed) < const Duration(minutes: 30)) return;
  final d = AiBook.of(bookId);
  if (d.fromChapter == 0 || d.pending < 5) return;
  if (await runAiBuild(bookId, title, (_) {}) != null) _catchUpFailed[bookId] = DateTime.now();
}

/// "3, 7, 12–15": chapter numbers as short ranges.
String chapterRanges(List<int> chapters) {
  final out = <String>[];
  for (var i = 0; i < chapters.length; i++) {
    final start = chapters[i];
    while (i + 1 < chapters.length && chapters[i + 1] == chapters[i] + 1) {
      i++;
    }
    out.add(start == chapters[i] ? '$start' : '$start–${chapters[i]}');
  }
  return out.length > 6 ? '${out.take(6).join(', ')} and ${out.length - 6} more' : out.join(', ');
}

/// "Read 3 more chapters first": shown instead of a build button while [AiBook.toUnlock] > 0.
String readMoreFirst(int n, String what) =>
    'Read $n more chapter${n == 1 ? '' : 's'} first. $what needs a few chapters to get things right.';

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
  child: Text(text, style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)])),
);

/// Round initial (Figma "Character avatar"): accent letter on a tint circle.
class Initial extends StatelessWidget {
  const Initial(this.name, {super.key, this.size = 36, this.picture});

  final String name;
  final double size;

  /// Portrait from "For Character" (2.38), shown instead of the letter.
  final String? picture;

  @override
  Widget build(BuildContext context) => picture != null
      ? ClipOval(
          child: Image.file(
            File(picture!),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Initial(name, size: size),
          ),
        )
      : Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
          child: Text(
            name.characters.firstOrNull?.toUpperCase() ?? '?',
            style: (size > 48 ? Txt.section : Txt.subhead).copyWith(color: Paper.accent, fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)]),
          ),
        );
}

/// The ✦ sheet (Figma 2.27 Recap, 2.28 Characters, 2.29 Images, states 2.33–2.36). [chaptersRead] is only a
/// fallback: what the helpers may use comes from [AiBook.chaptersRead].
Future<void> showAiSheet(
  BuildContext context, {
  required int bookId,
  required String title,
  required int chaptersRead,
  required AiBook data,
  VoidCallback? onContinue,
  String continueLabel = 'Continue',
  int tab = 0,
}) {
  final tabs = [
    for (final (h, label) in [('recap', 'Recap'), ('characters', 'Characters'), ('images', 'Images')])
      if (aiHelperOn(h)) label,
  ];
  if (tabs.isEmpty) return Future.value();
  var at = tab.clamp(0, tabs.length - 1);
  final read = data.chaptersRead > 0 ? data.chaptersRead : chaptersRead;
  var recapState = data.recap.isEmpty ? 'first' : 'ready'; // first, preparing (2.34), failed (2.35), ready
  AiProblem? problem;
  var job = const AiJob(done: 0, total: 0);
  var open = true;
  StateSetter? sheetState;
  void update(VoidCallback f) => open ? sheetState?.call(f) : f();

  Future<void> prepare({bool earlier = false}) async {
    update(() => recapState = 'preparing');
    final p = await runAiBuild(bookId, title, (j) => update(() => job = j), earlier: earlier);
    final fresh = AiBook.of(bookId);
    update(() {
      data = fresh;
      problem = p;
      recapState = p != null ? 'failed' : (fresh.recap.isEmpty ? 'first' : 'ready');
    });
  }

  // Read on since the last recap: bring it up to date (only the new chapters are sent).
  if (aiHelperOn('recap') && data.recap.isNotEmpty && data.recapUpto < read) {
    runAiBuild(bookId, title, (_) {}).then((p) {
      if (p == null) update(() => data = AiBook.of(bookId));
    }).ignore();
  }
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
    builder: (context, setState) {
      sheetState = setState;
      return SingleChildScrollView(
        child: switch (tabs[at]) {
          'Recap' =>
            recapState == 'preparing'
                ? AiProgress(
                    title: 'Preparing Your Recap',
                    body: 'Summarising chapters you’ve read. You can close this and keep reading.',
                    job: job,
                    onStop: () => aiStop(bookId: bookId),
                  )
                : _Recap(
                    state: recapState,
                    problem: problem,
                    data: data,
                    chaptersRead: read,
                    continueLabel: continueLabel,
                    onContinue: onContinue == null
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            onContinue();
                          },
                    onPrepare: prepare,
                    onEarlier: () => prepare(earlier: true),
                    onNotNow: () => Navigator.of(context).pop(),
                  ),
          'Characters' => _Characters(
            data: data,
            chaptersRead: read,
            onWhosWho: () {
              Navigator.of(context).pop();
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => WhosWhoPage(title: title, chaptersRead: read, data: data),
                ),
              );
            },
          ),
          _ => _Images(
            data: data,
            title: title,
            onCreate: () {
              Navigator.of(context).pop();
              showCreateImage(context, data: data);
            },
          ),
        },
      );
    },
  ).whenComplete(() => open = false);
}

class _Recap extends StatelessWidget {
  const _Recap({
    required this.state,
    this.problem,
    required this.data,
    required this.chaptersRead,
    required this.continueLabel,
    required this.onContinue,
    required this.onPrepare,
    this.onEarlier,
    required this.onNotNow,
  });

  final String state;
  final AiProblem? problem;
  final AiBook data;
  final int chaptersRead;
  final String continueLabel;
  final VoidCallback? onContinue;
  final VoidCallback onPrepare, onNotNow;

  /// Read Earlier Chapters: the read chapters before the first build's latest 30.
  final VoidCallback? onEarlier;

  @override
  Widget build(BuildContext context) {
    if (state == 'failed') return AiUnavailable(problem: problem ?? AiProblem.notSetUp, onRetry: onPrepare);
    if (state == 'first' && (chaptersRead == 0 || data.toUnlock > 0)) {
      return Column(
        key: const Key('ai-recap-nothing'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          Text('Nothing to recap yet', style: Txt.section),
          const SizedBox(height: 8),
          Text(
            data.toUnlock > 0
                ? readMoreFirst(data.toUnlock, 'A recap')
                : 'Recaps cover only chapters you’ve read. Start reading to get one.',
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
          Text('Catch up on ${data.pending > 0 ? data.pending : chaptersRead} chapters?', style: Txt.section),
          const SizedBox(height: 8),
          Text(
            data.earlier > 0
                ? 'Booktale summarises the latest chapters you’ve read once, then keeps up as you read. You can add '
                      'the ${data.earlier} earlier ones later.'
                : 'Booktale summarises your read chapters once, then keeps up as you read.',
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
              Text(
                'Chapters ${data.fromChapter > 0 ? data.fromChapter : 1}–${data.recapUpto} · No spoilers',
                style: Txt.caption.copyWith(color: Paper.accent),
              ),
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
        if (data.earlier > 0 && onEarlier != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LinkButton(
              key: const Key('ai-read-earlier'),
              label: 'Read Earlier Chapters (${data.earlier})',
              onTap: onEarlier!,
            ),
          ),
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
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiPage())),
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
          Initial(entry.name, picture: entry.picture),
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
      return _NotBuilt(toUnlock: widget.data.toUnlock, onOpen: widget.onWhosWho);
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
  const _NotBuilt({required this.toUnlock, required this.onOpen});

  final int toUnlock;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('ai-characters-none'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('No Who’s Who yet', style: Txt.section),
      const SizedBox(height: 8),
      Text(
        toUnlock > 0
            ? readMoreFirst(toUnlock, 'Who’s Who')
            : 'Build it once to see people, places and terms from what you’ve read.',
        style: Txt.subhead.copyWith(color: Paper.fg2),
      ),
      if (toUnlock == 0) ...[
        const SizedBox(height: 18),
        _sparkleButton('Open Who’s Who', onOpen, key: const Key('ai-open-whos-who')),
      ],
    ],
  );
}

/// 2.29 Images tab (2.36 while one is being made).
class _Images extends StatelessWidget {
  const _Images({required this.data, required this.title, required this.onCreate});

  final AiBook data;
  final String title;
  final VoidCallback onCreate;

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
          Text(name, style: Txt.subhead.copyWith(fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)]), maxLines: 1),
          Text(caption, style: Txt.caption, maxLines: 1),
        ],
      ),
    );
    final cards = [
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
          onTap: () => showAiImage(context, image: img, data: data),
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
Future<void> showCreateImage(BuildContext context, {required AiBook data, AiEntry? subject, String? description}) {
  var kind = 0; // Character, Place, Moment
  var style = 'Storybook';
  var who = subject ?? data.whosWho?.firstOrNull;
  final about = TextEditingController(text: description ?? who?.about ?? '');
  AiProblem? problem;
  var painting = false;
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
                          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiPage())),
                    ),
                  ),
                  const SizedBox(width: 10),
                  PillButton(label: 'Try Again', padding: 20, onTap: () => setState(() => problem = null)),
                ],
              ),
            ] else if (painting)
              Container(
                key: const Key('ai-image-making'),
                height: 48,
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LoadingCat.small(color: Paper.accent),
                    const SizedBox(width: 10),
                    Text('Painting… a minute or two when AI Horde is busy', style: Txt.footnote),
                  ],
                ),
              )
            else
              _sparkleButton('Create', () async {
                final text = about.text.trim();
                if (text.isEmpty) return;
                setState(() => painting = true);
                final named = kind < 2 ? who?.name : null;
                try {
                  final img = await aiImageCreate(
                    bookId: data.bookId,
                    description: text,
                    title: named ?? (kind == 1 ? 'A place' : 'A moment'),
                    style: style,
                    subject: null,
                  );
                  if (!context.mounted) return;
                  Navigator.of(context).pop();
                  final fresh = AiBook.of(data.bookId);
                  final shown = fresh.images.where((i) => i.id == img.id).firstOrNull;
                  if (shown != null) await showAiImage(context, image: shown, data: fresh);
                } catch (e) {
                  if (context.mounted) {
                    setState(() {
                      painting = false;
                      problem = AiProblem('Couldn’t make the picture', e is String ? e : 'Try again in a moment.');
                    });
                  }
                }
              }, key: const Key('ai-create-go')),
            _note('Only this description is sent to AI Horde, never chapter text. Pictures stay on this device.'),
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
Future<void> showAiImage(BuildContext context, {required AiImage image, required AiBook data}) {
  final nav = Navigator.of(context);
  void say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)), snackBarAnimationStyle: einkStyle);
  return nav.push(
    PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: Motion.page,
      reverseTransitionDuration: Motion.page,
      transitionsBuilder: (_, a, _, child) => fadeIn(a, child),
      pageBuilder: (viewer, _, _) => ImageViewer(
        path: image.path,
        title: image.title,
        subtitle: '${image.style} · made with AI Horde',
        actions: [
          (
            'cover',
            'book',
            'Set as Cover',
            () async {
              try {
                await novelSetCover(bookId: data.bookId, path: image.path);
                say('Cover changed');
              } catch (_) {
                say('Couldn’t change the cover');
              }
            },
          ),
          (
            'character',
            'users',
            'For Character',
            () async {
              final people = [
                for (final e in data.whosWho ?? <AiEntry>[])
                  if (e.kind != AiKind.term) e,
              ];
              if (people.isEmpty) return say('Build Who’s Who first');
              final e = await showBtSheet<AiEntry>(
                viewer,
                title: 'For Character',
                builder: (c, _) => Group(
                  children: [for (final e in people) MenuRow(label: e.name, onTap: () => Navigator.of(c).pop(e))],
                ),
              );
              if (e == null) return;
              await aiImageFor(id: image.id, subject: e.name);
              say('Now ${e.name}’s picture');
            },
          ),
          (
            'again',
            'sparkles',
            'Create Again',
            () {
              nav.pop();
              final who = data.whosWho?.where((e) => e.name == image.title).firstOrNull;
              showCreateImage(context, data: data, subject: who, description: image.caption);
            },
          ),
          (
            'delete',
            'delete',
            'Delete',
            () async {
              await aiImageDelete(id: image.id);
              nav.pop();
            },
          ),
        ],
      ),
    ),
  );
}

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
              final r = await showEditCharacter(context, entry: entry);
              if (!context.mounted) return;
              if (r == 'delete') return Navigator.of(context).pop();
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
                Initial(entry.name, size: 56, picture: entry.picture),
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
            if (entry.chapters.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Appears in ${chapterRanges(entry.chapters)} · last seen in Chapter ${entry.chapters.last}',
                key: const Key('ai-appears-in'),
                style: Txt.footnote,
              ),
            ],
            if (entry.relations.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Appears with', style: Txt.footnote),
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
      try {
        await entry.save();
      } catch (_) {} // ponytail: a failed write keeps the edit on screen only; it's a local SQLite write
      if (context.mounted) Navigator.of(context).pop('saved');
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
                label: 'Keep My Changes',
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
              onPressed: () async {
                if (entry.id != 0) await aiLoreDelete(id: entry.id);
                if (context.mounted) Navigator.of(context).pop('delete');
              },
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
  const WhosWhoPage({super.key, required this.title, required this.chaptersRead, required this.data});

  final String title;
  final int chaptersRead;
  final AiBook data;

  @override
  State<WhosWhoPage> createState() => _WhosWhoPageState();
}

class _WhosWhoPageState extends State<WhosWhoPage> {
  AiKind? _kind; // null = All
  var _q = '';
  late var _data = widget.data;
  AiProblem? _problem;

  /// 2.40, while the AI reads.
  AiJob? _job;

  int get _read => _data.chaptersRead > 0 ? _data.chaptersRead : widget.chaptersRead;

  @override
  void initState() {
    super.initState();
    if (aiJob(bookId: _data.bookId)?.running == true) _build(); // already building: watch it
  }

  Future<void> _build({bool earlier = false}) async {
    setState(() {
      _problem = null;
      _job = const AiJob(done: 0, total: 0);
    });
    final p = await runAiBuild(_data.bookId, widget.title, (j) {
      if (mounted) setState(() => _job = j);
    }, earlier: earlier);
    if (!mounted) return;
    setState(() {
      _job = null;
      _problem = p;
      _data = AiBook.of(_data.bookId);
    });
  }

  Future<void> _reload() async {
    if (mounted) setState(() => _data = AiBook.of(_data.bookId));
  }

  @override
  Widget build(BuildContext context) {
    final all = _data.whosWho;
    final q = _q.trim().toLowerCase();
    final shown = [
      for (final e in all ?? <AiEntry>[])
        if ((_kind == null || e.kind == _kind) && (q.isEmpty || e.name.toLowerCase().contains(q))) e,
    ];
    final sub = '${widget.title} · up to Chapter $_read';
    return TitlePage(
      key: const Key('whos-who'),
      children: [
        pageTitle('Who’s Who', sub),
        if (_job case final job?)
          Padding(
            padding: const EdgeInsets.only(top: 60),
            child: AiProgress(
              title: 'Building Who’s Who',
              body: 'Finding people, places and terms in chapters you’ve read.',
              job: job,
              onStop: () => aiStop(bookId: _data.bookId),
            ),
          )
        else if (_problem case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: AiUnavailable(problem: problem, onRetry: _build),
          )
        else if (all == null) ...[
          // 2.39
          const SizedBox(height: 24),
          const Center(child: Golpo('Search', size: 120)),
          const SizedBox(height: 16),
          Text('Build Who’s Who', style: Txt.section, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(
            'A list of people, places and terms from chapters you’ve finished.',
            style: Txt.subhead.copyWith(color: Paper.fg2),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          if (_data.toUnlock > 0)
            Text(
              readMoreFirst(_data.toUnlock, 'Who’s Who'),
              key: const Key('whos-who-locked'),
              style: Txt.subhead,
              textAlign: TextAlign.center,
            )
          else
            _sparkleButton(
              'Build from ${_data.pending > 0 ? _data.pending : _read} Chapters',
              _read == 0 ? () {} : _build,
              key: const Key('whos-who-build'),
            ),
          const SizedBox(height: 10),
          Text(
            'Uses your AI provider once. A few cents on a paid key, or your free quota.',
            style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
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
                await showCharacter(context, entry: e, chaptersRead: _read);
                await _reload();
              },
            ),
          if (_data.pending > 0)
            Center(
              child: LinkButton(
                key: const Key('whos-who-update'),
                label: 'Add ${_data.pending} New Chapter${_data.pending == 1 ? '' : 's'}',
                onTap: _build,
              ),
            ),
          if (_data.earlier > 0)
            Center(
              child: LinkButton(
                key: const Key('ai-read-earlier'),
                label: 'Read Earlier Chapters (${_data.earlier})',
                onTap: () => _build(earlier: true),
              ),
            ),
          pageNote(
            '${_data.fromChapter > 1 ? 'From Chapter ${_data.fromChapter} up' : 'Up'} to Chapter $_read · updated as you '
            'read. Tap a name to edit it.',
          ),
        ],
      ],
    );
  }
}

Future<void> _push(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// Settings › AI (Figma 7.60, redesigned 2026-12-30): the features, which provider does each job, the providers.
class AiPage extends StatefulWidget {
  const AiPage({super.key});

  @override
  State<AiPage> createState() => _AiPageState();
}

class _AiPageState extends State<AiPage> {
  String? _voice; // whose voice reads aloud

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final voice = voiceKind((await listenSettings()).voice, await listening.voices());
    if (mounted) setState(() => _voice = voice);
  }

  Future<void> _open(Widget page) async {
    await _push(context, page);
    await _load();
  }

  /// A feature that writes needs someone to write: without a text provider it isn't on, whatever was saved.
  bool _on(String key) => appPref(key: key) == 'on' && (key == 'ai.images' || aiProvider != null);

  Future<void> _flip(String key) async {
    final on = _on(key);
    if (!on && key != 'ai.images' && aiProvider == null) {
      await _open(const AddProviderPage(show: 'text'));
      if (aiProvider == null) return;
    }
    await setAppPref(key: key, value: on ? 'off' : 'on');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final text = aiProvider;
    final saved = aiProviders();
    final added = [
      for (final (id, name) in aiServices)
        if (saved.containsKey(id)) (id, name),
      for (final m in localModels)
        if (localInstalled(m.id)) (m.id, m.name),
    ];
    return TitlePage(
      key: const Key('ai-page'),
      action: helpButton(context, 'About AI', faq: aiFaq),
      children: [
        pageTitle('AI', 'Optional, and never spoils what’s ahead.'),
        pageHead('Features', top: 0),
        card([
          for (final (key, label, detail) in const [
            ('ai.recap', 'Recap', 'The story so far and chapter recaps'),
            ('ai.characters', 'Characters', 'People and places you’ve met'),
            ('ai.picks', 'AI Picks', 'More novels on For You'),
            ('ai.images', 'Images', 'Pictures from the story'),
          ])
            SwitchRow(
              key: Key('ai-helper-${key.substring(3)}'),
              label: label,
              detail: detail,
              on: _on(key),
              onTap: () => _flip(key),
            ),
        ]),
        pageHead('Which AI to Use'),
        card([
          OptionRow(
            key: const Key('ai-uses-text'),
            label: 'Text',
            detail: 'Recap, Characters and AI Picks',
            trailing: text == null ? rowAction('Add Provider') : rowValue(aiServiceName(text)),
            onTap: () => _open(text == null ? const AddProviderPage(show: 'text') : const AiTextPage()),
          ),
          OptionRow(
            key: const Key('ai-uses-voice'),
            label: 'Voice',
            detail: 'Reads your books aloud',
            trailing: rowValue(_voice == 'Device' ? 'Device Voice' : _voice),
            onTap: () => _open(const VoicePage()),
          ),
          OptionRow(
            key: const Key('ai-uses-images'),
            label: 'Images',
            detail: 'Free, can take a minute or two',
            trailing: rowValue('AI Horde'),
            onTap: () => _open(const AiImagesPage()),
          ),
        ]),
        pageHead('AI Providers'),
        card(icons: true, [
          for (final (id, name) in added)
            IconRow(
              key: Key('ai-added-$id'),
              icon: 'sparkles',
              logo: ProviderTile(name),
              label: name,
              detail: aiDoesLabel(id),
              onTap: () async {
                await openProvider(context, id);
                await _load(); // removing one gives up its voice
              },
            ),
          IconRow(
            key: const Key('ai-add-provider'),
            icon: 'add',
            label: 'Add Provider',
            onTap: () => _open(const AddProviderPage()),
          ),
        ]),
        cardGap,
        card([
          OptionRow(
            key: const Key('ai-sent'),
            label: 'What Gets Sent',
            trailing: rowValue(null),
            onTap: () => _open(const AiSentPage()),
          ),
        ]),
        deleteGap,
        card([
          OptionRow(
            key: const Key('ai-forget'),
            label: 'Delete Recaps & Characters',
            color: Paper.danger,
            onTap: () async {
              await aiForget();
              if (context.mounted) Toast.show(context, 'Deleted. Characters you edited stay', icon: 'delete');
            },
          ),
        ]),
      ],
    );
  }
}

/// AI › Text: which provider writes, and with which model.
class AiTextPage extends StatefulWidget {
  const AiTextPage({super.key});

  @override
  State<AiTextPage> createState() => _AiTextPageState();
}

class _AiTextPageState extends State<AiTextPage> {
  Future<void> _add() async {
    await _push(context, const AddProviderPage(show: 'text'));
    if (mounted) setState(() {});
  }

  Future<void> _chooseModel() async {
    final a = await aiActive();
    if (!mounted) return;
    if (a == null) {
      return Toast.show(context, 'The saved key can’t be opened on this device. Add it again.', icon: 'alert');
    }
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
    final now = aiProvider, saved = aiProviders();
    return TitlePage(
      key: const Key('ai-text'),
      action: helpButton(context, 'About AI', faq: aiFaq),
      children: [
        pageTitle('Text', 'Used by Recap, Characters and AI Picks.'),
        card(icons: true, [
          for (final (id, name) in aiServices)
            if (aiTextServices.contains(id) && saved.containsKey(id))
              Semantics(
                selected: id == now,
                child: IconRow(
                  key: Key('ai-use-$id'),
                  icon: 'sparkles',
                  logo: ProviderTile(name),
                  label: name,
                  detail: id == 'ollama' ? 'On your computer' : 'Uses your key',
                  trailing: id == now ? BtIcon('tick', color: Paper.accent) : const SizedBox(),
                  onTap: () async {
                    await setAiProvider(id);
                    if (mounted) setState(() {});
                  },
                ),
              ),
          IconRow(key: const Key('ai-use-add'), icon: 'add', label: 'Add Provider', onTap: _add),
        ]),
        if (now != null) ...[
          cardGap,
          card([
            OptionRow(
              key: const Key('ai-uses-model'),
              label: 'Model',
              trailing: rowValue(aiModel(now), menu: true),
              onTap: _chooseModel,
            ),
          ]),
        ],
      ],
    );
  }
}

/// AI › Images: who draws. Only AI Horde does so far.
class AiImagesPage extends StatelessWidget {
  const AiImagesPage({super.key});

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('ai-images'),
    action: helpButton(context, 'About AI', faq: aiFaq),
    children: [
      pageTitle('Images', 'Draws pictures from the story.'),
      card(icons: true, [
        IconRow(
          icon: 'sparkles',
          logo: const ProviderTile('AI Horde'),
          label: 'AI Horde',
          detail: 'Free, can take a minute or two',
          trailing: BtIcon('tick', color: Paper.accent),
        ),
        IconRow(
          key: const Key('ai-images-add'),
          icon: 'add',
          label: 'Add Provider',
          onTap: () => _push(context, const AddProviderPage(show: 'images')),
        ),
      ]),
      pageNote('AI Horde is run by volunteers who share their computers.'),
    ],
  );
}

/// AI › What Gets Sent, feature by feature.
class AiSentPage extends StatelessWidget {
  const AiSentPage({super.key});

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('ai-sent-page'),
    children: [
      pageTitle('What Gets Sent', 'Straight from this device to the provider you chose.'),
      card([
        for (final (label, detail) in const [
          ('Recap and Characters', 'Chapters you’ve read, never later ones'),
          ('AI Picks', 'What’s in your library, how far you’ve read, Your Taste and the novels it chooses from'),
          ('Images', 'Only the description you write'),
          ('Online Voices', 'The sentences being read aloud. Voices on this device send nothing'),
        ])
          OptionRow(label: label, detail: detail),
      ]),
    ],
  );
}
