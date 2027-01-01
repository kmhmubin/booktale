import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart' show navFadeColor;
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
      _under = ModalRoute.of(_from.context);

  static CoverLift? of(String title) {
    final s = ZoomCover.tapped(title);
    return s == null ? null : CoverLift._(s);
  }

  ZoomCoverState _from;
  final String _title;
  final double _radius, _width;
  final Widget _child;
  final ModalRoute<Object?>? _under;
  Rect? _last;

  /// Where the cover is now in [box]; where it last was, if it is gone.
  Rect? rect(RenderObject box) {
    if (!_from.mounted || _from.widget.title != _title) {
      final at = _last;
      final again = at == null
          ? null
          : ZoomCover._near(_title, MatrixUtils.transformPoint(box.getTransformTo(null), at.center), (s) => ModalRoute.of(s.context) == _under);
      if (again == null) return _last;
      _from = again;
    }
    return _last = _from.rectIn(box) ?? _last;
  }

  /// The cover's picture at any size, decoded at the size it was tapped at: another would load again and flash. One
  /// from a list row is too small to grow, so a sharp one comes in over it as soon as it has loaded.
  late final Widget picture = LayoutBuilder(
    builder: (_, box) {
      Widget at(double width) => FittedBox(
        fit: BoxFit.fill,
        child: SizedBox(width: width, height: width * box.maxHeight / max(1, box.maxWidth), child: _child),
      );
      return Stack(fit: StackFit.expand, children: [at(_width), if (_width < 90) at(180)]);
    },
  );
}

/// Opening a book: the tapped cover is lifted, and the page grows out of it as a card: the cover fills it,
/// fades to blank paper, and the page comes in on that. Going back folds it all into the cover again.
///
/// The card's every edge only moves outwards, so the cover it came from is never seen twice. The page is laid out at
/// full size and stays put: scaling text anew each frame is slow on a phone.
class CoverZoom extends StatefulWidget {
  const CoverZoom({super.key, required this.route, required this.lift, required this.child});

  final ZoomRoute<dynamic> route;
  final CoverLift lift;
  final Widget child;

  /// Opening, the page can't be seen before this.
  static const covered = 0.4;

  @override
  State<CoverZoom> createState() => _CoverZoomState();
}

class _CoverZoomState extends State<CoverZoom> {
  late final AnimationController _a = widget.route.controller!; // ignore: invalid_use_of_protected_member
  late final _grow = CurvedAnimation(parent: _a, curve: Motion.curve, reverseCurve: Motion.curve.flipped);
  late final _show = CurvedAnimation(parent: _a, curve: const Interval(0.15, 0.75), reverseCurve: _leave);
  static const _leave = Interval(0.6, 1);
  var _dragged = false;

  @override
  void initState() {
    super.initState();
    _a.addListener(_foot);
  }

  /// The fade behind the navigation buttons takes the reader's colour as its page comes in, not before.
  void _foot() {
    if (widget.route.paper case final paper?) navFadeColor.value = Color.lerp(Paper.bg, paper, max(0, _shown * 2 - 1));
  }

  @override
  void dispose() {
    _a.removeListener(_foot);
    _grow.dispose();
    _show.dispose();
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

  double get _shown => _dragged ? _leave.transform(_a.value) : _show.value;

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
        final p = _dragged ? t : _grow.value, shown = moving ? _shown : 1.0;
        final full = Offset.zero & nav.size;
        final from = moving ? widget.lift.rect(nav) ?? full : full;
        final card = Rect.lerp(from, full, p)!;
        final r0 = widget.lift._radius;
        final radius = BorderRadius.circular(
          p < 0.25 ? r0 + (Motion.recedeRadius - r0) * p * 4 : Motion.recedeRadius * (1 - ((p - 0.85) / 0.15).clamp(0.0, 1.0)),
        );
        return Opacity(
          // The last of the way home it fades, so a count or mark on the cover comes back softly.
          opacity: moving ? (p / 0.03).clamp(0.0, 1.0) : 1,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fromRect(
                rect: card,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: moving ? Paper.bg : null,
                    borderRadius: radius,
                    boxShadow: [if (moving) BoxShadow(color: const Color(0x38000000), blurRadius: 32 * min(1, p * 4))],
                  ),
                ),
              ),
              ClipRRect(
                clipper: _Card(radius.toRRect(card)),
                clipBehavior: moving ? Clip.antiAlias : Clip.none,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    page!,
                    // Cover, blank page, text: text seen through the cover reads as a ghost.
                    if (shown < 1)
                      IgnorePointer(
                        child: ColoredBox(
                          color: (widget.route.paper ?? Paper.bg).withValues(alpha: 1 - ((shown - 0.45) / 0.55).clamp(0.0, 1.0)),
                        ),
                      ),
                    if (shown < 0.5)
                      Positioned.fromRect(
                        rect: card,
                        child: IgnorePointer(child: Opacity(opacity: 1 - shown * 2, child: widget.lift.picture)),
                      ),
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
