import 'dart:async';

import '../../l10n/l10n.dart';
import '../more/sync.dart' show Sync;

import 'dart:convert';
import 'dart:io' show File;
import 'dart:math';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/pdf.dart';
import '../../src/rust/api/stats.dart';
import '../browse/browse.dart' show openInBrowser, solving;
import '../browse/links.dart' show LockedChapter, needsSignIn, showLockedChapter;
import '../listen/listen.dart';
import '../listen/now_playing.dart';
import '../library/library_page.dart' show BookCover;
import '../../theme/components.dart';
import '../../theme/liquid.dart' show LiquidScope;
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import '../../theme/swipe_tabs.dart';
import 'appearance.dart';
import 'chapter_image.dart';
import 'find_replace.dart';
import 'fonts.dart';
import '../more/stats_extras.dart' show MilestonePage, milestones;
import '../more/streak_page.dart' show DayCompletePage;
import 'marks.dart';
import 'rail.dart';
import 'search.dart';
import 'share_quote.dart';
import 'overview.dart';
import 'page_curl.dart';
import 'paper_page.dart';
import 'pdf_import.dart';
import 'session.dart';
import '../trackers/trackers.dart' show Trackers;
import 'reader_ai.dart';
import '../ai/ai.dart' show AiBook, AiEntry, aiCatchUp, aiOn, showCharacter, WhosWhoPage;

part 'pages.dart';
part 'pdf_page.dart';

/// A block in the reader list, tagged with where it came from.
/// A list row in scroll mode: the block's text from `$2` to `$3` ([_ReaderPageState._rowsOf]).
typedef _Row = (_Item, int, int);

/// [chapters] with the one called [id] read, for the lists in an open book.
List<ChapterItem> withRead(List<ChapterItem> chapters, int id) => [
  for (final c in chapters)
    c.id != id || c.isRead
        ? c
        : ChapterItem(
            id: c.id,
            index: c.index,
            title: c.title,
            isRead: true,
            downloaded: c.downloaded,
            words: c.words,
            bookmarked: c.bookmarked,
            date: c.date,
            url: c.url,
          ),
];

class _Item {
  const _Item(this.chapter, this.block, this.data, {this.last = false});

  /// Position in the book's chapter list (not the chapter id).
  final int chapter;
  final int block;
  final Block data;

  /// Last block of its chapter: the gap before the next chapter goes after it.
  final bool last;
}

final _rtl = RegExp(r'[֐-ࣿיִ-﷿ﹰ-﻿]');

/// The paragraph being read aloud (Figma 3.36 "Spoken sentence"): tinted, 6 pt wider and 4 pt taller than its text.
class _Spoken extends StatelessWidget {
  const _Spoken({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned(
        left: -6,
        right: -6,
        top: -4,
        bottom: -4,
        child: DecoratedBox(
          key: const Key('spoken'),
          decoration: BoxDecoration(
            color: Palette.of(context).accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(6),
          ),
        ),
      ),
      child,
    ],
  );
}

/// Add reading time; when it completes today's goal, celebrate over [of]'s page.
void _recordTime(State of, int bookId, int seconds) {
  final offset = DateTime.now().timeZoneOffset.inMinutes;
  statsRecord(bookId: bookId, seconds: seconds, offsetMinutes: offset).then((streak) async {
    // Day Complete (Figma 7.13): today's goal was just met.
    if (streak == null || !of.mounted || ModalRoute.of(of.context)?.isCurrent != true) return;
    final v = await statsView(range: StatsRange.week, offsetMinutes: offset);
    if (!of.mounted) return;
    Haptic.done(); // today's goal met
    Navigator.of(of.context).push(
      PageRouteBuilder<void>(
        transitionDuration: Motion.page,
        reverseTransitionDuration: Motion.page,
        // Streak — Milestone (7.14) on day 7, 30 and 100.
        pageBuilder: (_, _, _) =>
            milestones.contains(streak) ? MilestonePage(days: streak) : DayCompletePage(streak: streak, week: v.week),
        transitionsBuilder: (_, a, _, child) => fadeIn(a, child),
      ),
    );
  }, onError: (_) {});
}

