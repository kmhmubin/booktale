import 'dart:async';
import 'dart:math' show max, min;
import 'dart:ui' as ui show Image;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show TargetPlatform, ValueListenable, defaultTargetPlatform, listEquals;
import 'package:flutter/services.dart' show HapticFeedback, MethodChannel;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'liquid.dart';
import 'look.dart' show appLook;
import 'paper.dart';

/// Hugeicons (stroke rounded) exported from the Figma Components page, recoloured per use. The SVGs paint in
/// `currentColor`: a `ColorFilter` tint drew every icon through its own offscreen layer, a dozen a frame, which the
/// test phone's GPU couldn't keep up with during page slides.
class BtIcon extends StatelessWidget {
  const BtIcon(this.name, {super.key, this.size = 20, this.color});

  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/$name.svg',
    width: size,
    height: size,
    theme: SvgTheme(currentColor: color ?? Palette.of(context).fg),
  );
}

/// Press feedback (HIG Buttons: a control answers the finger): while held, a button shrinks to 0.97 and dims a little,
/// or a row fills with [highlight]. A long press taps the phone ([holdTap]). Letting go fades back; under Reduce Motion and E-ink it snaps back. Every shared button and row
/// taps through this, so screens get it for free.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress, this.highlight, this.glass = false});

  final Widget child;
  final VoidCallback? onTap, onLongPress;

  /// A row's fill while held, in place of dimming.
  final Color? highlight;

  /// The child is liquid glass, which can't dim: it only shrinks, a little more.
  final bool glass;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  var _down = false;
  final _since = Stopwatch();
  Timer? _letGo;

  void _hold(bool down) {
    _letGo?.cancel();
    if (_down == down) return;
    // In a list Flutter reports a quick tap's down and up together: held a moment, or nothing would show.
    final left = Motion.tap - _since.elapsed;
    if (!down && left > Duration.zero) {
      _letGo = Timer(left, () => setState(() => _down = false));
      return;
    }
    if (down) _since..reset()..start();
    setState(() => _down = down);
  }

  @override
  void dispose() {
    _letGo?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.onTap != null || widget.onLongPress != null;
    // Press is quick (120), release a touch slower (180); motion off snaps.
    final still = MediaQuery.disableAnimationsOf(context);
    final d = still ? Duration.zero : (_down ? Motion.tap : Motion.quick);
    final fill = widget.highlight;
    final hold = widget.onLongPress;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: hold == null
          ? null
          : () {
              holdTap();
              hold();
            },
      onTapDown: live ? (_) => _hold(true) : null,
      onTapUp: live ? (_) => _hold(false) : null,
      onTapCancel: live ? () => _hold(false) : null,
      child: fill == null
          ? AnimatedScale(
              scale: _down && !still ? (widget.glass ? 0.94 : Motion.pressScale) : 1,
              duration: d,
              curve: Motion.curve,
              child: AnimatedOpacity(opacity: _down && !widget.glass ? 0.7 : 1, duration: d, curve: Motion.curve, child: widget.child),
            )
          : AnimatedContainer(duration: d, color: _down ? fill : fill.withValues(alpha: 0), child: widget.child),
    );
  }
}

DateTime _lastHold = DateTime(0);

/// Haptics (docs/superpowers/specs/2026-12-24-motion-system-design.md): only what the finger feels happen, never
/// on ordinary taps. Tick (`selectionClick`): a value lands under the finger (switch, segment, swipe past its
/// commit point, reorder drop, stepper repeat, pull to check). Hold ([holdTap]): a long press or a lifted row.
/// Done / error / warning: a [Toast] reports a finished action. The phone's own vibration setting turns them all
/// off; tablets without a motor stay silent.
///
/// Light tap for a long press or a held menu opening. Once per 300 ms, so a held row that opens a held menu
/// taps once.
void holdTap() {
  final now = DateTime.now();
  if (now.difference(_lastHold) < const Duration(milliseconds: 300)) return;
  _lastHold = now;
  Haptic._play(HapticFeedback.lightImpact);
}

/// The only way the app plays a haptic, so Settings › Appearance › Haptics turns every one off. Phone and tablet
/// alike.
abstract final class Haptic {
  static void _play(Future<void> Function() feel) {
    if (appLook.haptics) feel();
  }

  /// A value lands under the finger.
  static void tick() => _play(HapticFeedback.selectionClick);

  /// A finished action the person asked for.
  static void done() => _play(HapticFeedback.successNotification);

  /// It failed.
  static void error() => _play(HapticFeedback.errorNotification);

  /// It couldn't run (offline).
  static void warning() => _play(HapticFeedback.warningNotification);
}

/// [AnimatedSize] that steps straight to the new size when motion is off (E-ink): a zero-length AnimatedSize
/// re-lays itself out in the middle of layout, which Flutter asserts against.
Widget animatedSize({required Duration duration, required Widget child, AlignmentGeometry alignment = Alignment.center}) =>
    duration == Duration.zero
    ? child
    : AnimatedSize(duration: duration, curve: Motion.curve, alignment: alignment, child: child);

/// Swaps [child] with a quick fade when [mode] changes, such as a title going to "3 Selected" and back.
/// Keyed by the mode, not the text, so a count changes in place. Text only: a fade over glass flashes it.
Widget fadeSwap(Object mode, Widget child, {AlignmentGeometry alignment = AlignmentDirectional.centerStart}) =>
    AnimatedSwitcher(
      duration: Motion.quick,
      // Fade-through: the old text is gone by half way, the new one comes in after it; a cross-fade ghosted.
      switchInCurve: const Interval(0.35, 1, curve: Motion.curve),
      switchOutCurve: const Interval(0.5, 1),
      layoutBuilder: (current, previous) =>
          Stack(alignment: alignment, children: [...previous, ?current]),
      child: KeyedSubtree(key: ValueKey(mode), child: child),
    );

/// Shadows round a shape but not under it, where clear glass would show them.
class _OuterShadow extends CustomPainter {
  _OuterShadow(this.radius, this.shadows, this.fade) : super(repaint: fade);

  final BorderRadius radius;
  final List<BoxShadow> shadows;
  final Animation<double>? fade;

  @override
  void paint(Canvas canvas, Size size) {
    final box = radius.toRRect(Offset.zero & size);
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect((Offset.zero & size).inflate(80))
        ..addRRect(box),
    );
    for (final s in shadows) {
      final color = s.color.withValues(alpha: s.color.a * (fade?.value ?? 1));
      canvas.drawRRect(box.shift(s.offset), s.toPaint()..color = color);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OuterShadow old) =>
      old.radius != radius || old.fade != fade || !listEquals(old.shadows, shadows);
}

/// Frosted glass surface (Figma Shadow/Glass: blur 12 + soft drop shadow). Under a [LiquidScope] it is liquid, covering
/// [cover] of the page behind with its colour: little for buttons, more where text has to be read.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, required this.radius, this.color, this.cover = 0.36})
    : notice = false;

  /// Always solid: a message is there to be read, and one more clear layer over a scrolling page drops frames.
  const Glass.notice({super.key, required this.child, required this.radius, this.color}) : cover = 1, notice = true;

  final Widget child;
  final bool notice;
  final double radius, cover;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final r = BorderRadius.circular(radius);
    if (LiquidScope.isInside(context)) {
      return DecoratedBox(decoration: BoxDecoration(color: p.fill, borderRadius: r), child: child);
    }
    if (!notice && LiquidScope.isOn(context)) {
      final dark = p.fg.computeLuminance() > 0.5, deep = cover > 0.5;
      final own = p.raised.withValues(alpha: 1) != Paper.raised; // the reader has its own colours
      final fade = LiquidScope.fadeOf(context);
      final inner = LiquidScope.inside(
        // The lens draws its own line of light; a menu has no lens.
        child: !deep
            ? child
            : DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: r,
                  border: Border.all(color: Color.fromRGBO(255, 255, 255, dark ? 0.13 : 0.8)),
                ),
                child: child,
              ),
      );
      final shade = dark ? const Color(0xFF000000) : const Color(0xFF4F3D1F);
      return CustomPaint(
        // A tight one where it touches the page, a wide one for its height. The wide one costs frames while
        // scrolling, so bars keep it small.
        painter: _OuterShadow(r, [
          BoxShadow(color: shade.withValues(alpha: dark ? 0.3 : 0.07), offset: const Offset(0, 1), blurRadius: 3),
          BoxShadow(
            color: shade.withValues(alpha: (dark ? 0.4 : 0.1) + (deep ? 0.08 : 0)),
            offset: Offset(0, deep ? 14 : 5),
            blurRadius: deep ? 40 : 14,
          ),
        ], fade),
        child: ClipRRect(
          borderRadius: r,
          child: LiquidGlass(
            radius: radius,
            tint: Color.lerp(own ? p.raised : Paper.bg, color ?? p.raised, dark ? 1 : 0.7)!,
            hue: deep ? 0.55 : 0.7,
            light: deep ? 0.28 : dark ? 0.42 : 0.75, // white labels have to read over a white cover
            blur: 13,
            back: LiquidScope.backOf(context),
            dark: dark,
            deep: deep,
            bars: LiquidScope.barsOf(context),
            moves: LiquidScope.movesOf(context),
            fade: fade,
            child: fade == null ? inner : FadeTransition(opacity: fade, child: inner),
          ),
        ),
      );
    }
    final off = LiquidScope.isOff(context), fill = solid(color ?? p.glass);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: r, boxShadow: Paper.glassShadow),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          enabled: frosted && !off,
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: off ? fill.withValues(alpha: 1) : fill, // under a fade its own shadow would show through
              borderRadius: r,
              border: Border.all(color: p.glassBorder, width: 0.5),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Round glass control for top bars and sheet headers (Figma "Glass Button").
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 44,
    this.iconSize = 24,
    this.label,
  });

  final String icon;
  final VoidCallback? onTap;
  final double size, iconSize;
  final String? label;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: Pressable(
      onTap: onTap,
      glass: LiquidScope.isOn(context),
      child: Glass(
        radius: size / 2,
        child: SizedBox.square(
          dimension: size,
          child: Center(child: BtIcon(icon, size: iconSize)),
        ),
      ),
    ),
  );
}

