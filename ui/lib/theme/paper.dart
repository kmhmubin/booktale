import 'dart:math' show cos, exp, min, sin, sqrt;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show TargetPlatform, ValueListenable, defaultTargetPlatform;
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import 'cover_zoom.dart';
import 'liquid.dart' show LiquidPage, arriveIn, zoomIn;
import 'look.dart' show barStyle;

/// Backdrop blur (frosted glass) only on iOS. On Android, blurred bars over scrolling content dropped a quarter of
/// the frames on the entry-level test phone (Unisoc T612, Mali-G57 MP1) and none without; glass there draws as
/// near-opaque paper instead ([solid]).
final bool frosted = defaultTargetPlatform == TargetPlatform.iOS;

/// [c] as glass without blur: opaque enough that text scrolling behind it doesn't show through.
Color solid(Color c) => frosted || c.a >= 0.95 ? c : c.withValues(alpha: 0.95);

/// One mode of the Figma "Booktale Color" collection.
@immutable
class Tokens {
  const Tokens({
    required this.dark,
    required this.bg,
    required this.raised,
    required this.glass,
    required this.selected,
    required this.accent,
    required this.inverse,
    required this.fg,
    required this.fg2,
    required this.textAccent,
    required this.onInverse,
    required this.danger,
    required this.sep,
    required this.glassBorder,
  });

  final bool dark;
  final Color bg, raised, glass, selected, accent, inverse, fg, fg2, textAccent, onInverse, danger, sep, glassBorder;

  /// Pure black when dark (Figma 7.45): a black page, raised surfaces a step above it.
  Tokens get black => _black[this] ??= Tokens(
    dark: dark,
    bg: const Color(0xFF000000),
    raised: Color.lerp(const Color(0xFF000000), raised, 0.6)!,
    glass: glass,
    selected: selected,
    accent: accent,
    inverse: inverse,
    fg: fg,
    fg2: fg2,
    textAccent: textAccent,
    onInverse: const Color(0xFF000000),
    danger: danger,
    sep: sep,
    glassBorder: glassBorder,
  );
  static final _black = Expando<Tokens>();

