import 'dart:async';

import 'package:flutter/widgets.dart';

import 'components.dart' show Haptic;

/// Holding − or + keeps stepping, like a volume button.
class HoldRepeat extends StatefulWidget {
  const HoldRepeat({super.key, required this.onStep, required this.child});

  final VoidCallback onStep;
  final Widget child;

  @override
  State<HoldRepeat> createState() => _HoldRepeatState();
}

class _HoldRepeatState extends State<HoldRepeat> {
  Timer? _timer;

  void _stop() => _timer?.cancel();

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPressStart: (_) => _timer = Timer.periodic(const Duration(milliseconds: 140), (_) {
      Haptic.tick(); // a tick per step while held
      widget.onStep();
    }),
    onLongPressEnd: (_) => _stop(),
    onLongPressCancel: _stop,
    child: widget.child,
  );
}
