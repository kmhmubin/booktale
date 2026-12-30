import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/golpo.dart' show Golpo;
import '../../theme/paper.dart';
import '../more/settings_parts.dart';
import 'appearance.dart';
import 'dial.dart';
import 'fonts.dart';

/// The preview's page, here and on the Reader tile in Settings.
const previewTitle = 'The Quiet Shelf';
const previewText = [
  'Rain had fallen on the city for three days when the old bookshop opened its door again.',
  'Nobody had seen who held the key. The lamp in the window was already warm, and a cup of tea stood waiting.',
  'Mira stepped inside.',
  '“You are late,” said a voice from behind the shelves.',
];

/// Offered as chips; All Fonts has the rest.
const _chipFonts = ['Newsreader', 'Literata', 'Lora', 'Merriweather', 'Inter', 'Lexend'];

/// Settings › Reader (Figma 7.52, redesigned 2026-12-30): a live page on top, then its theme and text, how it moves,
/// and what it does while reading and at night.
class ReaderSettingsPage extends StatefulWidget {
  const ReaderSettingsPage({super.key});

  @override
  State<ReaderSettingsPage> createState() => _ReaderSettingsPageState();
}

class _ReaderSettingsPageState extends State<ReaderSettingsPage> {
  /// What the preview shows: ahead of the saved settings while a slider moves.
  ValueNotifier<ReaderSettings>? _live;
  var _more = false;
  final _strip = ScrollController();

  Brightness get _system => Paper.t.dark ? Brightness.dark : Brightness.light;

