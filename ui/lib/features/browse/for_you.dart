import 'dart:async';
import 'dart:convert';
import 'dart:math' show log;

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import '../../src/rust/api/ai.dart' show AiCandidate, aiDiscover, aiPicks;
import '../../src/rust/api/recommend.dart';
import '../ai/ai.dart' show AiProblem, AiHelpersPage;
import '../more/settings_extras.dart' show AiProvidersPage, aiActive, aiModel, aiProvider, aiServiceName;
import '../more/settings_pages.dart' show SwitchRow;
import '../library/library_page.dart' show BookCover, libraryChanged;
import 'browse.dart';
import 'novel_page.dart';

// For You (Figma 5.1–5.21, 5.5b, 5.13, 5.13b). Picks come from the device (genres and reads of library novels, the
// sources' "related novels" lists) plus one page per source of the reader's top genres. No server, no account.

/// A novel For You suggests, with the source it comes from and why.
class Pick {
  Pick({required this.source, required this.card, required this.reason, this.score = 0, this.anchor, this.author});

  final SourceInfo source;
  NovelCard card;
  final String reason;
  double score;

  /// The library novel this one is like ("Like" in Why It's Here, 5.8).
  final String? anchor;

  /// Known only for novels opened before (By Authors You Like).
  final String? author;

  Map<String, Object?> toJson() => {
    's': source.id,
    't': card.title,
    'u': card.url,
    'c': card.cover,
    'g': card.genre,
    'r': reason,
    'a': anchor,
    'n': score,
    'w': author,
  };

