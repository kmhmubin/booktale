import 'dart:ui' as ui show Image;
import 'dart:ui' show FragmentProgram, FragmentShader, ImageFilter, PictureRecorder, TileMode;

import 'package:flutter/rendering.dart' show BackdropFilterLayer, PipelineOwner, RenderProxyBox, RenderRepaintBoundary;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:material_ui/material_ui.dart';

import 'components.dart' show barBottom;
import 'paper.dart';

/// Where `Glass` is liquid: clear, bending the page at its edge. On in every page ([LiquidPage]) and menu; what lies on
/// a page to be read (sheets, dialogs, the reader and its bars) is a route of its own and stays solid.
class LiquidScope extends InheritedWidget {
  const LiquidScope({super.key, required this.on, this.bars, this.moves, this.fade, this.back, required super.child})
    : inside = false;

  /// What lies on liquid glass: glass on glass turns muddy, so `Glass` there is a plain fill.
  const LiquidScope.inside({super.key, required super.child})
    : on = true, inside = true, bars = null, moves = null, fade = null, back = null;

  final bool on, inside;

  /// Bars under one key share one copy of the page: they must not overlap, and nothing between them may be painted
  /// that the later ones should show.
  final BackdropKey? bars;

  /// Ticks while the page slides: glass has to be told its new place in the same frame, or its rim trails behind.
  final Listenable? moves;

  /// Glass appearing or leaving. It fades itself: under an opacity it has no page behind it, and flashes white.
  final Animation<double>? fade;

  /// The page behind a menu, from [softPage].
  final ui.Image? back;

  static LiquidScope? _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LiquidScope>();

  /// This screen can show it: not on E-ink, in high contrast, or where the shader can't run.
  static bool works(BuildContext context) =>
      _program != null && !Paper.eink && !MediaQuery.highContrastOf(context);

  /// Glass here has nothing to show through it, or fades as a whole: it is drawn solid.
  static bool isOff(BuildContext context) => _of(context)?.on == false;

  static bool isOn(BuildContext context) => (_of(context)?.on ?? false) && works(context);

  static Animation<double>? fadeOf(BuildContext context) => _of(context)?.fade;

  static ui.Image? backOf(BuildContext context) => _of(context)?.back;

  static Listenable? movesOf(BuildContext context) => _of(context)?.moves;

  static BackdropKey? barsOf(BuildContext context) => _of(context)?.bars;

  static bool isInside(BuildContext context) => isOn(context) && _of(context)!.inside;

  @override
  bool updateShouldNotify(LiquidScope old) =>
      old.on != on ||
      old.inside != inside ||
      old.bars != bars ||
      old.moves != moves ||
      old.fade != fade ||
      old.back != back;
}

/// A page whose floating controls are glass.
class LiquidPage extends StatefulWidget {
  const LiquidPage({super.key, this.coming, this.leaving, required this.child});

  /// The route's own animations.
  final Animation<double>? coming, leaving;
  final Widget child;

  @override
  State<LiquidPage> createState() => _LiquidPageState();
}

class _LiquidPageState extends State<LiquidPage> {
  final _bars = BackdropKey();
  late Listenable _moves = _both();

  Listenable _both() => Listenable.merge([widget.coming, widget.leaving, Recede.moves]);

  @override
  void didUpdateWidget(LiquidPage old) {
    super.didUpdateWidget(old);
    if (old.coming != widget.coming || old.leaving != widget.leaving) _moves = _both();
  }

  @override
  Widget build(BuildContext context) => LiquidScope(on: true, bars: _bars, moves: _moves, child: widget.child);
}

/// Rises from below the screen when it first shows (a toolbar taking the tab bar's place). It moves rather than fades:
/// glass can't be seen through an opacity.
class RiseIn extends StatefulWidget {
  const RiseIn({super.key, this.on = true, required this.child});

  /// False shows it in place at once.
  final bool on;
  final Widget child;

  @override
  State<RiseIn> createState() => _RiseInState();
}

class _RiseInState extends State<RiseIn> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: Motion.page, value: widget.on ? 0 : 1)..forward();
  late final _up = CurvedAnimation(parent: _a, curve: Motion.curve);
  Listenable? _page, _moves;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _a.value = 1;
    final page = LiquidScope.movesOf(context);
    if (_moves == null || page != _page) _moves = Listenable.merge([_page = page, _a]);
  }

  @override
  void dispose() {
    _up.dispose();
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = LiquidScope._of(context);
    return AnimatedBuilder(
      animation: _up,
      builder: (context, child) =>
          Transform.translate(offset: Offset(0, (1 - _up.value) * (barBottom(context) + 72)), child: child),
      child: scope == null || scope.inside
          ? widget.child
          : LiquidScope(
              on: scope.on,
              bars: scope.bars,
              moves: _moves,
              fade: scope.fade,
              back: scope.back,
              child: widget.child,
            ),
    );
  }
}

