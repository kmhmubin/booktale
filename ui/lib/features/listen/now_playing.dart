import 'dart:math';

import '../../l10n/l10n.dart';

import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/tts.dart';
import '../../theme/components.dart';
import '../../theme/liquid.dart' show growFrom;
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover;
import 'listen.dart';
import 'voice_page.dart';

/// Slides up over the reader and closes by swiping down (HIG: a view closes the way it opened). The finger drives
/// the route's own animation, so the page tracks it and the reader behind grows back with it ([Recede]). It doesn't
/// also push the reader sideways (a page route below would slide left).
class _UpRoute extends PageRoute<void> {
  _UpRoute(this.from) : super(settings: const RouteSettings(name: Recede.name)); // the reader shrinks back under it

  /// The mini player it grows out of and shrinks back into; null slides up from the bottom.
  final Rect? from;

  /// Tracking a finger: the slide follows it 1:1 (linear), then settles the same way.
  var _dragging = false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => Motion.slide;

  @override
  Duration get reverseTransitionDuration => Motion.slideBack;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      GestureDetector(
        // Lists inside (Read Along, Chapters) win their own vertical drags; anywhere else pulls the page down.
        onVerticalDragStart: (_) => _start(),
        onVerticalDragUpdate: (d) => controller!.value -= d.primaryDelta! / MediaQuery.sizeOf(context).height,
        onVerticalDragEnd: (d) => _end(d.primaryVelocity! / MediaQuery.sizeOf(context).height),
        onVerticalDragCancel: () => _end(0),
        child: const NowPlayingPage(),
      );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => calm(
    context,
    animation,
    child,
    () {
      final a = _dragging
          ? animation
          : CurvedAnimation(parent: animation, curve: Motion.glide, reverseCurve: Motion.glideBack);
      return from != null
          ? growFrom(context, from!, a, child)
          : SlideTransition(position: a.drive(Tween(begin: const Offset(0, 1), end: Offset.zero)), child: child);
    },
  );

  /// Let go, it carries on at the finger's speed and settles without a bounce.
  Simulation _settle(double end) => SpringSimulation(
    SpringDescription.withDurationAndBounce(duration: Motion.page),
    controller!.value,
    end,
    -_speed,
    snapToEnd: true,
  );
  var _speed = 0.0;

  @override
  Simulation? createSimulation({required bool forward}) =>
      _dragging && !forward && !Paper.eink ? _settle(0) : super.createSimulation(forward: forward);

  void _start() {
    if (_dragging || !isCurrent) return;
    _dragging = true;
    changedInternalState();
    navigator?.didStartUserGesture();
  }

  /// [velocity] in screen heights per second, down positive. A flick down or a drag past 30% closes; anything else
  /// goes back up.
  void _end(double velocity) {
    if (!_dragging) return;
    final c = controller!;
    _speed = velocity;
    final close = velocity > 1 || (velocity > -1 && c.value < 0.7);
    if (close) {
      navigator?.pop();
    } else {
      Paper.eink ? c.value = 1 : c.animateWith(_settle(1));
    }
    void done() {
      navigator?.didStopUserGesture();
      _dragging = false;
      if (!close && isActive) changedInternalState();
    }

    if (!c.isAnimating) return done();
    late final AnimationStatusListener wait;
    wait = (status) {
      if (status.isAnimating) return;
      c.removeStatusListener(wait);
      done();
    };
    c.addStatusListener(wait);
  }
}

/// The cover shared by the mini player and Now Playing: it grows from one into the other and shrinks back.
const nowPlayingCover = 'now-playing-cover';

/// The cover's path in step with the sheet: Hero times its flight with fastOutSlowIn, the sheet glides, and the
/// cover trailed behind over the chapter title. Undoes Hero's curve, then applies the sheet's (both ways: going back
/// both are the same curves flipped).
RectTween nowPlayingRect(Rect? begin, Rect? end) => _AlongSheet(begin: begin, end: end);

class _AlongSheet extends RectTween {
  _AlongSheet({super.begin, super.end});

