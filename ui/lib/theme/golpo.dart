import 'package:material_ui/material_ui.dart';
import 'package:rive/rive.dart' as rive;

import 'paper.dart';

/// Golpo, animated (rive/golpo.riv; rive/README.md is the handoff). [pose] is the artboard:
/// Reading, Celebrate, Rest, Search, Welcome, Moving, Caught Up, Offline, Notes, No Connection,
/// Add Source, Backed Up, Notify.
///
/// Golpo materializes (fade + 0.96 → 1 scale) and acts out the pose's story once, the first time it
/// is actually on screen (a hidden tab waits until it is shown). Tapping replays the story; the
/// state machine ignores taps while one plays. Reduced motion shows the still pose: no entrance,
/// no story, no tap.
class Golpo extends StatefulWidget {
  const Golpo(this.pose, {super.key, this.size = 150});

  final String pose;
  final double size;

  /// Tests that wait for the screen to settle turn this off: Golpo's idle loop never stops, so pumpAndSettle would
  /// wait out its 10 minute timeout. Off shows the still pose, as reduced motion does; nothing else changes.
  @visibleForTesting
  static bool animate = true;

  @override
  State<Golpo> createState() => _GolpoState();
}

// One decoded file for every Golpo on screen; each mounted Golpo gets its own artboard and view model.
Future<rive.File?>? _file;
Future<rive.File?> _load() =>
    _file ??= rive.RiveNative.init().then((_) => rive.File.asset('assets/golpo.riv', riveFactory: rive.Factory.rive));

// Strong ease-out: arrives fast, settles softly.
const _easeOut = Cubic(0.23, 1, 0.32, 1);

class _GolpoState extends State<Golpo> {
  rive.RiveWidgetController? _controller;
  rive.ViewModelInstance? _vm;
  bool _shown = false; // entrance has started
  bool _acted = false; // story played once
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _load()
        .then((file) {
          if (file == null || !mounted) return;
          final c = rive.RiveWidgetController(
            file,
            artboardSelector: rive.ArtboardSelector.byName(widget.pose),
            stateMachineSelector: rive.StateMachineSelector.byName('Golpo Motion'),
          );
          setState(() {
            _controller = c;
            _vm = c.dataBind(rive.DataBind.empty()); // its own instance, so two Golpos never share a story
          });
          _sync();
        })
        .catchError((Object _) {}); // ponytail: no art beats a crash; the text still explains the state
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  bool get _still => !Golpo.animate || MediaQuery.disableAnimationsOf(context);

  /// Theme colours in, and the story once Golpo is visible.
  void _sync() {
    final vm = _vm;
    if (vm == null) return;
    // Reduced motion: the first frame paints the resting pose, then the idle loop stops.
    _controller?.active = !_still;
    _colour();
    if (!Visibility.of(context) || _shown || _waiting) return;
    // One frame at opacity 0 first, so the entrance has something to animate from.
    _waiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _shown = true);
      if (_still) return;
      // The story starts while Golpo is still fading in, so the motion reads as one gesture.
      Future.delayed(const Duration(milliseconds: 120), () {
        if (!mounted || _acted) return;
        _acted = true;
        _vm?.trigger('react')?.trigger();
      });
    });
  }

  bool _waiting = false;
  Color? _ink, _accent;

  /// Theme colours in. Runs from build too: a theme switch rebuilds every element but doesn't call
  /// didChangeDependencies, so a Golpo already on screen would keep the old ink.
  void _colour() {
    final vm = _vm;
    if (vm == null) return;
    final p = Palette.of(context);
    // fill/accent-tint: 12% accent on light paper, 16% on dark.
    final ink = p.fg, accent = p.accent.withValues(alpha: ink.computeLuminance() > 0.5 ? 0.16 : 0.12);
    if (ink == _ink && accent == _accent) return;
    vm.color('ink')?.value = _ink = ink;
    vm.color('accent')?.value = _accent = accent;
  }

  @override
  void dispose() {
    _vm?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _colour();
    final c = _controller;
    final visible = Visibility.of(context);
    final still = _still;
    final ready = c != null && _shown;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: widget.size,
        child: c == null
            ? null
            : Listener(
                // Press feedback on touch-down; the replay itself is the state machine's tap listener.
                onPointerDown: still ? null : (_) => setState(() => _pressed = true),
                onPointerUp: still ? null : (_) => setState(() => _pressed = false),
                onPointerCancel: still ? null : (_) => setState(() => _pressed = false),
                child: AnimatedScale(
                  scale: _pressed ? 0.97 : (ready || still ? 1 : 0.96),
                  duration: Duration(milliseconds: still ? 0 : (_pressed ? 120 : 320)),
                  curve: _easeOut,
                  child: AnimatedOpacity(
                    opacity: ready || still ? 1 : 0,
                    duration: Duration(milliseconds: still ? 0 : 280),
                    curve: _easeOut,
                    child: IgnorePointer(
                      ignoring: still,
                      // The idle loop only runs on screen: not in a hidden tab of the shell's IndexedStack,
                      // nor under a page pushed on top.
                      child: TickerMode(
                        enabled: visible && ModalRoute.isCurrentOf(context) != false,
                        child: rive.RiveWidget(controller: c, fit: rive.Fit.contain),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