/// Two header buttons in one glass capsule, a hairline between them: Library's + and •••, Sources' + and ?.
class GlassPair extends StatelessWidget {
  const GlassPair(this.first, this.second, {super.key});

  final GlassPairButton first, second;

  /// The whole capsule behind one of its buttons: menus of both halves line up with its right edge, so neither
  /// hangs from the middle.
  static Rect rectAround(BuildContext button) {
    var pair = button;
    button.visitAncestorElements((e) {
      if (e.widget is! GlassPair) return true;
      pair = e;
      return false;
    });
    return rectOf(pair);
  }

  @override
  Widget build(BuildContext context) => Glass(
    radius: 22,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        first,
        SizedBox(width: 1, height: 20, child: ColoredBox(color: Palette.of(context).fg.withValues(alpha: 0.16))),
        second,
      ],
    ),
  );
}

class GlassPairButton extends StatelessWidget {
  const GlassPairButton({super.key, required this.icon, required this.label, required this.onTap, this.done = false});

  final String icon, label;

  /// A small tick on the icon (signed in).
  final bool done;

  /// Gets the button's own context, for a menu that opens from it.
  final void Function(BuildContext button)? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    label: label,
    child: Pressable(
      onTap: onTap == null ? null : () => onTap!(context),
      child: SizedBox.square(
        dimension: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            BtIcon(icon, size: 24),
            if (done)
              Positioned(
                right: 7,
                bottom: 7,
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                  child: BtIcon('tick', size: 10, color: Paper.onInverse),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Sort & Filter option (Figma 5.41): grey pill, accent tint when picked, faded when the group doesn't apply.
class OptionChip extends StatelessWidget {
  const OptionChip({super.key, required this.label, required this.on, required this.onTap, this.enabled = true});

  final String label;
  final bool on, enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: on,
    button: true,
    enabled: enabled,
    child: Pressable(
      onTap: enabled
          ? () {
              Haptic.tick();
              onTap();
            }
          : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: on ? Paper.accentTint : Paper.selected,
            borderRadius: BorderRadius.circular(17),
          ),
          child: Center(
            widthFactor: 1,
            child: Text(label, style: Txt.subhead.copyWith(color: on ? Paper.accent : Paper.fg)),
          ),
        ),
      ),
    ),
  );
}

/// Shelf chip: 36 high pill, inverse when selected.
class ShelfChip extends StatelessWidget {
  const ShelfChip({super.key, required this.label, required this.selected, required this.onTap, this.icon});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Paper.onInverse : Paper.fg;
    return Semantics(
      selected: selected,
      button: true,
      child: Pressable(
        onTap: () {
          if (!selected) Haptic.tick();
          onTap();
        },
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? Paper.inverse : Paper.selected,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[BtIcon(icon!, size: 16, color: fg), const SizedBox(width: 6)],
              Text(label, style: Txt.subhead.copyWith(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Primary action: inverse pill (Figma "Browse Novels").
class PillButton extends StatelessWidget {
  const PillButton({super.key, required this.label, required this.onTap, this.height = 48, this.padding = 28, this.icon});

  final String label;

  /// Before the label (Figma 7.72 Download Update).
  final String? icon;
  final VoidCallback? onTap;
  final double height, padding;

  @override
  Widget build(BuildContext context) {
    // On a page with its own colours (the reader's themes), the inverse of that page.
    final p = Palette.of(context), own = p.fg != Paper.fg;
    final fill = own ? p.fg : Paper.inverse, ink = own ? p.sheet.withValues(alpha: 1) : Paper.onInverse;
    return Semantics(
    button: true,
    child: Pressable(
      onTap: onTap,
      child: Container(
        height: height,
        padding: EdgeInsets.symmetric(horizontal: padding),
        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(height / 2)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center, // centred when stretched full width (Figma 4.31)
          children: [
            if (icon != null) ...[BtIcon(icon!, size: 18, color: ink), const SizedBox(width: 8)],
            // Large text, a small phone: the words get smaller rather than run out of the button.
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: Txt.button.copyWith(color: ink)))),
          ],
        ),
      ),
    ),
  );
  }
}

/// Secondary capsule beside a primary [PillButton]: same 48 height, soft fill (Figma "Add to Library").
/// [on] tints it accent (the "In Library" state).
class SoftButton extends StatelessWidget {
  const SoftButton({
    super.key,
    required this.label,
    this.icon,
    required this.onTap,
    this.on = false,
    this.menu = false,
  });

  final String label;
  final String? icon;
  final bool on;

  /// Opens a menu: a ▾ after the label (Figma 2.1 "Reading ▾").
  final bool menu;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = on ? Paper.accent : Paper.fg;
    return Semantics(
      button: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: on ? Paper.accentTint : Paper.selected,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center, // centred when stretched (Figma 7.72b Hide | Cancel)
            children: [
              if (icon != null) ...[BtIcon(icon!, size: 18, color: color), const SizedBox(width: 6)],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Txt.button.copyWith(color: color),
                ),
              ),
              if (menu) ...[const SizedBox(width: 6), BtIcon('chev-down', size: 14, color: color)],
            ],
          ),
        ),
      ),
    );
  }
}

/// A whole-screen state: an icon or illustration, a title, one line of help, a soft button and a link
/// (Figma 5.49 No Results, 5.53 Needs a Quick Check, 5.54 Isn't Responding, 2.x search).
class StateView extends StatelessWidget {
  const StateView({
    super.key,
    required this.art,
    required this.title,
    required this.text,
    this.action,
    this.onAction,
    this.primary = false,
    this.link,
    this.onLink,
  });

  /// [StateIcon] or a Golpo illustration (150 px).
  final Widget art;
  final String title, text;
  final String? action, link;

  /// Dark pill action (Figma 4.8) instead of the soft one.
  final bool primary;
  final VoidCallback? onAction, onLink;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          art,
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Txt.section.copyWith(color: p.fg),
          ),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: Txt.subhead.copyWith(color: p.fg2),
          ),
          if (action != null) ...[
            const SizedBox(height: 18),
            primary
                ? PillButton(key: const Key('state-action'), label: action!, onTap: onAction)
                : SoftButton(key: const Key('state-action'), label: action!, onTap: onAction),
          ],
          if (link != null) ...[
            const SizedBox(height: 6),
            LinkButton(key: const Key('state-link'), label: link!, onTap: onLink),
          ],
        ],
      ),
    );
  }
}

/// 72 px accent-tint disc with a 32 px icon, for [StateView].
class StateIcon extends StatelessWidget {
  const StateIcon(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) => Container(
    width: 72,
    height: 72,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
    child: BtIcon(name, size: 32, color: Palette.of(context).accent),
  );
}

/// Small grey heading inside a menu ("Shelves", "Sort", "Reading from …").
class MenuLabel extends StatelessWidget {
  const MenuLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 8, 18, 2),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(text, style: Txt.caption.copyWith(color: Palette.of(context).fg2)),
    ),
  );
}