  static Pick? fromJson(Map<String, Object?> j, Map<String, SourceInfo> sources) {
    final s = sources[j['s']];
    if (s == null) return null;
    return Pick(
      source: s,
      card: NovelCard(
        title: j['t'] as String,
        url: j['u'] as String,
        cover: j['c'] as String?,
        inLibrary: false,
        genre: j['g'] as String?,
      ),
      reason: j['r'] as String,
      anchor: j['a'] as String?,
      author: j['w'] as String?,
      score: (j['n'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// A "More Like" choice (5.7): a library novel and its source's related novels.
class LikeRow {
  LikeRow(this.title, this.picks);

  final String title;
  final List<Pick> picks;
}

class ForYouData {
  ForYouData({
    required this.at,
    required this.read,
    this.top = const [],
    this.like = const [],
    this.authors = const [],
    this.topGenre,
    this.genrePicks = const [],
    this.otherGenre,
    this.different = const [],
    this.justAdded = const [],
    this.genres = const [],
    this.ai = const [],
  });

  final DateTime at;

  /// Picked by AI (5.16), chosen from the picks above.
  List<Pick> ai;

  /// Library novels with a chapter read ("From 86 novels you've read").
  final int read;
  final List<Pick> top, authors, genrePicks, different, justAdded;
  final List<LikeRow> like;
  final String? topGenre, otherGenre;

  /// Browse by Genre chips (5.5b).
  final List<String> genres;

  bool get empty => top.isEmpty && like.isEmpty && genrePicks.isEmpty;

  Map<String, Object?> toJson() {
    List<Object?> l(List<Pick> p) => [for (final x in p) x.toJson()];
    return {
      'at': at.millisecondsSinceEpoch,
      'read': read,
      'top': l(top),
      'like': [
        for (final r in like) {'t': r.title, 'p': l(r.picks)},
      ],
      'authors': l(authors),
      'tg': topGenre,
      'gp': l(genrePicks),
      'og': otherGenre,
      'diff': l(different),
      'new': l(justAdded),
      'genres': genres,
      'ai': l(ai),
    };
  }

  static ForYouData? fromJson(String? raw, List<SourceInfo> sources) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, Object?>;
      final by = {for (final s in sources) s.id: s};
      List<Pick> l(Object? v) => [
        for (final x in (v as List? ?? const [])) ?Pick.fromJson((x as Map).cast<String, Object?>(), by),
      ];
      return ForYouData(
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
        read: j['read'] as int,
        top: l(j['top']),
        like: [for (final r in (j['like'] as List? ?? const [])) LikeRow((r as Map)['t'] as String, l(r['p']))],
        authors: l(j['authors']),
        topGenre: j['tg'] as String?,
        genrePicks: l(j['gp']),
        otherGenre: j['og'] as String?,
        different: l(j['diff']),
        justAdded: l(j['new']),
        genres: [...(j['genres'] as List? ?? const []).cast<String>()],
        ai: l(j['ai']),
      );
    } catch (_) {
      return null; // an older cache shape: build again
    }
  }
}

// ---------------------------------------------------------------- Taste (5.17) and hidden (5.18), in app prefs.

/// Genres in Your Taste (5.17).
const mainGenres = [
  'Action',
  'Fantasy',
  'Adventure',
  'Comedy',
  'Drama',
  'Mystery',
  'Romance',
  'Horror',
  'Sci-Fi',
  'Slice of Life',
];
const webGenres = [
  'Cultivation',
  'Regression',
  'Transmigration',
  'System',
  'Reincarnation',
  'Harem',
  'Villainess',
  'Tower',
];

/// Content kinds off by default (5.17) and the genres that mark them.
const contentKinds = {
  'mature': ('Mature Content', 'Adult, NSFW', ['adult', 'mature', 'smut', 'ecchi', 'r-18', 'nsfw']),
  'bl': ('Boys’ Love', 'Yaoi, M/M romance', ['yaoi', 'shounen ai', 'shounen-ai', 'boys love', 'bl']),
  'gl': ('Girls’ Love', 'Yuri, F/F romance', ['yuri', 'shoujo ai', 'shoujo-ai', 'girls love', 'gl']),
};

String _norm(String g) => g.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');

Map<String, Object?> _json(String key) {
  try {
    return (jsonDecode(appPref(key: key) ?? '{}') as Map).cast<String, Object?>();
  } catch (_) {
    return {};
  }
}

Future<void> _save(String key, Object value) => setAppPref(key: key, value: jsonEncode(value));

/// 1 liked, -1 avoided, by genre label.
Map<String, int> tastePicks() => _json('foryou.taste').map((k, v) => MapEntry(k, v as int));

Future<void> setTaste(String genre, int v) {
  final t = tastePicks();
  v == 0 ? t.remove(genre) : t[genre] = v;
  return _save('foryou.taste', t);
}

bool contentOn(String kind) => _json('foryou.content')[kind] == true;

Future<void> setContent(String kind, bool on) => _save('foryou.content', {..._json('foryou.content'), kind: on});

/// Novels marked Not for Me (5.9): source id, url, title, cover.
List<Map<String, Object?>> hiddenNovels() {
  try {
    return [
      for (final x in jsonDecode(appPref(key: 'foryou.hidden') ?? '[]') as List) (x as Map).cast<String, Object?>(),
    ];
  } catch (_) {
    return [];
  }
}

List<String> hiddenAuthors() {
  try {
    return [...(jsonDecode(appPref(key: 'foryou.authors') ?? '[]') as List).cast<String>()];
  } catch (_) {
    return [];
  }
}

Future<void> hideNovel(Pick p, bool hide) {
  final l = hiddenNovels()..removeWhere((x) => x['u'] == p.card.url);
  if (hide) l.insert(0, {'s': p.source.id, 'u': p.card.url, 't': p.card.title, 'c': p.card.cover});
  return _save('foryou.hidden', l);
}

Future<void> hideAuthor(String author, bool hide) {
  final l = hiddenAuthors()..remove(author);
  if (hide) l.insert(0, author);
  return _save('foryou.authors', l);
}

/// Use All My Sources (5.6); off = pinned sources only (all when none are pinned).
bool get allSources => appPref(key: 'foryou.allSources') != 'off';

bool get aiPicksOn => appPref(key: 'ai.picks') == 'on';

/// What the reader told For You, for the recommender: Not for Me, hidden authors, Your Taste.
RecFeedback recFeedback() {
  final t = tastePicks();
  return RecFeedback(
    notForMe: [for (final h in hiddenNovels()) '${h['u']}'],
    hiddenAuthors: hiddenAuthors(),
    liked: [for (final e in t.entries) if (e.value > 0) e.key],
    avoided: [for (final e in t.entries) if (e.value < 0) e.key],
  );
}

/// AI Discovery: novels the model knows outside the pool, kept only when a source has that exact title, so
/// nothing invented shows. At most [max].
Future<List<Pick>> aiDiscoverFor(
  List<SourceInfo> sources,
  ({String service, String key, String model}) a,
  String profile,
  List<String> known, {
  int max = 4,
}) async {
  final got = await aiDiscover(service: a.service, key: a.key, model: a.model, profile: profile, exclude: known);
  final out = <Pick>[];
  for (final g in got) {
    if (out.length >= max) break;
    for (final s in sources.take(3)) {
      final cards = await sourceNovels(sourceId: s.id, query: g.title, picked: const [], page: 1)
          .then((r) => r.novels)
          .catchError((Object _) => <NovelCard>[]);
      final hit = cards.where((c) => _norm(c.title) == _norm(g.title) && !c.inLibrary).firstOrNull;
      if (hit != null) {
        out.add(Pick(source: s, card: hit, reason: g.reason.isEmpty ? 'The AI thinks you’ll like it' : g.reason));
        break;
      }
    }
  }
  return out;
}

/// AI Picks (5.14–5.16): the model chooses among picks For You already found, so every card opens on a source.
/// Null when there are too few picks to choose from. Throws the provider's problem as a sentence.
/// The reader as the AI sees them: library novels (most read first) and Your Taste.
Future<String> aiProfile() async {
  // Library novels, most read first ("12 read" says how far in).
  final lib = [
    for (final b in await forYouSeed())
      if (b.inLibrary) b,
  ]..sort((a, b) => b.read.compareTo(a.read));
  final read = [
    for (final b in lib.take(30))
      '${b.title} (${b.genres.take(4).join(', ')}${b.read > 0 ? '; ${b.read} chapters read' : ''})',
  ];
  final t = tastePicks();
  String genres(bool liked) => [
    for (final e in t.entries)
      if (liked ? e.value > 0 : e.value < 0) e.key,
  ].join(', ');
  return [
    'Reader profile:',
    'In their library: ${read.isEmpty ? 'nothing yet' : read.join('; ')}',
    if (genres(true).isNotEmpty) 'Likes: ${genres(true)}',
    if (genres(false).isNotEmpty) 'Not interested in: ${genres(false)}',
  ].join('\n');
}

Future<List<Pick>?> aiPicksFor(ForYouData d, ({String service, String key, String model}) a, String profile) async {
  final seen = <String>{};
  final cands = [
    for (final p in visible([...d.top, ...d.genrePicks, ...d.different, for (final r in d.like) ...r.picks, ...d.justAdded]))
      if (!p.card.inLibrary && seen.add(p.card.url)) p,
  ].take(40).toList();
  if (cands.length < 8) return null;
  final got = await aiPicks(
    service: a.service,
    key: a.key,
    model: a.model,
    profile: profile,
    candidates: [
      for (final (i, p) in cands.indexed)
        AiCandidate(id: '$i', title: p.card.title, genres: p.card.genre ?? '', source: p.source.name),
    ],
  );
  return [
    for (final c in got)
      if (int.tryParse(c.id) case final i? when i < cands.length)
        Pick(
          source: cands[i].source,
          card: cands[i].card,
          reason: c.reason.isEmpty ? cands[i].reason : c.reason,
          score: cands[i].score,
          anchor: cands[i].anchor,
          author: cands[i].author,
        ),
  ];
}

/// Bumped when taste or hidden lists change, so For You filters again.
final forYouChanged = ValueNotifier(0);

// ---------------------------------------------------------------- Building picks.

/// The source's genre filter option for `genre`, as (group id, option id).
(String, String)? genreOption(SourceInfo s, String genre) {
  for (final g in s.filters) {
    if (!g.id.toLowerCase().contains('genre') && !g.label.toLowerCase().contains('genre')) continue;
    for (final o in g.options) {
      if (_norm(o.label) == _norm(genre)) return (g.id, o.id);
    }
  }
  return null;
}

/// Every genre the sources can list, in the sources' own spelling.
List<String> sourceGenres(List<SourceInfo> sources) {
  final seen = <String, String>{};
  for (final s in sources) {
    for (final g in s.filters) {
      if (!g.id.toLowerCase().contains('genre') && !g.label.toLowerCase().contains('genre')) continue;
      for (final o in g.options) {
        seen.putIfAbsent(_norm(o.label), () => o.label);
      }
    }
  }
  return [...seen.values];
}

/// The source's sort option whose label is one of `labels` (first match wins), as (group id, option id).
(String, String)? sortOption(SourceInfo s, List<String> labels) {
  for (final want in labels) {
    for (final g in s.filters) {
      if (!g.id.toLowerCase().contains('sort') && g.id != 'list') continue;
      for (final o in g.options) {
        if (o.label.toLowerCase() == want.toLowerCase()) return (g.id, o.id);
      }
    }
  }
  return null;
}

/// Genre filter for avoided genres and content kinds left off. Reads its prefs once: per pick, they were four
/// synchronous database reads, hundreds per For You build (a 100 ms freeze coming back to Browse).
bool Function(String? genre) _blocker() {
  final avoid = {for (final e in tastePicks().entries) if (e.value < 0) _norm(e.key)};
  final words = {
    for (final MapEntry(key: k, value: (_, _, w)) in contentKinds.entries)
      if (!contentOn(k)) ...w,
  };
  return (genre) => genre != null && (avoid.contains(_norm(genre)) || words.contains(genre.toLowerCase()));
}

/// Picks still worth showing: not hidden, not added since, not of an avoided genre.
List<Pick> visible(List<Pick> picks, {bool keepLibrary = false}) => pickFilter()(picks, keepLibrary: keepLibrary);

/// [visible] with its prefs read once, for a build that filters many rows.
List<Pick> Function(List<Pick> picks, {bool keepLibrary}) pickFilter() {
  final hidden = {for (final h in hiddenNovels()) h['u']};
  final authors = hiddenAuthors().toSet();
  final blocked = _blocker();
  return (picks, {keepLibrary = false}) => [
    for (final p in picks)
      if (!hidden.contains(p.card.url) &&
          !authors.contains(p.author) &&
          (keepLibrary || !p.card.inLibrary) &&
          !blocked(p.card.genre))
        p,
  ];
}

/// One page of `picked` from each source, interleaved (first of each, then second...). Failures are skipped;
/// `errors` collects them.
Future<List<Pick>> fetchAcross(
  List<(SourceInfo, List<FilterPick>)> asks,
  String Function(SourceInfo s) reason, {
  int page = 1,
  List<Object>? errors,
  void Function(SourceInfo s, int done)? progress,
}) async {
  var done = 0;
  final lists = await Future.wait([
    for (final (s, picked) in asks)
      sourceNovels(sourceId: s.id, picked: picked, page: page)
          .then((r) => [for (final n in r.novels) Pick(source: s, card: n, reason: reason(s))])
          .catchError((Object e) {
            errors?.add(e);
            return <Pick>[];
          })
          .whenComplete(() => progress?.call(s, ++done)),
  ]);
  final out = <Pick>[];
  for (var i = 0; lists.any((l) => i < l.length); i++) {
    for (final l in lists) {
      if (i < l.length) out.add(l[i]);
    }
  }
  return out;
}

/// Build For You from the device and one page per source and genre. `progress` hears "Royal Road", 2, 5.
/// Throws the first source failure when every source failed (offline, 5.20).
Future<ForYouData> buildForYou(List<SourceInfo> all, {void Function(String source, int done, int of)? progress}) async {
  final pinned = all.where((s) => s.pinned).toList();
  final sources = allSources || pinned.isEmpty ? all : pinned;
  final seed = await forYouSeed();
  final lib = [
    for (final b in seed)
      if (b.inLibrary) b,
  ];
  final read = lib.where((b) => b.read > 0).length;
  final taste = tastePicks();

  // Genre weights: every library novel counts, read ones more; liked genres count most.
  final weight = <String, double>{};
  final label = <String, String>{};
  for (final b in lib) {
    for (final g in b.genres) {
      weight[_norm(g)] = (weight[_norm(g)] ?? 0) + 1 + log(1 + b.read);
      label.putIfAbsent(_norm(g), () => g);
    }
  }
  for (final MapEntry(key: g, value: v) in taste.entries) {
    if (v > 0) weight[_norm(g)] = (weight[_norm(g)] ?? 0) + 10;
    label.putIfAbsent(_norm(g), () => g);
    if (v < 0) weight.remove(_norm(g));
  }
  final ranked = (weight.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).map((e) => label[e.key]!);
  final byId = {for (final s in all) s.id: s};

  // More Like (5.3, 5.7): the most-read library novels that have related novels.
  final anchors = [
    for (final b in lib)
      if (b.similar.isNotEmpty && byId.containsKey(b.sourceId)) b,
  ]..sort((a, b) => b.read != a.read ? b.read.compareTo(a.read) : (b.lastRead ?? 0).compareTo(a.lastRead ?? 0));
  final like = [
    for (final b in anchors.take(4))
      LikeRow(b.title, [
        for (final n in b.similar)
          Pick(source: byId[b.sourceId]!, card: n, reason: 'Because you liked ${b.title}', anchor: b.title),
      ]),
  ];

  // The reader's top genre and one they haven't tried (Something Different).
  final blocked = _blocker();
  final topGenre = ranked.firstWhere(
    (g) => !blocked(g) && sources.any((s) => genreOption(s, g) != null),
    orElse: () => '',
  );
  final day = DateTime.now().difference(DateTime(2026)).inDays;
  final untried = [
    for (final g in sourceGenres(sources))
      if (!weight.containsKey(_norm(g)) && !blocked(g)) g,
  ];
  final liked = [
    for (final e in taste.entries)
      if (e.value > 0 && _norm(e.key) != _norm(topGenre)) e.key,
  ];
  final other = liked.isNotEmpty ? liked[day % liked.length] : (untried.isEmpty ? null : untried[day % untried.length]);

  final asks = <String, List<(SourceInfo, List<FilterPick>)>>{};
  for (final g in [if (topGenre.isNotEmpty) topGenre, ?other]) {
    asks[g] = [
      for (final s in sources)
        if (genreOption(s, g) case (final id, final o)?)
          (
            s,
            [
              FilterPick(id: id, values: [o]),
            ],
          ),
    ];
  }
  // Just Added (5.21): each source's newest list.
  final fresh = [
    for (final s in sources)
      if (sortOption(s, ['New', 'Newest', 'Latest', 'Latest Updates']) case (final id, final o)?)
        (
          s,
          [
            FilterPick(id: id, values: [o]),
          ],
        ),
  ];
  final total = asks.values.fold(0, (n, a) => n + a.length) + fresh.length;
  var done = 0;
  final errors = <Object>[];
  void tick(SourceInfo s, int _) => progress?.call(s.name, ++done, total);

  var genrePicks = topGenre.isEmpty
      ? <Pick>[]
      : await fetchAcross(asks[topGenre]!, (_) => 'Popular in $topGenre', errors: errors, progress: tick);
  var different = other == null
      ? <Pick>[]
      : await fetchAcross(asks[other]!, (_) => '$other you might enjoy', errors: errors, progress: tick);
  var justAdded = await fetchAcross(fresh, (s) => 'New on ${s.name}', errors: errors, progress: tick);
  if (total > 0 && errors.length == total && like.isEmpty) throw errors.first;

  // A novel already in the library from another source isn't a pick.
  final owned = {for (final b in lib) _norm(b.title)};
  List<Pick> notOwned(List<Pick> l) => [
    for (final p in l)
      if (!owned.contains(_norm(p.card.title))) p,
  ];
  genrePicks = notOwned(genrePicks);
  different = notOwned(different);
  justAdded = notOwned(justAdded);
  for (final r in like) {
    r.picks.retainWhere((p) => p.card.inLibrary || !owned.contains(_norm(p.card.title)));
  }

  // Top Picks (recommend.rs): everything fetched joins the pool, then the whole pool is ranked by taste.
  final seen = [
    for (final p in [...genrePicks, ...different, ...justAdded, for (final r in like) ...r.picks])
      RecCard(
        sourceId: p.source.id,
        url: p.card.url,
        title: p.card.title,
        cover: p.card.cover,
        genres: recSplitGenres(text: p.card.genre ?? ''),
      ),
  ];
  final best = await recRank(fresh: seen, feedback: recFeedback(), limit: 10);
  final topPicks = visible([
    for (final r in best)
      if (byId[r.sourceId] case final src? when sources.contains(src))
        Pick(
          source: src,
          card: NovelCard(title: r.title, url: r.url, cover: r.cover, inLibrary: false, genre: r.genre),
          reason: r.reason,
          score: r.score,
          anchor: r.anchor,
        ),
  ]);

  // By Authors You Like: novels opened but not added, by authors in the library.
  final authors = {for (final b in lib) ?b.author};
  final byAuthor = [
    for (final b in seed)
      if (!b.inLibrary &&
          b.author != null &&
          authors.contains(b.author) &&
          byId.containsKey(b.sourceId) &&
          b.url != null)
        Pick(
          source: byId[b.sourceId]!,
          card: NovelCard(title: b.title, url: b.url!, cover: b.cover, inLibrary: false, genre: b.genres.firstOrNull),
          reason: 'By ${b.author}, whose novels you read',
          author: b.author,
        ),
  ];

  final genres = sourceGenres(sources)..sort((a, b) => (weight[_norm(b)] ?? 0).compareTo(weight[_norm(a)] ?? 0));
  return ForYouData(
    at: DateTime.now(),
    read: read,
    top: topPicks,
    like: like,
    authors: byAuthor,
    topGenre: topGenre.isEmpty ? null : topGenre,
    genrePicks: genrePicks,
    otherGenre: other,
    different: different,
    justAdded: justAdded,
    genres: [
      for (final g in genres)
        if (!blocked(g)) g,
    ].take(12).toList(),
  );
}

/// "this morning", "yesterday", "on 12/3" (5.20).
String whenLabel(DateTime at) {
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days == 0) {
    return at.hour < 12
        ? 'this morning'
        : at.hour < 17
        ? 'this afternoon'
        : 'this evening';
  }
  if (days == 1) return 'yesterday';
  return 'on ${at.day}/${at.month}';
}

// ---------------------------------------------------------------- The tab.

/// Browse › For You (Figma 5.3).
class ForYouView extends StatefulWidget {
  const ForYouView({super.key, required this.sources, required this.onFindNovels, required this.onFindSources});

  final List<SourceInfo> sources;
  final VoidCallback onFindNovels, onFindSources;

  @override
  State<ForYouView> createState() => ForYouViewState();
}

class ForYouViewState extends State<ForYouView> {
  ForYouData? _data;
  var _building = false;
  var _offline = false;
  String? _progress; // "Looking through Royal Road... 2 of 5 sources" (5.1)
  var _likeIndex = 0;
  static var _builtThisRun = false;
  var _libraryEmpty = false;

  @override
  void initState() {
    super.initState();
    _data = ForYouData.fromJson(appPref(key: 'foryou.cache'), widget.sources);
    forYouChanged.addListener(_changed);
    libraryChanged.addListener(_libraryMoved);
    forYouSeed()
        .then((s) {
          if (mounted) setState(() => _libraryEmpty = !s.any((b) => b.inLibrary));
        })
        .catchError((_) {});
    final stale = _data == null || DateTime.now().difference(_data!.at) > const Duration(hours: 6);
    if (!_builtThisRun || stale) {
      refresh();
    } else if (_data!.ai.isEmpty) {
      _runAiPicks();
    }
  }

  @override
  void didUpdateWidget(ForYouView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sources.length != widget.sources.length && _data == null) refresh();
  }

  @override
  void dispose() {
    forYouChanged.removeListener(_changed);
    libraryChanged.removeListener(_libraryMoved);
    _rebuild?.cancel();
    super.dispose();
  }

  Timer? _rebuild;

  /// Added or removed novels change the taste: build again a moment after the last change.
  void _libraryMoved() {
    _rebuild?.cancel();
    _rebuild = Timer(const Duration(seconds: 2), refresh);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Refresh Picks (5.4): the old picks stay while new ones load.
  Future<void> refresh() async {
    if (widget.sources.isEmpty) return;
    if (_building) {
      _again = true; // the library changed mid-build
      return;
    }
    _builtThisRun = true;
    setState(() {
      _building = true;
      _progress = null;
    });
    try {
      final d = await buildForYou(
        widget.sources,
        progress: (name, done, of) {
          if (mounted) setState(() => _progress = 'Looking through $name… $done of $of sources');
        },
      );
      final seed = await forYouSeed();
      await setAppPref(key: 'foryou.cache', value: jsonEncode(d.toJson()));
      if (!mounted) return;
      setState(() {
        _data = d;
        _offline = false;
        _libraryEmpty = !seed.any((b) => b.inLibrary);
        _likeIndex = 0;
      });
      unawaited(_runAiPicks());
    } catch (_) {
      if (mounted) setState(() => _offline = true); // 5.20: the saved picks stay, with a note
    } finally {
      if (mounted) setState(() => _building = false);
      if (_again && mounted) {
        _again = false;
        refresh();
      }
    }
  }

  var _again = false;

  Widget _refreshing() => Row(
    key: const Key('foryou-refreshing'),
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
      ),
      const SizedBox(width: 8),
      Text('Refreshing picks…', style: Txt.footnote),
    ],
  );