  // Light and dark of each theme (Figma 7.45: "Midnight when dark", "Mist Dark when dark"…).
  static const paper = Tokens(
    dark: false,
    bg: Color(0xFFF6F1E7),
    raised: Color(0xFFFFFDF8),
    glass: Color(0xB8FFFDF8),
    selected: Color(0x121E1A15),
    accent: Color(0xFF9C4128),
    inverse: Color(0xFF1E1A15),
    fg: Color(0xFF1E1A15),
    fg2: Color(0xFF655B4C),
    textAccent: Color(0xFF9C4128),
    onInverse: Color(0xFFF6F1E7),
    danger: Color(0xFFC4302B),
    sep: Color(0xFFE3D9C8),
    glassBorder: Color(0xF2FFFFFF),
  );
  static const midnight = Tokens(
    dark: true,
    bg: Color(0xFF0C0C10),
    raised: Color(0xFF17171D),
    glass: Color(0x942C2A32),
    selected: Color(0x14FFFFFF),
    accent: Color(0xFFF5B54A),
    inverse: Color(0xFFF3F0EA),
    fg: Color(0xFFF3F0EA),
    fg2: Color(0xFF9A968F),
    textAccent: Color(0xFFF5B54A),
    onInverse: Color(0xFF0C0C10),
    danger: Color(0xFFFF6B6B),
    sep: Color(0x14FFFFFF),
    glassBorder: Color(0x1FFFFFFF),
  );
  static const mist = Tokens(
    dark: false,
    bg: Color(0xFFF2F1F4),
    raised: Color(0xFFFFFFFF),
    glass: Color(0xBDFFFFFF),
    selected: Color(0x121B1A20),
    accent: Color(0xFF6F63C9),
    inverse: Color(0xFF1B1A20),
    fg: Color(0xFF1B1A20),
    fg2: Color(0xFF64626E),
    textAccent: Color(0xFF5F53BA),
    onInverse: Color(0xFFF2F1F4),
    danger: Color(0xFFC4302B),
    sep: Color(0xFFE2E1E8),
    glassBorder: Color(0xF2FFFFFF),
  );
  static const mistDark = Tokens(
    dark: true,
    bg: Color(0xFF0F0E13),
    raised: Color(0xFF1B1A21),
    glass: Color(0x942D2B36),
    selected: Color(0x14FFFFFF),
    accent: Color(0xFFABA2F2),
    inverse: Color(0xFFF0EFF4),
    fg: Color(0xFFF0EFF4),
    fg2: Color(0xFF9C9AA6),
    textAccent: Color(0xFFABA2F2),
    onInverse: Color(0xFF0F0E13),
    danger: Color(0xFFFF6B6B),
    sep: Color(0x14FFFFFF),
    glassBorder: Color(0x1FFFFFFF),
  );
  static const sage = Tokens(
    dark: false,
    bg: Color(0xFFF1F2EB),
    raised: Color(0xFFFDFDF9),
    glass: Color(0xBDFDFDF9),
    selected: Color(0x121C1F1A),
    accent: Color(0xFF4F7356),
    inverse: Color(0xFF1C1F1A),
    fg: Color(0xFF1C1F1A),
    fg2: Color(0xFF5C6357),
    textAccent: Color(0xFF44664B),
    onInverse: Color(0xFFF1F2EB),
    danger: Color(0xFFC4302B),
    sep: Color(0xFFDDE0D4),
    glassBorder: Color(0xF2FFFFFF),
  );
  static const sageDark = Tokens(
    dark: true,
    bg: Color(0xFF0D0F0C),
    raised: Color(0xFF181B16),
    glass: Color(0x942A2E28),
    selected: Color(0x14FFFFFF),
    accent: Color(0xFF9DC2A2),
    inverse: Color(0xFFEEF0E9),
    fg: Color(0xFFEEF0E9),
    fg2: Color(0xFF979C92),
    textAccent: Color(0xFF9DC2A2),
    onInverse: Color(0xFF0D0F0C),
    danger: Color(0xFFFF6B6B),
    sep: Color(0x14FFFFFF),
    glassBorder: Color(0x1FFFFFFF),
  );
  static const harbor = Tokens(
    dark: false,
    bg: Color(0xFFF3EEE8),
    raised: Color(0xFFFFFCF8),
    glass: Color(0xBDFFFCF8),
    selected: Color(0x121A1C22),
    accent: Color(0xFF46688C),
    inverse: Color(0xFF1A1C22),
    fg: Color(0xFF1A1C22),
    fg2: Color(0xFF5D5E66),
    textAccent: Color(0xFF3E5F82),
    onInverse: Color(0xFFF3EEE8),
    danger: Color(0xFFC4302B),
    sep: Color(0xFFE2DBD1),
    glassBorder: Color(0xF2FFFFFF),
  );
  static const harborDark = Tokens(
    dark: true,
    bg: Color(0xFF0C0E12),
    raised: Color(0xFF171A20),
    glass: Color(0x942A2E36),
    selected: Color(0x14FFFFFF),
    accent: Color(0xFF9DB9DA),
    inverse: Color(0xFFEEF0F4),
    fg: Color(0xFFEEF0F4),
    fg2: Color(0xFF979BA4),
    textAccent: Color(0xFF9DB9DA),
    onInverse: Color(0xFF0C0E12),
    danger: Color(0xFFFF6B6B),
    sep: Color(0x14FFFFFF),
    glassBorder: Color(0x1FFFFFFF),
  );

  /// Theme id -> (light, dark).
  // Streak rewards (Figma 7.14): Night Ink at 7 days, Golden Pages at 30.
  static const nightInk = Tokens(
    dark: true,
    bg: Color(0xFF1C2140),
    raised: Color(0xFF262C4F),
    glass: Color(0x94323A63),
    selected: Color(0x14FFFFFF),
    accent: Color(0xFFE9B864),
    inverse: Color(0xFFF1E9D8),
    fg: Color(0xFFF1E9D8),
    fg2: Color(0xFFA6A8C0),
    textAccent: Color(0xFFE9B864),
    onInverse: Color(0xFF1C2140),
    danger: Color(0xFFFF7A7A),
    sep: Color(0x1AFFFFFF),
    glassBorder: Color(0x1FFFFFFF),
  );
  static const goldenPages = Tokens(
    dark: false,
    bg: Color(0xFFF6EAD0),
    raised: Color(0xFFFFF8E8),
    glass: Color(0xB8FFF8E8),
    selected: Color(0x122A2112),
    accent: Color(0xFFA66F0E),
    inverse: Color(0xFF2A2112),
    fg: Color(0xFF2A2112),
    fg2: Color(0xFF6E5B36),
    textAccent: Color(0xFF855809),
    onInverse: Color(0xFFF6EAD0),
    danger: Color(0xFFC4302B),
    sep: Color(0xFFE6D3A8),
    glassBorder: Color(0xF2FFFFFF),
  );
  static const goldenDark = Tokens(
    dark: true,
    bg: Color(0xFF15120C),
    raised: Color(0xFF221D14),
    glass: Color(0x94332B1E),
    selected: Color(0x14FFFFFF),
    accent: Color(0xFFE9B864),
    inverse: Color(0xFFF3EBDA),
    fg: Color(0xFFF3EBDA),
    fg2: Color(0xFFA39880),
    textAccent: Color(0xFFE9B864),
    onInverse: Color(0xFF15120C),
    danger: Color(0xFFFF6B6B),
    sep: Color(0x14FFFFFF),
    glassBorder: Color(0x1FFFFFFF),
  );

