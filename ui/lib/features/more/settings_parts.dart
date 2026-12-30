import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/downloads.dart' show DownloadPrefs;
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// The parts every Settings page is made of, so their rows, cards, gaps and movement are the same everywhere.

/// Between two cards with no heading.
const cardGap = SizedBox(height: 20);

/// Before a card that deletes something: it stands alone.
const deleteGap = SizedBox(height: 32);

/// A card of rows; [icons] when its rows start with an icon tile.
Widget card(List<Widget> rows, {bool icons = false}) => Panel(indent: icons ? 56 : 16, radius: 20, children: rows);

/// A sideways row that runs to the page's edges, past its 16 margins.
class EdgeToEdge extends StatelessWidget {
  const EdgeToEdge({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => OverflowBox(
      minWidth: box.maxWidth + 32,
      maxWidth: box.maxWidth + 32,
      fit: OverflowBoxFit.deferToChild,
      child: child,
    ),
  );
}

/// Label (+ one line under it) and a switch; the whole row toggles.
class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.label, required this.on, required this.onTap, this.detail});

  final String label;
  final String? detail;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    toggled: on,
    child: Pressable(
      onTap: onTap,
      highlight: Palette.of(context).fill,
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
                    Text(label, style: Txt.body),
                    if (detail != null) Text(detail!, style: Txt.footnote),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              BtSwitch(on: on),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A row that picks one of a few [options] from a menu at the row. Menu rows get the key `<keys>-<value>`.
class PickRow<T> extends StatelessWidget {
  const PickRow({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onPick,
    this.keys,
    this.shown,
    this.width = 220,
  });

  final String label;
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onPick;
  final String? keys;

  /// Shown on the row when it differs from the option's own words.
  final String? shown;
  final double width;

  @override
  Widget build(BuildContext context) => OptionRow(
    label: label,
    trailing: rowValue(shown ?? options.where((o) => o.$1 == value).firstOrNull?.$2, menu: true),
    onTap: () async {
      // A record, so a null choice ("All Novels") isn't taken for closing the menu.
      final v = await showPopover<(T,)>(
        context,
        anchor: rectOf(context),
        width: width,
        items: (context) => [
          for (final (v, name) in options)
            MenuRow(
              key: keys == null ? null : Key('$keys-$v'),
              label: name,
              trailing: v == value ? BtIcon('tick', size: 18, color: Paper.accent) : null,
              onTap: () => Navigator.of(context).pop((v,)),
            ),
        ],
      );
      if (v != null) onPick(v.$1);
    },
  );
}

/// Rows that only matter while the row above them is on: they slide open under it and shut again.
class SlideOpen extends StatefulWidget {
  const SlideOpen({super.key, required this.open, required this.children, this.indent = 16});

  final bool open;
  final List<Widget> children;

  /// Where the line above each row starts.
  final double indent;

  @override
  State<SlideOpen> createState() => _SlideOpenState();
}

class _SlideOpenState extends State<SlideOpen> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, value: widget.open ? 1 : 0);

  @override
  void didUpdateWidget(SlideOpen old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    final to = widget.open ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context) || Motion.drop == Duration.zero) {
      _c.value = to;
    } else {
      _c.animateWith(EvenSteps(_c.value, to, Motion.drop, curve: Motion.glide)); // from wherever it is now
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in widget.children) ...[
          Container(
            height: 1,
            margin: EdgeInsets.only(left: widget.indent),
            color: Palette.of(context).sep,
          ),
          row,
        ],
      ],
    ),
    // Shut, the rows are gone for touch and screen readers too.
    builder: (context, rows) => !widget.open && _c.value <= 0
        ? const SizedBox(width: double.infinity)
        : ClipRect(
            child: Align(alignment: Alignment.topCenter, heightFactor: _c.value.clamp(0.0, 1.0), child: rows),
          ),
  );
}

/// One choice, a theme or an app icon: its picture, ringed and ticked when picked, and its name under it.
class PickTile extends StatelessWidget {
  const PickTile({
    super.key,
    required this.label,
    required this.on,
    required this.radius,
    required this.onTap,
    required this.child,
    this.onLongPress,
  });

  final String label;
  final bool on;
  final double radius;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: on,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    onLongPress: onLongPress,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: Motion.quick,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius + 4),
                  border: Border.all(color: Paper.accent.withValues(alpha: on ? 1 : 0), width: 2),
                ),
                child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: child),
              ),
              Positioned(
                top: -3,
                right: -3,
                child: AnimatedOpacity(
                  opacity: on ? 1 : 0,
                  duration: Motion.quick,
                  child: Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Paper.accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Paper.panel, width: 2),
                    ),
                    child: BtIcon('tick', size: 14, color: Paper.onInverse),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          FittedBox(
            fit: BoxFit.scaleDown, // "Clean White" and large text stay whole
            child: Text(
              label,
              style: Txt.subhead.copyWith(
                color: on ? Paper.fg : Paper.fg2,
                fontWeight: on ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

extension DownloadPrefsCopy on DownloadPrefs {
  DownloadPrefs copy({
    bool? wifiOnly,
    int? parallel,
    bool? deleteRead,
    bool? autoNew,
    int? Function()? autoShelf,
    bool? notifyDone,
  }) => DownloadPrefs(
    pausedAll: pausedAll,
    paused: paused,
    wifiOnly: wifiOnly ?? this.wifiOnly,
    parallel: parallel ?? this.parallel,
    deleteRead: deleteRead ?? this.deleteRead,
    autoNew: autoNew ?? this.autoNew,
    autoShelf: autoShelf != null ? autoShelf() : this.autoShelf,
    notifyDone: notifyDone ?? this.notifyDone,
  );
}