  Future<void> _open(Pick p) async {
    final inLibrary = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => NovelPage(source: p.source, url: p.card.url, title: p.card.title, cover: p.card.cover),
      ),
    );
    if (inLibrary != null) _mark(p, inLibrary);
  }

  void _mark(Pick p, bool inLibrary) {
    // Unchanged: no rebuild, which landed on the first frame of the back slide.
    if (!mounted || p.card.inLibrary == inLibrary) return;
    final c = p.card;
    setState(
      () => p.card = NovelCard(
        title: c.title,
        url: c.url,
        cover: c.cover,
        inLibrary: inLibrary,
        chapters: c.chapters,
        genre: c.genre,
      ),
    );
  }

  /// Why It's Here (5.8).
  Future<void> hold(Pick p) async {
    final saved = await sourceNovelSaved(sourceId: p.source.id, url: p.card.url).catchError((_) => null);
    if (!mounted) return;
    final taste = {
      for (final g in [...?_data?.genrePicks.map((x) => x.card.genre)]) ?g,
    };
    final genres = [...?saved?.genres, ?p.card.genre];
    final mine = genres.where((g) => taste.contains(g) || tastePicks()[g] == 1).toSet().take(2).join(', ');
    final strong = p.score >= 4;
    final v = await showBtSheet<String>(
      context,
      title: p.card.title,
      header: (context, _) => Row(
        children: [
          SizedBox(
            width: 56,
            height: 84,
            child: BookCover(title: p.card.title, url: p.card.cover, radius: 6),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.card.title, style: Txt.novelTitleM, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Text(
                  strong ? 'Strong match for you' : 'Picked for you',
                  style: Txt.subhead.copyWith(color: Paper.accent),
                ),
              ],
            ),
          ),
        ],
      ),
      builder: (context, _) => SingleChildScrollView(
        key: const Key('why-sheet'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text('Why it’s here', style: Txt.footnote),
            ),
            Group(
              children: [
                if (mine.isNotEmpty || genres.isNotEmpty)
                  _ValueRow(mine.isNotEmpty ? 'Your genres' : 'Genre', mine.isNotEmpty ? mine : genres.first),
                if (p.anchor != null) _ValueRow('Like', p.anchor!) else _ValueRow('Found', p.reason),
                if (saved?.rating case final r?) _ValueRow('Reader rating', r.toStringAsFixed(1)),
              ],
            ),
            const SizedBox(height: 12),
            Group(
              children: [
                MenuRow(label: 'Open Novel', icon: 'book-open', onTap: () => Navigator.of(context).pop('open')),
                MenuRow(
                  key: const Key('why-add'),
                  label: p.card.inLibrary ? 'Remove from Library' : 'Add to Library',
                  icon: p.card.inLibrary ? 'delete' : 'bookmark',
                  onTap: () => Navigator.of(context).pop('add'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Group(
              children: [
                MenuRow(
                  key: const Key('why-not-for-me'),
                  label: 'Not for Me',
                  icon: 'close',
                  onTap: () => Navigator.of(context).pop('hide'),
                ),
                if (saved?.author case final a?)
                  MenuRow(
                    key: const Key('why-hide-author'),
                    label: 'Hide Novels by This Author',
                    icon: 'eye-off',
                    color: Paper.danger,
                    onTap: () => Navigator.of(context).pop('author:$a'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'open':
        _open(p);
      case 'add':
        await setInLibrary(context, p.source, p.card, !p.card.inLibrary, (_, on) => _mark(p, on));
      case 'hide':
        // Not for Me (5.9).
        await hideNovel(p, true);
        forYouChanged.value++;
        if (mounted) {
          Toast.show(
            context,
            'You won’t see “${p.card.title}” again',
            icon: 'close',
            undo: () async {
              await hideNovel(p, false);
              forYouChanged.value++;
            },
          );
        }
      default:
        // Author Hidden (5.10).
        final a = v.substring('author:'.length);
        await hideAuthor(a, true);
        await hideNovel(p, true);
        forYouChanged.value++;
        if (mounted) {
          Toast.show(
            context,
            'You won’t see novels by $a',
            icon: 'eye-off',
            undo: () async {
              await hideAuthor(a, false);
              await hideNovel(p, false);
              forYouChanged.value++;
            },
          );
        }
    }
  }

  /// For You menu (5.6).
  Future<void> menu(Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 248,
      items: (context) => [
        MenuRow(
          key: const Key('foryou-refresh'),
          label: 'Refresh Picks',
          icon: 'refresh',
          onTap: () => Navigator.of(context).pop('refresh'),
        ),
        MenuRow(
          key: const Key('foryou-taste'),
          label: 'Your Taste',
          icon: 'star',
          onTap: () => Navigator.of(context).pop('taste'),
        ),
        MenuRow(
          key: const Key('foryou-hidden'),
          label: 'Hidden Novels',
          icon: 'eye-off',
          onTap: () => Navigator.of(context).pop('hidden'),
        ),
        const MenuGap(),
        MenuRow(
          key: const Key('foryou-all-sources'),
          label: 'Use All My Sources',
          trailing: allSources ? BtIcon('tick', color: Paper.fg) : const SizedBox(width: 20),
          onTap: () => Navigator.of(context).pop('all'),
        ),
        MenuRow(label: 'AI Picks', icon: 'settings', onTap: () => Navigator.of(context).pop('ai')),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'refresh':
        refresh();
      case 'taste':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const YourTastePage()));
        refresh();
      case 'hidden':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HiddenPage()));
      case 'all':
        await setAppPref(key: 'foryou.allSources', value: allSources ? 'off' : 'on');
        refresh();
      case 'ai':
        await aiPicksSheet();
    }
  }

  /// AI Picks (5.14): turning on shows the AI row choosing (5.15); until providers exist it ends at "not set up".
  Future<void> aiPicksSheet() async {
    final on = await showBtSheet<bool>(
      context,
      title: 'AI Picks',
      confirmKey: const Key('ai-picks-done'),
      onConfirm: (context) async => Navigator.of(context).pop(true),
      builder: (context, _) => Column(
        key: const Key('ai-picks-sheet'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Extra picks chosen by AI. Gemini and OpenRouter keys are free.',
              style: Txt.subhead.copyWith(color: Paper.fg2),
            ),
          ),
          const SizedBox(height: 14),
          Group(
            children: [
              OptionRow(
                key: const Key('ai-picks-provider'),
                label: 'Provider',
                trailing: _chevValue(aiProvider == null ? 'None' : aiServiceName(aiProvider!)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiHelpersPage())),
              ),
              if (aiProvider case final p?)
                OptionRow(
                  key: const Key('ai-picks-model'),
                  label: 'Model',
                  trailing: _chevValue(aiModel(p)),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiHelpersPage())),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'AI Picks sends only the titles and genres in your library.',
              style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
            ),
          ),
          const SizedBox(height: 16),
          PillButton(
            key: const Key('ai-picks-turn-on'),
            label: aiPicksOn ? 'Turn Off AI Picks' : 'Turn On AI Picks',
            onTap: () => Navigator.of(context).pop(!aiPicksOn),
          ),
        ],
      ),
    );
    if (on == null || !mounted) return;
    await setAppPref(key: 'ai.picks', value: on ? 'on' : 'off');
    setState(() {});
    if (on) await _runAiPicks(force: true); // 5.15 AI Choosing
  }

  var _aiChoosing = false, _aiNoSetup = false, _aiFew = false;
  String? _aiError;
  DateTime? _aiFailedAt;

  /// Ask the AI to choose from the current picks. Nothing is sent while AI Picks is off; after a failure it waits
  /// a minute before asking again on its own.
  Future<void> _runAiPicks({bool force = false}) async {
    final d = _data;
    if (!aiPicksOn || d == null) return;
    if (_aiChoosing) {
      _aiAgain = true; // new picks arrived mid-run: choose again from them after
      return;
    }
    if (!force && _aiFailedAt != null && DateTime.now().difference(_aiFailedAt!) < const Duration(seconds: 60)) return;
    setState(() {
      _aiChoosing = true;
      _aiNoSetup = false;
      _aiError = null;
      _aiFew = false;
    });
    try {
      final a = await aiActive();
      if (a == null) {
        _aiNoSetup = true;
        return;
      }
      final profile = await aiProfile();
      final got = await aiPicksFor(d, a, profile);
      // Discovery reaches past the pool; a failure there keeps the picks.
      final known = [
        for (final b in await forYouSeed()) b.title,
        for (final p in [...d.top, ...d.genrePicks, ...d.different, ...?got]) p.card.title,
      ];
      final found = await aiDiscoverFor(widget.sources, a, profile, known).catchError((Object _) => <Pick>[]);
      _aiFailedAt = null;
      if (!identical(d, _data)) return; // a newer build replaced these picks; _aiAgain runs on it
      if (got == null && found.isEmpty) {
        _aiFew = true;
      } else {
        d.ai = [...?got, ...found];
        await setAppPref(key: 'foryou.cache', value: jsonEncode(d.toJson()));
      }
    } catch (e) {
      // Rust sends the reader-facing sentence as a String; anything else is ours, not the reader's.
      _aiError = e is String ? e : 'Try again in a moment.';
      _aiFailedAt = DateTime.now();
    } finally {
      if (mounted) setState(() => _aiChoosing = false);
      if (_aiAgain && mounted) {
        _aiAgain = false;
        unawaited(_runAiPicks(force: true));
      }
    }
  }

  var _aiAgain = false;

  Future<void> _openProviders() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiProvidersPage()));
    await _runAiPicks(force: true);
  }

  Future<void> _seeAll(String title, String? sub, List<Pick> picks) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PicksPage(title: title, subtitle: sub, picks: picks, onHold: hold),
    ),
  );

  Future<void> _genre(String g) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => GenrePage(genre: g, sources: widget.sources),
    ),
  );

  Future<void> _pickLike(Rect anchor) async {
    final rows = _data!.like;
    final i = await showPopover<int>(
      context,
      anchor: anchor,
      width: 296,
      items: (context) => [
        for (final (i, r) in rows.indexed)
          MenuRow(
            key: Key('like-choice-$i'),
            label: r.title,
            trailing: i == _likeIndex ? BtIcon('tick', color: Paper.fg) : null,
            onTap: () => Navigator.of(context).pop(i),
          ),
      ],
    );
    if (i != null) setState(() => _likeIndex = i);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    // Getting Started (5.21): nothing in the library to learn from.
    if (widget.sources.isEmpty || (_libraryEmpty && (d == null || d.read == 0) && !_building)) {
      return Padding(
        padding: const EdgeInsets.only(top: 120),
        child: StateView(
          key: const Key('foryou-start'),
          art: Golpo('Reading'),
          title: 'Your Picks Will Show Up Here',
          text: 'Add a few novels to your library to get picks.',
          action: widget.sources.isEmpty ? 'Find Sources' : 'Find Novels',
          onAction: widget.sources.isEmpty ? widget.onFindSources : widget.onFindNovels,
        ),
      );
    }
    // Finding Picks, first time (5.1).
    if (d == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 150),
        child: _offline
            ? StateView(
                key: const Key('foryou-offline-first'),
                art: const StateIcon('wifi-off'),
                title: 'You’re Offline',
                text: 'Picks need your sources once. Connect to the internet and try again.',
                action: 'Try Again',
                onAction: refresh,
              )
            : StateView(
                key: const Key('foryou-finding'),
                art: Container(
                  width: 72,
                  height: 72,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
                  child: const LoadingDot(),
                ),
                title: 'Finding Novels for You',
                text: '${_progress ?? 'Looking through your sources…'}\nThis takes a minute, only the first time.',
              ),
      );
    }
    final vis = pickFilter(); // prefs read once per build, not per row
    final top = vis(d.top);
    final like = d.like.isEmpty ? null : d.like[_likeIndex.clamp(0, d.like.length - 1)];
    final hint = appPref(key: 'foryou.hint') != 'done' && top.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        if (_offline)
          // Offline (5.20).
          _Banner(
            key: const Key('foryou-offline'),
            icon: 'wifi-off',
            title: 'You’re Offline',
            text: 'Showing picks from ${whenLabel(d.at)}.',
          ),
        if (hint)
          // First Picks hint (5.2).
          _Banner(
            key: const Key('foryou-hint'),
            icon: 'eye',
            title: 'Touch and hold a novel to see why it’s here.',
            action: 'Got It',
            onAction: () async {
              await setAppPref(key: 'foryou.hint', value: 'done');
              if (mounted) setState(() {});
            },
          ),
        // Saved picks without Top Picks (built before the library had novels) still say a rebuild is running.
        if (_building && top.isEmpty) Padding(padding: const EdgeInsets.only(left: 4, top: 6), child: _refreshing()),
        if (top.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 6),
            child: _building
                ? _refreshing()
                : Text(
                    d.read > 0
                        ? 'From ${d.read} novel${d.read == 1 ? '' : 's'} you’ve read'
                        : 'From the novels in your library',
                    style: Txt.footnote,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 2, bottom: 12),
            child: Text('Top Picks', style: Txt.section),
          ),
          SizedBox(
            height: 148,
            child: ListView.separated(
              key: const Key('foryou-top'),
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: top.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) => _TopCard(
                key: Key('top-pick-$i'),
                pick: top[i],
                onTap: () => _open(top[i]),
                onHold: () => hold(top[i]),
              ),
            ),
          ),
        ],
        if (like != null && vis(like.picks, keepLibrary: true).isNotEmpty)
          _Row(
            key: const Key('row-more-like'),
            title: 'More Like',
            choice: like.title,
            onChoice: d.like.length > 1 ? _pickLike : null,
            onSeeAll: () => _seeAll('More Like', like.title, vis(like.picks, keepLibrary: true)),
            picks: vis(like.picks),
            onOpen: _open,
            onHold: hold,
          ),
        if (vis(d.authors).isNotEmpty)
          _Row(
            key: const Key('row-authors'),
            title: 'By Authors You Like',
            onSeeAll: () => _seeAll('By Authors You Like', null, vis(d.authors)),
            picks: vis(d.authors),
            onOpen: _open,
            onHold: hold,
          ),
        if (d.topGenre case final g? when vis(d.genrePicks).isNotEmpty)
          _Row(
            key: const Key('row-top-genre'),
            title: 'Top $g for You',
            onSeeAll: () => _genre(g),
            picks: vis(d.genrePicks),
            onOpen: _open,
            onHold: hold,
          ),
        if (d.otherGenre case final g? when vis(d.different).isNotEmpty)
          _Row(
            key: const Key('row-different'),
            over: '$g you might enjoy',
            title: 'Something Different',
            onSeeAll: () => _genre(g),
            picks: vis(d.different),
            onOpen: _open,
            onHold: hold,
          ),
        // Picked by AI (5.3, 5.14–5.16).
        if (aiPicksOn && !_aiChoosing && vis(d.ai).isNotEmpty)
          _Row(
            key: const Key('row-ai'),
            title: 'Picked by AI',
            onSeeAll: () => _seeAll('Picked by AI', null, vis(d.ai)),
            picks: vis(d.ai),
            onOpen: _open,
            onHold: hold,
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 28, bottom: 12),
            child: Text('Picked by AI', style: Txt.section),
          ),
          if (!aiPicksOn)
            _Banner(
              key: const Key('ai-picks-card'),
              icon: 'star',
              title: 'Get picks chosen by AI. Free with a free key.',
              action: 'Turn On',
              onAction: aiPicksSheet,
            )
          else if (_aiChoosing)
            const _Banner(key: Key('ai-picks-choosing'), dot: true, title: 'The AI is choosing novels for you…')
          else if (_aiNoSetup)
            _Banner(
              key: const Key('ai-picks-problem'),
              icon: 'alert',
              title: AiProblem.notSetUp.title,
              text: AiProblem.notSetUp.body,
              action: 'Add Key',
              onAction: _openProviders,
            )
          else if (_aiFew)
            const _Banner(
              key: Key('ai-picks-few'),
              icon: 'star',
              title: 'AI Picks needs a few more picks first',
              text: 'Open some novels from your sources, then refresh.',
            )
          else
            _Banner(
              key: const Key('ai-picks-error'),
              icon: 'alert',
              title: 'AI Picks couldn’t load',
              text: _aiError ?? 'Try again in a moment.',
              action: 'Try Again',
              onAction: () => _runAiPicks(force: true),
            ),
        ],
        if (vis(d.justAdded).isNotEmpty)
          _Row(
            key: const Key('row-just-added'),
            title: 'Just Added',
            onSeeAll: () => _seeAll('Just Added', null, vis(d.justAdded)),
            picks: vis(d.justAdded),
            onOpen: _open,
            onHold: hold,
          ),
        if (d.genres.isNotEmpty) ...[
          // Browse by Genre (5.5b).
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 28, bottom: 12),
            child: Text('Browse by Genre', style: Txt.section),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final g in d.genres) OptionChip(key: Key('genre-$g'), label: g, on: false, onTap: () => _genre(g)),
            ],
          ),
        ],
      ],
    );
  }
}