/// Segmented control (Figma "Segmented": Browse 5.22, novel page tabs 2.1, reader Contents 3.16, search scope
/// 3.19). One size everywhere: 38 tall track, raised segment, 14 pt labels. Segment keys: `segment-<label>`.
class Segments extends StatelessWidget {
  const Segments({super.key, required this.labels, required this.index, required this.onChanged, this.style, this.dot});

  final List<String> labels;

  /// The segment with something new behind it, and what that is, for screen readers.
  final (int, String)? dot;
  final int index;
  final ValueChanged<int> onChanged;

  /// Label style; Subhead by default (Statistics' period switch uses Button, Figma 7.3).
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(19)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          SlidingDrop(
            index: index,
            count: labels.length,
            decoration: BoxDecoration(
              color: p.segmentOn,
              borderRadius: BorderRadius.circular(16),
              boxShadow: const [BoxShadow(color: Color(0x1F000000), offset: Offset(0, 2), blurRadius: 6)],
            ),
          ),
          Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == index,
                child: GestureDetector(
                  key: Key('segment-${labels[i].toLowerCase()}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: FittedBox(
                              fit: BoxFit.scaleDown, // a long label at a large text size
                              child: Text(
                                labels[i],
                                maxLines: 1,
                                style: (style ?? Txt.subhead).copyWith(color: i == index ? p.fg : p.fg2),
                              ),
                            ),
                          ),
                        ),
                        if (dot case (final at, final news) when at == i)
                          Semantics(
                            label: news,
                            child: Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
          ),
        ],
      ),
    );
  }
}

/// The raised piece under the chosen one of [count] equal parts (segments, tabs): it slides to the next.
class SlidingDrop extends StatelessWidget {
  const SlidingDrop({super.key, required this.index, required this.count, required this.decoration});

  final int index, count;
  final Decoration decoration;

  @override
  Widget build(BuildContext context) => AnimatedAlign(
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Motion.drop,
    curve: Motion.pop,
    alignment: AlignmentDirectional(count < 2 ? 0 : index / (count - 1) * 2 - 1, 0),
    child: FractionallySizedBox(
      widthFactor: 1 / count,
      heightFactor: 1,
      child: DecoratedBox(decoration: decoration),
    ),
  );
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Today", "Yesterday", "3 days ago", "Oct 2", "Oct 2, 2025" (Figma 3.16, 2.16).
String dayLabel(int unixSeconds, [DateTime? now]) {
  final t = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
  final n = now ?? DateTime.now();
  final days = DateTime(n.year, n.month, n.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return '$days days ago';
  return '${_months[t.month - 1]} ${t.day}${t.year == n.year ? '' : ', ${t.year}'}';
}

/// Secondary action: accent text button.
class LinkButton extends StatelessWidget {
  const LinkButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(label, style: Txt.button.copyWith(color: Palette.of(context).accent)),
      ),
    ),
  );
}

/// Rounded group of rows (Figma "List" inside sheets), separators between rows.
class Group extends StatelessWidget {
  const Group({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias, // a held row's fill keeps the corners
    decoration: BoxDecoration(color: Palette.of(context).fill, borderRadius: BorderRadius.circular(18)),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Container(height: 1, margin: const EdgeInsets.only(left: 14), color: Palette.of(context).sep),
          children[i],
        ],
      ],
    ),
  );
}

/// One menu or group row: what it is ([icon], or any [leading]) on the left, then the label and optional detail;
/// [trailing] is for what it shows or opens (a tick, a status, ›). In a menu where some rows have an icon, give all
/// of them one, so the labels line up.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.label,
    this.detail,
    this.icon,
    this.leading,
    this.trailing,
    this.color,
    this.onTap,
    this.onLongPress,
  }) : assert(icon == null || leading == null);

  final String label;
  final String? detail;
  final String? icon;
  final Widget? leading, trailing;
  final Color? color;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? Palette.of(context).fg;
    final leading = icon == null ? this.leading : BtIcon(icon!, color: color);
    return Semantics(
      button: onTap != null,
      child: Pressable(
        onTap: onTap,
        onLongPress: onLongPress,
        highlight: Palette.of(context).fill,
        child: Container(
          constraints: BoxConstraints(minHeight: detail == null ? 46 : 56),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            children: [
              if (leading != null) ...[
                // Ticks and icons differ in size; labels start at the same place.
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 20),
                  child: Align(widthFactor: 1, heightFactor: 1, child: leading),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: Txt.body.copyWith(color: color),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (detail != null)
                      Text(
                        detail!,
                        style: Txt.footnote.copyWith(color: Palette.of(context).fg2),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 12), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}

/// Thick gap between menu groups.
/// Settings row: label (+ one line under it) left, [trailing] (switch, [rowValue]) right. 52 tall, 62 with [detail].
class OptionRow extends StatelessWidget {
  const OptionRow({
    super.key,
    required this.label,
    this.detail,
    this.trailing = const SizedBox(),
    this.onTap,
    this.color,
  });

  final String label;
  final String? detail;
  final Widget trailing;

  /// Label colour for action rows (Figma 5.29 "Uninstall Extension" danger, 5.30 "Clear Cookies" accent).
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: onTap != null,
      child: Pressable(
        onTap: onTap,
        highlight: p.fill,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: detail == null ? 52 : 62), // taller with large text
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Txt.body.copyWith(color: color ?? p.fg),
                      ),
                      if (detail != null) Text(detail!, style: Txt.footnote.copyWith(color: p.fg2)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A row's right side: its value and how it opens, a page (›) or, with [menu], a menu in place.
Widget rowValue(String? value, {bool menu = false}) => Builder(
  builder: (context) {
    final c = Palette.of(context).fg2;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (value != null) ...[
          ConstrainedBox(
            // Narrower as text grows, so the row's own name keeps its room.
            constraints: BoxConstraints(maxWidth: 170 * 14 / MediaQuery.textScalerOf(context).scale(14)),
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Txt.button.copyWith(
                color: c,
                fontWeight: FontWeight.w400,
                fontVariations: const [FontVariation.weight(400)],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        BtIcon(menu ? 'chev-up-down' : 'chev-right', size: menu ? 16 : 15, color: c),
      ],
    );
  },
);

/// What a row does, in words, where a chevron would be ("Connect", "Add Key").
Widget rowAction(String text, {Key? key}) => Text(
  text,
  key: key,
  style: Txt.button.copyWith(
    color: Paper.accent,
    fontWeight: FontWeight.w500,
    fontVariations: const [FontVariation.weight(500)],
  ),
);

/// Figma "Switch": 51×31, accent when on. The row it sits in handles the tap.
class BtSwitch extends StatefulWidget {
  const BtSwitch({super.key, required this.on});

  final bool on;

  @override
  State<BtSwitch> createState() => _BtSwitchState();
}

class _BtSwitchState extends State<BtSwitch> {
  @override
  void didUpdateWidget(BtSwitch old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on) Haptic.tick(); // the thumb lands
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.on;
    final p = Palette.of(context);
    return Semantics(
      toggled: on,
      child: AnimatedContainer(
        duration: Motion.quick,
        curve: Motion.curve,
        width: 51,
        height: 31,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: on
              ? p.accent
              : (p.sep.a < 1 ? const Color(0x33FFFFFF) : p.sep.withValues(alpha: 0.7)), // dark sep is see-through
          borderRadius: BorderRadius.circular(16),
        ),
        child: AnimatedAlign(
          duration: Motion.quick,
          curve: Motion.curve,
          alignment: on ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 27,
            height: 27,
            decoration: const BoxDecoration(
              color: Color(0xFFFFFFFF),
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: Color(0x26000000), offset: Offset(0, 3), blurRadius: 8)],
            ),
          ),
        ),
      ),
    );
  }
}

class MenuGap extends StatelessWidget {
  const MenuGap({super.key});

  @override
  Widget build(BuildContext context) {
    final sep = Palette.of(context).sep;
    if (LiquidScope.isInside(context)) {
      return Container(
        height: 1,
        margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
        color: Palette.of(context).fg.withValues(alpha: 0.08),
      );
    }
    // Dark themes' separator is see-through white; their gap is a darker band instead (iOS menus).
    return Container(height: 6, color: sep.a < 1 ? const Color(0x40000000) : sep.withValues(alpha: 0.6));
  }
}