  @override
  Rect? lerp(double t) {
    var lo = 0.0, hi = 1.0; // u with fastOutSlowIn(u) = t
    for (var i = 0; i < 18; i++) {
      final mid = (lo + hi) / 2;
      Curves.fastOutSlowIn.transform(mid) < t ? lo = mid : hi = mid;
    }
    return super.lerp(Motion.glide.transform((lo + hi) / 2));
  }
}

/// What flies: both covers, each laid out at its own size and scaled, the big one over the small one. A cover decodes
/// at its laid-out width, so one resized every frame never finished decoding and flew as a blank square. The small one
/// is decoded already and shows at once; the big one fades in over it (and is ready at once on the way back).
Widget nowPlayingShuttle(BuildContext _, Animation<double> _, HeroFlightDirection dir, BuildContext from, BuildContext to) {
  final push = dir == HeroFlightDirection.push;
  Widget fixed(BuildContext c) {
    final size = c.findRenderObject() is RenderBox ? (c.findRenderObject() as RenderBox).size : Size.zero;
    if (size.isEmpty) return const SizedBox.shrink();
    return FittedBox(child: SizedBox.fromSize(size: size, child: (c.widget as Hero).child));
  }

  return Stack(fit: StackFit.expand, children: [fixed(push ? from : to), fixed(push ? to : from)]);
}