Widget _chevValue(String v) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Text(v, style: Txt.body.copyWith(color: Paper.fg2)),
    const SizedBox(width: 6),
    BtIcon('chev-right', size: 14, color: Paper.fg2),
  ],
);

class _ValueRow extends StatelessWidget {
  const _ValueRow(this.label, this.value);

  final String label, value;

  @override
  Widget build(BuildContext context) => OptionRow(
    label: label,
    trailing: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 210),
      child: Text(
        value,
        style: Txt.body.copyWith(color: Paper.fg2),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
  );
}

/// White card with an icon, text and an accent action (5.2 hint, 5.3 AI card, 5.20 offline).
class _Banner extends StatelessWidget {
  const _Banner({super.key, this.icon, required this.title, this.text, this.action, this.onAction, this.dot = false});

  final String? icon, text, action;
  final String title;
  final bool dot;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(18)),
    child: Row(
      children: [
        if (dot)
          Container(
            width: 9,
            height: 9,
            margin: const EdgeInsets.only(left: 4, right: 4),
            decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
          )
        else if (icon != null)
          BtIcon(icon!, size: 22, color: icon == 'wifi-off' ? Paper.fg2 : Paper.accent),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Txt.subhead.copyWith(color: Paper.fg)),
              if (text != null) ...[const SizedBox(height: 2), Text(text!, style: Txt.footnote)],
            ],
          ),
        ),
        if (action != null) ...[const SizedBox(width: 12), LinkButton(label: action!, onTap: onAction)],
      ],
    ),
  );
}