/// Holds a bar that went away (child turned null) long enough to sink back down the way [RiseIn] brought it up.
/// The tree keeps one shape, shown or leaving, so the bar is not rebuilt (and does not rise again) as it goes.
class Leaving extends StatefulWidget {
  const Leaving({super.key, required this.child});

  final Widget? child;

  @override
  State<Leaving> createState() => _LeavingState();
}

class _LeavingState extends State<Leaving> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this);
  Widget? _last;
  var _n = 0; // a new key each time it comes back, so it rises again

  @override
  void didUpdateWidget(Leaving old) {
    super.didUpdateWidget(old);
    if (widget.child == null && old.child != null) {
      _last = old.child;
      _a.duration = Motion.quick;
      if (_a.duration == Duration.zero || MediaQuery.disableAnimationsOf(context)) {
        _last = null;
        return;
      }
      _a.forward(from: 0).whenCompleteOrCancel(() {
        if (mounted && widget.child == null) setState(() => _last = null);
      });
    } else if (widget.child != null && old.child == null) {
      _a.value = 0;
      _last = null;
      _n++;
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bar = widget.child ?? _last;
    if (bar == null) return const SizedBox.shrink();
    final scope = LiquidScope._of(context);
    return IgnorePointer(
      ignoring: widget.child == null,
      child: AnimatedBuilder(
        animation: _a,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, (Motion.exitCurve.transform(_a.value) * (barBottom(context) + 72)).roundToDouble()),
          child: child,
        ),
        // Glass is told of the motion in the same frame, or its rim trails behind.
        child: KeyedSubtree(
          key: ValueKey(_n),
          child: scope == null
              ? bar
              : LiquidScope(
                  on: scope.on,
                  bars: scope.bars,
                  moves: Listenable.merge([scope.moves, _a]),
                  fade: scope.fade,
                  back: scope.back,
                  child: bar,
                ),
        ),
      ),
    );
  }
}

/// The [RepaintBoundary] round the whole app: what a menu lies on.
final liquidPage = GlobalKey();

const _softScale = 0.25; // pixels per point

/// The screen, small and blurred, for a menu to lie on. It hardly moves while a menu is open, so once is enough: blurring
/// it live halves the frame rate while the menu opens. The caller disposes it.
ui.Image? softPage(BuildContext context) {
  final page = liquidPage.currentContext?.findRenderObject();
  if (page is! RenderRepaintBoundary) return null;
  final sharp = page.toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context)); // its own glass counts in pixels
  final size = page.size * _softScale;
  final recorder = PictureRecorder();
  Canvas(recorder)
    ..drawColor(Paper.bg, BlendMode.src)
    ..saveLayer(
      null, // blurred as a layer: on the image itself the blur would count in the big picture's pixels
      Paint()
        ..imageFilter = ImageFilter.blur(sigmaX: 32 * _softScale, sigmaY: 32 * _softScale, tileMode: TileMode.clamp),
    )
    ..drawImageRect(
      sharp,
      Offset.zero & Size(sharp.width.toDouble(), sharp.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    )
    ..restore();
  final picture = recorder.endRecording();
  final soft = picture.toImageSync(size.width.ceil(), size.height.ceil());
  picture.dispose();
  sharp.dispose();
  return soft;
}

/// Call right before the theme changes: the screen as it was lies over the new one and fades. One picture, so the app is
/// rebuilt once and not on every frame.
void fadeLook(BuildContext context) {
  final page = liquidPage.currentContext?.findRenderObject();
  if (page is! RenderRepaintBoundary || Motion.page == Duration.zero || MediaQuery.disableAnimationsOf(context)) return;
  final overlay = Overlay.of(context, rootOverlay: true);
  final old = page.toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context));
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _LookFade(old: old, onEnd: () => entry.remove()),
  );
  overlay.insert(entry);
}

class _LookFade extends StatefulWidget {
  const _LookFade({required this.old, required this.onEnd});

  final ui.Image old;
  final VoidCallback onEnd;

  @override
  State<_LookFade> createState() => _LookFadeState();
}

class _LookFadeState extends State<_LookFade> with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, duration: Motion.page, value: 1)
    ..reverse().whenComplete(widget.onEnd);

  @override
  void dispose() {
    _fade.dispose();
    widget.old.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned.fill(
    key: const Key('look-fade'),
    child: IgnorePointer(
      child: RawImage(image: widget.old, fit: BoxFit.fill, opacity: _fade),
    ),
  );
}