  static const themes = {
    'paper': (paper, midnight),
    'mist': (mist, mistDark),
    'sage': (sage, sageDark),
    'harbor': (harbor, harborDark),
    'nightink': (nightInk, nightInk), // dark only
    'golden': (goldenPages, goldenDark),
  };

  /// Themes earned with a streak: theme → best streak needed (Figma 7.14).
  static const rewards = {'nightink': 7, 'golden': 30};
}

/// The app's current colours (Figma "Booktale Color", `--kg-*`). Read at build time; [AppLook] swaps them and
/// rebuilds every widget when the theme or light/dark changes.
// ponytail: one global token set instead of threading a theme through every widget; fine while there is one
// window. The reader keeps its own themes (ReaderLook).
abstract final class Paper {
  static Tokens t = Tokens.paper;

  /// E-ink screen (Figma 7.47), set by appLook: no motion anywhere, since every in-between frame flashes.
  static var eink = false;

  static Color get bg => t.bg;
  static Color get raised => t.raised.withValues(alpha: 0.9); // bg-raised over content
  static Color get panel => t.raised; // bg-raised, opaque (alerts)
  static Color get glass => t.glass;
  static Color get glassBorder => t.glassBorder;
  static Color get fg => t.fg;
  static Color get fg2 => t.fg2;

  /// What is read already: clearly fainter than [fg2], as in Komikku. E-ink can't show light greys well.
  static Color get done => doneOf(t.fg, t.fg2);
  static Color doneOf(Color fg, Color fg2) => eink ? fg2 : fg.withValues(alpha: 0.45);

  static Color get accent => t.textAccent; // text-accent; fill-accent differs by a shade in Mist, Sage, Harbor
  static Color get accentTint => t.accent.withValues(alpha: t.dark ? 0.16 : 0.12); // fill-accent-tint
  static Color get danger => t.danger;
  static Color get inverse => t.inverse;
  static Color get onInverse => t.onInverse;
  static Color get selected => t.selected;
  static Color get sep => t.sep;
  static Color get dim => t.dark ? const Color(0x80000000) : const Color(0x591F1A14); // behind cover menu

  // Without frosted glass ([frosted]) shadows stay tight: wide soft ones cost the test phone's GPU 6-8 ms a frame
  // during page slides (raster 16-19 ms with them, 4-11 ms without).
  static List<BoxShadow> get glassShadow => [
    BoxShadow(
      color: t.dark ? const Color(0x52000000) : const Color(0x244F3D1F),
      offset: frosted ? const Offset(0, 8) : const Offset(0, 4),
      blurRadius: frosted ? 26 : 10,
    ),
  ];
  static final coverShadow = [
    BoxShadow(color: const Color(0x333D2914), offset: Offset(0, frosted ? 8 : 4), blurRadius: frosted ? 18 : 7),
    if (frosted) const BoxShadow(color: Color(0x263D2914), offset: Offset(0, 1), blurRadius: 2),
  ];

  static ThemeData theme() => ThemeData(
    fontFamily: Txt.ui,
    brightness: t.dark ? Brightness.dark : Brightness.light,
    colorScheme: ColorScheme.fromSeed(
      seedColor: accent,
      brightness: t.dark ? Brightness.dark : Brightness.light,
      primary: accent,
      surface: bg,
      onSurface: fg,
      onSurfaceVariant: fg2,
      outlineVariant: sep,
      error: danger,
    ),
    scaffoldBackgroundColor: bg,
    dividerColor: sep,
    textSelectionTheme: TextSelectionThemeData(cursorColor: accent),
    // E-ink: no ink ripple or tap highlight (each is a run of flashing frames), and scrollbars stay put instead of
    // fading in and out.
    splashFactory: eink ? NoSplash.splashFactory : null,
    highlightColor: eink ? const Color(0x00000000) : null,
    scrollbarTheme: eink ? const ScrollbarThemeData(thumbVisibility: WidgetStatePropertyAll(true)) : null,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: _Calm(), TargetPlatform.iOS: _Calm()},
    ),
  );
}

