import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart' show heldCover, heldRadius, heldRect, heldShadow, navFadeColor;
import 'liquid.dart';
import 'paper.dart';

/// A book cover that a page can open out of ([ZoomRoute]).
class ZoomCover extends StatefulWidget {
  const ZoomCover({super.key, required this.title, required this.radius, this.picture, required this.child});

  final String title;
  final double radius;

  /// The cover with square corners and no shadow, to fly; [child] when null.
  final Widget? picture;
  final Widget child;

  @override
  State<ZoomCover> createState() => ZoomCoverState();

  static final _all = <ZoomCoverState>{};
  static Offset? _finger;
  static var _listening = false;

  static void _watch(PointerEvent e) {
    if (e is PointerDownEvent) _finger = e.position;
  }

  /// The cover of [title] on screen now that was tapped, or is nearest to the tap (a row's cover, its title tapped).
  static ZoomCoverState? tapped(String title) => _near(title, _finger, (s) {
    final r = ModalRoute.of(s.context);
    return r == null || r.isCurrent;
  });

  static ZoomCoverState? _near(String title, Offset? to, bool Function(ZoomCoverState) ok) {
    ZoomCoverState? best;
    var least = double.infinity;
    for (final s in _all) {
      if (s.widget.title != title || !Visibility.of(s.context) || !ok(s)) continue;
      final r = s.rectIn(null);
      if (r == null || r.isEmpty) continue;
      final d = to == null
          ? 0.0
          : Offset(max(0, max(r.left - to.dx, to.dx - r.right)), max(0, max(r.top - to.dy, to.dy - r.bottom))).distance;
      if (d < least) (best, least) = (s, d);
    }
    return best;
  }
}

class ZoomCoverState extends State<ZoomCover> {
  @override
  void initState() {
    super.initState();
    ZoomCover._all.add(this);
    if (ZoomCover._listening) return;
    ZoomCover._listening = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(ZoomCover._watch);
  }

  @override
  void dispose() {
    ZoomCover._all.remove(this);
    super.dispose();
  }

  /// Where it is in [ancestor] (the screen when null).
  Rect? rectIn(RenderObject? ancestor) {
    final box = mounted ? context.findRenderObject() : null;
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(box.getTransformTo(ancestor), Offset.zero & box.size);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The tapped cover, kept for the page's whole life so closing finds its way back.
class CoverLift {
  CoverLift._(this._from)
    : _title = _from.widget.title,
      _radius = _from.widget.radius,
      _child = _from.widget.picture ?? _from.widget.child,
      _width = _from.context.size!.width,
      _height = _from.context.size!.height,
      under = ModalRoute.of(_from.context);

  static CoverLift? of(String title) {
    final s = ZoomCover.tapped(title);
    if (s == null) return null;
    // Opened from its held menu, which is just closing: on from the cover lifted there.
    final held = ZoomCover._near(title, null, (s) {
      final r = ModalRoute.of(s.context);
      return r != null && !r.opaque && !r.isActive;
    });
    return CoverLift._(s).._held = held?.rectIn(null);
  }

  /// Where its held menu had it, on the screen; null when it was tapped. Only on the way in.
  Rect? _held;

  ZoomCoverState _from;
  final String _title;
  final double _radius, _width, _height;
  final Widget _child;

  /// The page the cover is on.
  final ModalRoute<Object?>? under;
  Rect? _last;

  /// Where the cover is now in [box]; where it last was, if it is gone.
  Rect? rect(RenderObject box) {
    if (!_from.mounted || _from.widget.title != _title) {
      final at = _last;
      final again = at == null
          ? null
          : ZoomCover._near(_title, MatrixUtils.transformPoint(box.getTransformTo(null), at.center), (s) => ModalRoute.of(s.context) == under);
      if (again == null) return _last;
      _from = again;
    }
    return _last = _from.rectIn(box) ?? _last;
  }

  /// The cover's picture at any size, decoded at the size it was tapped at: another would load again and flash. That
  /// is too small to fill a screen, so a sharp one comes in over it as soon as it has loaded.
  late final Widget picture = LayoutBuilder(
    builder: (_, box) {
      Widget at(double width) => FittedBox(
        fit: BoxFit.fill,
        child: SizedBox(width: width, height: width * box.maxHeight / max(1, box.maxWidth), child: _child),
      );
      return Stack(fit: StackFit.expand, children: [at(_width), if (_width < 240) at(300)]);
    },
  );

  /// [picture] out of focus: blurred once, small, and stretched. Blurred anew each frame it cost six frames of fifty.
  late final Widget soft = FittedBox(
    fit: BoxFit.cover,
    clipBehavior: Clip.hardEdge,
    child: SizedBox(
      width: _width,
      height: _height,
      child: SnapshotWidget(
        controller: _once,
        mode: SnapshotMode.permissive,
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: _width / 26, sigmaY: _width / 26, tileMode: TileMode.clamp),
          child: _child,
        ),
      ),
    ),
  );
  final _once = SnapshotController(allowSnapshotting: true);
}