/// Popover menu (Figma "Menu"): raised glass card, 24 radius, anchored to [anchor].
/// Rows pop the route with their value via [MenuRow.onTap] → `Navigator.pop(context, value)`.
/// [preview] (the cover menu's lifted cover) is drawn above the card; [dim] darkens the screen.
/// [lifted] is drawn over [anchor] in place (a held row, Figma 4.11/4.15), the menu placed as without a preview.
/// [from] is the button it grows out of, when that isn't the anchor (half of a [GlassPair]).
/// As wide as its words need, up to [width]. [keepFocus] leaves the keyboard up, for a menu inside a text field.
Future<T?> showPopover<T>(
  BuildContext context, {
  required Rect anchor,
  required List<Widget> Function(BuildContext context) items,
  double width = 264,
  bool dim = false,
  Widget? preview,
  Size previewSize = Size.zero,
  bool above = false,
  Widget? lifted,
  Rect? from,
  bool keepFocus = false,
}) {
  Toast.hide(); // a toast would float over the menu
  if (preview != null || lifted != null) holdTap(); // a held menu
  final palette = Palette.of(context);
  final liquid = LiquidScope.works(context);
  final back = liquid ? softPage(context) : null;
  // Grows out of the corner by its button: the anchor's right edge, under it or above it. A cover menu (with a
  // preview) is centred on screen, so it grows from the centre.
  Alignment origin(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final up = above || anchor.center.dy > size.height / 2;
    Alignment at(double x, double y) =>
        Alignment(x.clamp(0.0, size.width) / size.width * 2 - 1, y.clamp(0.0, size.height) / size.height * 2 - 1);
    if (preview != null) return isTablet(context) ? at(anchor.center.dx, anchor.center.dy) : Alignment.center;
    return at(from?.center.dx ?? anchor.right, up ? anchor.top : anchor.bottom);
  }

  final route = PageRouteBuilder<T>(
      requestFocus: keepFocus ? false : null,
      opaque: false,
      barrierDismissible: true,
      barrierColor: dim ? palette.dim : const Color(0x00000000),
      transitionDuration: Motion.menu,
      reverseTransitionDuration: Motion.quick,
      pageBuilder: (context, a, _) => PaletteScope(
        palette: palette,
        child: _menuMotion(context, liquid ? a : null, back, origin(context), Material(
          type: MaterialType.transparency,
          child: LayoutBuilder(
            builder: (context, box) {
              final pad = MediaQuery.paddingOf(context);
              // With a preview (cover menu) both are centred on screen, as in Figma 1.19. Tablets (T1.19): the
              // preview lifts over the held cover and the menu opens beside it.
              final beside = preview != null && isTablet(context);
              final pv = beside ? heldRect(anchor, previewSize, box.biggest, pad) : null;
              final menuLeft = pv != null
                  ? (pv.right + 16 + width <= box.maxWidth - 16 ? pv.right + 16 : pv.left - 16 - width)
                  : preview == null
                  ? (anchor.right - width).clamp(16.0, box.maxWidth - width - 16)
                  : (box.maxWidth - width) / 2;
              // Anchors in the lower half open upward so the menu stays on screen; one taller than the room left
              // (a phone on its side) scrolls.
              final up = preview == null && (above || anchor.center.dy > box.maxHeight / 2);
              final room = preview != null
                  ? double.infinity
                  : max(120.0, up ? anchor.top - pad.top - 16 : box.maxHeight - anchor.bottom - pad.bottom - 16);
              final card = Glass(
                radius: 24,
                color: palette.raised,
                cover: 0.66,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: min(180, width), maxWidth: width, maxHeight: room),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Material(
                      type: MaterialType.transparency,
                      child: IntrinsicWidth(
                        child: Column(mainAxisSize: MainAxisSize.min, children: items(context)),
                      ),
                    ),
                  ),
                ),
              );
              // A narrow menu keeps to its button's side of the [width] it may take.
              final placed = Align(
                alignment: pv != null
                    ? (menuLeft > pv.left ? Alignment.centerLeft : Alignment.centerRight)
                    : preview != null
                    ? Alignment.center
                    : (menuLeft > anchor.right - width ? Alignment.centerLeft : Alignment.centerRight),
                heightFactor: 1,
                child: card,
              );
              final previewTop = (anchor.center.dy - previewSize.height / 2).clamp(
                pad.top + 8,
                box.maxHeight * 0.45 - previewSize.height,
              );
              final fade = LiquidScope.fadeOf(context);
              Widget faded(Widget w) => fade == null ? w : FadeTransition(opacity: fade, child: w);
              return Stack(
                children: [
                  if (lifted != null) Positioned.fromRect(rect: anchor, child: faded(lifted)),
                  if (pv != null) ...[
                    Positioned.fromRect(rect: pv, child: faded(preview!)),
                    Positioned(
                      left: menuLeft,
                      width: width,
                      top: max(pad.top + 8, min(pv.top, box.maxHeight - 8 - 480)), // ponytail: ~480 menu height, measure if menus grow
                      child: placed,
                    ),
                  ] else ...[
                  if (preview != null)
                    Positioned(
                      left: (box.maxWidth - previewSize.width) / 2,
                      top: previewTop,
                      width: previewSize.width,
                      height: previewSize.height,
                      child: faded(preview),
                    ),
                  Positioned(
                    left: menuLeft,
                    width: width,
                    top: preview != null ? previewTop + previewSize.height + 16 : (up ? null : anchor.bottom + 8),
                    bottom: up ? box.maxHeight - anchor.top + 8 : null,
                    child: placed,
                  ),
                  ],
                ],
              );
            },
          ),
        )),
      ),
      transitionsBuilder: (context, a, _, child) => liquid
          ? child // moves inside, see [_menuMotion]
          : calm(context, a, child, () => fadeScale(a, child, alignment: origin(context))),
  );
  if (back != null) route.completed.whenComplete(back.dispose); // once it has faded out
  return Navigator.of(context).push<T>(route);
}

/// Liquid glass's own [fadeScale]: the same motion, but the glass fades itself, and it is scaled in here, beside the
/// glass, because from outside the page's layer it would draw a frame behind. [a] is null for plain glass.
Widget _menuMotion(BuildContext context, Animation<double>? a, ui.Image? back, Alignment origin, Widget child) {
  if (a == null) return LiquidScope(on: false, child: child);
  final still = MediaQuery.disableAnimationsOf(context);
  final c = CurvedAnimation(parent: a, curve: Motion.curve, reverseCurve: Motion.exitCurve);
  return ScaleTransition(
    alignment: origin,
    scale: Tween(begin: still ? 1.0 : Motion.menuFrom, end: 1.0)
        .animate(CurvedAnimation(parent: a, curve: Motion.pop, reverseCurve: Motion.exitCurve)),
    child: LiquidScope(on: true, fade: c, back: back, child: child),
  );
}

/// A held cover's size and shadow, over its menu or on its way to open ([CoverZoom]).
const heldCover = Size(168, 252);
const heldRadius = 14.0;
const heldShadow = BoxShadow(color: Color(0x59000000), offset: Offset(0, 16), blurRadius: 40);

/// A lifted cover centred on where it lay, kept on screen (the tablet's cover menu, a book opening).
Rect heldRect(Rect anchor, Size size, Size screen, EdgeInsets pad) {
  final left = (anchor.center.dx - size.width / 2).clamp(16.0, screen.width - size.width - 16);
  final top = (anchor.center.dy - size.height / 2).clamp(pad.top + 8, screen.height - size.height - pad.bottom - 8);
  return Offset(left, top) & size;
}

/// Rect of the widget behind [context], in global coordinates.
Rect rectOf(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Gap under a floating sheet: 8 above the keyboard, or above Android's navigation bar (the sheet draws
/// edge to edge, so without it the bottom of the sheet hides behind the bar).
double sheetGap(BuildContext context) =>
    8 + max(MediaQuery.viewInsetsOf(context).bottom, MediaQuery.paddingOf(context).bottom);

/// Bottom edge of floating glass bars (tab bar, select bars, reader pill), from the screen edge.
/// iOS: inside the home-indicator inset, like the system tab bar (22 above the edge on Face ID phones).
/// Android 3-button navigation (inset 48): 8 clear of the buttons. Gesture navigation (inset 24): 10
/// clear of the handle, as iOS leaves over the home indicator. No inset at all: 20.
double barBottom(BuildContext context) => barAbove(MediaQuery.paddingOf(context).bottom);

/// [barBottom] over a system bar [inset] high.
double barAbove(double inset) {
  if (defaultTargetPlatform == TargetPlatform.iOS) return max(inset - 12, 20);
  return inset >= 40 ? inset + 8 : max(inset + 4, 20);
}

/// Colour of [NavFade] (null = the page background). The reader sets its own paper.
final navFadeColor = ValueNotifier<Color?>(null);

/// Counts open sheets, menus and dialogs that dim the screen: the dim covers the navigation buttons, so [NavFade] steps aside.
class NavFadeObserver extends NavigatorObserver {
  static final overlays = ValueNotifier(0);

  static bool _counts(Route<dynamic> r) => r is ModalRoute && !r.opaque && (r.barrierColor?.a ?? 0) > 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_counts(route)) overlays.value++;
    Recede.follow(route, previousRoute); // a sheet or Now Playing: the page under it shrinks back
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Once the dim has gone too: under it the fade is a light strip.
    if (_counts(route)) (route as ModalRoute).completed.whenComplete(() => overlays.value--);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_counts(route)) overlays.value--;
    Recede.drop(route);
  }
}