/// A transition's length: none on an E-ink screen.
Duration motion(int ms) => Paper.eink ? Duration.zero : Duration(milliseconds: ms);

/// The app's whole motion style (docs/superpowers/specs/2026-12-24-motion-system-design.md): three transitions —
/// [fadeIn], [fadeScale] and the directional slide (pages from the right, sheets from below) — one curve, two
/// lengths, and a longer pair for what crosses the whole screen. Anything new picks from these; nothing bounces, nothing flies.
abstract final class Motion {
  /// Press down on a control (only Pressable).
  static Duration get tap => motion(120);

  /// In-place changes, menus, toasts, small fades.
  static Duration get quick => motion(180);

  /// The glass piece under the chosen tab or segment, gliding to the next (the iOS 26 tab bar's lens).
  static Duration get drop => motion(400);

  /// Full-screen views that fade, scroll jumps.
  static Duration get page => motion(300);

  /// What crosses the screen: pages from the right (iOS's own push, Cupertino), sheets and Now Playing from below.
  /// Closing is quicker.
  static Duration get slide => motion(500);
  static Duration get slideBack => motion(380);

  /// A book opening out of its cover ([CoverZoom]): the cover lifts to a held one's size and grows on from there, in
  /// one swell: a gentle start, a single peak of speed, a long soft landing.
  static Duration get lift => motion(900);
  static Duration get liftBack => motion(750);

  /// A menu growing out of its button, on a [pop] spring.
  static Duration get menu => motion(360);

  /// Main tabs dissolve, quick as an in-page change (the user's 200 ms); the lens glides meanwhile. The tablet's
  /// detail side changes at once, as in an iPad split view.
  static Duration get tabFade => motion(200);

  /// Opening a novel (a full page of many parts): it grows from this and fades in, over [slide] (the user's 300-500).
  static const zoomFrom = 0.94;

  /// A pressed control shrinks to this; a menu grows from this; the page under a sheet shrinks to [recedeScale].
  static const pressScale = 0.97;
  static const menuFrom = 0.9;
  static const recedeScale = 0.94;
  static const recedeRadius = 28.0;

  /// SwiftUI's `.smooth`: a spring with no bounce. Everything in place.
  static const curve = Spring();
  static const exitCurve = Curves.easeInCubic;

  /// SwiftUI's `.snappy`-to-`.bouncy` range: a touch of bounce, for glass that moves (menus, the tab lens).
  static const pop = Spring(bounce: 0.22);

  /// Sheets: off at once, a long soft landing (the iOS sheet's). [glideBack] is the same going down.
  static const glide = Cubic(0.32, 0.72, 0, 1);
  static final glideBack = glide.flipped;
}

/// An Apple spring (SwiftUI's bounce, from rest) as a curve over the animation's whole length, settled at its end.
/// bounce 0 is critically damped; 0.22 overshoots about 2%.
class Spring extends Curve {
  const Spring({this.bounce = 0});

  final double bounce;

  @override
  double transformInternal(double t) {
    final z = 1 - bounce; // damping ratio
    if (z >= 1) {
      const w = 9.23; // (1 + w)e^-w = 0.1% left at the end
      return 1 - (1 + w * t) * exp(-w * t);
    }
    final zw = 7.6, wd = zw / z * sqrt(1 - z * z); // envelope down to 0.05% at the end
    return 1 - exp(-zw * t) * (cos(wd * t) + zw / wd * sin(wd * t));
  }
}

/// Pages, sheets and menus come and go in even steps. A new page takes a slow phone 60 to 200 ms to build and draw, and
/// the animation's clock ran on meanwhile, so the page was first seen most of the way in. Now a late frame makes the
/// motion wait instead of jump.
class SettleObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! TransitionRoute || previousRoute == null) return;
    final c = route.controller; // ignore: invalid_use_of_protected_member
    if (c != null && c.isAnimating && c.value == 0) c.animateWith(EvenSteps(0, 1, c.duration!));
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! TransitionRoute) return;
    final c = route.controller; // ignore: invalid_use_of_protected_member
    // Only from rest: one let go by a finger carries on at its speed.
    if (c != null && c.isAnimating && c.value == 1) c.animateBackWith(EvenSteps(1, 0, c.reverseDuration ?? c.duration!));
  }
}

/// From one value to another in [length], a late frame making it wait instead of jump. For `animateWith`.
class EvenSteps extends Simulation {
  EvenSteps(this.from, this.to, Duration length, {this.curve = Curves.linear}) : _length = length.inMicroseconds / 1e6;

  final double from, to, _length;
  final Curve curve;
  double _last = 0, _run = 0;