/// Top Picks card (5.3): cover, title, genre · source, the reason in accent.
class _TopCard extends StatelessWidget {
  const _TopCard({super.key, required this.pick, required this.onTap, required this.onHold});

  final Pick pick;
  final VoidCallback onTap, onHold;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    onLongPress: onHold,
    child: Container(
      width: 310,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
      child: Row(
        children: [
          SizedBox(
            width: 82,
            height: 124,
            child: BookCover(title: pick.card.title, url: pick.card.cover),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(pick.card.title, style: Txt.novelTitleM, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 6),
                Text(
                  [?pick.card.genre, pick.source.name].join(' · '),
                  style: Txt.footnote,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: BtIcon('star', size: 14, color: Paper.accent),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        pick.reason,
                        style: Txt.footnote.copyWith(color: Paper.accent),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// A titled row of covers with See All (5.3): "More Like / Trash of the Count's Family ▾", "Top Cultivation for You".
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.title,
    this.over,
    this.choice,
    this.onChoice,
    required this.onSeeAll,
    required this.picks,
    required this.onOpen,
    required this.onHold,
  });

  final String title;
  final String? over, choice;
  final ValueChanged<Rect>? onChoice;
  final VoidCallback onSeeAll;
  final List<Pick> picks;
  final ValueChanged<Pick> onOpen, onHold;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 28),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (over != null) Text(over!, style: Txt.footnote),
                  Text(title, style: Txt.section),
                  if (choice != null)
                    Builder(
                      builder: (b) => GestureDetector(
                        key: const Key('like-choice'),
                        onTap: onChoice == null ? null : () => onChoice!(rectOf(b)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                choice!,
                                style: Txt.headline.copyWith(color: Paper.accent, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)]),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (onChoice != null) ...[
                              const SizedBox(width: 6),
                              BtIcon('chev-down', size: 14, color: Paper.accent),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            GestureDetector(
              key: Key('see-all-$title'),
              behavior: HitTestBehavior.opaque,
              onTap: onSeeAll,
              child: Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 2),
                child: Row(
                  children: [
                    Text('See All', style: Txt.body.copyWith(color: Paper.accent)),
                    const SizedBox(width: 4),
                    BtIcon('chev-right', size: 13, color: Paper.accent),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      SizedBox(
        height: 236,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          itemCount: picks.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (_, i) => SizedBox(
            width: 110,
            child: NovelCell(
              novel: picks[i].card,
              source: picks[i].source.name,
              onTap: () => onOpen(picks[i]),
              onHold: (_) => onHold(picks[i]),
            ),
          ),
        ),
      ),
    ],
  );
}

// ---------------------------------------------------------------- Pages.

/// See All for a For You row (5.12 More Like): a cover grid.
class PicksPage extends StatefulWidget {
  const PicksPage({super.key, required this.title, this.subtitle, required this.picks, required this.onHold});

  final String title;
  final String? subtitle;
  final List<Pick> picks;
  final Future<void> Function(Pick p) onHold;

  @override
  State<PicksPage> createState() => _PicksPageState();
}

class _PicksPageState extends State<PicksPage> {
  @override
  void initState() {
    super.initState();
    forYouChanged.addListener(_changed);
  }

  @override
  void dispose() {
    forYouChanged.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => _GridPage(
    title: widget.title,
    subtitle: widget.subtitle,
    subtitleAccent: true,
    picks: visible(widget.picks, keepLibrary: true),
    onHold: (p) async {
      await widget.onHold(p);
      if (mounted) setState(() {});
    },
  );
}

class _GridPage extends StatelessWidget {
  const _GridPage({
    required this.title,
    this.subtitle,
    this.subtitleAccent = false,
    required this.picks,
    required this.onHold,
    this.header,
    this.action,
    this.footer,
    this.controller,
  });

  final String title;
  final String? subtitle;
  final bool subtitleAccent;
  final List<Pick> picks;
  final ValueChanged<Pick> onHold;
  final Widget? header, action, footer;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width;
    // Three columns on a phone; a tablet fits as many cells of at most 150 as the width allows.
    final cols = ((width - 32 + 16) / (150 + 16)).ceil();
    final cell = (width - 32 - (cols - 1) * 16) / cols;
    return Scaffold(
      backgroundColor: Paper.bg,
      body: Stack(
        children: [
          CustomScrollView(
            controller: controller,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, pad.top + 58, 20, 16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Txt.largeTitle),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(subtitle!, style: Txt.subhead.copyWith(color: subtitleAccent ? Paper.accent : Paper.fg2)),
                      ],
                      if (header != null) ...[const SizedBox(height: 16), header!],
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 20,
                    mainAxisExtent: cell * 1.5 + 50,
                  ),
                  itemCount: picks.length,
                  itemBuilder: (context, i) => NovelCell(
                    key: Key('pick-$i'),
                    novel: picks[i].card,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<bool>(
                        builder: (_) => NovelPage(
                          source: picks[i].source,
                          url: picks[i].card.url,
                          title: picks[i].card.title,
                          cover: picks[i].card.cover,
                        ),
                      ),
                    ),
                    onHold: (_) => onHold(picks[i]),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(24, 16, 24, pad.bottom + 40),
                  child: Center(child: footer ?? const SizedBox.shrink()),
                ),
              ),
            ],
          ),
          Positioned(
            top: pad.top + 6,
            left: 16,
            child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).pop()),
          ),
          if (action != null) Positioned(top: pad.top + 6, right: 16, child: action!),
        ],
      ),
    );
  }
}