/// Soft fade behind Android's 3-button navigation, so scrolling text never sits under ◁ ○ □.
/// Gesture navigation and iOS keep content running to the edge, as on iPhone.
class NavFade extends StatelessWidget {
  const NavFade({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).bottom;
    if (defaultTargetPlatform != TargetPlatform.android || inset < 40) return child;
    return Stack(
      children: [
        child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: inset,
          child: IgnorePointer(
            child: ListenableBuilder(
              listenable: Listenable.merge([navFadeColor, NavFadeObserver.overlays]),
              builder: (context, _) {
                final bg = navFadeColor.value ?? Paper.bg;
                return AnimatedOpacity(
                  opacity: NavFadeObserver.overlays.value > 0 ? 0 : 1,
                  duration: Motion.quick,
                  child: AnimatedContainer(
                    // A new theme fades over the page (fadeLook), and here with it. The reader's paper is there at once.
                    duration: navFadeColor.value == null && !MediaQuery.disableAnimationsOf(context)
                        ? Motion.page
                        : Duration.zero,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [bg.withValues(alpha: 0), bg],
                        stops: const [0, 0.6],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Tablet layout (Figma Tablet page): the screen's short side is tablet-sized. Phones in landscape stay phones.
bool isTablet(BuildContext context) => MediaQuery.sizeOf(context).shortestSide >= 600;

/// Room for list + detail side by side (Figma T4.1, T7.42): a tablet at least 1000 wide (landscape). Portrait
/// tablets keep the phone's one-column pages.
bool wideTablet(BuildContext context) => isTablet(context) && MediaQuery.sizeOf(context).width >= 1000;

/// The detail side of a tablet split view (Figma T7.42 Settings). A [TitlePage] at its root drops the back button
/// and shows its title as a section title; pages pushed inside it keep ‹ Back.
class SplitDetail extends InheritedWidget {
  // Its own group for screen readers: the routes inside hide whatever was drawn before them, here the list beside it.
  SplitDetail({super.key, required Widget child}) : super(child: Semantics(container: true, child: child));

  /// Whether [context] is in a split view's detail side: narrow, so tablet-wide layouts use the phone's.
  static bool inside(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SplitDetail>() != null;

  /// Where a page opened from [context] goes: over the whole split view when [context] is in its detail side, so
  /// full-width pages (Statistics' See All) aren't squeezed into the narrow side; else the usual navigator.
  static NavigatorState navigator(BuildContext context) {
    final nav = Navigator.of(context);
    return inside(context) ? nav.context.findAncestorStateOfType<NavigatorState>() ?? nav : nav;
  }

  /// Whether [context] is the first page in a split view's detail side.
  static bool rootOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SplitDetail>() != null && !(ModalRoute.of(context)?.canPop ?? false);

  @override
  bool updateShouldNotify(SplitDetail old) => false;
}

/// Height of the tab bar and select bars.
const barHeight = 64.0;

/// Bottom edge for things that float just above a bar (banners, toasts): 12 over it.
double aboveBar(BuildContext context) => barBottom(context) + barHeight + 12;

/// Inset sheet (Figma "Sheet"): ✕ · title · ✓ header. ✓ is hidden when [onConfirm] is null.
/// Every alert and small dialog. Centred (a modal has no button to grow from): it fades in and grows from
/// [Motion.zoomFrom] on the [Motion.pop] spring, and leaves quicker than it came. Flutter's own only faded, flat.
/// Reduce Motion: the fade alone. E-ink: at once.
Future<T?> showBtDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? barrierColor,
  bool barrierDismissible = true,
}) {
  final nav = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: nav.context);
  return nav.push<T>(
    _AlertRoute<T>(
      barrierDismissible: barrierDismissible,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: barrierColor ?? Paper.dim,
      transitionDuration: Motion.menu,
      pageBuilder: (_, _, _) => SafeArea(child: themes.wrap(Builder(builder: builder))),
      transitionBuilder: (context, a, _, child) =>
          calm(context, a, child, () => fadeScale(a, child, from: Motion.zoomFrom)),
    ),
  );
}

class _AlertRoute<T> extends RawDialogRoute<T> {
  _AlertRoute({
    required super.pageBuilder,
    required super.transitionBuilder,
    required super.transitionDuration,
    required super.barrierDismissible,
    required super.barrierLabel,
    required super.barrierColor,
  });

  @override
  Duration get reverseTransitionDuration => Motion.quick;
}

Future<T?> showBtSheet<T>(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext context, StateSetter setState) builder,
  Future<void> Function(BuildContext context)? onConfirm,
  Key? confirmKey,

  /// A ↺ glass button before the confirm button (Figma 5.41 Reset).
  VoidCallback? onReset,

  /// Tallest the sheet may grow, as a share of the screen (content scrolls inside).
  double maxHeight = 1,

  /// Replaces the ✕ · title · ✓ row (Figma 2.27 tabs + ✕, 2.32 Edit + ✕).
  Widget Function(BuildContext context, StateSetter setState)? header,

  /// Tablets: open as a panel on the left instead of from the bottom (Figma T3.15 Contents).
  bool sidePanel = false,
}) {
  Toast.hide();
  final palette = Palette.of(context);
  // Sides match so the title stays centred; room for Reset + Done only when there is a Reset.
  final side = onReset != null ? 88.0 : 48.0;
  Widget body(BuildContext context, {bool panel = false}) => Glass(
            radius: 36,
            color: palette.sheet,
            child: StatefulBuilder(
              builder: (context, setState) => Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    mainAxisSize: panel ? MainAxisSize.max : MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (header != null)
                        header(context, setState)
                      else
                        SizedBox(
                          height: 44,
                          child: Row(
                            children: [
                              SizedBox(
                                width: side,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: GlassButton(
                                    icon: 'close',
                                    label: 'Close',
                                    size: 40,
                                    iconSize: 18,
                                    onTap: () => Navigator.of(context).pop(),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  title,
                                  textAlign: TextAlign.center,
                                  style: Txt.headline.copyWith(color: palette.fg),
                                  maxLines: 1,
                                ),
                              ),
                              SizedBox(
                                width: side,
                                child: onConfirm == null
                                    ? null
                                    : Row(
                                        mainAxisAlignment: MainAxisAlignment.end,
                                        children: [
                                          if (onReset != null) ...[
                                            GlassButton(
                                              key: const Key('sheet-reset'),
                                              icon: 'refresh',
                                              label: 'Reset',
                                              size: 40,
                                              iconSize: 18,
                                              onTap: () => setState(onReset),
                                            ),
                                            const SizedBox(width: 8),
                                          ],
                                          Semantics(
                                            button: true,
                                            label: 'Done',
                                            child: Pressable(
                                              key: confirmKey,
                                              onTap: () => onConfirm(context),
                                              child: Container(
                                                width: 40,
                                                height: 40,
                                                decoration: BoxDecoration(
                                                  color: palette.accent,
                                                  shape: BoxShape.circle,
                                                  boxShadow: Paper.glassShadow,
                                                ),
                                                alignment: Alignment.center,
                                                child: BtIcon('tick', size: 18, color: palette.onAccent),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 14),
                      Flexible(fit: panel ? FlexFit.tight : FlexFit.loose, child: builder(context, setState)),
                    ],
                  ),
                ),
              ),
            ),
          );
  // Tablet (Figma T3.15): a full-height panel on the left, the page still showing beside it.
  if (sidePanel && isTablet(context)) {
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: palette.dim,
      transitionDuration: Motion.slide,
      pageBuilder: (context, _, _) => PaletteScope(
        palette: palette,
        child: SafeArea(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: SizedBox(width: 396, child: body(context, panel: true)),
            ),
          ),
        ),
      ),
      transitionBuilder: (_, a, _, child) => SlideTransition(
        position: Tween(begin: const Offset(-1, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Motion.glide, reverseCurve: Motion.glideBack)),
        child: child,
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    sheetAnimationStyle: sheetStyle,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0x00000000),
    barrierColor: palette.dim,
    elevation: 0,
    builder: (context) => PaletteScope(
      palette: palette,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, sheetGap(context)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * maxHeight),
          child: RepaintBoundary(child: body(context)), // slides as it is
        ),
      ),
    ),
  );
}

/// Centred alert (Figma "Alert"): title, message, optional [field], two side-by-side buttons.
class BtAlert extends StatelessWidget {
  const BtAlert({
    super.key,
    required this.title,
    this.message,
    this.field,
    required this.action,
    required this.onAction,
    this.actionKey,
    this.destructive = false,
  });

  final String title;
  final String? message;
  final Widget? field;
  final String action;
  final VoidCallback onAction;
  final Key? actionKey;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    Widget button(String label, TextStyle style, VoidCallback onTap, {Key? key}) => Expanded(
      child: Pressable(
        key: key,
        onTap: onTap,
        highlight: Paper.selected,
        child: SizedBox(
          height: 46,
          child: Center(child: Text(label, style: style)),
        ),
      ),
    );
    return Dialog(
      backgroundColor: Paper.panel,
      insetPadding: const EdgeInsets.symmetric(horizontal: 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 24, 18, 18),
              child: Column(
                children: [
                  Text(title, style: Txt.headline, textAlign: TextAlign.center),
                  if (message != null) ...[
                    const SizedBox(height: 6),
                    Text(message!, style: Txt.footnote, textAlign: TextAlign.center),
                  ],
                  if (field != null) ...[const SizedBox(height: 10), field!],
                ],
              ),
            ),
            Container(height: 1, color: Paper.sep),
            Row(
              children: [
                button('Cancel', Txt.body.copyWith(color: Paper.accent), () => Navigator.of(context).pop()),
                Container(width: 1, height: 46, color: Paper.sep),
                button(
                  action,
                  Txt.button.copyWith(color: destructive ? Paper.danger : Paper.accent),
                  onAction,
                  key: actionKey,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Text field inside an alert (Figma "Field").
class AlertField extends StatelessWidget {
  const AlertField({
    super.key,
    required this.controller,
    this.error,
    this.onSubmitted,
    this.hint,
    this.fieldKey,
    this.obscure = false,
    this.number = false,
  });

  final TextEditingController controller;
  final String? error, hint;
  final ValueChanged<String>? onSubmitted;
  final Key? fieldKey;

  /// A password; a whole number.
  final bool obscure, number;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextField(
        key: fieldKey,
        controller: controller,
        autofocus: true,
        textCapitalization: obscure ? TextCapitalization.none : TextCapitalization.sentences,
        obscureText: obscure,
        keyboardType: number ? TextInputType.number : null,
        style: Txt.body,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: Txt.body.copyWith(color: Paper.fg2),
          filled: true,
          fillColor: Paper.selected,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        ),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(error!, style: Txt.footnote.copyWith(color: Paper.danger)),
        ),
    ],
  );
}

/// Floating toast (Figma "Toast"): inverse pill above the tab bar, optional Undo, times out.
abstract final class Toast {
  static OverlayEntry? _entry;
  static GlobalKey<_ToastViewState>? _view;
  static Timer? _timer;

  /// How long a toast stays: long enough to read, and to reach its button when it has one. Problems and buttons get
  /// more. Swiping it down ends it sooner.
  static Duration stay(String text, {bool problem = false, bool button = false}) {
    final (least, most) = button ? (6000, 8000) : problem ? (5000, 8000) : (2500, 5000);
    return Duration(milliseconds: (1500 + 60 * text.length).clamp(least, most));
  }

  /// [undo] adds a dimmed action after the text, labelled [action]. [bottom] overrides the distance
  /// from the bottom inset (default: just above the tab bar and reader pill).
  ///
  /// Haptic: a failure (`alert` icon) buzzes as an error, offline (`wifi-off`) as a warning, marked read
  /// (`tick-double`) and [done] (a finished action the person asked for) as a success. Automatic notices and small
  /// confirmations (Copied, Removed) stay silent.
  static void show(
    BuildContext context,
    String text, {
    String? icon,
    VoidCallback? undo,
    String action = 'Undo',
    double? bottom,
    Widget? leading,
    Key? key,
    bool done = false,
  }) {
    switch (icon) {
      case 'alert':
        Haptic.error();
      case 'wifi-off':
        Haptic.warning();
      case 'tick-double':
        Haptic.done();
      default:
        if (done) Haptic.done();
    }
    _drop(); // a new toast replaces the old at once: two never overlap
    // The app's own navigator context sits above its overlay.
    final overlay = Overlay.maybeOf(context, rootOverlay: true) ?? Navigator.of(context, rootNavigator: true).overlay!;
    final view = _view = GlobalKey<_ToastViewState>();
    double? at; // stays where it came up, though the reader's system bars come and go
    _entry = OverlayEntry(
      builder: (context) => Positioned(
        left: 16,
        right: 16,
        bottom: at ??= bottom == null ? aboveBar(context) : MediaQuery.paddingOf(context).bottom + bottom,
        child: _ToastView(
          key: view,
          child: Center(
            child: Semantics(
              liveRegion: true, // read aloud when it appears
              child: Material(
                type: MaterialType.transparency,
                child: Container(
                  key: key,
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: Paper.inverse.withValues(alpha: 0.84),
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: Paper.glassShadow,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (leading != null) ...[leading, const SizedBox(width: 10)],
                      if (icon != null) ...[BtIcon(icon, size: 18, color: Paper.onInverse), const SizedBox(width: 10)],
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            text,
                            style: Txt.subhead.copyWith(color: Paper.onInverse),
                            maxLines: 3, // what went wrong is often at the end
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (undo != null) ...[
                        const SizedBox(width: 10),
                        Pressable(
                          onTap: () {
                            hide();
                            undo();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(action, style: Txt.subhead.copyWith(color: Paper.onInverse.withValues(alpha: 0.7))),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_entry!);
    final time = stay(text, problem: icon == 'alert' || icon == 'wifi-off', button: undo != null);
    _timer = Timer(time, hide);
    // Android's "Time to take action" setting: people who asked for longer get it.
    const MethodChannel('booktale/screen')
        .invokeMethod<int>('readingTime', {'ms': time.inMilliseconds, 'button': undo != null})
        .then((ms) {
          if (ms == null || ms <= time.inMilliseconds || _view != view) return;
          _timer?.cancel();
          _timer = Timer(Duration(milliseconds: ms), hide);
        }, onError: (_) {});
  }

  /// Slides the toast away (180 ms, quicker than it came), then removes it.
  static void hide() {
    final entry = _entry, view = _view?.currentState;
    if (entry == null || view == null) return _drop();
    _timer?.cancel();
    _entry = null;
    _view = null;
    view.leave().whenComplete(entry.remove);
  }

  static void _drop() {
    _timer?.cancel();
    _entry?.remove();
    _entry = null;
    _view = null;
  }
}

/// Toast motion (Emil: toasts enter and leave the same way, so a swipe down to dismiss feels natural): rises 16 and
/// fades in, sinks out the same way; dragged down past 24 (or flicked) it goes. Reduce Motion keeps
/// only the fade; E-ink neither.
class _ToastView extends StatefulWidget {
  const _ToastView({super.key, required this.child});

  final Widget child;

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: Motion.quick, reverseDuration: Motion.quick)..forward();
  late final _shown = CurvedAnimation(parent: _a, curve: Motion.curve, reverseCurve: Motion.exitCurve);
  var _drag = 0.0;
  var _held = false;

  Future<void> leave() => _a.reverse().orCancel.catchError((_) {});

  @override
  void dispose() {
    _shown.dispose();
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      onVerticalDragUpdate: (d) => setState(() {
        _held = true;
        // Down follows the finger; up resists (no hard wall).
        _drag = (_drag + (d.delta.dy > 0 || _drag > 0 ? d.delta.dy : d.delta.dy / 4)).clamp(-8.0, 200.0);
      }),
      onVerticalDragEnd: (d) {
        final go = _drag > 24 || d.velocity.pixelsPerSecond.dy > 300;
        setState(() {
          _held = false;
          _drag = go ? _drag + 48 : 0; // on the way it was thrown, or back
        });
        if (go) Toast.hide();
      },
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: _drag),
        duration: _held || still ? Duration.zero : Motion.quick,
        curve: Motion.curve,
        builder: (context, drag, child) => Transform.translate(offset: Offset(0, drag), child: child),
        child: AnimatedBuilder(
          animation: _shown,
          builder: (context, child) => Transform.translate(
            offset: Offset(0, still ? 0 : (1 - _shown.value) * 16),
            child: Opacity(opacity: _shown.value, child: child),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Content fades into the background under floating bottom bars (Figma "Bottom fade").
class BottomFade extends StatelessWidget {
  const BottomFade({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Paper.bg.withValues(alpha: 0), Paper.bg],
          stops: [0, 0.7],
        ),
      ),
    ),
  );
}

/// Fade under the status bar so content scrolling up behind floating glass buttons stays legible.
class TopFade extends StatelessWidget {
  const TopFade({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: SizedBox(
      height: MediaQuery.paddingOf(context).top + 12,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Paper.bg, Paper.bg.withValues(alpha: 0)],
            stops: [0.6, 1],
          ),
        ),
      ),
    ),
  );
}

/// Select-mode toolbar (Figma 1.27b "Selection toolbar", 2.20): glass capsule, five labelled buttons.
class SelectBar extends StatelessWidget {
  const SelectBar({super.key, required this.count, required this.items, required this.onAction, required this.onMore});

  final int count;

  /// `(id, label, icon, enabled, color)`; the `more` item calls [onMore] with its button.
  final List<(String, String, String, bool, Color?)> items;
  final ValueChanged<String> onAction;
  final void Function(BuildContext button) onMore;

  @override
  Widget build(BuildContext context) {
    Widget item(String id, String label, String icon, bool enabled, Color? tint) => Expanded(
      child: Builder(
        builder: (button) {
          final on = enabled && count > 0;
          final color = tint ?? Paper.fg;
          return Semantics(
            button: true,
            enabled: on,
            child: Pressable(
              key: Key('select-$id'),
              onTap: on ? () => id == 'more' ? onMore(button) : onAction(id) : null,
              child: Opacity(
                opacity: on ? 1 : 0.35,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    BtIcon(icon, size: 22, color: color),
                    const SizedBox(height: 2),
                    // Figma is 412 wide; narrower phones shrink a long label instead of wrapping it.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(label, maxLines: 1, style: Txt.label.copyWith(color: color)),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    return RiseIn(
      child: Glass(
        radius: 32,
        color: Paper.raised,
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [for (final (id, label, icon, enabled, tint) in items) item(id, label, icon, enabled, tint)],
            ),
          ),
        ),
      ),
    );
  }
}

/// One side of a [Swipe] row: a coloured panel with an icon over a label (Figma 2.22, 4.13, 4.14).
class SwipeAction {
  const SwipeAction(this.label, this.icon, this.onSwipe, {this.dark = false, this.danger = false});

  final String label, icon;
  final VoidCallback onSwipe;

  /// Ink panel (Download); otherwise accent (Read).
  final bool dark;

  /// Red panel (Remove, Figma 4.23).
  final bool danger;
}

/// Swipe a row to act (Figma 2.22, 4.13, 4.14): [start] shows on the left when swiping right, [end] on the right
/// when swiping left. A full swipe runs the action and the row springs back.
// ponytail: full swipe only, no half-open row with a tappable button; add if the swipe feels too eager.
class Swipe extends StatelessWidget {
  const Swipe({super.key, required this.id, this.start, this.end, required this.child});

  final Object id;
  final SwipeAction? start, end;
  final Widget child;

  Widget _panel(SwipeAction a, bool left) => ColoredBox(
    color: a.danger ? Paper.danger : (a.dark ? Paper.inverse : Paper.accent),
    child: Align(
      alignment: left ? Alignment.centerLeft : Alignment.centerRight,
      child: SizedBox(
        width: 100,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BtIcon(a.icon, size: 18, color: Paper.onInverse),
            const SizedBox(height: 4),
            Text(a.label, style: Txt.caption.copyWith(color: Paper.onInverse)),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final (s, e) = (start, end);
    if (s == null && e == null) return child;
    return Dismissible(
      key: ValueKey(id),
      direction: s != null && e != null
          ? DismissDirection.horizontal
          : s != null
          ? DismissDirection.startToEnd
          : DismissDirection.endToStart,
      dismissThresholds: const {DismissDirection.startToEnd: 0.3, DismissDirection.endToStart: 0.3},
      // Tick when the row passes its commit point, and again if pulled back under it.
      onUpdate: (d) {
        if (d.reached != d.previousReached) Haptic.tick();
      },
      background: s != null ? _panel(s, true) : _panel(e!, false),
      secondaryBackground: e != null && s != null ? _panel(e, false) : null,
      confirmDismiss: (d) async {
        (d == DismissDirection.startToEnd ? s : e)?.onSwipe();
        return false;
      },
      child: child,
    );
  }
}

/// White rounded card of rows with inset separators (Figma 5.22 source list, 5.27 extension list).
class Panel extends StatelessWidget {
  const Panel({super.key, required this.children, this.indent = 66, this.radius = 16, this.color});

  final List<Widget> children;
  final double indent, radius;

  /// Fill; [Paper.panel] by default ([Paper.selected] inside a sheet).
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias, // swipe rows paint to the edge
    decoration: BoxDecoration(color: color ?? Paper.panel, borderRadius: BorderRadius.circular(radius)),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            Container(
              height: 1,
              margin: EdgeInsets.only(left: indent),
              color: Paper.sep,
            ),
          children[i],
        ],
      ],
    ),
  );
}

/// Small accent-tint capsule in a row (Figma 5.22 Update/Verify, 5.27 Install/Review, 5.55 Trust…).
class TintButton extends StatelessWidget {
  const TintButton({super.key, required this.label, required this.onTap, this.icon});

  final String label;
  final String? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Pressable(
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: icon == null ? Paper.accentTint : Paper.selected,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[BtIcon(icon!, size: 14, color: Paper.fg), const SizedBox(width: 5)],
            Text(label, style: Txt.subhead.copyWith(color: icon == null ? Paper.accent : Paper.fg)),
          ],
        ),
      ),
    ),
  );
}

/// Letter tile for a source or extension (Figma "S" 40×40; 64 on detail pages). [child] replaces the letter.
class LetterTile extends StatelessWidget {
  const LetterTile(this.name, {super.key, this.size = 40, this.child, this.tint = false});

  final String name;
  final double size;
  final Widget? child;
  final bool tint;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: tint ? Paper.accentTint : Paper.selected,
      borderRadius: BorderRadius.circular(size / 4),
    ),
    child:
        child ??
        Text(name.characters.firstOrNull?.toUpperCase() ?? '?', style: size > 48 ? Txt.largeTitle : Txt.headline),
  );
}

/// Top scroll edge (Figma 1.2, 5.5, 7.6 "Top scroll edge"): once the large title has scrolled away, a frosted band
/// fades in under the status bar with the title inline, centred between the screen's pinned buttons. It sits in the
/// screen's Stack above the list and below those buttons; [watchScroll] on the list drives [shown].
class ScrollEdge extends StatefulWidget {
  const ScrollEdge({super.key, required this.shown, this.title, this.cover, this.top = 6, this.start = false, this.bottom});

  final ValueListenable<bool> shown;
  final String? title;

  /// A book's page: its cover's address, shown small before the title.
  final String? cover;

  /// Title at the left, as Library's (1.2), instead of centred (5.5, 7.6).
  final bool start;

  /// The pinned buttons' top, below the status bar; the inline title centres on them.
  final double top;

  /// A 36-high row pinned under the title, as Library's shelf chips (1.2); tappable only while the band shows.
  final Widget? bottom;

  @override
  State<ScrollEdge> createState() => _ScrollEdgeState();
}

class _ScrollEdgeState extends State<ScrollEdge> {
  // Faded out: offstage, so its title and row aren't a second copy for finders and screen readers.
  late var _gone = !widget.shown.value;

  @override
  Widget build(BuildContext context) {
    final ScrollEdge(:cover, :top, :title, :start, :bottom, :shown) = widget;
    final pad = MediaQuery.paddingOf(context);
    final h = pad.top + top + 54 + (bottom == null ? 0 : 46);
    final liquid = LiquidScope.isOn(context);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: h + 16,
      child: ValueListenableBuilder(
          valueListenable: shown,
          builder: (context, on, _) => Offstage(
            offstage: _gone && !on,
            child: IgnorePointer(
            ignoring: !on || bottom == null,
            child: AnimatedOpacity(
            key: const Key('scroll-edge'),
            opacity: on ? 1 : 0,
            duration: Motion.quick,
            onEnd: () => setState(() => _gone = !widget.shown.value),
            child: Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: h,
                  child: ClipRect(
                    child: BackdropFilter(
                      enabled: frosted,
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: liquid
                          ? DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Paper.bg, Paper.bg.withValues(alpha: 0.84)],
                                  stops: const [0.3, 1],
                                ),
                              ),
                            )
                          : ColoredBox(color: solid(Paper.bg.withValues(alpha: 0.72))),
                    ),
                  ),
                ),
                // The band's lower edge softens into the page.
                Positioned(
                  top: h,
                  left: 0,
                  right: 0,
                  height: 16,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [liquid ? Paper.bg.withValues(alpha: 0.84) : solid(Paper.bg.withValues(alpha: 0.72)), Paper.bg.withValues(alpha: 0)],
                      ),
                    ),
                  ),
                ),
                if (title != null)
                  Positioned(
                    top: pad.top + top,
                    left: start ? 20 : 72,
                    right: 72,
                    height: 44,
                    child: Align(
                      alignment: start ? Alignment.centerLeft : Alignment.center,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (cover != null)
                            Padding(
                              padding: const EdgeInsets.only(right: 9),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: Image.network(
                                  cover,
                                  width: 24,
                                  height: 36,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => const SizedBox(),
                                ),
                              ),
                            ),
                          Flexible(
                            child: Text(
                              title,
                              key: const Key('scroll-edge-title'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: cover == null ? Txt.headline : Txt.novelTitleM,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (bottom != null) Positioned(top: pad.top + top + 54, left: 0, right: 0, height: 36, child: bottom),
              ],
            ),
          ),
          ),
        ),
      ),
    );
  }
}