  /// Seconds run, a late frame counting as one and a half.
  double _at(double time) {
    if (time > _last) {
      _run += min(time - _last, 0.025);
      _last = time;
    }
    return _run;
  }

  @override
  double x(double time) => from + (to - from) * curve.transform((_at(time) / _length).clamp(0.0, 1.0));

  @override
  double dx(double time) => (to - from) / _length;

  @override
  bool isDone(double time) => _at(time) >= _length;
}

/// Transition 1, fade: for what appears over the screen with no place it came from (Search, viewers, Day
/// Complete).
Widget fadeIn(Animation<double> a, Widget child) => FadeTransition(
  opacity: CurvedAnimation(parent: a, curve: Motion.curve, reverseCurve: Motion.exitCurve),
  child: child,
);

/// Transition 2, fade + scale: for what comes from a spot or takes focus (menus grow from their button, the note
/// editor, the chapter overview). [from] above 1 zooms out into place.
Widget fadeScale(
  Animation<double> a,
  Widget child, {
  Alignment alignment = Alignment.center,
  double from = Motion.menuFrom,
}) {
  final c = CurvedAnimation(parent: a, curve: Motion.curve, reverseCurve: Motion.exitCurve);
  return FadeTransition(
    opacity: c,
    child: ScaleTransition(
      alignment: alignment,
      scale: Tween(begin: from, end: 1.0).animate(CurvedAnimation(parent: a, curve: Motion.pop, reverseCurve: Motion.exitCurve)),
      child: child,
    ),
  );
}

/// Scaling large elements (Medium §2): while a bottom sheet or Now Playing is up, the page under it shrinks to 94%,
/// rounds its corners and shows a dark edge, so the overlay reads as a layer above it. It follows the overlay's own
/// animation, so dragging a sheet down grows the page back with the finger. Started by `NavFadeObserver`, drawn
/// by [_Calm]; Reduce Motion and E-ink leave the page still.
abstract final class Recede {
  static final _now = ValueNotifier<({Route<dynamic> page, Route<dynamic> overlay, Animation<double> by})?>(null);

  /// How far the page is back, 0 when none is: ticks with it, for what has to be drawn in step ([LiquidScope.moves]).
  static final moves = ProxyAnimation(kAlwaysDismissedAnimation);

  /// Route name for a full-screen view that recedes the page under it like a sheet does (Now Playing).
  static const name = 'recede';

  /// Route name for a sheet that previews its changes on the page (reader Appearance, Search): the page holds still.
  static const live = 'live';

  /// The page a book is opening over or closing onto ([ZoomRoute]), drawn from a picture meanwhile.
  static final _still = ValueNotifier<Route<dynamic>?>(null);

  /// The page while it is drawn from a picture: its glass is placed in that, not on the screen.
  static RenderObject? frozen;

  /// [overlay] was pushed over [page].
  static void follow(Route<dynamic> overlay, Route<dynamic>? page) {
    final a = overlay is ModalRoute ? overlay.controller : null; // ignore: invalid_use_of_protected_member
    final wants = overlay is ModalBottomSheetRoute ? overlay.settings.name != live : overlay.settings.name == name;
    // ponytail: one receded page at a time; a sheet over a sheet leaves the first page as it is.
    if (!wants || a == null || page is! PageRoute || _now.value != null) return;
    final by = _WithSheet(a);
    _now.value = (page: page, overlay: overlay, by: by);
    moves.parent = by;
    void done(AnimationStatus s) {
      if (!s.isDismissed) return;
      a.removeStatusListener(done);
      drop(overlay);
    }

    a.addStatusListener(done);
  }

  /// Changes when a page starts or stops receding.
  static ValueListenable<Object?> get changes => _now;

  /// Whether [page] is shrunk back under a sheet now.
  static bool under(Route<dynamic>? page) => page != null && _now.value?.page == page;

  /// [style] with light icons: a receded page has a black edge behind the system bars.
  static SystemUiOverlayStyle bars(SystemUiOverlayStyle style) =>
      style.copyWith(statusBarIconBrightness: Brightness.light, systemNavigationBarIconBrightness: Brightness.light);

  /// [overlay] is gone (closed, or removed without closing).
  static void drop(Route<dynamic> overlay) {
    if (_now.value?.overlay != overlay) return;
    _now.value = null;
    moves.parent = kAlwaysDismissedAnimation;
  }
}

/// The page's part of a sheet's motion: the sheet's own curves, but straight along with a finger dragging it, and from
/// there to rest.
class _WithSheet extends Animation<double> with AnimationWithParentMixin<double> {
  _WithSheet(this.parent);

