import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/ai.dart' show aiChapterSoFar;
import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../more/settings_extras.dart' show aiActive;
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../ai/ai.dart';
import '../browse/browse.dart' show openInBrowser;
import 'marks.dart';

/// AI, trackers, Look Up and Translate inside the reader (Figma 3.54, 3.55, 3.57, 3.74, 3.75, 3.84–3.87).
/// Trackers aren't built yet (docs/later.md).

/// Figma 3.55: Recap from the reader. "This chapter so far" stops at where you are; "Last chapter" is the
/// one before. Nothing is ever past the page you're on.
Future<void> showReaderRecap(
  BuildContext context, {
  required int bookId,
  required String bookTitle,
  required int chapter,
  required int chapterId,
  required double fraction,
}) {
  final percent = (fraction * 100).round();
  final data = AiBook.of(bookId);
  var tab = 0;
  List<String>? soFar; // null while asking
  AiProblem? problem;
  var open = true;
  StateSetter? sheet;
  () async {
    final a = await aiActive();
    if (a == null) {
      problem = AiProblem.notSetUp;
    } else {
      try {
        soFar = await aiChapterSoFar(
          title: bookTitle,
          chapter: chapter,
          chapterId: chapterId,
          fraction: fraction,
          service: a.service,
          key: a.key,
          model: a.model,
        );
      } catch (e) {
        problem = AiProblem('Couldn’t make the recap', e is String ? e : 'Try again in a moment.');
      }
    }
    if (open) sheet?.call(() {});
  }();
  return showBtSheet<void>(
    context,
    title: 'Recap',
    maxHeight: 0.8,
    builder: (context, setSheet) {
      sheet = setSheet;
      final p = Palette.of(context);
      final lines = tab == 0 ? (soFar ?? const <String>[]) : [?data.lastChapter];
      return Column(
        key: const Key('reader-recap'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Segments(
            labels: const ['This chapter so far', 'Last chapter'],
            index: tab,
            onChanged: (i) => setSheet(() => tab = i),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: p.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                BtIcon('sparkles', size: 13, color: p.accent),
                const SizedBox(width: 6),
                Text(
                  tab == 0
                      ? 'Chapter $chapter · up to $percent% · No spoilers'
                      : 'Chapter ${chapter - 1} · No spoilers',
                  style: Txt.caption.copyWith(color: p.accent),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (tab == 0 && problem != null)
            AiUnavailable(problem: problem!)
          else if (tab == 0 && soFar == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: LoadingDot()),
            )
          else if (lines.isEmpty)
            Text(
              'No recap of the last chapter yet. Prepare one from the whole story below.',
              key: const Key('recap-last-none'),
              style: Txt.subhead.copyWith(color: p.fg2),
            ),
          ...[
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 9, right: 10),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
                      ),
                    ),
                    Expanded(
                      child: Text(l, style: Txt.reading.copyWith(fontSize: 16, height: 1.55, color: p.fg)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            GestureDetector(
              key: const Key('recap-whole-story'),
              onTap: () {
                Navigator.of(context).pop();
                showAiSheet(context, bookId: bookId, title: bookTitle, chaptersRead: chapter - 1, data: data);
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Catch me up on the whole story', style: inlineAction(p.accent)),
                  const SizedBox(width: 4),
                  BtIcon('chev-right', size: 14, color: p.accent),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text('Made from what you’ve read. It can get details wrong.', style: Txt.caption.copyWith(color: p.fg2)),
          ],
        ],
      );
    },
  ).whenComplete(() => open = false);
}

/// A word's dictionary entry (Figma 3.75).
class Definition {
  const Definition(this.word, this.kind, this.phonetic, this.meaning);

  final String word, kind, phonetic, meaning;
}

/// English definitions from the Free Dictionary API (dictionaryapi.dev, no key). Null when there is none.
// ponytail: English only; other book languages need another dictionary.
Future<Definition?> lookUp(String word) async {
  final w = word.trim().toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}\s’\x27-]', unicode: true), '');
  if (w.isEmpty) return null;
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await http.getUrl(Uri.https('api.dictionaryapi.dev', '/api/v2/entries/en/${Uri.encodeComponent(w)}'));
    final res = await req.close();
    if (res.statusCode != 200) return null;
    return parseDefinition(await res.transform(utf8.decoder).join());
  } finally {
    http.close();
  }
}

Definition? parseDefinition(String body) {
  final list = jsonDecode(body);
  if (list is! List || list.isEmpty) return null;
  final e = list.first as Map<String, dynamic>;
  final meanings = (e['meanings'] as List?) ?? const [];
  if (meanings.isEmpty) return null;
  final m = meanings.first as Map<String, dynamic>;
  final defs = (m['definitions'] as List?) ?? const [];
  if (defs.isEmpty) return null;
  var phonetic = e['phonetic'] as String? ?? '';
  if (phonetic.isEmpty) {
    phonetic =
        ((e['phonetics'] as List?) ?? const [])
            .map((p) => (p as Map)['text'] as String?)
            .firstWhere((t) => t != null && t.isNotEmpty, orElse: () => '') ??
        '';
  }
  return Definition(
    e['word'] as String? ?? '',
    m['partOfSpeech'] as String? ?? '',
    phonetic,
    (defs.first as Map)['definition'] as String? ?? '',
  );
}