FragmentProgram? _program;

/// Loads the shader; where the renderer can't run it, glass stays as it was.
Future<void> loadLiquid() async {
  if (!ImageFilter.isShaderFilterSupported) return;
  try {
    _program = await FragmentProgram.fromAsset('shaders/liquid_glass.frag');
  } catch (e) {
    debugPrint('Liquid glass: $e');
  }
}

/// [child] on liquid glass coloured [tint], through which [hue] and [light] of the page behind come; [blur] softens it.
class LiquidGlass extends SingleChildRenderObjectWidget {
  const LiquidGlass({
    super.key,
    required this.radius,
    required this.tint,
    required this.blur,
    required this.hue,
    required this.light,
    required this.dark,
    required this.deep,
    this.bars,
    this.moves,
    this.fade,
    this.back,
    required super.child,
  });

  final Listenable? moves;
  final Animation<double>? fade;
  final ui.Image? back;
  final double radius, blur, hue, light;
  final Color tint;

  /// [deep]: glass that text is read on, over [back], the blurred page.
  final bool dark, deep;
  final BackdropKey? bars;

  @override
  RenderLiquid createRenderObject(BuildContext context) =>
      RenderLiquid(_program!.fragmentShader())..update(this, MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderLiquid renderObject) =>
      renderObject.update(this, MediaQuery.devicePixelRatioOf(context));
}

class RenderLiquid extends RenderProxyBox {
  RenderLiquid(this._shader);

  final FragmentShader _shader;
  late LiquidGlass _w;
  late double _dpr;
  Rect? _seen;

  Animation<double>? _fade;
  Listenable? _moves;

  void update(LiquidGlass w, double dpr) {
    _w = w;
    if (_fade != w.fade) {
      _fade?.removeListener(markNeedsPaint);
      _fade = w.fade?..addListener(markNeedsPaint);
    }
    if (_moves != w.moves) {
      _moves?.removeListener(markNeedsPaint);
      _moves = w.moves?..addListener(markNeedsPaint);
    }
    _dpr = dpr;
    markNeedsPaint();
  }

  Rect get _onScreen {
    final page = Recede.frozen;
    var in_ = page == null ? null : parent;
    while (in_ != null && in_ != page) {
      in_ = in_.parent;
    }
    return MatrixUtils.transformRect(getTransformTo(in_), Offset.zero & size);
  }

  /// The shader needs the glass's place on screen, which also changes when only a page around it moves (a menu
  /// growing, the page shrinking under a sheet). Looks after each frame; asks for one only when it moved.
  void _watch(Duration _) {
    if (!attached) return;
    if (hasSize) {
      final now = _onScreen;
      if (now != _seen) {
        _seen = now;
        markNeedsPaint();
      }
    }
    SchedulerBinding.instance.addPostFrameCallback(_watch);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    SchedulerBinding.instance.addPostFrameCallback(_watch);
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    if (_w.deep) return _paintSoft(context, offset);
    final glass = (layer as BackdropFilterLayer?) ?? BackdropFilterLayer();
    glass.filter = _lens();
    glass.backdropKey = _w.bars;
    layer = glass;
    context.pushLayer(glass, super.paint, offset);
  }

  /// A menu: the [softPage] in the glass's colours. No bend shows through that much blur.
  void _paintSoft(PaintingContext context, Offset offset) {
    final r = _seen = _onScreen, page = _w.back, box = offset & size, alpha = _fade?.value ?? 1;
    final t = _w.tint, h = _w.hue, q = _w.light - h;
    final tl = 0.299 * t.r + 0.587 * t.g + 0.114 * t.b;
    List<double> row(double c, int i) => [
      0.299 * q + (i == 0 ? h : 0), 0.587 * q + (i == 1 ? h : 0), 0.114 * q + (i == 2 ? h : 0), 0, //
      255 * (c - h * (c - tl) - _w.light * tl),
    ];
    if (page == null) {
      context.canvas.drawRect(box, Paint()..color = t.withValues(alpha: alpha));
    } else {
      context.canvas.drawImageRect(
        page,
        Rect.fromLTRB(r.left * _softScale, r.top * _softScale, r.right * _softScale, r.bottom * _softScale),
        box,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..colorFilter = ColorFilter.matrix([
            ...row(t.r, 0), ...row(t.g, 1), ...row(t.b, 2), //
            0, 0, 0, alpha, 0,
          ]),
      );
    }
    super.paint(context, offset);
  }