/// A genre from every source (5.13 Tag), Popular or Latest, with Filters (5.13b).
class GenrePage extends StatefulWidget {
  const GenrePage({super.key, required this.genre, required this.sources});

  final String genre;
  final List<SourceInfo> sources;

  @override
  State<GenrePage> createState() => _GenrePageState();
}

class _GenrePageState extends State<GenrePage> {
  final _scroll = ScrollController();
  final _picks = <Pick>[];
  var _latest = false;
  var _page = 0;
  var _loading = false;
  var _end = false;
  Object? _error;
  int _gen = 0;
  String _status = 'Any'; // Any · Ongoing · Completed
  double _minRating = 0;
  late Set<String> _off = {}; // source ids turned off in Filters
  Map<String, double> _ratings = {}; // known ratings (novels opened before), by url

  List<SourceInfo> get _withGenre => [
    for (final s in widget.sources)
      if (genreOption(s, widget.genre) != null) s,
  ];

  @override
  void initState() {
    super.initState();
    forYouSeed()
        .then((seed) {
          _ratings = {
            for (final b in seed)
              if (b.url != null && b.rating != null) b.url!: b.rating!,
          };
        })
        .catchError((_) {});
    _scroll.addListener(() {
      _ahead();
    });
    _more();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The source's filters for this genre, sort and status; null when the source can't do the status asked.
  List<FilterPick>? _picked(SourceInfo s) {
    final (gid, gopt) = genreOption(s, widget.genre)!;
    final out = [
      FilterPick(id: gid, values: [gopt]),
    ];
    if (_latest) {
      if (sortOption(s, ['Latest', 'Latest Updates', 'New', 'Newest']) case (final id, final o)?) {
        final g = s.filters.firstWhere((f) => f.id == id);
        if (!g.disabledBy.contains(gid)) out.add(FilterPick(id: id, values: [o]));
      }
    }
    if (_status != 'Any') {
      final g = s.filters.where((f) => f.id.toLowerCase().contains('status')).firstOrNull;
      final o = g?.options.where((o) => o.label.toLowerCase() == _status.toLowerCase()).firstOrNull;
      if (g == null || o == null) return null;
      out.add(FilterPick(id: g.id, values: [o.id]));
    }
    return out;
  }

  /// Pages load in the background, like a source's own feed ([screensAhead]).
  void _ahead() {
    if (!mounted || !_scroll.hasClients || _error != null) return;
    if (_scroll.position.extentAfter < screensAhead * _scroll.position.viewportDimension) _more();
  }

  Future<void> _more() async {
    if (_loading || _end) return;
    final gen = _gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    final errors = <Object>[];
    final asks = [
      for (final s in _withGenre)
        if (!_off.contains(s.id))
          if (_picked(s) case final p?) (s, p),
    ];
    final got = await fetchAcross(asks, (_) => 'Popular in ${widget.genre}', page: _page + 1, errors: errors);
    if (!mounted || gen != _gen) return;
    setState(() {
      _loading = false;
      _page++;
      final seen = {for (final p in _picks) p.card.url};
      final fresh = [...got.where((p) => seen.add(p.card.url))];
      _picks.addAll(fresh);
      _end = fresh.isEmpty;
      if (got.isEmpty && errors.isNotEmpty) _error = errors.first;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _ahead());
  }

  void _restart() {
    _gen++;
    setState(() {
      _picks.clear();
      _page = 0;
      _end = false;
      _loading = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _more();
  }

  // ponytail: Minimum Rating only knows novels opened before (lists don't carry ratings); unknown ones stay.
  List<Pick> get _shown => [
    for (final p in visible(_picks, keepLibrary: true))
      if (_minRating == 0 || (_ratings[p.card.url] ?? 5) >= _minRating) p,
  ];

  /// Filters (5.13b).
  Future<void> _filters() async {
    final before = (_status, _minRating, {..._off});
    final kept = await showBtSheet<bool>(
      context,
      title: 'Filters',
      confirmKey: const Key('genre-filters-done'),
      onConfirm: (context) async => Navigator.of(context).pop(true),
      onReset: () {
        _status = 'Any';
        _minRating = 0;
        _off = {};
      },
      builder: (context, setSheet) => SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: Text('Status', style: Txt.footnote),
            ),
            Segments(
              labels: const ['Any', 'Ongoing', 'Completed'],
              index: ['Any', 'Ongoing', 'Completed'].indexOf(_status),
              onChanged: (i) => setSheet(() => _status = ['Any', 'Ongoing', 'Completed'][i]),
            ),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text('Minimum Rating', style: Txt.footnote),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (v, l) in [(0.0, 'Any'), (3.0, '3★ & Up'), (4.0, '4★ & Up'), (4.5, '4.5★ & Up')])
                  OptionChip(label: l, on: _minRating == v, onTap: () => setSheet(() => _minRating = v)),
              ],
            ),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text('Sources', style: Txt.footnote),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in widget.sources)
                  OptionChip(
                    key: Key('genre-source-${s.id}'),
                    label: s.name,
                    on: genreOption(s, widget.genre) != null && !_off.contains(s.id),
                    enabled: genreOption(s, widget.genre) != null,
                    onTap: () => setSheet(() => _off.contains(s.id) ? _off.remove(s.id) : _off.add(s.id)),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '${widget.genre} novels from every source you’ve added. Turn a source off to leave it out.',
                style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)]),
              ),
            ),
          ],
        ),
      ),
    );
    if (kept != true) {
      _status = before.$1;
      _minRating = before.$2;
      _off = before.$3;
      return;
    }
    if (before.$1 != _status || before.$3.length != _off.length || !before.$3.containsAll(_off)) {
      _restart();
    } else {
      setState(() {});
    }
  }

  int get _filterCount => (_status != 'Any' ? 1 : 0) + (_minRating > 0 ? 1 : 0) + (_off.isNotEmpty ? 1 : 0);

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return _GridPage(
      controller: _scroll,
      title: widget.genre,
      subtitle: _withGenre.isEmpty ? 'None of your sources list this genre' : 'From all your sources',
      picks: shown,
      onHold: (p) => showCoverMenu(context, p.source, p.card, Rect.zero, (n, on) {
        final i = _picks.indexOf(p);
        if (i >= 0) {
          setState(
            () => _picks[i].card = NovelCard(title: n.title, url: n.url, cover: n.cover, inLibrary: on, genre: n.genre),
          );
        }
      }),
      header: Segments(
        labels: const ['Popular', 'Latest'],
        index: _latest ? 1 : 0,
        onChanged: (i) {
          if ((i == 1) == _latest) return;
          _latest = i == 1;
          _restart();
        },
      ),
      action: Stack(
        clipBehavior: Clip.none,
        children: [
          GlassButton(key: const Key('genre-filters'), icon: 'filter', label: 'Filters', onTap: _filters),
          if (_filterCount > 0)
            Positioned(
              top: -2,
              right: -2,
              child: Container(
                width: 18,
                height: 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                child: Text('$_filterCount', style: Txt.label.copyWith(color: Paper.onInverse)),
              ),
            ),
        ],
      ),
      footer: _loading
          ? const LoadingDot()
          : _error != null && shown.isEmpty
          ? StateView(
              art: const StateIcon('wifi-off'),
              title: 'Couldn’t Load ${widget.genre}',
              text: failureText(_error!, 'your sources'),
              action: 'Try Again',
              onAction: _restart,
            )
          : shown.isEmpty
          ? StateView(
              key: const Key('genre-empty'),
              art: Golpo('Search'),
              title: 'No Novels Match',
              text: 'Try other filters, or turn more sources on.',
            )
          : null,
    );
  }
}