/// Opening a book: the tapped cover lifts as a held one does (size, shadow, the screen dimmed behind it), and
/// without a stop grows on into the page: the cover fills it, fades to blank paper, and the page comes in on that.
/// Going back folds it all into the lifted cover, which is laid down in its place.
///
/// The card's every edge only moves outwards, so the cover it came from is never seen twice. The page is laid out at
/// full size and stays put: scaling text anew each frame is slow on a phone. A book's details, though, have edges that
/// would be cut off: they are a picture, as wide as the card, and the cover dissolves straight into them.
class CoverZoom extends StatefulWidget {
  const CoverZoom({super.key, required this.route, required this.lift, required this.child});

  final ZoomRoute<dynamic> route;
  final CoverLift lift;
  final Widget child;

  /// Opening, the page can't be seen before this.
  static const covered = 0.44;

  @override
  State<CoverZoom> createState() => _CoverZoomState();
}

class _CoverZoomState extends State<CoverZoom> {
  late final AnimationController _a = widget.route.controller!; // ignore: invalid_use_of_protected_member
  // Lifting and growing together make one swell of speed: tuned as a pair, so that neither is felt as its own push.
  late final _rise = CurvedAnimation(
    parent: _a,
    curve: const Interval(0, 0.6, curve: Cubic(0.25, 0.1, 0.25, 1)),
    reverseCurve: Interval(0, 0.9, curve: const Cubic(0.35, 0, 0.15, 1).flipped),
  );
  late final _grow = CurvedAnimation(
    parent: _a,
    curve: const Cubic(0.42, 0, 0.12, 1),
    reverseCurve: Interval(0.15, 1, curve: const Cubic(0.3, 0, 0.15, 1).flipped),
  );
  late final _show = CurvedAnimation(parent: _a, curve: const Interval(0.15, 0.9), reverseCurve: _leave);
  static const _leave = Interval(0.45, 1);
  // A book's details take longer over it: two slow fades, one out and one in, passing each other half way.
  late final _showDetails = CurvedAnimation(parent: _a, curve: const Interval(0.15, 1), reverseCurve: _leaveDetails);
  static const _leaveDetails = Interval(0.35, 1);
  var _dragged = false;
  final _picture = SnapshotController();

  @override
  void initState() {
    super.initState();
    _a.addListener(_foot);
  }

  /// The fade behind the navigation buttons dims with the screen, and takes the page's colour as that comes in.
  void _foot() {
    final paper = widget.route.paper;
    navFadeColor.value = paper == null && !_moving
        ? null
        : Color.lerp(Color.alphaBlend(_dim, Paper.bg), paper ?? Paper.bg, _page);
  }

  bool get _moving => _a.value > 0 && _a.value < 1;
  double get _up => _dragged ? _a.value : _rise.value;

  /// How far the screen behind is dimmed. From a held menu, just as fast as the menu's own dim goes.
  double get _dimmed => widget.lift._held == null
      ? _up.clamp(0.0, 1.0)
      : 1 - Curves.ease.transform(1 - min(1, _a.value * Motion.lift.inMilliseconds / max(1, Motion.quick.inMilliseconds)));
  Color get _dim => Paper.dim.withValues(alpha: Paper.dim.a * _dimmed);

  @override
  void dispose() {
    _a.removeListener(_foot);
    if (_moving && widget.route.paper == null) Future.microtask(() => navFadeColor.value = null); // taken away midway
    _picture.dispose();
    _rise.dispose();
    _grow.dispose();
    _show.dispose();
    _showDetails.dispose();
    super.dispose();
  }

  /// Straight along with a finger swiping back, and from there to rest.
  void _tick() {
    if (_a.value <= 0 || _a.value >= 1) {
      _dragged = false;
    } else if (!_a.isAnimating) {
      _dragged = true;
    }
  }

  /// Where a cover lying at [from] is held: as large as over its menu, or a little larger than it lay.
  Rect _lifted(Rect from, Size screen) {
    final pad = MediaQuery.paddingOf(context);
    final k = min(max(heldCover.width / from.width, 1.12), (screen.height - pad.vertical - 16) / from.height);
    final size = from.size * min(k, (screen.width - 32) / from.width);
    return heldRect(from, size, screen, pad);
  }

  double get _shown => _dragged
      ? (_reads ? _leave : _leaveDetails).transform(_a.value)
      : (_reads ? _show : _showDetails).value;

  /// The reader, not a book's details: it has told its paper.
  bool get _reads => widget.route.paper != null;

