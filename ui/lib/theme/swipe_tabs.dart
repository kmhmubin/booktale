import 'dart:math' show min;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show HorizontalDragGestureRecognizer;
import 'package:material_ui/material_ui.dart';

import 'components.dart' show watchScroll;
import 'paper.dart';

/// Pages under one title and [Segments]: swiping goes to the one beside it, and it follows the finger.
/// A row with its own swipe keeps it; from the screen's edge the page moves even over such a row.
///
/// [builder] makes one page: a vertical list on `scroll`, clipping nothing, with the title and segments in `still`, so
/// they stay where they are while the rest moves. Tapping a segment changes the page at once, in the same list.
class SwipeTabs extends StatefulWidget {
  const SwipeTabs({
    super.key,
    this.count = 2,
    required this.index,
    required this.onChanged,
    this.edge,
    this.stillFor,
    this.onPeek,
    this.enabled = true,
    this.bleed = 0,
    required this.builder,
  });

  final int count, index;
  final ValueChanged<int> onChanged;

  /// Whether the shown page is scrolled past its title ([watchScroll]).
  final ValueNotifier<bool>? edge;

  /// How far a page scrolls before its segments are at the top; by default under a large title.
  final double Function()? stillFor;

  /// A page is about to come into view, for what it loads first.
  final ValueChanged<int>? onPeek;
  final bool enabled;

  /// The padding beside the pages, as in a sheet: they slide through it to its edge.
  final double bleed;
  final Widget Function(int tab, ScrollController scroll, Widget Function(Widget) still) builder;

  @override
  State<SwipeTabs> createState() => _SwipeTabsState();
}

class _SwipeTabsState extends State<SwipeTabs> with SingleTickerProviderStateMixin {
  /// Where the shown page is, in px from its place; the other one is a screen's width beside it.
  late final _x = AnimationController.unbounded(vsync: this, value: 0);
  late var _at = widget.index;

  /// The pages there are, by a number of their own: the shown one and, during a swipe, the one beside it. A swipe
  /// changes which is shown, a tap only what is in it.
  var _slot = 0;
  var _last = 0;
  int? _beside;
  var _to = 0, _side = 1; // the tab beside, and where: 1 on the right, -1 on the left
  late final _scrolls = {0: _scroll(0)};
  var _level = true; // both titles are at the same height: one is shown, and it stays still
  var _width = 1.0;

  bool get _both => _beside != null;

  /// Also on the route's own controller, for iOS's tap on the status bar.
  ScrollController _scroll(double offset) {
    final primary = PrimaryScrollController.maybeOf(context);
    return ScrollController(initialScrollOffset: offset, onAttach: primary?.attach, onDetach: primary?.detach);
  }

  @override
  void didUpdateWidget(SwipeTabs old) {
    super.didUpdateWidget(old);
    if (widget.index == _at && (widget.enabled || !_both)) return;
    _at = widget.index;
    _x.value = 0; // stops it too
    _drop();
  }

  @override
  void dispose() {
    _x.dispose();
    for (final s in _scrolls.values) {
      s.dispose();
    }
    super.dispose();
  }

  void _drop() {
    final gone = _scrolls.remove(_beside);
    _beside = null;
    // Its list lets go of it when this frame is built.
    if (gone != null) WidgetsBinding.instance.addPostFrameCallback((_) => gone.dispose());
  }

