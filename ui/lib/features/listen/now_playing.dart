import 'dart:math';
import 'package:material_ui/material_ui.dart';
import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover;
import 'listen.dart';

/// Now Playing (Figma 3.38): cover, chapter, progress, controls, Speed / Voice / Sleep Timer / Chapters.
class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 320),
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, _, _) => const NowPlayingPage(),
      transitionsBuilder: (_, a, _, child) => SlideTransition(
        position: Tween(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
        child: child,
      ),
    ),
  );

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  List<ChapterItem> _chapters = const [];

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
    setState(() {});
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
        const MenuLabel('Reading Speed'),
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
    if (!mounted) return;
    // The book's language first; ponytail: English books only until per-book language is stored.
    final shown = [
      for (final v in all)
        if (v.lang.startsWith('en') && !v.network) v,
    ].take(4).toList();
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      above: true,
      width: 270,
      items: (context) => [
        const MenuLabel('Voice'),
        MenuRow(
          key: const Key('voice-system'),
          label: 'System Voice',
          detail: 'Uses your phone’s text-to-speech',
          leading: _check(listening.voice.isEmpty),
          onTap: () => Navigator.of(context).pop(''),
        ),
        for (final x in shown)
          MenuRow(
            label: voiceName(x.name),
            detail: voiceDetail(x.lang, x.network),
            leading: _check(listening.voice == x.name),
            onTap: () => Navigator.of(context).pop(x.name),
          ),
      ],
    );
    if (v != null) listening.setVoice(v);
  }

  Future<void> _sleepMenu(Rect anchor) async {
    final on = listening.sleepLeft != null || listening.sleepAtChapterEnd;
    final v = await showPopover<int>(
      context,
      anchor: anchor,
      above: true,
      width: 230,
      items: (context) => [
        const MenuLabel('Stop Reading Aloud'),
        MenuRow(label: 'Off', leading: _check(!on), onTap: () => Navigator.of(context).pop(0)),
        for (final m in const [5, 15, 30, 60])
          MenuRow(
            key: Key('sleep-$m'),
            label: m == 60 ? 'In 1 Hour' : 'In $m Minutes',
            leading: _check(false),
            onTap: () => Navigator.of(context).pop(m),
          ),
        MenuRow(
          key: const Key('sleep-chapter'),
          label: 'At End of Chapter',
          leading: _check(listening.sleepAtChapterEnd),
          onTap: () => Navigator.of(context).pop(-1),
        ),
      ],
    );
    if (v != null) listening.sleep(v);
  }

  static Widget _check(bool on) =>
      SizedBox(width: 18, child: on ? const BtIcon('tick', size: 18, color: Paper.accent) : null);

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final pad = MediaQuery.paddingOf(context);
    final book = listening.book;
    final st = listening.state;
    if (book == null) return const SizedBox();
    final speed = listening.speed;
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
                        label: 'Close',
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text('Listening', style: Txt.caption.copyWith(color: p.fg2)),
                          const SizedBox(height: 2),
                          Text(
                            book.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Txt.subhead.copyWith(fontWeight: FontWeight.w600, color: p.fg),
                          ),
                        ],
                      ),
                    ),
                    Transform.translate(
                      offset: const Offset(8, 0),
                      child: GlassButton(
                        icon: 'book-open',
                        iconSize: 22,
                        label: 'Read Along',
                        // ponytail: back to the reader, which follows the voice; Read Along (3.38b) is the next slice.
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ),
                  ],
                ),
                const Spacer(flex: 2),
                Center(
                  child: Container(
                    width: min(284.0, w - 128),
                    height: min(284.0, w - 128),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: const [
                        BoxShadow(color: Color(0x381F1A14), blurRadius: 40, spreadRadius: -6, offset: Offset(0, 18)),
                      ],
                    ),
                    child: BookCover(title: book.title, path: book.coverPath, url: book.coverUrl, radius: 14),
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
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: total == 0 ? 0 : elapsed / total,
                    minHeight: 6,
                    color: p.fg,
                    backgroundColor: Paper.selected,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    SizedBox(width: 60, child: Text(clock(elapsed), style: Txt.caption)),
                    Expanded(
                      child: Text(
                        st == null || st.paragraphs == 0 ? '' : 'Paragraph ${st.paragraph} of ${st.paragraphs}',
                        textAlign: TextAlign.center,
                        style: Txt.caption,
                      ),
                    ),
                    SizedBox(
                      width: 60,
                      child: Text('−${clock(left)}', textAlign: TextAlign.right, style: Txt.caption),
                    ),
                  ],
                ),
                const SizedBox(height: 40),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _Round(
                      label: 'Previous Chapter',
                      size: 52,
                      onTap: () => _chapter(-1),
                      child: BtIcon('skip-back', size: 28, color: p.fg),
                    ),
                    _Round(label: 'Back 15 Seconds', size: 56, onTap: () => listening.seek(-15), child: _Fifteen(p.fg)),
                    _Round(
                      key: const Key('now-playing-play'),
                      label: listening.playing ? 'Pause' : 'Play',
                      size: 80,
                      color: Paper.inverse,
                      onTap: listening.playPause,
                      child: BtIcon(listening.playing ? 'pause' : 'play', size: 34, color: Paper.onInverse),
                    ),
                    _Round(
                      label: 'Forward 15 Seconds',
                      size: 56,
                      onTap: () => listening.seek(15),
                      child: Transform.flip(flipX: true, child: _Fifteen(p.fg, flip: true)),
                    ),
                    _Round(
                      label: 'Next Chapter',
                      size: 52,
                      onTap: () => _chapter(1),
                      child: BtIcon('skip-next', size: 28, color: p.fg),
                    ),
                  ],
                ),
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _Option(
                      key: const Key('now-playing-speed'),
                      top: Text(speedLabel(speed), style: Txt.headline.copyWith(color: p.fg)),
                      label: 'Speed',
                      onTap: _speedMenu,
                    ),
                    _Option(
                      key: const Key('now-playing-voice'),
                      top: BtIcon('headphones', color: p.fg),
                      label: listening.voice.isEmpty ? 'System' : voiceName(listening.voice),
                      onTap: _voiceMenu,
                    ),
                    _Option(
                      key: const Key('now-playing-sleep'),
                      top: BtIcon('timer', color: p.fg),
                      label: sleep != null
                          ? '${(sleep.inSeconds / 60).ceil()} min'
                          : listening.sleepAtChapterEnd
                          ? 'End of Ch.'
                          : 'Sleep',
                      onTap: _sleepMenu,
                    ),
                    _Option(
                      top: BtIcon('list', color: p.fg),
                      label: 'Chapters',
                      // ponytail: Chapters sheet (3.38c) comes with the Read Along slice.
                      onTap: (_) {},
                    ),
                  ],
                ),
                const Spacer(),
                Center(
                  child: Text(
                    st == null
                        ? ''
                        : st.nextTitle != null
                        ? 'Keeps playing into Chapter ${st.chapterIndex + 2}'
                        : 'Stops at the end of this chapter',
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
        Padding(padding: const EdgeInsets.fromLTRB(5, 3, 5, 4), child: BtIcon('replay-15', size: 28, color: color)),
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
  const _Round({super.key, required this.label, required this.size, required this.child, required this.onTap, this.color});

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