  // Into the reader: cover, blank page, text, as text seen through the cover reads as a ghost. Into the details: they
  // come in while the last of the cover goes, gently. It goes out of focus first, or two covers would be seen.
  double get _cover => 1 - (_reads ? _part(0, 0.5) : _part(0.2, 0.8, Curves.easeInOutSine));
  double get _sharp => _reads ? _cover : 1 - _part(0.08, 0.4, Curves.easeInOutSine);
  double get _page => _reads ? _part(0.45, 1) : _part(0.38, 0.97, Curves.easeInOutSine);
  /// The details' size in the card. They and the cover over them grow as one, by the same share each frame, so the
  /// cover fades off a page that is already on its way.
  double get _near => _reads ? 1 : _far + (1 - _far) * _part(0.1, 1, Curves.easeInOutSine);
  static const _far = 0.84;

  double _part(double from, double to, [Curve curve = Curves.easeInOut]) =>
      curve.transform(((_shown - from) / (to - from)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final nav = widget.route.navigator!.context.findRenderObject()! as RenderBox;
    final page = glassWhen(context, _a, () => _shown >= 1, widget.child);
    return AnimatedBuilder(
      animation: _a,
      child: page,
      builder: (context, page) {
        _tick();
        final t = _a.value, moving = t < 1;
        final up = _up, p = _dragged ? t : _grow.value, shown = moving ? _shown : 1.0;
        final full = Offset.zero & nav.size;
        if (!moving) widget.lift._held = null;
        final held = switch (widget.lift._held) {
          final r? => r.shift(nav.globalToLocal(Offset.zero)),
          null => null,
        };
        final from = held ?? (moving ? widget.lift.rect(nav) ?? full : full);
        final card = moving ? Rect.lerp(held ?? Rect.lerp(from, _lifted(from, nav.size), up), full, p)! : full;
        final r0 = held == null ? widget.lift._radius : heldRadius, r1 = r0 + (heldRadius - r0) * up;
        final radius = BorderRadius.circular(
          p < 0.25 ? r1 + (Motion.recedeRadius - r1) * p * 4 : Motion.recedeRadius * (1 - ((p - 0.85) / 0.15).clamp(0.0, 1.0)),
        );
        final fit = moving && !_reads && _page > 0;
        _picture.allowSnapshotting = fit;
        final near = moving ? _near : 1.0, size = card.width / full.width * near;
        Widget cover(double opacity, Widget picture) => Positioned.fromRect(
          rect: card,
          child: IgnorePointer(
            child: Opacity(
              opacity: opacity,
              child: Transform.scale(scale: _reads ? 1 : near / _far, child: picture),
            ),
          ),
        );
        return Opacity(
          // The last of the way home it fades, so a count or mark on the cover comes back softly.
          opacity: moving ? (up / 0.05).clamp(0.0, 1.0) : 1,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (moving) IgnorePointer(child: ColoredBox(color: _dim)),
              Positioned.fromRect(
                rect: card,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: moving ? Paper.bg : null,
                    borderRadius: radius,
                    boxShadow: [if (moving) heldShadow.scale(_dimmed)],
                  ),
                ),
              ),
              ClipRRect(
                clipper: _Card(radius.toRRect(card)),
                clipBehavior: moving ? Clip.antiAlias : Clip.none,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Opacity(
                      opacity: moving && !_reads ? _page : 1,
                      child: Transform(
                        transform: fit
                            ? (Matrix4.translationValues(
                                card.left + card.width * (1 - near) / 2,
                                card.top + card.height * (1 - near) / 2,
                                0,
                              )..scaleByDouble(size, size, 1, 1))
                            : Matrix4.identity(),
                        child: SnapshotWidget(
                          controller: _picture,
                          mode: SnapshotMode.permissive,
                          autoresize: true,
                          child: page,
                        ),
                      ),
                    ),
                    if (shown < 1 && _reads)
                      IgnorePointer(
                        child: ColoredBox(
                          color: (widget.route.paper ?? Paper.bg).withValues(alpha: 1 - _page),
                        ),
                      ),
                    if (moving && !_reads && _cover > 0 && _cover < 1)
                      cover(_cover, widget.lift.soft),
                    if (moving && _sharp > 0) cover(_sharp, widget.lift.picture),
                  ],
                ),
              ),
              // On a dark page the shadow can't be seen: a hairline shows the card's edge.
              if (moving && shown < 1)
                Positioned.fromRect(
                  rect: card,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(color: Paper.sep.withValues(alpha: Paper.sep.a * (1 - shown)), width: 1),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Card extends CustomClipper<RRect> {
  const _Card(this.card);

  final RRect card;

  @override
  RRect getClip(Size size) => card;

  @override
  bool shouldReclip(_Card old) => old.card != card;
}