/// Your Taste (5.17): tap a genre once to like it, twice to avoid it, again to reset.
class YourTastePage extends StatefulWidget {
  const YourTastePage({super.key});

  @override
  State<YourTastePage> createState() => _YourTastePageState();
}

class _YourTastePageState extends State<YourTastePage> {
  Future<void> _tap(String g) async {
    final v = tastePicks()[g] ?? 0;
    await setTaste(g, v == 0 ? 1 : (v == 1 ? -1 : 0));
    forYouChanged.value++;
    if (mounted) setState(() {});
  }

  Widget _chips(List<String> genres) {
    final t = tastePicks();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final g in genres) _TasteChip(key: Key('taste-$g'), label: g, value: t[g] ?? 0, onTap: () => _tap(g)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => TitlePage(
    key: const Key('your-taste'),
    children: [
      pageTitle('Your Taste', 'Tap a genre once to like it, twice to avoid it, again to reset.'),
      pageLabel('Main Genres'),
      _chips(mainGenres),
      pageLabel('Web Novel Genres'),
      _chips(webGenres),
      pageLabel('Content'),
      Panel(
        indent: 16,
        radius: 20,
        children: [
          for (final MapEntry(key: k, value: (label, detail, _)) in contentKinds.entries)
            SwitchRow(
              key: Key('content-$k'),
              label: label,
              detail: detail,
              on: contentOn(k),
              onTap: () async {
                await setContent(k, !contentOn(k));
                forYouChanged.value++;
                if (mounted) setState(() {});
              },
            ),
        ],
      ),
    ],
  );
}

class _TasteChip extends StatelessWidget {
  const _TasteChip({super.key, required this.label, required this.value, required this.onTap});