/// Feeds a [ScrollEdge]: [shown] turns on once the list's own scroll (not a nested one) passes [after], about where
/// the large title has gone under the band.
NotificationListenerCallback<ScrollNotification> watchScroll(ValueNotifier<bool> shown, {double after = 34}) => (n) {
  if (n.depth == 0 && n.metrics.axis == Axis.vertical) shown.value = n.metrics.pixels > after;
  return false;
};

/// Big screen title with the back button above it (Figma 5.27, 5.30, 5.55). Scrolled, the [pageTitle] among
/// [children] moves into a [ScrollEdge] (7.6).
class TitlePage extends StatefulWidget {
  const TitlePage({
    super.key,
    required this.children,
    this.action,
    this.leading,
    this.bottom,
    this.top = 60,
    this.glow = false,
  });

  final List<Widget> children;
  final Widget? action;

  /// In place of the back button (Select All, while selecting).
  final Widget? leading;

  /// Primary action pinned in thumb reach; content scrolls under it behind a fade.
  final Widget? bottom;

  /// Where [children] start, below the status bar.
  final double top;

  /// The theme's accent, softly, behind the title; it scrolls away with it.
  final bool glow;

  @override
  State<TitlePage> createState() => _TitlePageState();
}

class _TitlePageState extends State<TitlePage> {
  final _edge = ValueNotifier(false);
  final _scrolled = ValueNotifier(0.0);