/// Figma 3.75 "Look Up — Inline": word, kind · pronunciation, meaning, Search Web, Hide.
class LookUpCard extends StatefulWidget {
  const LookUpCard({super.key, required this.word, required this.onHide});

  final String word;
  final VoidCallback onHide;

  @override
  State<LookUpCard> createState() => _LookUpCardState();
}

class _LookUpCardState extends State<LookUpCard> {
  late final Future<Definition?> _def = lookUp(widget.word);

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return InlineCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      child: FutureBuilder(
        future: _def,
        builder: (context, snap) {
          final d = snap.data;
          return Column(
            key: const Key('look-up-card'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(
                      d?.word ?? widget.word.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Txt.novelTitleS.copyWith(fontSize: 18, color: p.fg),
                    ),
                  ),
                  if (d != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      [d.kind, d.phonetic].where((x) => x.isNotEmpty).join(' · '),
                      style: Txt.caption.copyWith(color: p.fg2),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              if (snap.connectionState != ConnectionState.done)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: p.fg2)),
                )
              else
                Text(
                  d?.meaning ??
                      (snap.hasError
                          ? 'Couldn’t reach the dictionary. Check your connection.'
                          : 'No definition found.'),
                  style: Txt.body.copyWith(fontSize: 15, height: 21 / 15, color: d == null ? p.fg2 : p.fg),
                ),
              const SizedBox(height: 6),
              Row(
                children: [
                  inlineLink('Search Web', p.accent, () {
                    openInBrowser(Uri.https('duckduckgo.com', '/', {'q': 'define ${widget.word.trim()}'}).toString());
                  }),
                  const SizedBox(width: 18),
                  inlineLink('Hide', p.fg2, widget.onHide),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Languages offered by Change Language (Translate, 3.74).
const translateLanguages = [
  ('bn', 'বাংলা'),
  ('en', 'English'),
  ('es', 'Español'),
  ('fr', 'Français'),
  ('de', 'Deutsch'),
  ('hi', 'हिन्दी'),
  ('id', 'Bahasa Indonesia'),
  ('ja', '日本語'),
  ('ko', '한국어'),
  ('pt', 'Português'),
  ('ru', 'Русский'),
  ('zh', '中文'),
];

String get translateTo => appPref(key: 'reader.translateTo') ?? 'bn';

/// Figma 3.74 "Translate — Inline": language · Machine translation, the text, Copy · Change Language · Hide.
/// ML Kit translates on the phone; the first time for a language it downloads that model (about 30 MB).
class TranslateCard extends StatefulWidget {
  const TranslateCard({super.key, required this.text, required this.onHide, this.from = 'en'});

  final String text;
  final VoidCallback onHide;

  /// The book's language ("en"), from its source.
  final String from;

  @override
  State<TranslateCard> createState() => _TranslateCardState();
}

class _TranslateCardState extends State<TranslateCard> {
  String _to = translateTo;
  String? _result, _error;
  static const _channel = MethodChannel('booktale/translate');
  static final _ready = <String>{}; // languages already translated to once: no download note

  @override
  void initState() {
    super.initState();
    _translate();
  }

  Future<void> _translate() async {
    setState(() {
      _result = null;
      _error = null;
    });
    final to = _to;
    try {
      final r = await _channel.invokeMethod<String>('translate', {'text': widget.text, 'from': widget.from, 'to': to});
      _ready.add(to);
      if (mounted && to == _to) setState(() => _result = r ?? '');
    } on PlatformException catch (e) {
      if (mounted && to == _to) {
        setState(
          () => _error = e.code == 'language'
              ? 'This language can’t be translated on the device.'
              : 'Couldn’t translate. The first time needs internet.',
        );
      }
    } on MissingPluginException {
      if (mounted) setState(() => _error = 'Translation needs Android.');
    }
  }

  Future<void> _language(BuildContext anchor) async {
    final pick = await showPopover<String>(
      anchor,
      anchor: rectOf(anchor),
      width: 220,
      items: (context) => [
        for (final (code, name) in translateLanguages)
          MenuRow(
            label: name,
            leading: SizedBox(width: 18, child: code == _to ? const BtIcon('tick', size: 16) : null),
            onTap: () => Navigator.of(context).pop(code),
          ),
      ],
    );
    if (pick == null) return;
    await setAppPref(key: 'reader.translateTo', value: pick);
    if (!mounted) return;
    setState(() => _to = pick);
    _translate();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final name = translateLanguages.firstWhere((l) => l.$1 == _to, orElse: () => translateLanguages.first).$2;
    return InlineCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      child: Column(
        key: const Key('translate-card'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$name · Machine translation', style: Txt.caption.copyWith(color: p.fg2)),
          const SizedBox(height: 6),
          Text(
            _result ??
                _error ??
                (_ready.contains(_to) ? 'Translating…' : 'Getting $name for the device (about 30 MB, once)…'),
            key: const Key('translate-text'),
            style: Txt.body.copyWith(fontSize: 15, height: 21 / 15, color: _result == null ? p.fg2 : p.fg),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (_result case final r?)
                inlineLink('Copy', p.accent, () {
                  Clipboard.setData(ClipboardData(text: r));
                  Toast.show(context, 'Copied', icon: 'check-circle');
                })
              else if (_error != null)
                inlineLink('Try Again', p.accent, _translate)
              else
                Opacity(opacity: 0.4, child: Text('Copy', style: inlineAction(p.accent))),
              const SizedBox(width: 18),
              Builder(builder: (context) => inlineLink('Change Language', p.accent, () => _language(context))),
              const SizedBox(width: 18),
              inlineLink('Hide', p.fg2, widget.onHide),
            ],
          ),
        ],
      ),
    );
  }
}

/// Names to mark in the text (3.84): each Who's Who entry's first mention per chapter.
/// Returns (block index, range in that block, entry).
List<(int, TextRange, AiEntry)> nameMentions(List<String> blocks, List<AiEntry> entries) {
  final out = <(int, TextRange, AiEntry)>[];
  for (final e in entries) {
    final names = [e.name, ...e.aka].where((n) => n.trim().length > 1);
    var found = false;
    for (var b = 0; b < blocks.length && !found; b++) {
      for (final n in names) {
        final at = RegExp('\\b${RegExp.escape(n)}\\b').firstMatch(blocks[b]);
        if (at != null) {
          out.add((b, TextRange(start: at.start, end: at.end), e));
          found = true;
          break;
        }
      }
    }
  }
  return out;
}

/// Figma 3.85 / 3.86 "Character Card": initial (or portrait), name, role, what you know so far, Who's Who, Hide.
class CharacterCard extends StatelessWidget {
  const CharacterCard({
    super.key,
    required this.entry,
    required this.chapter,
    this.portrait,
    required this.onWhosWho,
    required this.onHide,
  });

  final AiEntry entry;
  final int chapter;
  final String? portrait;
  final VoidCallback onWhosWho, onHide;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final kind = switch (entry.kind) {
      AiKind.person => 'Character',
      AiKind.place => 'Place',
      AiKind.term => 'Term',
    };
    return InlineCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      child: Column(
        key: const Key('character-card'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (portrait != null)
                ClipOval(child: Image.file(File(portrait!), width: 40, height: 40, fit: BoxFit.cover))
              else
                Initial(entry.name, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.name, style: Txt.novelTitleS.copyWith(fontSize: 17, color: p.fg)),
                    Text(
                      [kind, if (entry.role.isNotEmpty) entry.role].join(' · '),
                      style: Txt.caption.copyWith(color: p.fg2),
                    ),
                  ],
                ),
              ),
              BtIcon('user', size: 16, color: p.accent),
            ],
          ),
          if (entry.about.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              entry.about,
              style: Txt.body.copyWith(fontSize: 15, height: 21 / 15, color: p.fg),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              BtIcon('sparkles', size: 12, color: p.fg2),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  'Only what you know by Ch $chapter',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Txt.caption.copyWith(color: p.fg2),
                ),
              ),
              inlineLink('Who’s Who', p.accent, onWhosWho),
              const SizedBox(width: 16),
              inlineLink('Hide', p.fg2, onHide),
            ],
          ),
        ],
      ),
    );
  }
}

/// Figma 3.87: a marked name before Who's Who exists for this novel.
class WhosWhoNotBuiltCard extends StatelessWidget {
  const WhosWhoNotBuiltCard({
    super.key,
    required this.name,
    required this.chapter,
    required this.onBuild,
    required this.onHide,
  });

  final String name;
  final int chapter;
  final VoidCallback onBuild, onHide;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return InlineCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        key: const Key('whos-who-not-built'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              BtIcon('user', size: 16, color: p.accent),
              const SizedBox(width: 8),
              Text(name, style: Txt.headline.copyWith(color: p.fg)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Build Who’s Who from Chapters 1–$chapter to see who people are.',
            style: Txt.body.copyWith(fontSize: 15, height: 21 / 15, color: p.fg),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              GestureDetector(
                key: const Key('build-whos-who'),
                onTap: onBuild,
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(18)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      BtIcon('sparkles', size: 14, color: p.onAccent),
                      const SizedBox(width: 6),
                      Text('Build Who’s Who', style: Txt.subhead.copyWith(color: p.onAccent)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 18),
              inlineLink('Hide', p.fg2, onHide),
            ],
          ),
        ],
      ),
    );
  }
}