  @override
  final AnimationController parent;
  late final _curved = CurvedAnimation(parent: parent, curve: Motion.glide, reverseCurve: Motion.glideBack);
  var _dragged = false;

  @override
  double get value {
    final v = parent.value;
    if (v <= 0 || v >= 1) {
      _dragged = false;
    } else if (!parent.isAnimating) {
      _dragged = true;
    }
    return _dragged ? v : _curved.value;
  }
}

/// The page side of [Recede]. Same widgets whether receding or not, so the page never loses its state.
class _Receding extends StatefulWidget {
  const _Receding({required this.route, required this.child});

  final Route<dynamic> route;
  final Widget child;

  @override
  State<_Receding> createState() => _RecedingState();
}

class _RecedingState extends State<_Receding> {
  // On its way the page is a picture of itself: drawn anew at every size, glass and all, it cost every other frame.
  final _still = SnapshotController();
  final _page = GlobalKey();

  void _freeze(bool on) {
    if (on == _still.allowSnapshotting) return;
    Recede.frozen = on ? _page.currentContext?.findRenderObject() : null;
    _still.allowSnapshotting = on;
  }

  @override
  void dispose() {
    _freeze(false);
    _still.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Recede._now, Recede._still]),
    child: SnapshotWidget(
      key: _page,
      controller: _still,
      mode: SnapshotMode.permissive,
      autoresize: true,
      child: widget.child,
    ),
    builder: (context, child) {
      final now = Recede._now.value;
      final a = now != null && now.page == widget.route && !MediaQuery.disableAnimationsOf(context) ? now.by : null;
      return AnimatedBuilder(
        animation: a ?? kAlwaysDismissedAnimation,
        child: child,
        builder: (context, child) {
          final t = a?.value ?? 0;
          _freeze(t > 0 && t < 1 || Recede._still.value == widget.route);
          // A page that sets its own bar style (the reader) switches it itself, see [Recede.bars].
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: t > 0.5 ? Recede.bars(barStyle) : barStyle,
            child: ColoredBox(
              color: t > 0 ? const Color(0xFF000000) : const Color(0x00000000),
              child: Transform.scale(
                scale: 1 - (1 - Motion.recedeScale) * t,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Motion.recedeRadius * t),
                  clipBehavior: t > 0 ? Clip.antiAlias : Clip.none,
                  child: child,
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

/// Flutter's own dialogs, sheets and snack bars: no animation on E-ink, otherwise their default.
AnimationStyle? get einkStyle => Paper.eink ? AnimationStyle.noAnimation : null;

/// Every bottom sheet's motion. Flutter's own closes slowly at first and then drops.
AnimationStyle get sheetStyle => Paper.eink
    ? AnimationStyle.noAnimation
    : AnimationStyle(
        duration: Motion.slide,
        reverseDuration: Motion.slideBack,
        curve: Motion.glide,
        reverseCurve: Motion.glideBack,
      );

/// The app's scrolling on E-ink: no overscroll stretch, and lists stop where the finger lifts. Null otherwise.
ScrollBehavior? get einkScroll =>
    Paper.eink ? const MaterialScrollBehavior().copyWith(overscroll: false, physics: const NoFlingPhysics()) : null;

/// E-ink: no glide after a swipe, since every frame of it flashes.
class NoFlingPhysics extends ClampingScrollPhysics {
  const NoFlingPhysics({super.parent});

  @override
  NoFlingPhysics applyTo(ScrollPhysics? ancestor) => NoFlingPhysics(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) =>
      super.createBallisticSimulation(position, 0);
}

/// Route settings for a page that opens with fade + scale instead of the slide (the novel page).
const zoomed = RouteSettings(name: 'zoom');

/// A page that grows and fades in over the one under it (the novel page). The page under holds still: the push's 1/3
/// slide left would show a dark gap beside the page fading in.
class ZoomRoute<T> extends MaterialPageRoute<T> {
  /// Opens out of [book]'s cover where it was tapped, when that is on screen ([CoverZoom]); else it grows in place.
  ZoomRoute({String? book, required super.builder})
    : lift = book == null || Paper.eink ? null : CoverLift.of(book),
      super(settings: zoomed);

  final CoverLift? lift;

  /// The colour of the page inside, when it isn't [Paper.bg] (the reader's paper).
  Color? paper;

  /// Tells the route [context]'s page is on its [paper]. True while it is still opening or closing out of a cover.
  static bool lifting(BuildContext context, Color paper) {
    final route = ModalRoute.of(context);
    if (route is! ZoomRoute || !route._lifts) return false;
    route.paper = paper;
    return route.animation!.isAnimating;
  }

  @override
  TickerFuture didPush() {
    final done = super.didPush();
    if (_lifts) {
      controller!.addStatusListener(_hold);
      _hold(controller!.status);
    }
    return done;
  }

  /// The page under is a picture while this one moves: drawn live, glass and all, it cost every third frame.
  void _hold(AnimationStatus s) => Recede._still.value = s.isAnimating ? lift!.under : null;

  @override
  void dispose() {
    if (lift != null && Recede._still.value == lift!.under) Recede._still.value = null; // taken away midway
    super.dispose();
  }

  bool get _lifts => lift != null && !MediaQuery.disableAnimationsOf(navigator!.context);

  @override
  Duration get transitionDuration => _lifts ? Motion.lift : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration => _lifts ? Motion.liftBack : super.reverseTransitionDuration;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;
}

/// A route's own transition under the motion settings: Reduce Motion (phone or app) cross-fades instead of
/// [full]; on E-ink the route has no length (see [motion]), so nothing moves at all.
Widget calm(BuildContext context, Animation<double> a, Widget child, Widget Function() full) =>
    MediaQuery.disableAnimationsOf(context) ? FadeTransition(opacity: a, child: child) : full();

/// Transition 3, slide: pages come in from the right, on Android as on iOS (one design, not Material's zoom), with
/// the edge swipe back. Reduce Motion (phone or app setting) cross-fades instead. E-ink: no transition at all.
class _Calm extends PageTransitionsBuilder {
  const _Calm();

  @override
  Duration get transitionDuration => Motion.slide;

  @override
  Duration get reverseTransitionDuration => Motion.slideBack;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => route.settings.name == zoomed.name && !MediaQuery.disableAnimationsOf(context)
      // Opening a novel: fade + scale (zoomIn). Cupertino still runs for the page leaving under the next one, and for
      // the edge swipe back, which now shrinks and fades it with the finger.
      ? _Receding(
          route: route,
          child: const CupertinoPageTransitionsBuilder().buildTransitions(
            route,
            context,
            kAlwaysCompleteAnimation,
            secondaryAnimation,
            LiquidPage(
              coming: animation,
              leaving: secondaryAnimation,
              child: switch (route) {
                ZoomRoute(:final lift?) => CoverZoom(route: route, lift: lift, child: child),
                _ => Builder(builder: (c) => zoomIn(c, animation, child)),
              },
            ),
          ),
        )
      : MediaQuery.disableAnimationsOf(context)
      // Reduce Motion: fade-through, done in the first 60% (about 300 ms); a cross-fade showed both pages at once.
      ? arriveIn(context, CurvedAnimation(parent: animation, curve: const Interval(0, 0.6), reverseCurve: const Interval(0.4, 1)), LiquidPage(child: child))
      : _Receding(
          route: route,
          child: const CupertinoPageTransitionsBuilder().buildTransitions(
            route,
            context,
            animation,
            secondaryAnimation,
            _PixelSnap(
              child: LiquidPage(coming: animation, leaving: secondaryAnimation, child: child),
            ),
          ),
        );
}

/// Paints a sliding page on whole device pixels. At fractional offsets every frame put the text on new subpixel
/// positions, and Impeller rebuilt its glyph atlas mid-slide (10–23 ms of raster per frame on the test phone).
class _PixelSnap extends SingleChildRenderObjectWidget {
  const _PixelSnap({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPixelSnap(MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(BuildContext context, _RenderPixelSnap renderObject) =>
      renderObject.ratio = MediaQuery.devicePixelRatioOf(context);
}

class _RenderPixelSnap extends RenderProxyBox {
  _RenderPixelSnap(this.ratio);

  double ratio;

  @override
  void paint(PaintingContext context, Offset offset) => super.paint(
    context,
    Offset((offset.dx * ratio).roundToDouble() / ratio, (offset.dy * ratio).roundToDouble() / ratio),
  );
}

/// Text styles from the Figma type styles (Display/*, UI/*, Novel/*).
abstract final class Txt {
  static const ui = 'Inter';
  static const book = 'Newsreader';

  static TextStyle _s(double size, double line, FontWeight w, {double ls = 0, String family = ui, Color? c}) =>
      TextStyle(
        fontFamily: family,
        fontSize: size,
        height: line / size,
        fontWeight: w,
        // Bundled fonts are variable: the weight axis must be set, fontWeight alone won't select it.
        fontVariations: [FontVariation.weight(w.value.toDouble())],
        letterSpacing: ls,
        color: c ?? Paper.fg,
      );

  static TextStyle get largeTitle => _s(32, 38, FontWeight.w700, ls: -0.4);
  static TextStyle get section => _s(20, 25, FontWeight.w600, ls: -0.2);
  static TextStyle get headline => _s(17, 22, FontWeight.w600);
  static TextStyle get body => _s(16, 22, FontWeight.w400);
  static TextStyle get button => _s(15, 20, FontWeight.w600);
  static TextStyle get subhead => _s(14, 19, FontWeight.w400);
  static TextStyle get footnote => _s(13, 18, FontWeight.w400, c: Paper.fg2);
  static TextStyle get caption => _s(12, 16, FontWeight.w500, c: Paper.fg2);
  static TextStyle get label => _s(11, 13, FontWeight.w600, ls: 0.1);
  static TextStyle get novelTitleS => _s(14, 18, FontWeight.w600, family: book);
  static TextStyle get novelTitleM => _s(17, 22, FontWeight.w600, family: book);
  static TextStyle get novelTitleL => _s(26, 30, FontWeight.w600, family: book, ls: -0.2);
  static TextStyle get reading => _s(19, 31, FontWeight.w400, family: book); // reader body (Figma 3.1)
}

/// Chrome colours for glass, menus and sheets. Light is Paper; dark is the Figma night sheet
/// (3.26), used over the Quiet, Night and Black reader themes. Screens outside the reader use [app].
@immutable
class Palette {
  const Palette({
    required this.glass,
    required this.glassBorder,
    required this.raised,
    required this.sheet,
    required this.fg,
    required this.fg2,
    required this.sep,
    required this.fill,
    required this.accent,
    required this.onAccent,
    required this.dim,
    required this.segment,
    required this.segmentOn,
  });

  final Color glass, glassBorder, raised, sheet, fg, fg2, sep, fill, accent, onAccent, dim;

  /// Segmented control track and selected segment (Figma "Segmented").
  final Color segment, segmentOn;

  static const light = Palette(
    glass: Color(0xB8FFFDF8),
    glassBorder: Color(0xF2FFFFFF),
    raised: Color(0xE6FFFDF8),
    sheet: Color(0xF7FFFDF8),
    fg: Color(0xFF1E1A15),
    fg2: Color(0xFF655B4C),
    sep: Color(0xFFE3D9C8),
    fill: Color(0x121E1A15),
    accent: Color(0xFF9C4128),
    onAccent: Color(0xFFF6F1E7),
    dim: Color(0x591F1A14),
    segment: Color(0xFFF6F1E7),
    segmentOn: Color(0xFFFFFFFF),
  );

  /// The app's chrome outside the reader, from the current theme.
  static Palette get app => Paper.t == Tokens.paper
      ? light
      : Palette(
          glass: Paper.glass,
          glassBorder: Paper.glassBorder,
          raised: Paper.raised,
          sheet: Paper.panel.withValues(alpha: 0.97),
          fg: Paper.fg,
          fg2: Paper.fg2,
          sep: Paper.sep,
          fill: Paper.selected,
          accent: Paper.accent,
          onAccent: Paper.onInverse,
          dim: Paper.dim,
          segment: Paper.t.dark ? Paper.panel : Paper.bg,
          segmentOn: Paper.t.dark ? Paper.t.glass.withValues(alpha: 1) : const Color(0xFFFFFFFF),
        );

  static const dark = Palette(
    glass: Color(0xD94B4A4F),
    glassBorder: Color(0x1FFFFFFF),
    raised: Color(0xF22A282D),
    sheet: Color(0xF72A282D),
    fg: Color(0xFFE9E6DF),
    fg2: Color(0xFFA39F97),
    sep: Color(0xFF4B4A4F),
    fill: Color(0xFF38373D),
    accent: Color(0xFFF5B54A),
    onAccent: Color(0xFF1C1B1F),
    dim: Color(0x80000000),
    segment: Color(0xFF1C1B1F),
    segmentOn: Color(0xFF4B4A4F),
  );

  Palette copyWith({required Color fg, required Color fg2, required Color accent}) => Palette(
    glass: glass,
    glassBorder: glassBorder,
    raised: raised,
    sheet: sheet,
    fg: fg,
    fg2: fg2,
    sep: sep,
    fill: fill,
    accent: accent,
    onAccent: onAccent,
    dim: dim,
    segment: segment,
    segmentOn: segmentOn,
  );

  static Palette of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<PaletteScope>()?.palette ?? app;
}

class PaletteScope extends InheritedWidget {
  const PaletteScope({super.key, required this.palette, required super.child});

  final Palette palette;

  @override
  bool updateShouldNotify(PaletteScope old) => old.palette != palette;
}