  @override
  void dispose() {
    _edge.dispose();
    _scrolled.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final (children, action, bottom) = (widget.children, widget.action, widget.bottom);
    final detailRoot = SplitDetail.rootOf(context);
    final title = children.whereType<PageTitle>().firstOrNull;
    final watchEdge = watchScroll(_edge, after: title?.gone ?? 38);
    return Scaffold(
      backgroundColor: Paper.bg,
      body: Stack(
        children: [
          if (widget.glow && !Paper.eink)
            ValueListenableBuilder(
              valueListenable: _scrolled,
              builder: (context, y, glow) => Positioned(top: -y, left: 0, right: 0, height: 400, child: glow!),
              child: const AccentGlow(),
            ),
          NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.depth == 0) _scrolled.value = n.metrics.pixels;
              return watchEdge(n);
            },
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, pad.top + widget.top, 16, pad.bottom + (bottom == null ? 32 : 96)),
              children: children,
            ),
          ),
          ScrollEdge(shown: _edge, title: title?.text),
          if (widget.leading != null || !detailRoot)
            Positioned(
              top: pad.top + 6,
              left: 16,
              child:
                  widget.leading ??
                  GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).maybePop()),
            ),
          if (action != null) Positioned(top: pad.top + 6, right: 16, child: action),
          if (bottom != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Paper.bg.withValues(alpha: 0), Paper.bg],
                    stops: const [0, 0.35],
                  ),
                ),
                child: Padding(padding: EdgeInsets.fromLTRB(16, 28, 16, pad.bottom + 12), child: bottom),
              ),
            ),
        ],
      ),
    );
  }
}