/// Continuous-scroll reader across chapters (Figma reader "F5", text only).
///
/// The list is anchored at a block (centre sliver): blocks before it grow upwards, so
/// opening at a saved position or a chapter never lays out the text in between, and
/// loading the previous chapter never moves what is on screen (spec §9.2, Phase 0.5 finding 4).
// ponytail: loaded chapters stay in memory for the session (~10 KB each); StreamWindowPlanner
// evicts far chapters when long sessions need it. The pill's Listen and Auto-Scroll buttons and the
// More menu's other rows (Figma 3.3, 3.5) are left out until those features exist.
class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, required this.book, this.startChapter});

  final BookItem book;

  /// Open at the start of this chapter (index) instead of where reading stopped (novel page rows).
  final int? startChapter;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with SingleTickerProviderStateMixin {
  List<ChapterItem> _chapters = const [];
  SearchState? _search; // match bar (Figma 3.21)

  /// Items above the anchor, nearest first.
  final _before = <_Item>[];

  /// The anchor and everything after it.
  final _after = <_Item>[];
  int _first = 0, _last = 0; // loaded chapter range
  int _gen = 0; // bumped on every jump; stale loads are dropped
  int _anchorGen = 0; // key of the anchor sliver; changes only when a jump's blocks arrive
  bool _loadingPrev = false, _loadingNext = false, _ready = false;
  String? _error; // an online chapter could not be fetched
  String? _nextError; // the next online chapter could not be fetched: shown inline at the end (Figma 3.62)
  bool _chrome = false; // opens immersive (Figma 3.1); a tap shows the controls (3.3)
  EdgeInsets _bars = EdgeInsets.zero; // largest system bar insets seen, so text never moves as bars hide
  _Item? _top;
  ValueNotifier<ReaderSettings>? _settings;
  List<BookmarkItem> _marks = const [];

  // Highlights and notes (Figma 3.71–3.78).
  List<MarkItem> _hl = const [];
  Map<(int, int), List<MarkItem>> _hlAt = const {}; // (chapter index, block) -> marks
  _Item? _selItem;
  TextRange? _sel;
  bool _selecting = false; // finger still down
  int? _openMark;
  static int _mode = 0, _colour = 0; // Mode Bar opens in the last used mode and colour
  final _scribble = Scribble(); // strokes being drawn (Figma 3.82)
  (int, _Item?, _Item?, List<_Row>)? _rowsUp, _rowsDown; // [_rowsOf] for _before, _after
  final _paraKeys = Expando<GlobalKey>(); // scribbles are saved in their paragraph's coordinates

  /// An inline card under a paragraph that isn't a mark's: Look Up, Translate (3.74, 3.75) or a name (3.85).
  (_Item, String, String)? _card;

  /// Who's Who for this novel (3.84); null until the AI helpers build it.
  late final List<AiEntry>? _whosWho = AiBook.of(widget.book.id).whosWho;
  final _mentions = <int, List<(int, TextRange, AiEntry)>>{}; // chapter → first mentions
  final _listKey = GlobalKey();
  final _scroll = ScrollController();

  // Chapter rail (Figma 3.67–3.70): shows while scrolling, fades 1.5 s after.
  bool _rail = false, _scrubbing = false;
  Timer? _railTimer;

  // Auto-Scroll (3.34, 3.35).
  late final Ticker _ticker = createTicker(_tick);
  bool _auto = false, _autoPaused = false;
  double _pageDue = 0; // Pages mode: how far Auto-Scroll has "scrolled" since the last page turn
  String _bookLang = 'en';
  int _speed = 3;
  Duration? _lastTick;

  // Listen (3.36, 3.37): the Android read-aloud service speaks blocks from where you are.
  bool get _listening => listening.book?.id == widget.book.id;
  bool get _speaking => listening.playing;
  _Item? _spokenNow;
  int _spokenAt = 0; // where in its text the voice is
  static const _screen = MethodChannel('booktale/screen');

  Offset? _down; // where the last finger went down: Tap Edges (Figma 7.52) needs the side of the page
  bool _keepOn = false, _volumeKeys = false;
  String _orientation = 'auto';
  static const _keys = MethodChannel('booktale/keys'); // Android sends volume keys here while they turn pages

  static const _prefetch = 8; // load the next chapter when this many blocks are left

  // Pages mode (Figma 3.32, 3.33, 3.63–3.66).
  // A new key on every jump: a kept GlobalKey carried the old pages over and stayed on the old chapter.
  var _pagesKey = GlobalKey<_PagesState>();
  (int, int) _pStart = (0, 0); // where the pages open after a jump: (chapter, block)
  // Where this chapter was opened (or jumped to) and when. The place isn't saved, so it doesn't move or sync, until
  // the reader moves off it or stays 10 s: opening a chapter by mistake and backing out keeps the old place.
  (int, int)? _openedAt;
  DateTime _openedTime = DateTime.now();
  bool _readHere = false;
  String _pageNo = '';
  bool _coach = false; // Tap Zones, first time only
  bool get _paged => _settings?.value.paged ?? false;

  // Pinch to Chapter Overview (Figma 3.88–3.91).
  final _pinch = Pinch();
  bool _pinchCoach = false, _overviewOpen = false;

  // Statistics (Figma 7.3): seconds of active reading, sent every half minute and when the reader closes.
  // Active = app in front and a touch or scroll in the last 3 minutes, or Listen / Auto-Scroll running.
  Timer? _clock;
  int _active = 0;
  int _ticks = 0; // seconds since the last flush, listening too: the player counts those itself
  DateTime _touched = DateTime.now();
  static int get _offset => DateTime.now().timeZoneOffset.inMinutes;

  // Words read this sitting (top-right counter, card on close).
  final _session = ReadingSession();
  (int, int)? _lastTop; // (chapter, block) at the last tick
  int _passed = 0; // words since then
  bool _leaving = false; // the session card was shown: let the pop through

  /// The top of the page is now at [block] of [chapter]: what it moved forward over counts as read, the end of a
  /// chapter too.
  void _pass(int chapter, int block) {
    if (_lastTop case (final c, final b)) {
      for (final i in [..._before, ..._after]) {
        final after = i.chapter > c || i.chapter == c && i.block >= b;
        if (after && (i.chapter < chapter || i.chapter == chapter && i.block < block)) {
          _passed += _words.allMatches(i.data.text).length;
        }
      }
    }
    _lastTop = (chapter, block);
  }

  void _clockTick() {
    // Null = not reported yet (and what tests reset it to): count it as in front.
    final life = WidgetsBinding.instance.lifecycleState;
    final front = life == null || life == AppLifecycleState.resumed;
    final busy =
        DateTime.now().difference(_touched) < const Duration(minutes: 3) || _speaking || (_auto && !_autoPaused);
    if (front && busy) {
      _ticks++;
      if (!_speaking) _active++;
    }
    if (_top case final t?) _pass(t.chapter, t.block);
    _session.tick(active: front && busy, passed: _passed);
    _passed = 0;
    if (_ticks >= 30) _flushTime(); // with nothing read it still asks whether listening met the goal
  }

  void _flushTime() {
    _recordTime(this, widget.book.id, _active);
    _active = _ticks = 0;
  }

  final _finished = <int>{}; // in this sitting, so each is told once

  /// Passing into the next chapter, or reaching the very end, finishes the one before (7.4 Chapters tile).
  void _chapterRead(int chapter) {
    if (chapter < 0 || chapter >= _chapters.length || !_finished.add(chapter)) return;
    final id = _chapters[chapter].id;
    statsChapterRead(chapterId: id, offsetMinutes: _offset).then((_) {
      if (mounted) setState(() => _chapters = withRead(_chapters, id));
    }).ignore();
    // Figma 3.57: linked trackers follow, after an Undo window.
    Trackers.chapterRead(_inner, widget.book.id, chapter + 1, bottom: 28).catchError((_) => false);
    // Recap and Who's Who keep up (every 5 chapters, in the background), once the read mark has landed.
    Future<void>.delayed(const Duration(seconds: 3), () => aiCatchUp(widget.book.id, widget.book.title)).ignore();
  }

  @override
  void initState() {
    super.initState();
    // The book's language, for Translate.
    bookLang(widget.book.id, widget.book.sourceId).then((l) => _bookLang = l).catchError((_) => _bookLang);
    listening.addListener(_pollListen);
    Recede.changes.addListener(_recede);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _clockTick());
    _keys.setMethodCallHandler((c) async {
      if (c.method == 'turn' && ModalRoute.of(context)?.isCurrent == true) _turn(c.arguments as int);
    });
    _init();
  }

  /// A sheet or Now Playing shrinks the reader back: the bar icons turn light over the black edge.
  void _recede() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    Recede.changes.removeListener(_recede);
    // Sync Settings › Closing a Novel: after the last position is saved.
    Future<void>.delayed(const Duration(seconds: 1), () => Sync.auto('close'));
    // After this frame: the tree is locked during dispose and NavFade listens. Only if it's still ours, so a reader
    // opened meanwhile keeps its colour.
    final mine = navFadeColor.value;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (navFadeColor.value == mine) navFadeColor.value = null;
      })
      ..ensureVisualUpdate();
    _save();
    _clock?.cancel();
    if (_active > 0) _flushTime();
    _session.dispose();
    _settings?.dispose();
    resetBrightness();
    _railTimer?.cancel();
    _ticker.dispose();
    _scroll.dispose();
    _scribble.dispose();
    listening.removeListener(_pollListen);
    _keys.setMethodCallHandler(null);
    if (_volumeKeys) _screen.invokeMethod<void>('volumeKeys', false).ignore();
    if (_orientation != 'auto') SystemChrome.setPreferredOrientations(const []);
    if (_keepOn) _screen.invokeMethod<void>('keepOn', false).ignore();
    // Read-aloud keeps going after the reader closes: the mini player above the tab bar carries it (HomeShell).
    _exclude(null);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _init() async {
    final chapters = await bookChapters(bookId: widget.book.id);
    final pos = await readingPosition(bookId: widget.book.id);
    final settings = await readerSettings(bookId: widget.book.id);
    await Fonts.loadSaved().catchError((_) {}); // a downloaded font must be registered before the text lays out
    if (!mounted || chapters.isEmpty) return;
    _chapters = chapters;
    _settings = ValueNotifier(settings)..addListener(_settingsChanged);
    _settingsChanged();
    _loadMarks();
    _loadHl();
    final start = widget.startChapter;
    final c = start != null
        ? start.clamp(0, chapters.length - 1)
        : pos == null
        ? 0
        : max(0, chapters.indexWhere((ch) => ch.id == pos.chapterId));
    _afterSlide(() {
      if (!_chrome) _immersive(); // controls opened meanwhile keep the bars
    });
    await _open(c, start != null ? 0 : pos?.paragraphIndex ?? 0);
    // 3.88: say once that a pinch shows every chapter (books with more than one).
    if (chapters.length > 1 && appPref(key: 'reader.pinchCoach') == null) {
      Future<void>.delayed(const Duration(milliseconds: 1500), () {
        if (mounted && !_coach) setState(() => _pinchCoach = true);
      });
    }
    // Figma 3.2: say where reading resumed, with a way back to the chapter start.
    if (mounted && _ready && start == null && pos != null && pos.paragraphIndex > 0) {
      _afterSlide(() => Toast.show(
        context,
        'Resumed at ${(pos.fraction * 100).round()}%',
        icon: 'history',
        action: l10n.startOfChapter,
        undo: () => _open(c, 0),
        bottom: 28,
      ));
    }
  }

  /// Show or hide the controls; the system bars go with them (Figma 3.1 has none).
  void _setChrome(bool on) {
    if (on == _chrome) return;
    setState(() => _chrome = on);
    on ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge) : _immersive();
  }

  /// [f] once the page has slid in. Hiding the bars mid-slide resized the window twice: a frame lost waiting for
  /// Android, then the whole app laid out again. The text doesn't move after: it keeps the bars' insets ([_bars]).
  void _afterSlide(VoidCallback f) {
    final a = ModalRoute.of(context)?.animation;
    if (a == null || !a.isAnimating) return f();
    void settled(AnimationStatus s) {
      if (s.isAnimating) return;
      a.removeStatusListener(settled);
      if (mounted && s.isCompleted) f();
    }

    a.addStatusListener(settled);
  }

  /// Reading view: no system bars, or the status bar kept when Hide Status Bar is off (Figma 7.52).
  void _immersive() => _settings?.value.hideStatusBar ?? true
      ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky)
      : SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: [SystemUiOverlay.top]);

  void _settingsChanged() {
    final s = _settings!.value;
    if (s.keepScreenOn != _keepOn) {
      _keepOn = s.keepScreenOn;
      // A window flag: Android lays the window out again, which held up a frame of the slide in.
      _afterSlide(() => _screen.invokeMethod<void>('keepOn', _keepOn).ignore());
    }
    if (s.orientation != _orientation) {
      _orientation = s.orientation;
      SystemChrome.setPreferredOrientations(switch (_orientation) {
        'portrait' => const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown],
        'landscape' => const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
        _ => const [],
      });
    }
    if (s.volumeKeys != _volumeKeys) {
      _volumeKeys = s.volumeKeys;
      _screen.invokeMethod<void>('volumeKeys', _volumeKeys).ignore();
    }
    if (!_chrome && _ready) _immersive();
    if (_wasPaged != null && s.paged != _wasPaged) _reanchor(); // Scroll ↔ Pages keeps the place
    _wasPaged = s.paged;
    if (s.paged && appPref(key: 'reader.pagesCoach') == null) {
      _coach = true;
      setAppPref(key: 'reader.pagesCoach', value: '1').ignore();
    }
    setState(() {});
  }

  /// Move a screen on (1) or back (-1), keeping a couple of lines for context.
  void _turn(int dir) {
    if (_paged) return _pagesKey.currentState?.turn(dir).ignore();
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final to = (pos.pixels + dir * pos.viewportDimension * 0.85).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    Paper.eink ? _scroll.jumpTo(to) : _scroll.animateTo(to, duration: Motion.page, curve: Motion.curve);
  }

  List<_Item> _items(int c, List<Block> blocks) => [
    for (var i = 0; i < blocks.length; i++) _Item(c, i, blocks[i], last: i == blocks.length - 1),
  ];

  /// Scroll mode's list rows: a block, or a piece of a huge one. One text object of a 15,000-word paragraph took
  /// 130 ms to lay out and 20 ms to paint on every repaint; pieces of about 2,500 characters are laid out and
  /// painted only near the screen. Pages mode slices blocks itself.
  List<_Row> _rowsOf(List<_Item> items, {required bool up}) {
    final c = up ? _rowsUp : _rowsDown;
    if (c != null && c.$1 == items.length && identical(c.$2, items.firstOrNull) && identical(c.$3, items.lastOrNull)) {
      return c.$4;
    }
    final rows = [for (final it in items) ...(up ? _pieces(it).toList().reversed : _pieces(it))];
    final key = (items.length, items.firstOrNull, items.lastOrNull, rows);
    up ? _rowsUp = key : _rowsDown = key;
    return rows;
  }

  static Iterable<_Row> _pieces(_Item it) sync* {
    const piece = 2500;
    final t = it.data.text;
    if (t.length <= 4000 || it.data.image != null || it.data.heading) {
      yield (it, 0, t.length);
      return;
    }
    var a = 0;
    while (a < t.length) {
      final z = t.length - a <= 4000 ? t.length : _cut(t, a + piece);
      yield (it, a, z);
      a = z;
      while (a < t.length && t.codeUnitAt(a) == 0x20) {
        a++; // the next piece starts on its own line
      }
    }
  }

  /// Where to end a piece near [at]: after a sentence, else at a space, else at [at].
  static int _cut(String t, int at) {
    int? space;
    for (var i = at; i > at - 1000; i--) {
      final ch = t[i - 1];
      if ('。！？'.contains(ch) || ('.!?'.contains(ch) && t[i] == ' ')) return i;
      if (space == null && t[i] == ' ') space = i;
    }
    return space ?? ((t.codeUnitAt(at) & 0xFC00) == 0xDC00 ? at + 1 : at); // never between a surrogate pair
  }

  /// Jump: rebuild the list anchored at block [block] of chapter [c].
  /// [reading]: a page turn carried on into this chapter, so it's read, not a jump.
  bool? _wasPaged;

  /// Start the list (or the pages) again at the block now at the top, with the chapters already loaded.
  // ponytail: block level, so a switch inside one huge paragraph lands at its start; carry the char if it matters.
  void _reanchor() {
    final t = _top;
    final all = [..._before.reversed, ..._after];
    final at = t == null ? -1 : all.indexWhere((i) => identical(i, t));
    if (at < 0) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _before
      ..clear()
      ..addAll(all.take(at).toList().reversed);
    _after
      ..clear()
      ..addAll(all.skip(at));
    _loadingPrev = _loadingNext = false; // the new generation drops loads in flight
    _anchorGen = ++_gen;
    _pStart = (t!.chapter, t.block);
    _pagesKey = GlobalKey<_PagesState>();
  }

  /// False when the chapter couldn't be loaded.
  Future<bool> _open(int c, int block, {bool reading = false}) async {
    final gen = ++_gen;
    final List<_Item> items;
    try {
      items = _items(c, await solving(() => chapterBlocks(chapterId: _chapters[c].id)));
    } catch (e) {
      if (gen != _gen || !mounted) return false;
      // Already reading: the error page only shows before the first chapter, so say it here.
      if (_ready && needsSignIn(e)) {
        if (await showLockedChapter(context, widget.book.sourceId) && mounted) return _open(c, block, reading: reading);
      } else if (_ready) {
        Toast.show(context, 'Couldn’t load Chapter ${c + 1}: $e', icon: 'alert');
      } else {
        setState(() => _error = '$e');
      }
      return false;
    }
    if (gen != _gen || !mounted) return false;
    _error = null;
    final at = min(max(block, 0), max(0, items.length - 1));
    if (_scroll.hasClients) _scroll.jumpTo(0); // new centre: drop the old offset and any fling
    if (reading) _pass(c, 0); // before what was loaded goes
    _lastTop = (c, at); // a jump reads nothing
    setState(() {
      _before
        ..clear()
        ..addAll(items.take(at).toList().reversed);
      _after
        ..clear()
        ..addAll(items.skip(at));
      _first = _last = c;
      _loadingPrev = _loadingNext = false;
      _nextError = null;
      _top = _after.firstOrNull;
      _ready = true;
      _anchorGen = gen;
      _pStart = (c, at);
      _pagesKey = GlobalKey<_PagesState>();
    });
    _openedAt = _top == null ? null : (_top!.chapter, _top!.block);
    _openedTime = DateTime.now();
    _readHere = reading;
    _save();
    _wantNext();
    _wantPrev();
    return true;
  }

  void _wantNext() {
    if (_loadingNext || _nextError != null || _last >= _chapters.length - 1) return;
    _loadingNext = true;
    final gen = _gen;
    Future(() async {
      final c = _last + 1;
      final List<_Item> items;
      try {
        items = _items(c, await solving(() => chapterBlocks(chapterId: _chapters[c].id)));
      } catch (e) {
        if (gen == _gen && mounted) {
          setState(() {
            _loadingNext = false;
            _nextError = '$e';
          });
        }
        return;
      }
      if (gen != _gen || !mounted) return;
      setState(() {
        _after.addAll(items);
        _last = c;
        _loadingNext = false;
      });
      if (items.length < _prefetch) _wantNext();
    });
  }

  void _wantPrev() {
    if (_loadingPrev || _first <= 0) return;
    _loadingPrev = true;
    final gen = _gen;
    Future(() async {
      final c = _first - 1;
      final List<_Item> items;
      try {
        items = _items(c, await solving(() => chapterBlocks(chapterId: _chapters[c].id)));
      } catch (_) {
        // ponytail: an online neighbour that fails to load is retried on the next scroll; no inline error yet.
        if (gen == _gen && mounted) _loadingPrev = false;
        return;
      }
      if (gen != _gen || !mounted) return;
      setState(() {
        _before.addAll(items.reversed);
        _first = c;
        _loadingPrev = false;
      });
      if (items.length < _prefetch) _wantPrev();
    });
  }

  /// The block at the top of the screen, found by hit-testing the list.
  // Probe where the anchor sits (just below the top bar), so restoring puts the same block back there.
  _Item? _itemAtTop() => _itemAt(_anchorY + 4);

  /// Where a chapter's first line (the kicker) sits from the top of the screen (Figma 3.1).
  static const _anchorY = 72.0;

  /// The last block above the bottom pill.
  _Item? _itemAtBottom() {
    final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
    return box == null || !box.hasSize ? null : _itemAt(box.size.height - MediaQuery.paddingOf(context).bottom - 100);
  }

  _Item? _itemAt(double dy) {
    final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final result = BoxHitTestResult();
    box.hitTest(result, position: Offset(box.size.width / 2, dy));
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData is _Item) return target.metaData as _Item;
    }
    return null;
  }

  /// How far into the current chapter the top block is, 0–1.
  double get _fraction {
    final t = _top;
    if (t == null) return 0;
    final inChapter = [..._before, ..._after].where((i) => i.chapter == t.chapter).length;
    return inChapter == 0 ? 0 : t.block / inChapter;
  }

  Future<void> _save() async {
    final t = _top;
    if (t == null) return;
    if (!_readHere) {
      if ((t.chapter, t.block) == _openedAt && DateTime.now().difference(_openedTime) < const Duration(seconds: 10)) {
        return;
      }
      _readHere = true;
    }
    await saveReadingPosition(
      bookId: widget.book.id,
      chapterId: _chapters[t.chapter].id,
      paragraphIndex: t.block,
      charOffset: t.data.start,
      fraction: _fraction,
    );
  }

  bool _onScroll(ScrollNotification n) {
    _touched = DateTime.now();
    if (n is ScrollUpdateNotification && n.dragDetails != null) {
      if (_chrome) _setChrome(false);
      if (_sel != null && !_selecting) _clearSel(); // Mode Bar: scrolling dismisses
      if (_auto && !_autoPaused) setState(() => _autoPaused = true); // a drag takes over from Auto-Scroll
    }
    if (n is ScrollUpdateNotification && !_auto && !_following) _showRail();
    if (n is ScrollEndNotification) {
      _railTimer?.cancel();
      if (n.metrics.extentAfter < 80 && _after.isNotEmpty) _chapterRead(_after.last.chapter);
      _railTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted && !_scrubbing) _setRail(false);
      });
      // After the frame: Scrollable still ignores pointers (and hit tests) while the scroll settles.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final top = mounted ? _itemAtTop() : null;
        // Everything passed since the last stop, and the chapter whose end is on screen: short ones go by together.
        final low = top == null ? null : _itemAtBottom();
        if (low != null) {
          for (var c = min(_top?.chapter ?? top!.chapter, top!.chapter); c < low.chapter; c++) {
            _chapterRead(c);
          }
        }
        if (top != null && (top.chapter != _top?.chapter || top.block != _top?.block)) {
          setState(() => _top = top);
          _save();
        }
      });
    }
    return false;
  }

  /// One block. A chapter's first block carries its opening (Figma 3.1): accent "CHAPTER n" kicker,
  /// then the title (the chapter's own heading line when it has one).
  Widget _block(_Item it, TextStyle body, TextStyle heading, TextStyle kicker, TextAlign align, [int a = 0, int? z]) {
    final b = it.data;
    final end = z ?? b.text.length, whole = a == 0 && end == b.text.length;
    final dir = _rtl.hasMatch(b.text.substring(0, min(60, b.text.length))) ? TextDirection.rtl : TextDirection.ltr;
    final start = it.block == 0 && a == 0;
    final marks = _hlAt[(it.chapter, it.block)] ?? const <MarkItem>[];
    final id = _chapters[it.chapter].id;
    final current = _search?.hit;
    final image = b.image;
    final hidden = b.bloat && _settings!.value.hideBloat;
    if (hidden && !start) return SizedBox(height: it.last ? 56 : 0);
    Widget text = hidden
        ? const SizedBox.shrink() // the chapter's opening still shows above it
        : image != null
        ? ChapterImage(path: image, online: widget.book.sourceId != null, onTapText: _pageTap)
        : !whole
        ? _slice(_Slice(it, a, end), align, body, heading, scroll: true)
        : MarkedParagraph(
            key: _paraKeys[it] ??= GlobalKey(),
            text: b.text,
            names: [
              for (final (blk, r, _) in _names(it.chapter))
                if (blk == it.block) r,
            ],
            onName: (i) => _openName(it, i),
            found: [
              for (final h in _search?.hits ?? const <SearchHit>[])
                if (h.chapterId == id && h.block == it.block) TextRange(start: h.start, end: h.end),
            ],
            current: current != null && current.chapterId == id && current.block == it.block
                ? TextRange(start: current.start, end: current.end)
                : null,
            dir: dir,
            align: b.heading ? TextAlign.start : align,
            style: b.heading ? heading : body,
            marks: marks,
            cap: _capOf(it),
            openMark: _openMark,
            selection: identical(_selItem, it) ? _sel : null,
            onSelect: (r) => _select(it, r),
            onSelectEnd: () => setState(() => _selecting = false),
            onMarkTap: (m) {
              Toast.hide();
              setState(() {
                _sel = _selItem = null;
                _openMark = _openMark == m.id ? null : m.id;
              });
            },
            onTap: _pageTap,
          );
    // Cards open under the paragraph's last piece.
    final open = end < b.text.length ? null : marks.where((m) => m.id == _openMark).firstOrNull;
    final card = end == b.text.length && _card != null && identical(_card!.$1, it) ? _card : null;
    if (card != null) {
      text = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [text, const SizedBox(height: 16), _cardFor(card)],
      );
    }
    if (open != null) {
      final media = MarkMedia.of(open);
      text = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          text,
          const SizedBox(height: 16),
          Builder(
            builder: (context) => media.voice != null
                ? VoiceCard(key: ValueKey(open.id), mark: open, onDelete: () => _removeMedia(open))
                : media.scribble
                ? ScribbleCard(mark: open, onDelete: () => _removeMedia(open))
                : open.note.isNotEmpty
                ? NoteCard(
                    key: const Key('note-card'),
                    mark: open,
                    onEdit: () => _editNote(context, open, it.chapter),
                    onDelete: () async {
                      await updateMark(id: open.id, colour: open.colour, note: '');
                      await _loadHl();
                    },
                  )
                : MarkActions(
                    key: const Key('mark-actions'),
                    mark: open,
                    onColour: (c) async {
                      _colour = c;
                      await updateMark(id: open.id, colour: c, note: open.note);
                      await _loadHl();
                    },
                    onNote: () => _editNote(context, open, it.chapter),
                    onCopy: () => _copy(open.text),
                    onShare: () => _share(open.text, it.chapter),
                    onRemove: () => _removeMark(open),
                  ),
          ),
        ],
      );
    }
    if (identical(it, _spokenNow)) {
      // A huge paragraph is several rows: all are tinted, the one being read is the one to follow.
      text = _Spoken(key: a == _pieceAt(it, _spokenAt) ? _spokenKey : null, child: text);
    }
    return MetaData(
      metaData: it,
      behavior: HitTestBehavior.translucent,
      child: Padding(
        padding: EdgeInsets.only(bottom: end < b.text.length ? 0 : (hidden ? 0 : b.heading ? 24 : _settings!.value.paragraphSpacing) + (it.last ? 56 : 0)),
        child: !start
            ? text
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (chapterHead(it.chapter, _chapters[it.chapter].title).$1 case final k?) ...[
                    Text(k.toUpperCase(), style: kicker),
                    const SizedBox(height: 9),
                  ],
                  if (b.heading)
                    text
                  else ...[
                    Text(chapterHead(it.chapter, _chapters[it.chapter].title).$2, style: heading),
                    const SizedBox(height: 24),
                    text,
                  ],
                ],
              ),
      ),
    );
  }

  TextStyle? _cap; // this look's drop cap

  /// The drop cap, on the paragraph that carries it.
  TextStyle? _capOf(_Item it) {
    if (_cap == null || it.block > 12) return null; // titles and credits come first, never this many
    final chapter = [..._before.reversed, ..._after].where((i) => i.chapter == it.chapter);
    return identical(_capItem(chapter, _settings!.value.hideBloat), it) ? _cap : null;
  }

  Widget _cardFor((_Item, String, String) c) {
    final (it, kind, text) = c;
    void hide() => setState(() => _card = null);
    switch (kind) {
      case 'lookup':
        return LookUpCard(key: ValueKey(text), word: text, onHide: hide);
      case 'translate':
        return TranslateCard(key: ValueKey(text), text: text, onHide: hide, from: _bookLang);
      default: // a name (3.85)
        final entry = _whosWho?.where((e) => e.name == text).firstOrNull;
        final chapter = it.chapter + 1;
        if (entry == null) {
          return WhosWhoNotBuiltCard(name: text, chapter: chapter, onBuild: () => _whosWhoPage(chapter), onHide: hide);
        }
        return CharacterCard(
          entry: entry,
          chapter: chapter,
          onWhosWho: () => showCharacter(_inner, entry: entry, chaptersRead: chapter),
          onHide: hide,
        );
    }
  }

  void _whosWhoPage(int chapter) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => WhosWhoPage(title: widget.book.title, chaptersRead: chapter, data: AiBook.of(widget.book.id)),
    ),
  );

  /// First mentions of Who's Who names in a loaded chapter (3.84), worked out once per chapter.
  List<(int, TextRange, AiEntry)> _names(int chapter) {
    final who = _whosWho;
    if (who == null || who.isEmpty) return const [];
    final cached = _mentions[chapter];
    if (cached != null) return cached;
    final blocks = [
      for (final i in [..._before.reversed, ..._after])
        if (i.chapter == chapter) i.data.text,
    ];
    return _mentions[chapter] = nameMentions(blocks, who);
  }

  void _openName(_Item it, int i) {
    final names = [
      for (final n in _names(it.chapter))
        if (n.$1 == it.block) n,
    ];
    if (i >= names.length) return;
    Toast.hide();
    setState(() {
      _sel = _selItem = null;
      _openMark = null;
      _card = (it, 'name', names[i].$3.name);
    });
  }

  /// Part of a block on a page (Pages mode): the same paragraph widget over `start..end`, with marks,
  /// matches and the selection moved into the slice's offsets.
  Widget _slice(_Slice sl, TextAlign align, TextStyle body, TextStyle heading, {bool scroll = false}) {
    final it = sl.item, b = it.data;
    final image = b.image;
    if (image != null) return ChapterImage(path: image, online: widget.book.sourceId != null, onTapText: _pagedTap);
    final (a, z) = (sl.start, sl.end);
    TextRange? shift(TextRange? r) {
      if (r == null || r.end <= a || r.start >= z) return null;
      return TextRange(start: max(r.start, a) - a, end: min(r.end, z) - a);
    }

    final id = _chapters[it.chapter].id;
    final current = _search?.hit;
    final marks = [
      for (final m in _hlAt[(it.chapter, it.block)] ?? const <MarkItem>[])
        // A scribble can reach past its words, so every page of its paragraph draws it (MarkedParagraph.before).
        if ((m.endOffset > a && m.startOffset < z) || MarkMedia.of(m).scribble)
          MarkItem(
            id: m.id,
            chapterId: m.chapterId,
            chapterIndex: m.chapterIndex,
            paragraphIndex: m.paragraphIndex,
            startOffset: (m.startOffset - a).clamp(0, z - a),
            endOffset: (m.endOffset - a).clamp(0, z - a),
            colour: m.colour,
            // A note's glyph sits where the mark ends; only the slice holding that end shows it.
            note: m.endOffset > a && m.endOffset <= z ? m.note : '',
            text: m.text,
            media: m.media,
            createdAt: m.createdAt,
          ),
    ];
    final text = MarkedParagraph(
      key: identical(_selItem, it) && a == 0 ? (_paraKeys[it] ??= GlobalKey()) : null,
      text: b.text.substring(a, z),
      before: b.text.substring(0, a),
      cutAfter: z < b.text.length,
      cap: a == 0 ? _capOf(it) : null,
      swipeSelect: scroll, // swipes turn pages; touch and hold selects
      found: [
        for (final h in _search?.hits ?? const <SearchHit>[])
          if (h.chapterId == id && h.block == it.block) ?shift(TextRange(start: h.start, end: h.end)),
      ],
      current: current != null && current.chapterId == id && current.block == it.block
          ? shift(TextRange(start: current.start, end: current.end))
          : null,
      dir: _rtl.hasMatch(b.text.substring(0, min(60, b.text.length))) ? TextDirection.rtl : TextDirection.ltr,
      align: align,
      style: b.heading ? heading : body,
      marks: marks,
      openMark: _openMark,
      selection: identical(_selItem, it) ? shift(_sel) : null,
      onSelect: (r) => _select(it, TextRange(start: r.start + a, end: r.end + a)),
      onSelectEnd: () => setState(() => _selecting = false),
      onMarkTap: (m) {
        Toast.hide();
        setState(() {
          _sel = _selItem = null;
          _openMark = _openMark == m.id ? null : m.id;
        });
      },
      onTap: scroll ? _pageTap : _pagedTap,
    );
    return !scroll && identical(it, _spokenNow) ? _Spoken(child: text) : text; // [_block] tints its own rows
  }

  /// A tap on text in Pages mode: the same zones as the empty page (Figma 3.33).
  void _pagedTap() {
    Toast.hide();
    if (_sel != null || _openMark != null || _card != null) return _clearSel();
    final x = (_down?.dx ?? 0) / MediaQuery.sizeOf(context).width;
    if (_chrome) return _setChrome(false);
    if (x < 1 / 3) return _turn(-1);
    if (x > 2 / 3) return _turn(1);
    _setChrome(true);
  }

  void _onPage(_Item top, int page, int? pages, int? right) {
    final was = _top?.chapter;
    if (was != null && top.chapter > was) _chapterRead(was);
    if ((right ?? page) == (pages ?? -1) - 1) _chapterRead(top.chapter); // the end page says "Marked as read"
    final shown = right == null ? '${page + 1}' : '${page + 1}–${right + 1}';
    setState(() {
      _top = top;
      _pageNo = pages == null ? shown : '$shown of $pages'; // count comes once laid out
    });
    if (_chrome) _setChrome(false);
    _save();
    if (top.chapter >= _last) _wantNext();
    if (top.chapter <= _first) _wantPrev();
  }

  /// Turned past what is loaded: the next chapter is still coming, or the previous one isn't loaded yet.
  void _pagedEdge(int dir) {
    final c = (_top?.chapter ?? _first) + dir;
    if (c < 0 || c >= _chapters.length) return;
    if (dir > 0 && _nextError != null) {
      setState(() => _nextError = null);
      _wantNext();
      return;
    }
    _open(c, dir > 0 ? 0 : 1 << 30, reading: true); // back: the previous chapter's last page
  }

  /// The next online chapter failed (Figma 3.62): say so where it would start, with Try Again.
  Widget _nextFailed(Palette p, String err) => needsSignIn(err)
      ? LockedChapter(
          key: const Key('reader-next-locked'),
          sourceId: widget.book.sourceId,
          onSignedIn: () {
            setState(() => _nextError = null);
            _wantNext();
          },
        )
      : Column(
    key: const Key('reader-next-error'),
    children: [
      BtIcon('wifi-off', size: 28, color: p.fg2),
      const SizedBox(height: 10),
      Text(
        'Couldn’t Load Chapter ${_last + 2}',
        textAlign: TextAlign.center,
        style: Txt.headline.copyWith(color: p.fg),
      ),
      const SizedBox(height: 6),
      Text(
        err,
        textAlign: TextAlign.center,
        maxLines: 3,
        style: Txt.footnote.copyWith(color: p.fg2),
      ),
      const SizedBox(height: 16),
      PillButton(
        key: const Key('reader-next-retry'),
        label: l10n.tryAgain,
        onTap: () {
          setState(() => _nextError = null);
          _wantNext();
        },
      ),
    ],
  );

  /// Figma "9 min left in chapter": words after the top block at the reader's pace.
  int get _minutesLeft {
    final t = _top;
    if (t == null) return 0;
    var words = 0;
    for (final i in [..._before, ..._after]) {
      if (i.chapter == t.chapter && i.block >= t.block) words += _words.allMatches(i.data.text).length;
    }
    return max(1, (words / _session.pace).ceil());
  }

  static final _words = RegExp(r'\S+');

  // --- Chapter rail ---

  void _showRail() {
    _railTimer?.cancel();
    if (!_rail) _setRail(true);
  }

  void _setRail(bool on) {
    setState(() => _rail = on);
    _exclude(on ? _railRect : null);
  }

  Rect? _railRect;

  /// Keep Android's back swipe off the rail while it shows (at most 200 dp, centred on the thumb).
  void _exclude(Rect? r) {
    _screen
        .invokeMethod<void>('excludeGestures', [
          if (r != null) [r.left, r.top, r.right, r.bottom],
        ])
        .catchError((_) {});
  }

  Future<void> _jump(int chapter, int? paragraph) async {
    final from = _top;
    if (from == null || (chapter == from.chapter && paragraph == null)) return;
    if (!await _open(chapter, paragraph ?? 0) || !mounted) return;
    Toast.show(
      context,
      'Jumped to Chapter ${chapter + 1}',
      icon: 'history',
      action: 'Back to ${from.chapter + 1}',
      undo: () => _open(from.chapter, from.block),
      bottom: 28,
    );
  }

  /// Rail release: a paragraph of the open chapter, with a way back.
  Future<void> _jumpIn(int block) async {
    final from = _top;
    if (from == null || (block - from.block).abs() < 2) return;
    if (!await _open(from.chapter, block)) return;
    if (!mounted) return;
    Toast.show(
      context,
      'Moved to ${(_fraction * 100).round()}%',
      icon: 'history',
      action: l10n.back,
      undo: () => _open(from.chapter, from.block),
      bottom: 28,
    );
  }

  // --- Auto-Scroll ---

  void _startAuto() {
    Toast.hide();
    _setChrome(false);
    setState(() {
      _auto = true;
      _autoPaused = false;
    });
    _lastTick = null;
    _pageDue = 0;
    if (!_ticker.isActive) _ticker.start();
  }

  void _stopAuto() {
    _ticker.stop();
    setState(() => _auto = false);
  }

  /// Speed n scrolls 6n pt a second (speed 3 ≈ 230 words a minute at the default size).
  void _tick(Duration t) {
    final last = _lastTick;
    _lastTick = t;
    if (last == null || !_auto || _autoPaused) return;
    if (_paged) {
      // Timed page turns at the same reading pace: a page goes by once a page's worth would have scrolled.
      _pageDue += (t - last).inMicroseconds / 1e6 * _speed * 6;
      if (_pageDue >= MediaQuery.sizeOf(context).height * 0.8) {
        _pageDue = 0;
        _pagesKey.currentState?.turn(1).ignore();
      }
      return;
    }
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final next = pos.pixels + (t - last).inMicroseconds / 1e6 * _speed * 6;
    if (next >= pos.maxScrollExtent && _last >= _chapters.length - 1) {
      pos.jumpTo(pos.maxScrollExtent);
      setState(() => _autoPaused = true); // end of the book
    } else {
      pos.jumpTo(next);
    }
  }

  // --- Listen ---

  Future<void> _toggleListen() async {
    if (_listening) return _stopListen();
    final t = _top;
    if (t == null) return;
    // Rust queues this chapter from the top paragraph and walks into the next ones (Keep Playing).
    if (!await listening.start(widget.book, _chapters[t.chapter].id, t.block) || !mounted) return;
    setState(() {
      _spokenNow = t;
      _spokenAt = 0;
    });
  }

  /// Where the row (see [_pieces]) holding character [at] of [it] starts.
  static int _pieceAt(_Item it, int at) => _pieces(it).lastWhere((r) => r.$2 <= at, orElse: () => (it, 0, 0)).$2;

  /// Follow the voice: highlight the paragraph being read and keep it in view.
  void _pollListen() {
    if (!mounted) return;
    if (!_listening) {
      if (_spokenNow != null) setState(() => _spokenNow = null);
      return;
    }
    final st = listening.state;
    if (st == null) return setState(() {});
    final c = _chapters.indexWhere((ch) => ch.id == st.chapterId);
    final now = [..._before, ..._after].where((i) => i.chapter == c && i.block == st.block).firstOrNull;
    // ponytail: a chapter the reader hasn't laid out yet keeps the last highlight until it scrolls in.
    if (now == null) return setState(() {});
    final same = identical(now, _spokenNow), was = _spokenAt;
    setState(() {
      _spokenNow = now;
      _spokenAt = st.at;
    });
    if (_paged) {
      // Within a paragraph, turn only for someone on the page being read: they may have leafed away.
      final pages = _pagesKey.currentState;
      if (!same || (was != st.at && (pages?.shows(now.chapter, now.block, was) ?? false))) {
        pages?.showBlock(now.chapter, now.block, st.at);
      }
      return;
    }
    if (same && _pieceAt(now, was) == _pieceAt(now, st.at)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  final _spokenKey = GlobalKey();
  bool _following = false; // follow-scroll in flight: no rail

  /// Keep the spoken paragraph in view: when it starts below the fold (or above the top), bring its
  /// top to the reading line. Skipped while scrubbing or when it isn't built (you scrolled far away).
  void _follow() {
    final box = _spokenKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || _scrubbing || !_scroll.hasClients) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final h = MediaQuery.sizeOf(context).height;
    final reserve = _chrome ? 220.0 : 120.0; // the listening bar and pill, or the bottom fade
    if (top >= _anchorY && top + min(box.size.height, 200) <= h - reserve) return;
    final to = _scroll.offset + top - _anchorY - 24;
    if (Paper.eink) return _scroll.jumpTo(to);
    _following = true;
    _scroll.animateTo(to, duration: Motion.page, curve: Motion.curve).whenComplete(() => _following = false);
  }

  void _stopListen() => listening.stop();

  Future<void> _loadHl() async {
    final hl = await bookMarks(bookId: widget.book.id);
    if (!mounted) return;
    final ids = {for (var i = 0; i < _chapters.length; i++) _chapters[i].id: i};
    final at = <(int, int), List<MarkItem>>{};
    for (final m in hl) {
      final c = ids[m.chapterId];
      if (c != null) (at[(c, m.paragraphIndex)] ??= []).add(m);
    }
    setState(() {
      _hl = hl;
      _hlAt = at;
    });
  }

  // --- Selection and marks ---

  void _clearSel() {
    if (_sel == null && _openMark == null && _card == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _scribble.clear();
    setState(() {
      _sel = _selItem = null;
      _openMark = null;
      _card = null;
    });
  }

  void _select(_Item it, TextRange r) {
    if (_sel == null) {
      Toast.hide();
      if (_chrome) _setChrome(false);
    }
    setState(() {
      _selItem = it;
      _sel = r;
      _selecting = true;
      _openMark = null;
    });
  }

  String get _selText {
    final it = _selItem, r = _sel;
    return it == null || r == null ? '' : r.textInside(it.data.text);
  }

  Future<int?> _addMark({required int colour, String note = '', String media = ''}) async {
    final it = _selItem, r = _sel;
    if (it == null || r == null) return null;
    _colour = colour;
    final text = _selText;
    _clearSel();
    final id = await addMark(
      bookId: widget.book.id,
      chapterId: _chapters[it.chapter].id,
      paragraphIndex: it.block,
      start: r.start,
      end: r.end,
      colour: colour,
      note: note,
      text: text,
      media: media,
    );
    await _loadHl();
    return id;
  }

  /// Voice note saved (Figma 3.81): a blue mark with the voice glyph, opened inline.
  Future<void> _addVoice(File file, int seconds, String transcript) async {
    final id = await _addMark(
      colour: 3,
      media: jsonEncode({
        'voice': file.uri.pathSegments.last,
        'secs': seconds,
        if (transcript.isNotEmpty) 'text': transcript,
      }),
    );
    if (id != null && mounted) setState(() => _openMark = id);
  }

  /// Scribble Done (3.83): keep the strokes on the selected paragraph, in its own coordinates.
  Future<void> _saveScribble() async {
    final it = _selItem;
    final key = it == null ? null : _paraKeys[it];
    final box = key == null ? null : paragraphBox(key);
    if (box == null || _scribble.strokes.isEmpty) {
      _scribble.clear();
      return _clearSel();
    }
    final (origin, width) = box;
    final media = jsonEncode({
      'w': width,
      'strokes': [for (final st in _scribble.strokes) st.toJson(origin)],
    });
    _scribble.clear();
    await _addMark(colour: _scribble.colour, media: media);
  }

  /// Look Up / Translate from the Mode Bar: the card opens under the paragraph.
  void _openCard(String kind) {
    final it = _selItem, text = _selText;
    if (it == null || text.trim().isEmpty) return;
    _clearSel();
    setState(() => _card = (it, kind, text));
  }

  /// A deleted voice note's file goes once its Undo is gone; Undo brings the mark back with it.
  Future<void> _removeMedia(MarkItem m) async {
    setState(() => _openMark = null);
    await deleteMark(id: m.id);
    await _loadHl();
    if (!mounted) return;
    final voice = MarkMedia.of(m).voice;
    Toast.show(
      _inner,
      voice != null ? l10n.voiceNoteDeleted : l10n.scribbleDeleted,
      icon: 'delete',
      bottom: 28,
      undo: () async {
        await restoreMark(id: m.id);
        _loadHl();
      },
    );
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    _clearSel();
    Toast.show(context, 'Copied', icon: 'tick', bottom: 28);
  }

  /// Share Quote (Figma 3.52): the passage as an image card.
  void _share(String text, int chapter) {
    _clearSel();
    showShareQuote(
      _inner,
      quote: text.trim(),
      book: widget.book.title,
      author: widget.book.author,
      chapter: chapter + 1,
      font: readerFamily(_settings!.value.font),
    );
  }

  /// A context under the reader's palette (sheets opened from callbacks take the reader's colours).
  BuildContext get _inner => _scaffoldKey.currentContext ?? context;
  final _scaffoldKey = GlobalKey();

  Future<void> _removeMark(MarkItem m) async {
    setState(() => _openMark = null);
    await deleteMark(id: m.id);
    await _loadHl();
    if (!mounted) return;
    Toast.show(
      context,
      l10n.highlightDeleted,
      icon: 'delete',
      bottom: 28,
      undo: () async {
        await restoreMark(id: m.id);
        _loadHl();
      },
    );
  }

  Future<void> _editNote(BuildContext context, MarkItem m, int chapter) async {
    final note = await showNoteSheet(
      context,
      quote: m.text,
      colour: m.colour,
      note: m.note,
      caption: 'Chapter ${chapter + 1} · ${_chapters[chapter].title}',
    );
    if (note == null) return;
    await updateMark(id: m.id, colour: m.colour, note: note);
    await _loadHl();
  }

  /// A tap on the page that hit no mark: closes what is open, otherwise toggles the controls.
  /// Tap Edges: the outer quarter on each side turns; the middle shows the controls.
  int _edge(double x) {
    final w = MediaQuery.sizeOf(context).width;
    return x < w * 0.25 ? -1 : (x > w * 0.75 ? 1 : 0);
  }

  void _pageTap() {
    Toast.hide();
    if (_sel != null || _openMark != null || _card != null) return _clearSel();
    if (_auto) {
      setState(() => _autoPaused = !_autoPaused); // Figma 3.35: tap pauses Auto-Scroll
    } else if (!_chrome && (_settings?.value.tapEdges ?? false) && _down != null && _edge(_down!.dx) != 0) {
      _turn(_edge(_down!.dx));
    } else {
      _setChrome(!_chrome);
    }
  }

  /// Contents > Notes (Figma 3.18): every mark in reading order; colour bar, passage, note, chapter.
  Widget _notesList(BuildContext context, ScrollController scroll) {
    final p = Palette.of(context);
    final ids = {for (var i = 0; i < _chapters.length; i++) _chapters[i].id: i};
    if (_hl.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Text(
          l10n.swipeAcrossWordsToHighlightThem,
          textAlign: TextAlign.center,
          style: Txt.subhead.copyWith(color: p.fg2),
        ),
      );
    }
    return ListView.separated(
      controller: scroll,
      itemCount: _hl.length,
      separatorBuilder: (_, _) => Divider(height: 1, thickness: 1, color: p.sep, endIndent: 16),
      itemBuilder: (context, i) {
        final m = _hl[i];
        final c = ids[m.chapterId] ?? 0;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Navigator.of(context).pop();
            _open(c, m.paragraphIndex);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    width: 3,
                    decoration: BoxDecoration(color: markFill(m.colour), borderRadius: BorderRadius.circular(2)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.text,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: Txt.reading.copyWith(fontSize: 16, height: 24 / 16, color: p.fg),
                        ),
                        if (m.note.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(m.note, style: Txt.subhead.copyWith(color: p.accent)),
                        ],
                        const SizedBox(height: 4),
                        Text('Chapter ${c + 1}', style: Txt.caption.copyWith(color: p.fg2)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _loadMarks() async {
    final marks = await bookBookmarks(bookId: widget.book.id);
    if (mounted) setState(() => _marks = marks);
  }

  /// The bookmark on the page on screen: one in the current chapter between the top and bottom blocks.
  BookmarkItem? _pageMark() {
    final top = _top;
    if (top == null) return null;
    final bottom = _itemAtBottom();
    final chapterId = _chapters[top.chapter].id;
    final last = bottom != null && bottom.chapter == top.chapter ? bottom.block : 1 << 30;
    return _marks
        .where((m) => m.chapterId == chapterId && m.paragraphIndex >= top.block && m.paragraphIndex <= last)
        .firstOrNull;
  }

  /// More › Bookmark Page (Figma 3.6) / Remove Bookmark (3.7), with Undo.
  Future<void> _toggleMark(BookmarkItem? mark) async {
    final t = _top;
    if (t == null) return;
    if (mark == null) {
      final id = await addBookmark(
        bookId: widget.book.id,
        chapterId: _chapters[t.chapter].id,
        paragraphIndex: t.block,
        charOffset: t.data.start,
        text: t.data.text,
      );
      await _loadMarks();
      if (!mounted) return;
      Toast.show(
        context,
        l10n.pageBookmarked,
        icon: 'bookmark',
        undo: () async {
          await deleteBookmark(id: id);
          _loadMarks();
        },
      );
    } else {
      await deleteBookmark(id: mark.id);
      await _loadMarks();
      if (!mounted) return;
      Toast.show(
        context,
        l10n.bookmarkRemoved,
        icon: 'bookmark',
        undo: () async {
          await restoreBookmark(id: mark.id);
          _loadMarks();
        },
      );
    }
  }

  /// Contents (Figma 3.15, 3.16): Chapters (numbered, current tinted) and Bookmarks (newest first,
  /// swipe left to delete).
  /// [context] must be under the reader's PaletteScope, so dark themes get a dark sheet.
  void _showContents(BuildContext context) {
    final current = _top?.chapter ?? _first;
    final pct = (_fraction * 100).round();
    final p = Palette.of(context);
    var tab = 0;
    // Chapters filter: title words or a chapter number.
    var query = '';
    List<int> shown() {
      final q = query.trim().toLowerCase();
      return [
        for (var i = 0; i < _chapters.length; i++)
          if (q.isEmpty || '${i + 1}' == q || _chapters[i].title.toLowerCase().contains(q)) i,
      ];
    }

    showBtSheet<void>(
      context,
      title: l10n.contents,
      sidePanel: true,
      builder: (context, setSheet) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Segments(
              labels: [l10n.chapters, l10n.bookmarks, l10n.notes],
              index: tab,
              onChanged: (i) => setSheet(() => tab = i),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: SwipeTabs(
                count: 3,
                index: tab,
                onChanged: (i) => setSheet(() => tab = i),
                stillFor: () => 0,
                bleed: 20,
                builder: (tab, scroll, _) => tab == 1
                  ? _bookmarkList(context, setSheet, scroll)
                  : tab == 2
                  ? _notesList(context, scroll)
                  : Builder(
                      builder: (context) {
                        final rows = shown();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Material(
                              type: MaterialType.transparency,
                              child: Container(
                                height: 40,
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(20)),
                                child: Row(
                                  children: [
                                    BtIcon('search', size: 17, color: p.fg2),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextFormField(
                                        key: const Key('contents-search'),
                                        initialValue: query, // kept while another tab is open
                                        onChanged: (v) => setSheet(() => query = v),
                                        cursorColor: p.accent,
                                        style: Txt.body.copyWith(color: p.fg),
                                        decoration: InputDecoration.collapsed(
                                          hintText: l10n.searchChapters,
                                          hintStyle: Txt.body.copyWith(color: p.fg2),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Expanded(
                              child: rows.isEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.only(top: 24),
                                      child: Text(
                                        'No chapters match “${query.trim()}”',
                                        textAlign: TextAlign.center,
                                        style: Txt.footnote.copyWith(color: p.fg2),
                                      ),
                                    )
                                  : ListView.builder(
                                      key: ValueKey(query.isEmpty),
                                      controller: ScrollController(
                                        initialScrollOffset: query.isEmpty ? max(0, (current - 3) * 51.0) : 0,
                                      ),
                                      itemExtent: 51,
                                      itemCount: rows.length,
                                      itemBuilder: (context, r) {
                                        final i = rows[r];
                                        final on = i == current;
                                        final done = _chapters[i].isRead && !on ? Paper.doneOf(p.fg, p.fg2) : null;
                                        return GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () {
                                            Navigator.of(context).pop();
                                            _open(i, 0);
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10),
                                            decoration: on
                                                ? BoxDecoration(
                                                    color: p.accent.withValues(alpha: 0.12),
                                                    borderRadius: BorderRadius.circular(14),
                                                  )
                                                : null,
                                            child: Row(
                                              children: [
                                                SizedBox(
                                                  width: 40,
                                                  child: Text(
                                                    '${i + 1}',
                                                    style: Txt.footnote.copyWith(color: on ? p.accent : done ?? p.fg2),
                                                  ),
                                                ),
                                                Expanded(
                                                  child: Column(
                                                    mainAxisAlignment: MainAxisAlignment.center,
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(
                                                        _chapters[i].title,
                                                        semanticsLabel: done == null ? null : '${_chapters[i].title}, read',
                                                        style: Txt.body.copyWith(color: done ?? p.fg),
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                      ),
                                                      if (on)
                                                        Text('$pct%', style: Txt.caption.copyWith(color: p.accent)),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        );
                      },
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bookmarkList(BuildContext context, StateSetter setSheet, ScrollController scroll) {
    final p = Palette.of(context);
    final hint = Text(l10n.chooseBookmarkPageInTheMore, style: Txt.caption.copyWith(color: p.fg2));
    final marks = [
      for (final m in _marks)
        if (_chapters.indexWhere((c) => c.id == m.chapterId) case final c when c >= 0) (m, c),
    ];
    return ListView(
      key: const Key('bookmark-list'),
      controller: scroll,
      children: [
        for (final (m, c) in marks) ...[
          Dismissible(
            key: ValueKey(m.id),
            direction: DismissDirection.endToStart,
            background: Container(
              color: Paper.danger,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BtIcon('delete', size: 18, color: Color(0xFFFFFFFF)),
                  const SizedBox(height: 4),
                  Text(l10n.delete, style: Txt.caption.copyWith(color: Color(0xFFFFFFFF))),
                ],
              ),
            ),
            onDismissed: (_) async {
              setSheet(() => _marks = [..._marks]..removeWhere((x) => x.id == m.id));
              await deleteBookmark(id: m.id);
              _loadMarks();
            },
            child: SwipeBack(
              child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Navigator.of(context).pop();
                _open(c, m.paragraphIndex);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: BtIcon('bookmark', size: 18, color: p.accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Chapter ${c + 1}', style: Txt.subhead.copyWith(color: p.fg)),
                          const SizedBox(height: 3),
                          Text(
                            m.excerpt,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Txt.reading.copyWith(fontSize: 16, height: 24 / 16, color: p.fg2),
                          ),
                          const SizedBox(height: 3),
                          Text(dayLabel(m.createdAt), style: Txt.caption.copyWith(color: p.fg2)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ),
          ),
          Container(height: 1, margin: const EdgeInsets.only(left: 34), color: p.sep),
        ],
        const SizedBox(height: 14),
        hint,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings?.value;
    if (!_ready || settings == null) {
      final error = _error;
      return Scaffold(
        backgroundColor: Paper.bg,
        body: error == null
            ? const Center(child: LoadingCat(width: 132))
            : needsSignIn(error)
            ? Center(
                child: LockedChapter(
                  sourceId: widget.book.sourceId,
                  onSignedIn: () {
                    setState(() => _error = null);
                    _init();
                  },
                  link: l10n.close,
                  onLink: () => Navigator.of(context).pop(),
                ),
              )
            : Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'Couldn’t Load This Chapter',
                      style: Txt.headline,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      error,
                      style: Txt.subhead.copyWith(color: Paper.fg2),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    PillButton(
                      key: const Key('reader-retry'),
                      label: l10n.tryAgain,
                      onTap: () {
                        setState(() => _error = null);
                        _init();
                      },
                    ),
                    const SizedBox(height: 8),
                    LinkButton(label: l10n.close, onTap: () => Navigator.of(context).pop()),
                  ],
                ),
              ),
            ),
      );
    }
    final look = ReaderLook.of(settings, Paper.t.dark ? Brightness.dark : Brightness.light);
    final p = look.palette;
    final text = readerText(settings, look);
    final width = MediaQuery.sizeOf(context).width;
    // Pages mode on a landscape tablet: a two-page spread, each page a readable column with a gutter between.
    final spread = settings.paged && wideTablet(context) && width > MediaQuery.sizeOf(context).height;
    final sheet = spread ? width / 2 - deskEdge : width;
    // A readable column (Figma T3: 600), inside the printed frame on a spread.
    final side = max(text.side + (spread ? 34 : 0), (sheet - (spread ? 540 : 600)) / 2);
    final vp = MediaQuery.viewPaddingOf(context);
    final insets = _bars = EdgeInsets.only(top: max(_bars.top, vp.top), bottom: max(_bars.bottom, vp.bottom));
    final current = _top?.chapter ?? _first;
    final kicker = Txt.label.copyWith(letterSpacing: 1.32, color: p.accent);
    final pageTop = max(insets.top, 24.0) + 40; // Figma 3.32: kicker at 72 on a 917 screen
    final pageBottom = insets.bottom + 64; // room for "3 of 14"
    Widget row(_Row r) => _block(r.$1, text.body, text.heading, kicker, text.align, r.$2, r.$3);
    final before = _rowsOf(_before, up: true), after = _rowsOf(_after, up: false);
    // Paper themes open a chapter with a drop cap.
    final cap = look.paper == null
        ? null
        : TextStyle(fontSize: text.body.fontSize! * 2.5, height: 1, color: look.paper!.cap, fontWeight: FontWeight.w600);
    _cap = cap;
    loadGrain();
    // Behind the navigation buttons: the paper as it looks at the bottom edge.
    final foot = spread
        ? deskColor
        : look.paper == null
        ? look.bg
        : Color.alphaBlend(look.paper!.edge.withValues(alpha: look.paper!.edge.a / 2), look.bg);
    if (!ZoomRoute.lifting(context, foot) && navFadeColor.value != foot) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) navFadeColor.value = foot;
      });
    }

    return PopScope(
      // Closing the book (✕ or back) shows this sitting's card first (words, time, speed, focus).
      canPop: _leaving || !_session.worthShowing,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) {
          // Its button works in here only. And the bars come back while the page still covers the one under it, which
          // moves down for them: once closed, that was a hop.
          Toast.hide();
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        }
        if (didPop || _leaving) return;
        _leaving = true;
        await showSessionCard(context, _session);
        if (mounted) Navigator.of(this.context).pop();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        // Not the .light/.dark presets: they paint the navigation bar black.
        value: (Recede.under(ModalRoute.of(context)) ? Recede.bars : (SystemUiOverlayStyle s) => s)(
          SystemUiOverlayStyle(
            statusBarColor: const Color(0x00000000),
            statusBarIconBrightness: look.dark ? Brightness.light : Brightness.dark,
            systemNavigationBarColor: const Color(0x00000000),
            systemNavigationBarIconBrightness: look.dark ? Brightness.light : Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
        ),
        child: PaletteScope(
          palette: p,
          child: Scaffold(
            key: _scaffoldKey,
            backgroundColor: spread ? deskColor : look.bg,
            body: Container(
              foregroundDecoration: warmthOver(settings),
              child: Stack(
              children: [
                if (!settings.paged) Positioned.fill(child: ReaderBackdrop(look: look)),
                Listener(
                  onPointerDown: (e) {
                    _down = e.position;
                    _touched = DateTime.now();
                    _pinch.down(e);
                    if (_pinchCoach) {
                      setAppPref(key: 'reader.pinchCoach', value: '1').ignore();
                      setState(() => _pinchCoach = false);
                    }
                  },
                  onPointerMove: (e) {
                    final scale = _pinch.move(e);
                    if (scale != null && scale < 0.7) _openOverview();
                  },
                  onPointerUp: _pinch.up,
                  onPointerCancel: _pinch.up,
                  behavior: HitTestBehavior.translucent,
                  child: settings.paged
                      ? Padding(
                          padding: EdgeInsets.all(spread ? deskEdge : 0),
                          child: KeyedSubtree(
                            key: ValueKey(('pages', _anchorGen)),
                            child: _Pages(
                              key: _pagesKey,
                              items: [..._before.reversed, ..._after],
                              titleOf: (c) => _chapters[c].title,
                              total: _chapters.length,
                              spec: (
                                size: Size(sheet - 2 * side, MediaQuery.sizeOf(context).height - pageTop - pageBottom),
                                body: text.body,
                                heading: text.heading,
                                kicker: kicker,
                                align: text.align,
                                scaler: MediaQuery.textScalerOf(context),
                                gap: text.gap,
                                hideBloat: settings.hideBloat,
                                cap: cap,
                              ),
                              turn: settings.pageTurn,
                              look: look,
                              insets: spread
                                  ? EdgeInsets.fromLTRB(side, pageTop - deskEdge, side, pageBottom - deskEdge)
                                  : EdgeInsets.fromLTRB(side, pageTop, side, pageBottom),
                              book: widget.book.title,
                              numbers: settings.showProgress,
                              start: _pStart,
                              slice: (sl, align) => _slice(sl, align, text.body, text.heading),
                              onPage: _onPage,
                              onTap: _pagedTap,
                              onEdge: _pagedEdge,
                              spread: spread,
                            ),
                          ),
                        )
                      : GestureDetector(
                          onTap: _pageTap,
                          child: NotificationListener<ScrollNotification>(
                            onNotification: _onScroll,
                            child: LayoutBuilder(
                              builder: (context, box) => CustomScrollView(
                                key: _listKey,
                                controller: _scroll,
                                center: ValueKey(_anchorGen),
                                // The anchor block starts at the Figma text top; blocks before it fill upwards with no gap.
                                anchor: (_anchorY / box.maxHeight).clamp(0.0, 0.5),
                                slivers: [
                                  SliverPadding(
                                    padding: EdgeInsets.symmetric(horizontal: side),
                                    sliver: SliverList.builder(
                                      itemCount: before.length,
                                      itemBuilder: (context, i) {
                                        if (i >= before.length - _prefetch) _wantPrev();
                                        return row(before[i]);
                                      },
                                    ),
                                  ),
                                  SliverPadding(
                                    key: ValueKey(_anchorGen),
                                    padding: EdgeInsets.fromLTRB(
                                      side,
                                      0,
                                      side,
                                      _nextError != null ? 0 : insets.bottom + 96,
                                    ),
                                    sliver: SliverList.builder(
                                      itemCount: after.length,
                                      itemBuilder: (context, i) {
                                        if (i >= after.length - _prefetch) _wantNext();
                                        return row(after[i]);
                                      },
                                    ),
                                  ),
                                  if (_nextError case final err?)
                                    SliverPadding(
                                      padding: EdgeInsets.fromLTRB(side, 0, side, insets.bottom + 96),
                                      sliver: SliverToBoxAdapter(child: PaletteScope(palette: p, child: _nextFailed(p, err))),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                ),
                // Scroll edges: text fades under the controls and the chapter capsule (Figma 3.3, 3.60).
                // Not on a book: its text starts under the controls, and the printed line stays in view.
                if (!spread) ...[
                  _Edge(top: true, look: look, visible: _chrome),
                  _Edge(top: false, look: look, visible: _chrome || !settings.paged),
                ],
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 17,
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity:
                          _chrome ||
                              spread || // printed on the pages
                              _auto ||
                              _sel != null ||
                              _search != null ||
                              !(_settings?.value.showProgress ?? true)
                          ? 0
                          : 1,
                      duration: Motion.quick,
                      child: Text(
                        settings.paged ? _pageNo : '$_minutesLeft min left in chapter',
                        key: const Key('reader-time-left'),
                        textAlign: TextAlign.center,
                        style: Txt.caption.copyWith(color: p.fg2),
                      ),
                    ),
                  ),
                ),
                // Scrubbing dims the text (Figma 3.68).
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _scrubbing ? 1 : 0,
                      duration: Motion.quick,
                      child: ColoredBox(color: look.bg.withValues(alpha: 0.6)),
                    ),
                  ),
                ),
                // The rail's side: a soft blur that deepens toward the edge, over the whole height, so the
                // ticks sit in frosted paper rather than on a floating pill.
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: 84,
                  child: IgnorePointer(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: _scrubbing ? 1 : (_rail ? 0.35 : 0)),
                      duration: Motion.quick,
                      curve: Motion.curve,
                      builder: (context, on, _) =>
                          on < 0.01 ? const SizedBox.shrink() : EdgeBlur(on: on, tint: look.bg),
                    ),
                  ),
                ),
                Builder(
                  builder: (context) {
                    final size = MediaQuery.sizeOf(context);
                    final h = min(600.0, size.height - 240);
                    final top = (size.height - h) / 2;
                    final thumb = top + ChapterRail.pad + _fraction * (h - 2 * ChapterRail.pad);
                    _railRect = Rect.fromLTRB(size.width - 48, thumb - 100, size.width, thumb + 100);
                    final here = [
                      for (final i in [..._before.reversed, ..._after])
                        if (i.chapter == current) i,
                    ];
                    final id = _chapters[current].id;
                    return Positioned(
                      right: 0,
                      top: top,
                      width: ChapterRail.width,
                      height: h,
                      child: IgnorePointer(
                        ignoring: !_rail,
                        child: AnimatedOpacity(
                          opacity: _rail ? 1 : 0,
                          duration: Motion.quick,
                          child: ChapterRail(
                            chapter: current,
                            blocks: here.length,
                            position: (_top?.block ?? 0).toDouble(),
                            marks: [
                              for (final m in _marks)
                                if (m.chapterId == id) RailMark(block: m.paragraphIndex, excerpt: m.excerpt),
                              for (final m in _hl)
                                if (m.note.isNotEmpty && m.chapterId == id)
                                  RailMark(block: m.paragraphIndex, excerpt: m.note, note: true),
                            ],
                            excerptOf: (b) => b < here.length ? here[b].data.text : '',
                            onScrub: (on) {
                              setState(() => _scrubbing = on);
                              if (on) {
                                _railTimer?.cancel();
                                Haptic.tick();
                              } else {
                                _railTimer = Timer(const Duration(milliseconds: 1500), () {
                                  if (mounted) _setRail(false);
                                });
                              }
                            },
                            onJump: _jumpIn,
                          ),
                        ),
                      ),
                    );
                  },
                ),
                _Chrome(
                  visible: _chrome,
                  top: true,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: Row(
                      children: [
                        GlassButton(
                          key: const Key('reader-close'),
                          icon: 'close',
                          iconSize: 22,
                          label: l10n.close,
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Number over name (3.3); a title that is only its number shows once.
                              if (chapterHead(current, _chapters[current].title) case (final kicker, final name) when !spread) ...[
                                if (kicker != null)
                                  Text(
                                    kicker,
                                    key: const Key('reader-chapter'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Txt.caption.copyWith(color: p.fg2),
                                  ),
                                Text(
                                  name,
                                  key: Key(kicker == null ? 'reader-chapter' : 'reader-chapter-name'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Txt.subhead.copyWith(color: p.fg),
                                ),
                              ],
                            ],
                          ),
                        ),
                        WordCounter(session: _session, minutesLeft: () => _minutesLeft),
                      ],
                    ),
                  ),
                ),
                _Chrome(
                  visible: _chrome,
                  top: false,
                  child: Glass(
                    radius: 26,
                    color: p.raised,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _PillButton(
                            icon: 'back',
                            size: 18,
                            label: l10n.previousChapter,
                            onTap: current > 0 ? () => _open(current - 1, 0) : null,
                          ),
                          const _Divider(),
                          Builder(
                            builder: (context) => _PillButton(
                              key: const Key('reader-contents'),
                              icon: 'list',
                              label: l10n.contents,
                              onTap: () => _showContents(context),
                            ),
                          ),
                          _PillButton(
                            key: const Key('reader-listen'),
                            icon: 'headphones',
                            label: _listening ? l10n.stopListening : l10n.listen,
                            on: _listening,
                            onTap: _toggleListen,
                          ),
                          // In Pages mode Auto-Scroll turns the pages instead.
                          _PillButton(
                            key: const Key('reader-auto-scroll'),
                            icon: 'timer',
                            label: l10n.autoScroll,
                            onTap: _startAuto,
                          ),
                          Builder(
                            builder: (context) => _PillButton(
                              key: const Key('reader-more'),
                              icon: 'more',
                              label: l10n.more,
                              onTap: () => _more(context),
                            ),
                          ),
                          const _Divider(),
                          _PillButton(
                            icon: 'chev-right',
                            size: 18,
                            label: l10n.nextChapter,
                            onTap: current < _chapters.length - 1 ? () => _open(current + 1, 0) : null,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Scribble (Figma 3.82): draw over the page while the mode is on.
                if (_sel != null && _mode == ModeBar.scribbleMode)
                  Positioned.fill(
                    child: GestureDetector(
                      key: const Key('scribble-canvas'),
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (d) => _scribble.start(d.globalPosition),
                      onPanUpdate: (d) => _scribble.move(d.globalPosition),
                      child: CustomPaint(painter: ScribblePainter(_scribble)),
                    ),
                  ),
                // Mode Bar (Figma 3.77/3.78): shows once a selection is made.
                if (_sel != null)
                  Positioned(
                    // Keyed: Scribble adds its canvas just before this, and the bar must keep its state
                    // (a finger sliding along the modes) across that.
                    key: const ValueKey('mode-bar-slot'),
                    left: 12,
                    right: 12,
                    bottom: max(24.0, MediaQuery.viewInsetsOf(context).bottom + 8),
                    child: ModeBar(
                      key: const Key('mode-bar'),
                      mode: _mode,
                      colour: _colour,
                      onMode: (m) => setState(() {
                        if (_mode == ModeBar.scribbleMode) _scribble.clear();
                        _mode = m;
                      }),
                      onColour: (c) => _addMark(colour: c),
                      onNote: (n) => _addMark(colour: _colour, note: n),
                      onCopy: () => _copy(_selText),
                      onShare: () => _share(_selText, _selItem!.chapter),
                      onVoice: _addVoice,
                      onLookUp: () => _openCard('lookup'),
                      onTranslate: () => _openCard('translate'),
                      scribble: _scribble,
                      onScribbleDone: _saveScribble,
                    ),
                  ),
                // Auto-Scroll capsule (Figma 3.34) and its paused hint (3.35).
                if (_auto) ...[
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 28 + 48 + 10,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: _autoPaused ? 1 : 0,
                        duration: Motion.quick,
                        child: Text(
                          l10n.pausedTapToKeepScrolling,
                          textAlign: TextAlign.center,
                          style: Txt.caption.copyWith(color: p.fg2),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 28,
                    child: Center(
                      child: Glass(
                        radius: 24,
                        color: p.raised,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _PillButton(
                                key: const Key('auto-play-pause'),
                                icon: _autoPaused ? 'play' : 'pause',
                                label: _autoPaused ? l10n.resume : l10n.pause,
                                on: _autoPaused,
                                iconColor: _autoPaused ? p.accent : null,
                                onTap: () => setState(() => _autoPaused = !_autoPaused),
                              ),
                              const _Divider(),
                              _PillButton(
                                icon: 'chev-down',
                                label: l10n.slower,
                                onTap: _speed > 1 ? () => setState(() => _speed--) : null,
                              ),
                              SizedBox(
                                width: 64,
                                child: Text(
                                  'Speed $_speed',
                                  key: const Key('auto-speed'),
                                  textAlign: TextAlign.center,
                                  style: Txt.subhead.copyWith(color: p.fg),
                                ),
                              ),
                              _PillButton(
                                key: const Key('auto-faster'),
                                icon: 'chev-up',
                                label: l10n.faster,
                                onTap: _speed < 10 ? () => setState(() => _speed++) : null,
                              ),
                              _PillButton(
                                key: const Key('auto-stop'),
                                icon: 'close',
                                label: l10n.stopAutoScroll,
                                onTap: _stopAuto,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                if (_search != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: barBottom(context),
                    child: Center(
                      child: MatchBar(
                        state: _search!,
                        onStep: (d) => _showHit(_search!.step(d)),
                        onDone: () => setState(() => _search = null),
                      ),
                    ),
                  ),
                // Now playing, above the pill (Figma 3.37). Hides with the controls: the voice keeps going.
                if (_listening)
                  _Chrome(
                    visible: _chrome,
                    top: false,
                    lift: 52 + 10,
                    child: NowPlayingBar(
                      book: widget.book,
                      chapter: (_spokenNow ?? _top)?.chapter ?? current,
                      title: _chapters[(_spokenNow ?? _top)?.chapter ?? current].title,
                      speaking: _speaking,
                      onPlayPause: listening.playPause,
                      onOpen: () => NowPlayingPage.open(context),
                    ),
                  ),
                if (_pinchCoach) Positioned.fill(child: PinchCoach(total: _chapters.length)),
                if (_coach && settings.paged)
                  Positioned.fill(child: _TapZones(onDone: () => setState(() => _coach = false))),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }

  /// Pinch in (Figma 3.89): the chapters around this one as cards; a pick opens it.
  Future<void> _openOverview() async {
    if (_overviewOpen || _chapters.length < 2) return;
    _overviewOpen = true;
    _clearSel();
    _setChrome(false);
    Haptic.tick();
    final ids = {for (var i = 0; i < _chapters.length; i++) _chapters[i].id: i};
    final current = _top?.chapter ?? _first;
    final pick = await ChapterOverview.open(
      _inner,
      chapters: _chapters,
      current: current,
      fraction: _fraction,
      notes: {
        for (final m in _hl)
          if (m.note.isNotEmpty || m.media.isNotEmpty) ?ids[m.chapterId],
      },
      bookmarks: {for (final m in _marks) ?ids[m.chapterId]},
      bg: ReaderLook.of(_settings!.value, Paper.t.dark ? Brightness.dark : Brightness.light).bg,
    );
    _overviewOpen = false;
    if (pick != null && pick != current && mounted) _jump(pick, null);
  }

  /// Search in Chapter (Figma 3.19–3.21): the sheet, then the match bar over the page.
  Future<void> _openSearch(BuildContext context) async {
    _setChrome(false);
    final picked = await showSearchSheet(
      context,
      book: widget.book,
      chapter: _chapters[_top?.chapter ?? _first],
      query: _search?.query ?? '',
    );
    if (picked != null && mounted) _showHit(picked);
  }

  void _showHit(SearchState s) {
    setState(() => _search = s);
    final c = _chapters.indexWhere((ch) => ch.id == s.hit.chapterId);
    if (c >= 0) _open(c, s.hit.block);
  }

  /// More menu (Figma 3.5), above the pill.
  Future<void> _more(BuildContext anchor) async {
    final mark = _pageMark();
    final c = _top?.chapter ?? _first;
    final url = _chapters[c].url;
    final pick = await showPopover<String>(
      anchor,
      anchor: rectOf(anchor),
      width: 218,
      above: true,
      items: (context) => [
        // Figma 3.54: AI Helpers first, when any helper is on (More › AI Features).
        if (aiOn) ...[
          MenuRow(
            key: const Key('menu-ai'),
            label: l10n.aiHelpers,
            icon: 'sparkles',
            onTap: () => Navigator.of(context).pop('ai'),
          ),
          const MenuGap(),
        ],
        MenuRow(
          key: const Key('menu-bookmark'),
          label: mark == null ? l10n.bookmarkPage : l10n.removeBookmark,
          leading: BtIcon('bookmark', color: mark == null ? null : Palette.of(context).accent),
          onTap: () => Navigator.of(context).pop('bookmark'),
        ),
        MenuRow(
          key: const Key('menu-search'),
          label: l10n.searchInChapter,
          icon: 'search',
          onTap: () => Navigator.of(context).pop('search'),
        ),
        MenuRow(
          key: const Key('menu-replace'),
          label: l10n.findReplace,
          icon: 'pen',
          onTap: () => Navigator.of(context).pop('replace'),
        ),
        // Online chapters only: own files have no page to share, reload or open.
        if (url != null) ...[
          const MenuGap(),
          MenuRow(
            key: const Key('menu-share'),
            label: l10n.shareChapter,
            icon: 'share',
            onTap: () => Navigator.of(context).pop('share'),
          ),
          MenuRow(
            key: const Key('menu-reload'),
            label: l10n.reloadChapter,
            icon: 'refresh',
            onTap: () => Navigator.of(context).pop('reload'),
          ),
          MenuRow(
            key: const Key('menu-web'),
            label: l10n.openInBrowser,
            icon: 'globe',
            onTap: () => Navigator.of(context).pop('web'),
          ),
        ],
        if (widget.book.pdf) ...[
          const MenuGap(),
          MenuRow(
            key: const Key('menu-pdf'),
            label: 'Original Pages',
            icon: 'book-open',
            onTap: () => Navigator.of(context).pop('pdf'),
          ),
        ],
        const MenuGap(),
        MenuRow(
          key: const Key('menu-themes'),
          label: l10n.themesText,
          icon: 'text-font',
          onTap: () => Navigator.of(context).pop('themes'),
        ),
      ],
    );
    if (pick == 'bookmark') return _toggleMark(mark);
    if (pick == 'ai' && mounted) {
      _setChrome(false);
      return showReaderRecap(
        _inner,
        bookId: widget.book.id,
        bookTitle: widget.book.title,
        chapter: c + 1,
        chapterId: _chapters[c].id,
        fraction: _fraction,
      );
    }
    if (pick == 'pdf') {
      await _save();
      if (mounted) await _switchPdfView(context, widget.book, asText: false);
      return;
    }
    if (pick == 'search' && anchor.mounted) return _openSearch(anchor);
    if (pick == 'replace' && mounted) {
      final changed = await FindReplacePage.open(context, bookId: widget.book.id, title: widget.book.title);
      if (!changed || !mounted) return;
      final t = _top;
      setState(() => _search = null); // its matches point into the old text
      if (_listening) await listening.reload();
      await _open(t?.chapter ?? c, t?.block ?? 0);
      await _loadHl();
      return;
    }
    if (pick == 'share') {
      return _screen
          .invokeMethod<void>('share', '${widget.book.title} · ${_chapters[c].title}\n$url')
          .catchError((_) {});
    }
    if (pick == 'web') return openInBrowser(url!);
    if (pick == 'reload') {
      // Drop the saved text and fetch it again, staying on the same paragraph.
      final block = _top?.chapter == c ? _top!.block : 0;
      await deleteChapterDownloads(chapterIds: Int64List.fromList([_chapters[c].id]));
      await _open(c, block);
      return;
    }
    if (pick != 'themes' || !mounted) return;
    _setChrome(false); // Figma 3.22: the sheet replaces the controls
    await showAppearanceSheet(context, _settings!, bookId: widget.book.id);
    if (mounted) _setChrome(true);
  }
}

/// Top controls or bottom pill; fades away while reading.
class _Chrome extends StatefulWidget {
  const _Chrome({required this.visible, required this.top, this.lift = 0, required this.child});

  final bool visible;
  final double lift; // above the bottom pill
  final bool top;
  final Widget child;

  @override
  State<_Chrome> createState() => _ChromeState();
}

class _ChromeState extends State<_Chrome> {
  // The system bars come and go with the controls, a few frames late: at their largest insets, the controls appear
  // where they stay.
  var _pad = EdgeInsets.zero;
  Size? _screen;

  @override
  Widget build(BuildContext context) {
    final _Chrome(:visible, :top, :lift, :child) = widget;
    final pad = MediaQuery.paddingOf(context), screen = MediaQuery.sizeOf(context);
    if (screen != _screen) _pad = EdgeInsets.zero; // turned
    _screen = screen;
    _pad = EdgeInsets.only(top: max(_pad.top, pad.top), bottom: max(_pad.bottom, pad.bottom));
    return Positioned(
      top: top ? _pad.top : null,
      left: 0,
      right: 0,
      bottom: top ? null : barAbove(_pad.bottom) + lift,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: Motion.quick,
          curve: Motion.curve,
          child: LiquidScope(on: false, child: top ? child : Center(child: child)), // it fades: solid
        ),
      ),
    );
  }
}

class _Edge extends StatelessWidget {
  const _Edge({required this.top, required this.look, required this.visible});

  final bool top, visible;
  final ReaderLook look;

  /// Paper isn't one colour: fade in the backdrop itself.
  Widget _paper(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (r) => _gradient(const Color(0xFF000000)).createShader(r),
    child: ClipRect(
      child: OverflowBox(
        alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
        maxHeight: MediaQuery.sizeOf(context).height,
        minHeight: MediaQuery.sizeOf(context).height,
        child: ReaderBackdrop(look: look),
      ),
    ),
  );

  LinearGradient _gradient(Color c) => LinearGradient(
    begin: top ? Alignment.topCenter : Alignment.bottomCenter,
    end: top ? Alignment.bottomCenter : Alignment.topCenter,
    colors: [c, c, c.withValues(alpha: 0)],
    stops: [0, top ? 0.8 : 0.55, 1],
  );

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      top: top ? 0 : null,
      bottom: top ? null : 0,
      height: top ? 140 : 150,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: Motion.quick,
          child: look.paper != null && !Paper.eink
              ? _paper(context)
              : DecoratedBox(decoration: BoxDecoration(gradient: _gradient(look.bg))),
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.size = 20,
    this.on = false,
    this.iconColor,
  });

  final String icon, label;
  final VoidCallback? onTap;
  final double size;

  /// Active (Listen while listening, Resume while paused): accent-tint circle (Figma 3.35, 3.37).
  final bool on;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: on
            ? BoxDecoration(color: Palette.of(context).accent.withValues(alpha: 0.12), shape: BoxShape.circle)
            : null,
        alignment: Alignment.center,
        child: BtIcon(icon, size: size, color: onTap == null ? Palette.of(context).sep : iconColor),
      ),
    ),
  );
}

/// Figma "Now playing" mini player: cover, chapter title, pause/play, open Now Playing. In the reader, and above
/// the tab bar while a book is read aloud with the reader closed ([onHold]: Stop).
class NowPlayingBar extends StatelessWidget {
  const NowPlayingBar({
    super.key,
    required this.book,
    required this.chapter,
    required this.title,
    required this.speaking,
    required this.onPlayPause,
    required this.onOpen,
    this.onHold,
  });

  final BookItem book;
  final int chapter;
  final String title;
  final bool speaking;
  final VoidCallback onPlayPause, onOpen;
  final ValueChanged<Rect>? onHold;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return GestureDetector(
      key: const Key('now-playing'),
      onTap: () => _open(context),
      onLongPress: onHold == null ? null : () => onHold!(rectOf(context)),
      child: _bar(context, p),
    );
  }

  /// Now Playing grows out of the bar ([NowPlayingPage.from]).
  void _open(BuildContext context) {
    NowPlayingPage.from = rectOf(context);
    onOpen();
  }

  Widget _bar(BuildContext context, Palette p) {
    return Glass(
      radius: 28,
      color: p.raised,
      child: SizedBox(
        width: min(320, MediaQuery.sizeOf(context).width - 40),
        height: 56,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 40,
                // Grows into Now Playing's cover and shrinks back into here (iOS's player).
                child: HeroMode(
                  enabled: !MediaQuery.disableAnimationsOf(context), // Reduce Motion: the cover doesn't fly
                  child: Hero(
                  tag: nowPlayingCover,
                  transitionOnUserGestures: true,
                  createRectTween: nowPlayingRect,
                  flightShuttleBuilder: nowPlayingShuttle,
                  child: BookCover(title: book.title, path: book.coverPath, url: book.coverUrl, radius: 10),
                ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Txt.subhead.copyWith(color: p.fg),
                    ),
                    Text('Chapter ${chapter + 1}', style: Txt.caption.copyWith(color: p.fg2)),
                  ],
                ),
              ),
              _PillButton(
                key: const Key('listen-play-pause'),
                icon: speaking ? 'pause' : 'play',
                size: 24,
                label: speaking ? l10n.pause : l10n.play,
                iconColor: speaking ? null : p.fg,
                onTap: onPlayPause,
              ),
              _PillButton(
                key: const Key('listen-open'),
                icon: 'chev-right',
                size: 22,
                label: l10n.nowPlaying,
                onTap: () => _open(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Container(width: 1, height: 20, color: Palette.of(context).sep);
}