  ImageFilter _lens() {
    final r = _seen = _onScreen;
    final k = _dpr * r.width / size.width; // pixels per point, with any scaling
    final t = _w.tint;
    // The first two floats are the engine's.
    final values = [
      r.left * _dpr, r.top * _dpr, r.width * _dpr, r.height * _dpr, //
      _w.radius * k, 14 * k, k, _w.blur * k, _w.dark ? 1.0 : 0.0, //
      t.r, t.g, t.b, _w.hue, _w.light,
    ];
    for (final (i, v) in values.indexed) {
      _shader.setFloat(i + 2, v);
    }
    return ImageFilter.shader(_shader);
  }

  @override
  void dispose() {
    _fade?.removeListener(markNeedsPaint);
    _moves?.removeListener(markNeedsPaint);
    _shader.dispose();
    super.dispose();
  }
}

/// The main tabs, as an [IndexedStack] that dissolves in [Motion.tabFade]: the old tab is gone by half way, the new one
/// fades in from a quarter on. Both at full at once doubled the titles into a jumble. Glass is drawn solid while its
/// tab fades (glass under an opacity flashes). Every tab stays built, and its widgets keep one shape, so nothing reloads.
class FadeStack extends StatefulWidget {
  const FadeStack({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<FadeStack> createState() => _FadeStackState();
}

class _FadeStackState extends State<FadeStack> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, value: 1);
  int? _from;

  @override
  void didUpdateWidget(FadeStack old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    if (Motion.tabFade == Duration.zero) {
      _from = null;
      return;
    }
    _from = old.index;
    _a.duration = Motion.tabFade;
    _a.forward(from: 0).whenComplete(() {
      if (mounted) setState(() => _from = null);
    });
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  static const _out = Interval(0, 0.5, curve: Curves.easeOutCubic), _in = Interval(0.25, 1, curve: Curves.easeOutCubic);

  /// How seen tab [i] is now.
  double _seen(int i) {
    if (_from == null) return 1;
    if (i == _from) return 1 - _out.transform(_a.value);
    return i == widget.index ? _in.transform(_a.value) : 1;
  }

  @override
  Widget build(BuildContext context) {
    final scope = LiquidScope._of(context);
    Widget tab(int i) {
      final shown = i == widget.index, leaving = i == _from;
      final c = widget.children[i];
      // Hidden, it keeps its state but isn't read aloud and nothing in it moves.
      return Visibility(
        key: ValueKey(i),
        visible: shown || leaving,
        maintainState: true,
        maintainAnimation: true,
        maintainSize: true,
        child: TickerMode(
          enabled: shown || leaving,
          child: IgnorePointer(
          ignoring: !shown,
          child: AnimatedBuilder(
            animation: _a,
            builder: (_, c) => Opacity(opacity: _seen(i), child: c),
            child: scope == null
                ? c
                : AnimatedBuilder(
                    animation: _a,
                    child: c,
                    builder: (_, c) => LiquidScope(
                    on: scope.on && _seen(i) >= 1,
                    bars: scope.bars,
                    moves: scope.moves,
                    fade: scope.fade,
                    back: scope.back,
                    child: c!,
                  ),
                  ),
          ),
          ),
        ),
      );
    }

    final n = widget.children.length, from = _from;
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < n; i++)
          if (i != widget.index && i != from) tab(i),
        tab(widget.index),
        if (from != null && from < n) tab(from), // on top, fading out
      ],
    );
  }
}

/// Opening a novel: paper covers the page under it in the first quarter, while the novel page fades in a little later
/// and grows from [Motion.zoomFrom]; closing plays it back. Two dense pages seen through each other read as a ghost, so
/// they barely overlap. The page's glass is solid until fully seen (glass under an opacity flashes) and turns live
/// mid-motion, where the change can't be seen.
Widget zoomIn(BuildContext context, Animation<double> a, Widget child) {
  // Closing, the novel page fades first (0.9 to 0.5), then the paper lifts (0.5 to 0.25).
  final paper = CurvedAnimation(parent: a, curve: const Interval(0, 0.25), reverseCurve: const Interval(0.25, 0.5));
  final fade = CurvedAnimation(
    parent: a,
    curve: const Interval(0.1, 0.5, curve: Curves.easeOut),
    reverseCurve: const Interval(0.5, 0.9, curve: Curves.easeIn),
  );
  final grow = CurvedAnimation(parent: a, curve: Motion.curve, reverseCurve: Motion.exitCurve);
  final scope = LiquidScope._of(context);
  return Stack(
    fit: StackFit.expand,
    children: [
      FadeTransition(opacity: paper, child: ColoredBox(color: Paper.bg)),
      AnimatedBuilder(
        animation: a,
        builder: (_, c) => Opacity(
          opacity: fade.value,
          child: Transform.scale(scale: Motion.zoomFrom + (1 - Motion.zoomFrom) * grow.value, child: c),
        ),
        child: scope == null
            ? child
            : AnimatedBuilder(
                animation: fade,
                child: child,
                builder: (_, c) => LiquidScope(
                  on: scope.on && fade.value >= 1,
                  bars: scope.bars,
                  moves: Listenable.merge([scope.moves, a]),
                  fade: scope.fade,
                  back: scope.back,
                  child: c!,
                ),
              ),
      ),
    ],
  );
}

