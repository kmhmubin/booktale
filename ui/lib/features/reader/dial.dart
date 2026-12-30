import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import 'appearance.dart' show ReaderSettingsCopy;

/// A number the reader sets with a slider: its range, its usual value, and how it reads.
class DialSpec {
  const DialSpec(this.id, this.label, this.min, this.max, this.step, this.normal, this.show, this.get, this.set);

  final String id, label;
  final double min, max, step, normal;
  final String Function(double) show;
  final double Function(ReaderSettings) get;
  final ReaderSettings Function(ReaderSettings, double) set;
}

String _percent(double v) => '${_plain(v)}%';
String _plain(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

final textSizeDial = DialSpec(
  'size', 'Text Size', 70, 200, 5, 100, _percent,
  (s) => (s.textScale * 100).roundToDouble(), (s, v) => s.copy(textScale: v / 100),
);
final spacingDials = [
  DialSpec('line', 'Line Spacing', 1.2, 2.2, 0.05, 1.6, _plain, (s) => s.lineSpacing, (s, v) => s.copy(lineSpacing: v)),
  DialSpec('margins', 'Margins', 8, 48, 2, 24, _plain, (s) => s.margins, (s, v) => s.copy(margins: v)),
  DialSpec(
    'paragraph', 'Paragraph Spacing', 0, 40, 2, 16, _plain,
    (s) => s.paragraphSpacing, (s, v) => s.copy(paragraphSpacing: v),
  ),
  DialSpec('word', 'Word Spacing', -10, 30, 1, 0, _percent, (s) => s.wordSpacing, (s, v) => s.copy(wordSpacing: v)),
  DialSpec('letter', 'Letter Spacing', -3, 8, 0.5, 0, _percent, (s) => s.letterSpacing, (s, v) => s.copy(letterSpacing: v)),
];
final warmthDial = DialSpec(
  'warmth', 'Night Warmth', 0, 100, 5, 0, (v) => v == 0 ? 'Off' : _percent(v),
  (s) => (s.warmth * 100).roundToDouble(), (s, v) => s.copy(warmth: v / 100),
);

/// A slider that is the whole row (after dialkit.dev): name and value inside it, the row filling as the value grows.
/// Tap or drag anywhere. The usual value sits in the middle and holds the finger a little.
class Dial extends StatefulWidget {
  const Dial(this.spec, {super.key, required this.settings, required this.onChanged, required this.onDone});

  final DialSpec spec;
  final ReaderSettings settings;

  /// While the finger moves, to show it at once; then [onDone] when it lifts, to save it.
  final ValueChanged<double> onChanged, onDone;

  @override
  State<Dial> createState() => _DialState();
}

class _DialState extends State<Dial> {
  double? _value; // while a finger is on it
  var _held = false, _dragging = false;

  DialSpec get _d => widget.spec;
  double get _now => _value ?? _d.get(widget.settings).clamp(_d.min, _d.max);

  /// The usual value is in the middle, unless it is the lowest one.
  bool get _centred => _d.normal > _d.min;

  double _place(double v) => !_centred
      ? (v - _d.min) / (_d.max - _d.min)
      : v < _d.normal
      ? (v - _d.min) / (_d.normal - _d.min) / 2
      : 0.5 + (v - _d.normal) / (_d.max - _d.normal) / 2;

  double _at(double f) => !_centred
      ? _d.min + f * (_d.max - _d.min)
      : f < 0.5
      ? _d.min + f * 2 * (_d.normal - _d.min)
      : _d.normal + (f - 0.5) * 2 * (_d.max - _d.normal);

  double _step(double v) =>
      double.parse((_d.min + ((v - _d.min) / _d.step).round() * _d.step).clamp(_d.min, _d.max).toStringAsFixed(2));

  void _put(double x, double width) {
    final f = (x / width).clamp(0.0, 1.0);
    final v = _centred && (f - 0.5).abs() < 0.02 ? _d.normal : _step(_at(f));
    if (v == _now) return;
    if (v == _d.normal) Haptic.tick();
    setState(() => _value = v);
    widget.onChanged(v);
  }

  void _lift() {
    final v = _value;
    if (v != null) widget.onDone(v);
    setState(() {
      _value = null;
      _held = _dragging = false;
    });
  }

  void _nudge(int steps) {
    final v = _step(_now + steps * _d.step);
    if (v == _now) return;
    widget.onChanged(v);
    widget.onDone(v);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final style = Txt.body.copyWith(color: p.fg, height: 22 / 16);
    final value = _d.show(_now);
    final scaler = MediaQuery.textScalerOf(context);
    double wide(String text) {
      final t = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final w = t.width;
      t.dispose();
      return w;
    }

    return Semantics(
      slider: true,
      label: _d.label,
      value: value,
      increasedValue: _d.show(_step(_now + _d.step)),
      decreasedValue: _d.show(_step(_now - _d.step)),
      onIncrease: () => _nudge(1),
      onDecrease: () => _nudge(-1),
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          final x = _place(_now) * width - 9;
          final move = _dragging || still ? Duration.zero : Motion.drop;
          // The handle hides under the words rather than over them.
          final handle = x > 16 + wide(_d.label) + 8 && x < width - 16 - wide(value) - 10;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _held = true),
            onTapUp: (e) {
              _put(e.localPosition.dx, width);
              _lift();
            },
            onTapCancel: () {
              if (!_dragging) setState(() => _held = false);
            },
            onHorizontalDragStart: (_) => setState(() => _held = _dragging = true),
            onHorizontalDragUpdate: (e) => _put(e.localPosition.dx, width),
            onHorizontalDragEnd: (_) => _lift(),
            onHorizontalDragCancel: () {
              if (_dragging) _lift();
            },
            child: SizedBox(
              height: scaler.scale(22) + 30,
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  AnimatedPositioned(
                    duration: move,
                    curve: Motion.glide,
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: _place(_now) * width,
                    child: AnimatedContainer(
                      duration: Motion.quick,
                      color: p.accent.withValues(alpha: _held ? 0.28 : 0.17),
                    ),
                  ),
                  Positioned.fill(
                    child: AnimatedOpacity(
                      duration: Motion.quick,
                      opacity: _held ? 1 : 0,
                      child: Stack(
                        children: [
                          for (var i = 1; i < 10; i++)
                            Align(
                              alignment: Alignment(i / 5 - 1, 0),
                              child: Container(width: 1, height: 8, color: p.fg.withValues(alpha: 0.28)),
                            ),
                        ],
                      ),
                    ),
                  ),
                  AnimatedPositioned(
                    duration: move,
                    curve: Motion.glide,
                    left: x,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: AnimatedOpacity(
                        duration: Motion.quick,
                        opacity: handle ? 1 : 0,
                        child: Container(
                          width: 3,
                          height: 22,
                          decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(2)),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(child: Text(_d.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
                          Text(value, style: style.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                        ],
                      ),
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