/// Now Playing (Figma 3.38): cover, chapter, progress, controls, Speed / Voice / Sleep Timer / Chapters.
class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key});

  static Future<void> open(BuildContext context) {
    final at = from;
    from = null;
    return Navigator.of(context).push(_UpRoute(at));
  }

  /// Where the mini player tapped to open it is, set just before [open].
  static Rect? from;

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  List<ChapterItem> _chapters = const [];
  var _readAlong = false; // Read Along (3.38b)
  (int, List<Block>)? _text; // the chapter's paragraphs, for Read Along

  @override
  void initState() {
    super.initState();
    listening.addListener(_changed);
    final b = listening.book;
    if (b != null) bookChapters(bookId: b.id).then((c) => mounted ? setState(() => _chapters = c) : null);
  }

  @override
  void dispose() {
    listening.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!listening.active && mounted) {
      Navigator.of(context).maybePop();
      return;
    }
    final id = listening.state?.chapterId;
    if (_readAlong && id != null && _text?.$1 != id) _loadText(id);
    setState(() {});
  }

  bool _hideBloat = false;

  Future<void> _loadText(int chapterId) async {
    _text = (chapterId, const []);
    final blocks = await chapterBlocks(chapterId: chapterId).catchError((_) => <Block>[]);
    _hideBloat = (await readerSettings()).hideBloat;
    if (mounted) setState(() => _text = (chapterId, blocks));
  }

  void _toggleReadAlong() {
    setState(() => _readAlong = !_readAlong);
    final id = listening.state?.chapterId;
    if (_readAlong && id != null) _loadText(id);
  }

  /// Chapters (Figma 3.38c): where you are, tap one to listen from its start, Keep Playing Next Chapters.
  Future<void> _chaptersSheet() async {
    var keep = (await listenSettings()).keepPlaying;
    if (!mounted) return;
    final st = listening.state;
    final speed = listening.speed;
    final now = st?.chapterIndex ?? 0;
    final from = max(0, now - 1);
    final picked = await showBtSheet<int>(
      context,
      title: l10n.chapters,
      builder: (context, setState) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final c in _chapters.skip(from).take(6))
              _ChapterRow(
                chapter: c,
                current: c.index == now,
                detail: c.index == now && st != null
                    ? '${(st.elapsed / speed / 60).round()} of ${((st.elapsed + st.remaining) / speed / 60).ceil()} min'
                    : c.isRead
                    ? l10n.played
                    : c.words > 0
                    ? '${(c.words * 6 / 15 / speed / 60).ceil()} min' // ~6 characters a word
                    : null,
                onTap: () => Navigator.of(context).pop(c.id),
              ),
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(16)),
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
              child: GestureDetector(
                key: const Key('keep-playing'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() => keep = !keep);
                  listening.setKeepPlaying(keep);
                },
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.keepPlayingNextChapters, style: Txt.body),
                          Text(l10n.stopsAtAMissingChapterOr, style: Txt.footnote),
                        ],
                      ),
                    ),
                    BtSwitch(on: keep),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(l10n.chaptersDownloadAheadWhileYouListen, style: Txt.footnote),
          ],
        ),
      ),
    );
    if (picked != null && picked != st?.chapterId) listening.playChapter(picked);
  }

  void _chapter(int delta) {
    final st = listening.state;
    if (st == null) return;
    final i = st.chapterIndex + delta;
    if (i < 0 || i >= _chapters.length) return;
    listening.playChapter(_chapters[i].id);
  }

  Future<void> _speedMenu(Rect anchor) async {
    final v = await showPopover<double>(
      context,
      anchor: anchor,
      above: true,
      width: 180,
      items: (context) => [
        MenuLabel(l10n.readingSpeed),
        for (final x in const [0.8, 1.0, 1.2, 1.5, 1.75, 2.0])
          MenuRow(
            key: Key('speed-$x'),
            label: speedLabel(x),
            leading: _check(x == listening.speed),
            onTap: () => Navigator.of(context).pop(x),
          ),
      ],
    );
    if (v != null) listening.setSpeed(v);
  }

  Future<void> _voiceMenu(Rect anchor) async {
    final all = await listening.voices();
    final b = listening.book;
    final lang = b == null ? 'en' : await bookLang(b.id, b.sourceId);
    if (!mounted) return;
    final shown = voicesFor(lang, all).take(4).toList();
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      above: true,
      width: 270,
      items: (context) => [
        MenuLabel(l10n.voice),
        MenuRow(
          key: const Key('voice-system'),
          label: l10n.systemVoice,
          detail: l10n.usesYourPhonesTextToSpeech,
          leading: _check(listening.voice.isEmpty),
          onTap: () => Navigator.of(context).pop(''),
        ),
        for (final x in shown)
          MenuRow(
            label: voiceName(x.name, all),
            detail: voiceDetail(x),
            leading: _check(listening.voice == x.name),
            onTap: () => Navigator.of(context).pop(x.name),
          ),
        const MenuGap(),
        MenuRow(
          key: const Key('more-voices'),
          label: l10n.moreVoices,
          leading: _check(false),
          color: Paper.accent,
          onTap: () => Navigator.of(context).pop(_moreVoices),
        ),
      ],
    );
    if (v == _moreVoices) {
      if (mounted) await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VoicePage()));
    } else if (v != null) {
      listening.setVoice(v);
    }
  }

  Future<void> _sleepMenu(Rect anchor) async {
    final on = listening.sleepLeft != null || listening.sleepAtChapterEnd;
    final v = await showPopover<int>(
      context,
      anchor: anchor,
      above: true,
      width: 230,
      items: (context) => [
        MenuLabel(l10n.stopReadingAloud),
        MenuRow(label: l10n.off, leading: _check(!on), onTap: () => Navigator.of(context).pop(0)),
        for (final m in const [5, 15, 30, 60])
          MenuRow(
            key: Key('sleep-$m'),
            label: m == 60 ? l10n.in1Hour : 'In $m Minutes',
            leading: _check(false),
            onTap: () => Navigator.of(context).pop(m),
          ),
        MenuRow(
          key: const Key('sleep-chapter'),
          label: l10n.atEndOfChapter,
          leading: _check(listening.sleepAtChapterEnd),
          onTap: () => Navigator.of(context).pop(-1),
        ),
      ],
    );
    if (v != null) listening.sleep(v);
  }

  static const _moreVoices = '\u0000more';

  static Widget _check(bool on) =>
      SizedBox(width: 18, child: on ? BtIcon('tick', size: 18, color: Paper.accent) : null);

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final pad = MediaQuery.paddingOf(context);
    final book = listening.book;
    final st = listening.state;
    if (book == null) return const SizedBox();
    final speed = listening.speed;
    // Between chapters (Figma 3.41b) the bar stays full on the chapter just finished.
    final between = listening.countdown != null;
    final elapsed = (st?.elapsed ?? 0) / speed, left = (st?.remaining ?? 0) / speed;
    final total = elapsed + left;
    final sleep = listening.sleepLeft;
    final w = MediaQuery.sizeOf(context).width;
    return Scaffold(
      backgroundColor: Paper.bg,
      body: Stack(
        children: [
          // Cover glow
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 520,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Paper.accent.withValues(alpha: 0.10), Paper.accent.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(24, pad.top + 14, 24, pad.bottom + 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Transform.translate(
                      offset: const Offset(-8, 0),
                      child: GlassButton(
                        key: const Key('now-playing-close'),
                        icon: 'chev-down',
                        iconSize: 22,
                        label: l10n.close,
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(l10n.listening, style: Txt.caption.copyWith(color: p.fg2)),
                          const SizedBox(height: 2),
                          Text(
                            book.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Txt.subhead.copyWith(fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)], color: p.fg),
                          ),
                        ],
                      ),
                    ),
                    Transform.translate(
                      offset: const Offset(8, 0),
                      child: _readAlong
                          ? _Round(
                              key: const Key('read-along'),
                              label: l10n.hideReadAlong,
                              size: 44,
                              color: Paper.inverse,
                              onTap: _toggleReadAlong,
                              child: BtIcon('book-open', size: 22, color: Paper.onInverse),
                            )
                          : GlassButton(
                              key: const Key('read-along'),
                              icon: 'book-open',
                              iconSize: 22,
                              label: l10n.readAlong,
                              onTap: _toggleReadAlong,
                            ),
                    ),
                  ],
                ),
                if (_readAlong) ...[
                  const SizedBox(height: 18),
                  _ReadAlongHeader(book: book, state: st),
                  const SizedBox(height: 14),
                  Divider(height: 1, color: Paper.selected),
                  Expanded(
                    flex: 8,
                    child: _ReadAlongText(blocks: _text?.$2 ?? const [], block: st?.block, hideBloat: _hideBloat),
                  ),
                ] else ...[
                  const Spacer(flex: 2),
                  Center(
                    child: SizedBox.square(
                      dimension: min(284.0, w - 128),
                      child: Hero(
                        // Reduce Motion: no flight, the page fades (HeroMode in the mini player).
                        tag: nowPlayingCover,
                        transitionOnUserGestures: true,
                        createRectTween: nowPlayingRect,
                        flightShuttleBuilder: nowPlayingShuttle,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: const [
                              BoxShadow(color: Color(0x381F1A14), blurRadius: 40, spreadRadius: -6, offset: Offset(0, 18)),
                            ],
                          ),
                          child: BookCover(title: book.title, path: book.coverPath, url: book.coverUrl, radius: 14),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(flex: 2),
                  Text(
                    st?.chapterTitle ?? '',
                    key: const Key('now-playing-title'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.novelTitleL.copyWith(fontSize: 25, color: p.fg),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    // A title that is already "Chapter 12" needs no second line saying so.
                    st == null || st.chapterTitle == 'Chapter ${st.chapterIndex + 1}'
                        ? ''
                        : 'Chapter ${st.chapterIndex + 1}',
                    style: Txt.body.copyWith(fontSize: 15, color: p.fg2),
                  ),
                  const SizedBox(height: 22),
                ],
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: between ? 1 : (total == 0 ? 0 : elapsed / total),
                    minHeight: 6,
                    color: p.fg,
                    backgroundColor: Paper.selected,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    SizedBox(width: 60, child: Text(between ? '' : clock(elapsed), style: Txt.caption)),
                    Expanded(
                      child: Text(
                        between
                            ? 'Chapter finished'
                            : st == null || st.paragraphs == 0
                            ? ''
                            : _readAlong
                            ? 'Chapter ${st.chapterIndex + 1}'
                            : 'Paragraph ${st.paragraph} of ${st.paragraphs}',
                        textAlign: TextAlign.center,
                        style: Txt.caption,
                      ),
                    ),
                    SizedBox(
                      width: 60,
                      child: Text(between ? '' : '−${clock(left)}', textAlign: TextAlign.right, style: Txt.caption),
                    ),
                  ],
                ),
                const SizedBox(height: 40),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _Round(
                      label: l10n.previousChapter,
                      size: 52,
                      onTap: () => _chapter(-1),
                      child: BtIcon('skip-back', size: 28, color: p.fg),
                    ),
                    _Round(
                      label: l10n.back15Seconds,
                      size: 56,
                      onTap: () => listening.seek(-15),
                      child: _Fifteen(p.fg),
                    ),
                    _Round(
                      key: const Key('now-playing-play'),
                      label: listening.playing ? l10n.pause : l10n.play,
                      size: 80,
                      color: Paper.inverse,
                      onTap: listening.playPause,
                      child: BtIcon(listening.playing ? 'pause' : 'play', size: 34, color: Paper.onInverse),
                    ),
                    _Round(
                      label: l10n.forward15Seconds,
                      size: 56,
                      onTap: () => listening.seek(15),
                      child: Transform.flip(flipX: true, child: _Fifteen(p.fg, flip: true)),
                    ),
                    _Round(
                      label: l10n.nextChapter,
                      size: 52,
                      onTap: () => _chapter(1),
                      child: BtIcon('skip-next', size: 28, color: p.fg),
                    ),
                  ],
                ),
                if (!_readAlong) ...[
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _Option(
                        key: const Key('now-playing-speed'),
                        top: Text(speedLabel(speed), style: Txt.headline.copyWith(color: p.fg)),
                        label: l10n.speed,
                        onTap: _speedMenu,
                      ),
                      _Option(
                        key: const Key('now-playing-voice'),
                        top: BtIcon('headphones', color: p.fg),
                        label: listening.voice.isEmpty ? l10n.system : voiceName(listening.voice),
                        onTap: _voiceMenu,
                      ),
                      _Option(
                        key: const Key('now-playing-sleep'),
                        top: BtIcon('timer', color: p.fg),
                        label: sleep != null
                            ? '${(sleep.inSeconds / 60).ceil()} min'
                            : listening.sleepAtChapterEnd
                            ? l10n.endOfCh
                            : l10n.sleep,
                        onTap: _sleepMenu,
                      ),
                      _Option(
                        top: BtIcon('list', color: p.fg),
                        key: const Key('now-playing-chapters'),
                        label: l10n.chapters,
                        onTap: (_) => _chaptersSheet(),
                      ),
                    ],
                  ),
                ],
                const Spacer(),
                if (listening.countdown case final cd?)
                  _Countdown(left: cd, state: st, onStop: listening.stopHere)
                else if (_readAlong)
                  Center(
                    child: GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
                      child: Text(l10n.continueInReader, style: Txt.button.copyWith(color: Paper.accent)),
                    ),
                  )
                else
                  Center(
                    child: Text(
                      st == null
                          ? ''
                          : st.nextTitle != null
                          ? 'Keeps playing into Chapter ${st.chapterIndex + 2}'
                          : l10n.stopsAtTheEndOfThis,
                      style: Txt.caption,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The circular-arrow icon with "15" in it (Figma 3.38 Back / Forward 15 seconds).
class _Fifteen extends StatelessWidget {
  const _Fifteen(this.color, {this.flip = false});

  final Color color;
  final bool flip;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 36,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(5, 3, 5, 4),
          child: BtIcon('replay-15', size: 28, color: color),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          // The parent flips the forward icon; flip the number back.
          child: Transform.flip(
            flipX: flip,
            child: Text('15', style: Txt.label.copyWith(fontSize: 10, color: color)),
          ),
        ),
      ],
    ),
  );
}