/// [child] with its glass drawn solid until [live]: glass under an opacity or a moving clip flashes.
Widget glassWhen(BuildContext context, Listenable by, bool Function() live, Widget child) {
  final scope = LiquidScope._of(context);
  if (scope == null) return child;
  return AnimatedBuilder(
    animation: by,
    child: child,
    builder: (_, c) => LiquidScope(
      on: scope.on && live(),
      bars: scope.bars,
      moves: scope.moves,
      fade: scope.fade,
      back: scope.back,
      child: c!,
    ),
  );
}

/// Apple Music's player: the page grows out of the mini player at [from]. The card widens to the screen's edges early
/// and rises with [a]; the page shows in it once it's out of the bar, laid out at full size and pinned to the card's
/// top. Going back (or pulled down) it shrinks into the bar the same way, and is gone before the slow end of the
/// glide, so no pale card hangs over the bar. Rounded like a sheet until it fills the
/// screen. The glass inside is drawn solid while the page fades, as under any opacity.
Widget growFrom(BuildContext context, Rect from, Animation<double> a, Widget child) {
  const wide = Interval(0, 0.35, curve: Curves.easeOut), fill = Interval(0.06, 0.25), show = Interval(0.1, 0.45);
  const square = Interval(0.8, 1);
  final scope = LiquidScope._of(context);
  return AnimatedBuilder(
    animation: a,
    child: scope == null
        ? child
        : AnimatedBuilder(
            animation: a,
            child: child,
            builder: (_, c) => LiquidScope(
              on: scope.on && a.value >= 1,
              bars: scope.bars,
              moves: Listenable.merge([scope.moves, a]),
              fade: scope.fade,
              back: scope.back,
              child: c!,
            ),
          ),
    builder: (context, c) {
      final t = a.value.clamp(0.0, 1.0), w = wide.transform(t);
      final size = MediaQuery.sizeOf(context);
      double to(double x, double y, double by) => x + (y - x) * by;
      final card = Rect.fromLTRB(
        to(from.left, 0, w),
        to(from.top, 0, t),
        to(from.right, size.width, w),
        to(from.bottom, size.height, w),
      );
      return Stack(
        children: [
          Positioned.fromRect(
            rect: card,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(from.shortestSide / 2 * (1 - square.transform(t))),
              child: ColoredBox(
                color: Paper.bg.withValues(alpha: fill.transform(t)),
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minWidth: size.width,
                  maxWidth: size.width,
                  minHeight: size.height,
                  maxHeight: size.height,
                  child: Opacity(opacity: show.transform(t), child: c),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Reduce Motion's page change (iOS cross-dissolves there): the page under it fades out to the paper, then this one
/// fades in; going back plays it in reverse. A paper cover, not opacity, so glass never flashes, and never two pages
/// seen at once. The page under must still be drawn.
Widget arriveIn(BuildContext context, Animation<double> a, Widget child) {
  const split = 0.35;
  double cover() {
    final v = a.value;
    if (v >= 1) return 0;
    if (v < split) return v / split; // linear: an ease-in put most of it in the last frame
    return 1 - Motion.curve.transform((v - split) / (1 - split));
  }

  final scope = LiquidScope._of(context);
  return Stack(
    children: [
      AnimatedBuilder(
        animation: a,
        // Not painted while the page under it shows (both ways); 0 or 1 only, so glass never fades.
        builder: (_, c) => Opacity(opacity: a.value < split ? 0 : 1, child: c),
        // Glass is told of the motion in the same frame, or its rim trails behind.
        child: scope == null
            ? child
            : LiquidScope(
                on: scope.on,
                bars: scope.bars,
                moves: Listenable.merge([scope.moves, a]),
                fade: scope.fade,
                back: scope.back,
                child: child,
              ),
      ),
      Positioned.fill(
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: a,
            builder: (_, _) {
              final k = cover();
              return k <= 0 ? const SizedBox.shrink() : ColoredBox(color: Paper.bg.withValues(alpha: k));
            },
          ),
        ),
      ),
    ],
  );
}