  @override
  void initState() {
    super.initState();
    Fonts.loadSaved();
    readerSettings().then((s) {
      if (!mounted) return;
      setState(() => _live = ValueNotifier(s));
      // The picked theme in the middle of its row, when it starts off to the right.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_strip.hasClients) return;
        final i = ReaderLook.all.indexWhere((l) => l.id == ReaderLook.of(s, _system).id);
        final to = 12.0 + i * _tileStep + _tileWidth / 2 - _strip.position.viewportDimension / 2;
        _strip.jumpTo(to.clamp(0.0, _strip.position.maxScrollExtent));
      });
    });
  }

  @override
  void dispose() {
    _live?.dispose();
    _strip.dispose();
    super.dispose();
  }

  void _save(ReaderSettings s) {
    setState(() => _live!.value = s);
    setReaderSettings(settings: s);
  }

  Future<void> _sheet(AppearanceStart start) async {
    await showAppearanceSheet(context, _live!, start: start);
    if (mounted) setState(() {});
  }

  Widget _dial(DialSpec d) => Dial(
    d,
    key: Key('dial-${d.id}'),
    settings: _live!.value,
    onChanged: (v) => _live!.value = d.set(_live!.value, v),
    onDone: (v) => _save(d.set(_live!.value, v)),
  );

  Widget _segments(String label, List<String> names, int index, ValueChanged<int> onChanged) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 7, 10, 7),
    child: Row(
      children: [
        Expanded(child: Text(label, style: Txt.body)),
        const SizedBox(width: 8),
        SizedBox(width: 206, child: Segments(labels: names, index: index, onChanged: onChanged)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final live = _live;
    return TitlePage(
      key: const Key('reader-settings-page'),
      children: [
        pageTitle(l10n.reader),
        if (live != null) ...[
          pageHead('Preview', top: 0),
          ValueListenableBuilder(valueListenable: live, builder: (context, s, _) => ReaderPreview(s)),
          const SizedBox(height: 14),
          _themes(live.value),
          const SizedBox(height: 18),
          _text(live.value),
          ..._reading(live.value),
        ],
      ],
    );
  }

  static const _tileWidth = 76.0, _tileStep = _tileWidth + 4;

  Widget _themes(ReaderSettings s) {
    final now = ReaderLook.of(s, _system).id;
    return SizedBox(
      height: 118 + MediaQuery.textScalerOf(context).scale(19) - 19,
      child: EdgeToEdge(
        child: ListView(
          controller: _strip,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(10, 3, 10, 0),
          children: [
            for (final l in ReaderLook.all)
              Builder(
                builder: (tile) => Container(
                  width: _tileWidth,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  child: PickTile(
                    key: Key('theme-${l.id}'),
                    label: l.name,
                    on: l.id == now,
                    radius: 12,
                    onTap: () => _save(pickTheme(s, l.id, _system)),
                    onLongPress: !l.isCustom
                        ? null
                        : () => showThemeMenu(
                            tile,
                            l,
                            edit: (copy) => _sheet((fonts: false, edit: l, copy: copy)),
                            settings: () => _live!.value,
                            onChanged: _save,
                          ),
                    child: Container(
                      width: 58,
                      height: 74,
                      alignment: Alignment.center,
                      foregroundDecoration: BoxDecoration(
                        border: Border.all(color: Paper.fg.withValues(alpha: 0.12)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      decoration: BoxDecoration(gradient: _paperOf(l)),
                      child: Text(
                        'Aa',
                        textScaler: TextScaler.noScaling, // a picture of text, not text
                        style: Txt.novelTitleM.copyWith(
                          fontFamily: readerFamily(s.font),
                          fontSize: 23,
                          height: 28 / 23,
                          color: l.fg,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            SizedBox(
              width: _tileWidth,
              child: Semantics(
                button: true,
                label: 'New Theme',
                excludeSemantics: true,
                child: Pressable(
                  key: const Key('theme-new'),
                  onTap: () => _sheet((fonts: false, edit: null, copy: false)),
                  child: Column(
                    children: [
                      const SizedBox(height: 5),
                      CustomPaint(
                        painter: DashedBorder(Paper.fg2, radius: 12),
                        child: SizedBox(width: 58, height: 74, child: Center(child: BtIcon('add', color: Paper.fg))),
                      ),
                      const SizedBox(height: 12),
                      Text('New', style: Txt.subhead.copyWith(color: Paper.fg2)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _text(ReaderSettings s) => Panel(
    indent: 0,
    radius: 20,
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _dial(textSizeDial),
          SlideOpen(
            open: _more,
            indent: 0,
            children: [
              _fonts(s),
              for (final d in spacingDials) _dial(d),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _segments('Alignment', const ['Left', 'Justified'], s.justify ? 1 : 0, (i) => _save(_live!.value.copy(justify: i == 1))),
                  _line,
                  SwitchRow(
                    key: const Key('reader-bold'),
                    label: 'Bold Text',
                    on: s.bold,
                    onTap: () => _save(_live!.value.copy(bold: !s.bold)),
                  ),
                  _line,
                  OptionRow(
                    key: const Key('reader-reset'),
                    label: 'Reset Text',
                    color: Paper.accent,
                    onTap: () => _save(resetText(s)),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      OptionRow(
        key: const Key('reader-more-text'),
        label: _more ? 'Fewer Text Options' : 'More Text Options',
        detail: _more ? null : 'Font, spacing, margins and more',
        trailing: AnimatedRotation(
          turns: _more ? 0.5 : 0,
          duration: Motion.drop,
          curve: Motion.glide,
          child: BtIcon('chev-down', size: 16, color: Paper.fg2),
        ),
        onTap: () => setState(() => _more = !_more),
      ),
    ],
  );

  Widget get _line => Container(height: 1, margin: const EdgeInsets.only(left: 16), color: Paper.sep);

  Widget _fonts(ReaderSettings s) {
    Widget chip(String key, String label, bool on, VoidCallback onTap, {String? family, bool busy = false}) => Semantics(
      button: true,
      selected: on,
      child: Pressable(
        key: Key(key),
        onTap: onTap,
        child: AnimatedContainer(
          duration: Motion.quick,
          height: 44,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 17),
          decoration: BoxDecoration(
            color: on ? Paper.accent : Palette.of(context).fill,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Opacity(
            opacity: busy ? 0.4 : 1, // on its way from Google Fonts
            child: Text(
              label,
              maxLines: 1,
              style: Txt.body.copyWith(fontFamily: family, color: on ? Paper.onInverse : Paper.fg),
            ),
          ),
        ),
      ),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([Fonts.ready, Fonts.busy]),
      builder: (context, _) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          spacing: 8,
          children: [
            // One picked in All Fonts leads the row, so the chosen font is always there.
            for (final f in {if (!_chipFonts.contains(s.font)) s.font, ..._chipFonts})
              chip(
                'font-chip-$f',
                f,
                f == s.font,
                () async {
                  if (await loadFont(context, f) && mounted) _save(_live!.value.copy(font: f));
                },
                family: Fonts.ready.value.contains(f) ? readerFamily(f) : null,
                busy: Fonts.busy.value.contains(f),
              ),
            chip('reader-all-fonts', 'All Fonts', false, () => _sheet((fonts: true, edit: null, copy: false))),
          ],
        ),
      ),
    );
  }

  List<Widget> _reading(ReaderSettings s) {
    const turns = ['slide', 'curl', 'fade'];
    return [
      pageHead('Reading Mode'),
      card([
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
              child: Row(
                spacing: 12,
                children: [
                  for (final (paged, name) in const [(false, 'Scroll'), (true, 'Pages')])
                    Expanded(
                      child: _ModeCard(
                        key: Key('reader-mode-${name.toLowerCase()}'),
                        paged: paged,
                        name: name,
                        on: s.paged == paged,
                        onTap: () => _save(_live!.value.copy(paged: paged)),
                      ),
                    ),
                ],
              ),
            ),
            SlideOpen(
              open: s.paged,
              children: [
                _segments(
                  'Page Turn',
                  const ['Slide', 'Curl', 'Fade'],
                  max(0, turns.indexOf(s.pageTurn)),
                  (i) => _save(_live!.value.copy(pageTurn: turns[i])),
                ),
              ],
            ),
          ],
        ),
        // Three saved choices, named for what they do in the mode picked.
        SwitchRow(
          key: const Key('reader-tap-edges'),
          label: s.paged ? 'Tap Edges to Turn Page' : 'Tap Edges to Scroll',
          on: s.tapEdges,
          onTap: () => _save(_live!.value.copy(tapEdges: !s.tapEdges)),
        ),
        SwitchRow(
          key: const Key('reader-volume-keys'),
          label: s.paged ? 'Volume Buttons Turn Page' : 'Volume Buttons Scroll',
          on: s.volumeKeys,
          onTap: () => _save(_live!.value.copy(volumeKeys: !s.volumeKeys)),
        ),
        SwitchRow(
          key: const Key('reader-show-progress'),
          label: s.paged ? 'Show Page Number' : 'Show Time Left',
          on: s.showProgress,
          onTap: () => _save(_live!.value.copy(showProgress: !s.showProgress)),
        ),
      ]),
      pageHead('While Reading'),
      card([
        SwitchRow(
          key: const Key('reader-keep-screen-on'),
          label: l10n.keepScreenOn,
          on: s.keepScreenOn,
          onTap: () => _save(_live!.value.copy(keepScreenOn: !s.keepScreenOn)),
        ),
        SwitchRow(
          key: const Key('reader-hide-status-bar'),
          label: l10n.hideStatusBar,
          on: s.hideStatusBar,
          onTap: () => _save(_live!.value.copy(hideStatusBar: !s.hideStatusBar)),
        ),
        SwitchRow(
          key: const Key('reader-hide-bloat'),
          label: 'Hide Repeated Titles & Credits',
          on: s.hideBloat,
          onTap: () => _save(_live!.value.copy(hideBloat: !s.hideBloat)),
        ),
        PickRow<String>(
          key: const Key('reader-orientation'),
          label: l10n.screenRotation,
          options: [for (final e in orientationLabels.entries) (e.key, e.value)],
          value: s.orientation,
          keys: 'orientation',
          onPick: (v) => _save(_live!.value.copy(orientation: v)),
        ),
      ]),
      pageHead('At Night'),
      card([
        SwitchRow(
          key: const Key('reader-night-theme'),
          label: 'Night Theme in Dark Mode',
          on: s.nightInDarkMode,
          onTap: () => _save(_live!.value.copy(nightInDarkMode: !s.nightInDarkMode)),
        ),
        _dial(warmthDial),
      ]),
    ];
  }
}

RadialGradient _paperOf(ReaderLook l) => RadialGradient(
  colors: [l.paper?.inner ?? l.bg, l.bg, l.paper?.outer ?? l.bg],
  stops: const [0, 0.75, 1],
  radius: 0.9,
);

/// A page as the reader would show it, a little smaller. A theme close to the app's own page colour has no box: the
/// text sits on the page itself.
class ReaderPreview extends StatelessWidget {
  const ReaderPreview(this.settings, {super.key});

  final ReaderSettings settings;

  static bool _near(Color a, Color b) =>
      [(a.r, b.r), (a.g, b.g), (a.b, b.b)].every((c) => (c.$1 - c.$2).abs() * 255 <= 16.5);

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final look = ReaderLook.of(s, Paper.t.dark ? Brightness.dark : Brightness.light);
    final plain = look.paper == null && _near(look.bg, Paper.bg);
    return Semantics(
      image: true,
      label: 'Preview of a page in the reader',
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final m = box.maxWidth / (box.maxWidth + 32); // the page is narrower here than in the reader by its margins
          final t = readerText(s, look);
          TextStyle small(TextStyle x) => x.copyWith(
            fontSize: x.fontSize! * m,
            letterSpacing: (x.letterSpacing ?? 0) * m,
            wordSpacing: (x.wordSpacing ?? 0) * m,
          );
          return TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: look.fg),
            duration: Motion.page,
            builder: (context, fg, _) => AnimatedContainer(
              key: const Key('reader-preview'),
              duration: Motion.page,
              height: 282,
              clipBehavior: Clip.antiAlias,
              foregroundDecoration: warmthOver(s),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: plain
                    ? RadialGradient(colors: [Paper.bg, Paper.bg, Paper.bg], stops: const [0, 0.75, 1], radius: 0.9)
                    : _paperOf(look),
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: 228,
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (r) => LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: const [Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
                        stops: [0, s.paged ? 0.84 : 0.7, 1],
                      ).createShader(r),
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          minHeight: 0,
                          maxHeight: double.infinity,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(s.margins * m, 18, s.margins * m, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  previewTitle,
                                  style: small(t.heading).copyWith(
                                    fontSize: t.body.fontSize! * m * 1.2,
                                    height: 1.25,
                                    color: fg,
                                  ),
                                ),
                                for (final line in previewText)
                                  Padding(
                                    padding: EdgeInsets.only(top: s.paragraphSpacing * m),
                                    child: Text(line, textAlign: t.align, style: small(t.body).copyWith(color: fg)),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  AnimatedOpacity(
                    duration: Motion.quick,
                    opacity: s.showProgress ? 1 : 0,
                    child: Text(
                      s.paged ? '12 of 48' : '6 min left in chapter',
                      style: Txt.caption.copyWith(color: look.palette.fg2),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Scroll or Pages, shown doing it. Only the picked one moves; none does with Reduce Motion or on E-ink.
class _ModeCard extends StatefulWidget {
  const _ModeCard({super.key, required this.paged, required this.name, required this.on, required this.onTap});

  final bool paged, on;
  final String name;
  final VoidCallback onTap;

  @override
  State<_ModeCard> createState() => _ModeCardState();
}

class _ModeCardState extends State<_ModeCard> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Duration(milliseconds: widget.paged ? 3200 : 6000));

  void _run() {
    final go = widget.on && !Paper.eink && !Golpo.stillIn(context);
    if (go && !_c.isAnimating) _c.repeat();
    if (!go) _c.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(_ModeCard old) {
    super.didUpdateWidget(old);
    _run();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: widget.on,
    label: widget.name,
    excludeSemantics: true,
    onTap: widget.onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: Column(
        children: [
          AnimatedContainer(
            duration: Motion.quick,
            height: 124,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14)),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Paper.accent.withValues(alpha: widget.on ? 1 : 0), width: 2),
            ),
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.infinite,
                painter: _ModeArt(_c, widget.paged, _ModeColours.of(widget.on)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.name,
            style: Txt.button.copyWith(
              color: widget.on ? Paper.fg : Paper.fg2,
              fontWeight: widget.on ? FontWeight.w600 : FontWeight.w400,
              fontVariations: [FontVariation.weight(widget.on ? 600 : 400)],
            ),
          ),
        ],
      ),
    ),
  );
}

typedef _Colours = ({Color tile, Color line, Color leaf, Color mark});

abstract final class _ModeColours {
  static Color _mix(Color a, Color b, double t) => Color.lerp(b, a, t)!;

  static _Colours of(bool on) {
    final dark = Paper.t.dark;
    final (ac, fg, fg2, panel) = (Paper.accent, Paper.fg, Paper.fg2, Paper.panel);
    if (on) {
      final tile = _mix(ac, panel, dark ? 0.15 : 0.11);
      return (
        tile: tile,
        line: _mix(ac, tile, dark ? 0.62 : 0.58),
        leaf: dark ? _mix(ac, panel, 0.27) : panel,
        mark: ac,
      );
    }
    final tile = dark ? _mix(fg, panel, 0.05) : _mix(Paper.bg, panel, 0.85);
    return (
      tile: tile,
      line: _mix(fg2, tile, dark ? 0.5 : 0.42),
      leaf: dark ? _mix(fg, panel, 0.12) : panel,
      mark: _mix(fg2, tile, 0.75),
    );
  }
}

class _ModeArt extends CustomPainter {
  _ModeArt(this.time, this.paged, this.c) : super(repaint: time);

  final Animation<double> time;
  final bool paged;
  final _Colours c;

  @override
  void paint(Canvas canvas, Size size) {
    final tile = Offset.zero & size;
    canvas.drawRect(tile, Paint()..color = c.tile);
    void bar(double x, double y, double w, double h, Color colour) => canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(h / 2)),
      Paint()..color = colour,
    );
    // The tile's colour over an edge, thinning inward: what passes under it fades away.
    void fade(Rect r, Alignment from, Alignment to) => canvas.drawRect(
      r,
      Paint()..shader = LinearGradient(begin: from, end: to, colors: [c.tile, c.tile.withValues(alpha: 0)]).createShader(r),
    );

    if (!paged) {
      const widths = [1.0, 0.92, 1.0, 0.96, 0.58, 0.0, 1.0, 0.94, 1.0, 0.7, 0.0];
      final room = size.width - 54;
      final top = -4 - time.value * widths.length * 13;
      for (var i = 0; i < widths.length * 2 + 2; i++) {
        final w = widths[i % widths.length], y = top + i * 13;
        if (w > 0 && y > -8 && y < size.height) bar(24, y, room * w, 5, c.line);
      }
      fade(Rect.fromLTWH(0, 0, size.width, 30), Alignment.topCenter, Alignment.bottomCenter);
      fade(Rect.fromLTWH(0, size.height - 30, size.width, 30), Alignment.bottomCenter, Alignment.topCenter);
      return bar(size.width - 14, 40, 3, 28, c.mark);
    }

    // Still, then one page on: the row repeats, so the next round starts where this one ends.
    final turn = const Interval(0.45, 0.75, curve: Cubic(0.4, 0, 0.1, 1)).transform(time.value);
    for (var i = 0; i < 4; i++) {
      final x = size.width / 2 - 119 + i * 84 - turn * 84;
      final leaf = RRect.fromRectAndRadius(Rect.fromLTWH(x, 16, 70, 92), const Radius.circular(8));
      canvas.drawRRect(
        leaf.shift(const Offset(0, 2)),
        Paint()
          ..color = const Color(0x1F5C3E24)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
      canvas.drawRRect(leaf, Paint()..color = c.leaf);
      for (final (n, w) in const [0.66, 1.0, 0.9, 1.0, 0.78].indexed) {
        bar(x + 10, 29.0 + n * 11, 50 * w, 4, c.line);
      }
      bar(x + 29, 98, 12, 3, c.mark);
    }
    fade(Rect.fromLTWH(0, 0, 36, size.height), Alignment.centerLeft, Alignment.centerRight);
    fade(Rect.fromLTWH(size.width - 36, 0, 36, size.height), Alignment.centerRight, Alignment.centerLeft);
  }

  @override
  bool shouldRepaint(_ModeArt old) => old.c != c;
}