class _Round extends StatelessWidget {
  const _Round({
    super.key,
    required this.label,
    required this.size,
    required this.child,
    required this.onTap,
    this.color,
  });

  final String label;
  final double size;
  final Widget child;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: child,
      ),
    ),
  );
}

class _Option extends StatelessWidget {
  const _Option({super.key, required this.top, required this.label, required this.onTap});

  final Widget top;
  final String label;
  final void Function(Rect anchor) onTap;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (cx) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(rectOf(cx)),
      child: SizedBox(
        width: 76,
        height: 62,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(height: 24, child: Center(child: top)),
            const SizedBox(height: 6),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.caption),
          ],
        ),
      ),
    ),
  );
}

/// Read Along header (3.38b): small cover, chapter title, "Chapter 508 · Paragraph 3 of 24".
class _ReadAlongHeader extends StatelessWidget {
  const _ReadAlongHeader({required this.book, required this.state});

  final BookItem book;
  final ListenState? state;

  @override
  Widget build(BuildContext context) {
    final st = state;
    return Row(
      children: [
        SizedBox(
          width: 48,
          height: 48,
          child: BookCover(title: book.title, path: book.coverPath, url: book.coverUrl, radius: 6),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(st?.chapterTitle ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.novelTitleM),
              const SizedBox(height: 2),
              Text(
                st == null ? '' : 'Chapter ${st.chapterIndex + 1} · Paragraph ${st.paragraph} of ${st.paragraphs}',
                style: Txt.footnote,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The paragraph being read in a tinted card, the one before faded above, the next ones below (3.38b).
class _ReadAlongText extends StatelessWidget {
  const _ReadAlongText({required this.blocks, required this.block, required this.hideBloat});

  final List<Block> blocks;
  final int? block;
  final bool hideBloat;

  bool _shown(Block x) => !x.heading && !(hideBloat && x.bloat);

  @override
  Widget build(BuildContext context) {
    final b = block;
    if (b == null || b >= blocks.length) return const SizedBox();
    final style = Txt.reading.copyWith(fontSize: 21, height: 33 / 21);
    final prev = [
      for (var i = b - 1; i >= 0; i--)
        if (_shown(blocks[i])) blocks[i],
    ].firstOrNull;
    return ShaderMask(
      // Fade out at the bottom like the screen in Figma.
      shaderCallback: (r) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.black, Colors.black, Colors.transparent],
        stops: [0, 0.75, 1],
      ).createShader(r),
      blendMode: BlendMode.dstIn,
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 18),
        children: [
          if (prev != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                prev.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: style.copyWith(color: Paper.fg2.withValues(alpha: 0.55)),
              ),
            ),
          const SizedBox(height: 12),
          Container(
            key: const Key('read-along-now'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(12)),
            child: Text(blocks[b].text, style: style),
          ),
          const SizedBox(height: 12),
          for (final n in blocks.skip(b + 1).where(_shown).take(3))
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: Text(n.text, style: style.copyWith(color: Paper.fg2)),
            ),
        ],
      ),
    );
  }
}