/// Light in the theme's accent, brightest near the top left and gone before its edges.
class AccentGlow extends StatelessWidget {
  const AccentGlow({super.key});

  @override
  Widget build(BuildContext context) {
    final top = Paper.t.dark ? 0.30 : 0.24;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          // Beside a list it starts from the right, so it has faded before the line between them.
          center: Alignment(SplitDetail.inside(context) ? 0.7 : -0.56, -1),
          radius: 1,
          colors: [for (final a in [1, 0.62, 0.22, 0]) Paper.accent.withValues(alpha: top * a)],
          stops: const [0, 0.32, 0.66, 1],
        ),
      ),
    );
  }
}

Widget pageTitle(String text, [String? sub]) => PageTitle(text, sub);

/// A [TitlePage]'s large title; the page shows [text] inline once it scrolls away.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, this.sub, {super.key});

  /// How far the page scrolls before the title has left the screen.
  double get gone => 38;

  final String text;
  final String? sub;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: SplitDetail.rootOf(context) ? Txt.section : Txt.largeTitle),
        if (sub != null) ...[const SizedBox(height: 6), Text(sub!, style: Txt.subhead.copyWith(color: Paper.fg2))],
      ],
    ),
  );
}

Widget pageLabel(String text, {Widget? trailing}) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
  child: Row(
    children: [
      Expanded(child: Text(text, style: Txt.footnote)),
      ?trailing,
    ],
  ),
);

/// A section’s name in bold: Settings and its pages, More › Sources, Backup & Sync.
Widget pageHead(String text, {double top = 16}) => Container(
  height: 42,
  margin: EdgeInsets.only(top: top),
  padding: const EdgeInsets.symmetric(horizontal: 4),
  alignment: Alignment.centerLeft,
  child: Semantics(header: true, child: Text(text, style: Txt.headline)),
);

Widget pageNote(String text) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
  child: Text(text, style: Txt.footnote),
);

/// Hub row (Figma 7.1 More, 7.42 Settings): accent-tint icon tile, label (+ detail), value or badge, chevron.
/// Goes in a `Panel(indent: 56, radius: 20)`.
class IconRow extends StatelessWidget {
  const IconRow({
    super.key,
    required this.icon,
    this.logo,
    required this.label,
    this.detail,
    this.value,
    this.badge,
    this.trailing,
    this.color,
    this.detailColor,
    this.onTap,
    this.selected = false,
  });

  /// The row whose page fills a split view's detail side (Figma T7.42): accent tint.
  final bool selected;

  final String icon, label;

  /// In place of the icon's tile: a service's own logo, 30 square.
  final Widget? logo;
  final String? detail, value;
  final Color? detailColor;
  final int? badge;

  /// In place of the chevron (a switch, a "Clear" link).
  final Widget? trailing;

  /// Label colour for a destructive row (Erase All Data).
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: onTap != null,
    selected: selected,
    child: Pressable(
      onTap: onTap,
      highlight: Paper.selected,
      child: Container(
        color: selected ? Paper.accentTint : null,
        constraints: BoxConstraints(minHeight: detail == null ? 52 : 62),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 16, 8),
          child: Row(
            children: [
              logo ??
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(9)),
                    child: BtIcon(icon, size: 17, color: color ?? Paper.accent),
                  ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Txt.body.copyWith(color: color),
                    ),
                    if (detail != null)
                      Text(
                        detail!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Txt.footnote.copyWith(color: detailColor),
                      ),
                  ],
                ),
              ),
              if (badge case final n? when n > 0) ...[
                const SizedBox(width: 8),
                Container(
                  height: 22,
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: Paper.accent, borderRadius: BorderRadius.circular(11)),
                  child: Text('$n', style: Txt.caption.copyWith(color: Paper.onInverse)),
                ),
              ],
              const SizedBox(width: 8),
              trailing ?? rowValue(value),
            ],
          ),
        ),
      ),
    ),
  );
}