  final String label;
  final int value; // 1 liked, -1 avoided
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = value == 0 ? Paper.fg : (value > 0 ? Paper.accent : Paper.fg2);
    return Semantics(
      button: true,
      selected: value != 0,
      label: value > 0 ? '$label, liked' : (value < 0 ? '$label, avoided' : label),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: value > 0 ? Paper.accentTint : Paper.selected,
            borderRadius: BorderRadius.circular(17),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (value != 0) ...[
                BtIcon(value > 0 ? 'tick' : 'close', size: 14, color: value > 0 ? Paper.accent : Paper.danger),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: Txt.subhead.copyWith(
                  color: color,
                  decoration: value < 0 ? TextDecoration.lineThrough : null,
                  decorationColor: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hidden (5.18): Not for Me novels and hidden authors, with Show Again (5.19).
class HiddenPage extends StatefulWidget {
  const HiddenPage({super.key});

  @override
  State<HiddenPage> createState() => _HiddenPageState();
}

class _HiddenPageState extends State<HiddenPage> {
  @override
  Widget build(BuildContext context) {
    final novels = hiddenNovels();
    final authors = hiddenAuthors();
    Widget show(String key, Future<void> Function() onTap, String toast) => LinkButton(
      key: Key(key),
      label: 'Show Again',
      onTap: () async {
        await onTap();
        forYouChanged.value++;
        if (!mounted) return;
        setState(() {});
        Toast.show(this.context, toast, icon: 'check-circle', bottom: 24);
      },
    );
    return TitlePage(
      key: const Key('hidden-page'),
      children: [
        pageTitle('Hidden'),
        if (novels.isEmpty && authors.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 80),
            child: StateView(
              art: const StateIcon('eye'),
              title: 'Nothing Hidden',
              text: 'Novels you mark Not for Me show up here.',
            ),
          ),
        if (novels.isNotEmpty) ...[
          pageLabel('Novels'),
          Panel(
            indent: 16,
            radius: 20,
            children: [
              for (final n in novels)
                Container(
                  height: 60,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 28,
                        height: 42,
                        child: BookCover(title: n['t'] as String, url: n['c'] as String?, radius: 3),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(n['t'] as String, style: Txt.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      show('show-again-${n['u']}', () async {
                        await _save('foryou.hidden', hiddenNovels()..removeWhere((x) => x['u'] == n['u']));
                      }, '${n['t']} can show up in For You again'),
                    ],
                  ),
                ),
            ],
          ),
        ],
        if (authors.isNotEmpty) ...[
          pageLabel('Authors'),
          Panel(
            indent: 16,
            radius: 20,
            children: [
              for (final a in authors)
                Container(
                  height: 56,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(child: Text(a, style: Txt.body)),
                      show('show-author-$a', () => hideAuthor(a, false), 'Novels by $a can show up again'),
                    ],
                  ),
                ),
            ],
          ),
        ],
        if (novels.isNotEmpty || authors.isNotEmpty)
          pageNote('Novels you mark Not for Me show up here.'),
      ],
    );
  }
}