/// A row of the Chapters sheet (3.38c): number, title, Played / "6 of 14 min" / "13 min".
class _ChapterRow extends StatelessWidget {
  const _ChapterRow({required this.chapter, required this.current, required this.detail, required this.onTap});

  final ChapterItem chapter;
  final bool current;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: Key('listen-chapter-${chapter.index}'),
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 14, 10),
      decoration: BoxDecoration(color: current ? Paper.selected : null, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Text(
              '${chapter.index + 1}',
              style: Txt.footnote.copyWith(color: current ? Paper.accent : Paper.fg2),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  chapter.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Txt.reading.copyWith(
                    fontSize: 16,
                    height: 22 / 16,
                    fontWeight: current ? FontWeight.w600 : null,
                    color: chapter.isRead && !current ? Paper.done : null,
                  ),
                ),
                if (detail != null) Text(detail!, style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)])),
              ],
            ),
          ),
          if (current)
            BtIcon('headphones', size: 18, color: Paper.accent)
          else if (chapter.isRead)
            BtIcon('tick', size: 18, color: Paper.fg2),
        ],
      ),
    ),
  );
}

/// "Chapter 509 starts in 3 s" with Stop Here (Figma 3.41b).
class _Countdown extends StatelessWidget {
  const _Countdown({required this.left, required this.state, required this.onStop});

  final Duration left;
  final ListenState? state;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final s = (left.inMilliseconds / 1000).ceil().clamp(1, 9);
    final st = state;
    return Container(
      key: const Key('next-countdown'),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(22)),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 36,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: left.inMilliseconds / 3000,
                  strokeWidth: 2.5,
                  color: Paper.accent,
                  backgroundColor: Paper.selected,
                ),
                Text('$s', style: Txt.subhead.copyWith(fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)])),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  st == null ? 'Next chapter starts in $s s' : 'Chapter ${st.chapterIndex + 1} starts in $s s',
                  style: Txt.subhead.copyWith(fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)]),
                ),
                if (st != null)
                  Text(st.chapterTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.footnote),
              ],
            ),
          ),
          TintButton(key: const Key('stop-here'), label: 'Stop Here', onTap: onStop),
        ],
      ),
    );
  }
}