  void _show(int tab) {
    final s = _scrolls[_slot]!;
    final here = s.hasClients ? s.offset : 0.0; // an empty page has no list
    final title = widget.stillFor?.call() ?? MediaQuery.paddingOf(context).top + 120;
    final next = _scroll(min(here, title)); // scrolled further, the other page starts under its title
    setState(() {
      _drop();
      _scrolls[_beside = ++_last] = next;
      _to = tab;
      _side = tab - _at;
      _level = here <= title;
    });
    widget.onPeek?.call(tab);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _scrolls[_beside] != next || !next.hasClients) return;
      // A shorter page can't scroll as far. It is still out of sight.
      final p = next.position;
      if (p.outOfRange) next.jumpTo(p.pixels.clamp(p.minScrollExtent, p.maxScrollExtent));
      final level = (next.offset - here).abs() < 1;
      if (level != _level) setState(() => _level = level);
    });
  }

  void _move(DragUpdateDetails d) {
    final to = _x.value + d.delta.dx;
    final tab = _at + (to < 0 ? 1 : -1);
    if (to != 0 && tab >= 0 && tab < widget.count) {
      if (!_both || _to != tab) _show(tab);
      _x.value = to.clamp(-_width, _width);
    } else {
      if (_both) setState(_drop);
      _x.value += d.delta.dx * 0.25; // nothing on that side
    }
  }

  void _end(double velocity) {
    final gone = -_x.value * _side / _width, speed = -velocity * _side; // towards the other page
    if (_both && gone > 0 && (speed > 400 || (gone > 0.4 && speed > -400))) {
      setState(() {
        final (tab, slot) = (_to, _beside!);
        _to = _at;
        _beside = _slot;
        _at = tab;
        _slot = slot;
        _side = -_side;
      });
      _x.value -= _side * _width; // the same places, seen from the other page
      final s = _scrolls[_slot]!;
      if (s.hasClients) widget.edge?.value = s.offset > 34;
      widget.onChanged(_at);
    }
    // With Reduce Motion too: the finger started this, and stopping it half way would be the jump. Not on e-ink.
    if (Motion.drop == Duration.zero) return _rest();
    final spring = SpringDescription.withDurationAndBounce(duration: Motion.drop);
    _x.animateWith(ScrollSpringSimulation(spring, _x.value, 0, velocity)).whenComplete(_rest);
  }

  void _rest() {
    if (!mounted) return;
    _x.value = 0;
    if (_both) setState(_drop);
  }

  /// Never past its place on the side where there is no page to see.
  double get _dx => !_both ? _x.value : (_side > 0 ? _x.value.clamp(-_width, 0) : _x.value.clamp(0, _width));

  Widget _page(int slot) {
    final shown = slot == _slot;
    double at() => shown ? _dx : _dx + _side * _width;
    return Positioned.fill(
      key: ValueKey(slot),
      child: IgnorePointer(
        ignoring: !shown,
        child: ExcludeSemantics(
          excluding: !shown,
          child: NotificationListener<ScrollNotification>(
            onNotification: !shown
                ? (_) => true
                : switch (widget.edge) {
                    final edge? => watchScroll(edge),
                    null => (_) => false,
                  },
            child: AnimatedBuilder(
              animation: _x,
              builder: (_, c) => Transform.translate(offset: Offset(at(), 0), child: c),
              child: RepaintBoundary(
                child: widget.builder(
                  shown ? _at : _to,
                  _scrolls[slot]!,
                  (title) => AnimatedBuilder(
                    animation: _x,
                    builder: (_, c) => Opacity(
                      opacity: shown || !_level ? 1 : 0,
                      child: Transform.translate(offset: Offset(_both && !_level ? 0 : -at(), 0), child: c),
                    ),
                    child: title,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _drag({HitTestBehavior? behavior, Widget? child}) => GestureDetector(
    behavior: behavior,
    excludeFromSemantics: true, // the segments say it
    supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus, PointerDeviceKind.trackpad},
    onHorizontalDragStart: widget.enabled ? (_) => _x.stop() : null,
    onHorizontalDragUpdate: widget.enabled ? _move : null,
    onHorizontalDragEnd: widget.enabled ? (d) => _end(d.primaryVelocity ?? 0) : null,
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final system = MediaQuery.systemGestureInsetsOf(context); // Android's Back swipe starts there
    return LayoutBuilder(
      builder: (context, box) {
        _width = box.maxWidth + widget.bleed * 2;
        return ClipRect(
          clipper: _Bleed(widget.bleed),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                key: const ValueKey('pages'),
                child: _drag(
                  behavior: HitTestBehavior.opaque,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (final s in _scrolls.keys) _page(s),
                    ],
                  ),
                ),
              ),
              // The sides with a page beside. In front, so it wins over a row's swipe; taps go through.
              for (final right in const [false, true])
                if (right ? _at < widget.count - 1 : _at > 0)
                  Positioned(
                    key: ValueKey(('edge', right)),
                    top: 0,
                    bottom: 0,
                    left: right ? null : 0,
                    right: right ? 0 : null,
                    width: 32 + (right ? system.right : system.left),
                    child: _drag(behavior: HitTestBehavior.translucent),
                  ),
            ],
          ),
        );
      },
    );
  }
}

class _Bleed extends CustomClipper<Rect> {
  const _Bleed(this.by);

  final double by;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-by, 0, size.width + by, size.height);

  @override
  bool shouldReclip(_Bleed old) => old.by != by;
}

/// Inside a row whose own swipe only goes left: a swipe to the right moves the page of [SwipeTabs], as beside the row.
class SwipeBack extends StatelessWidget {
  const SwipeBack({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tabs = context.findAncestorStateOfType<_SwipeTabsState>();
    if (tabs == null) return child;
    final slop = MediaQuery.maybeGestureSettingsOf(context); // the row's too: with a longer one the row would win
    return RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        _RightDrag: GestureRecognizerFactoryWithHandlers<_RightDrag>(
          _RightDrag.new,
          (r) => r
            ..gestureSettings = slop
            ..onStart = ((_) => tabs._x.stop())
            ..onUpdate = tabs._move
            ..onEnd = ((d) => tabs._end(d.primaryVelocity ?? 0)),
        ),
      },
      child: child,
    );
  }
}

/// Takes only a drag that sets off to the right; any other is left to the row.
class _RightDrag extends HorizontalDragGestureRecognizer {
  _RightDrag() : super(supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus, PointerDeviceKind.trackpad});

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind kind, double? touchSlop) =>
      globalDistanceMoved > 0 && super.hasSufficientGlobalDistanceToAccept(kind, touchSlop);
}
