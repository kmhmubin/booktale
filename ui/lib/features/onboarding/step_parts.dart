import 'package:material_ui/material_ui.dart';

import '../../theme/components.dart';
import '../../theme/paper.dart';

/// A page of the first launch: a bar with Back, how far along it is and a way past; what it says, which scrolls when it
/// must; and its buttons. On a tablet and a computer all of it is a column, except a [wide] page's own slivers.
class StepPage extends StatelessWidget {
  const StepPage({
    super.key,
    this.step,
    this.skip,
    this.onSkip,
    this.back = true,
    required this.slivers,
    this.foot = const [],
    this.wide = false,
  });

  /// 1 to 3; null outside the first launch.
  final int? step;
  final String? skip;
  final VoidCallback? onSkip;
  final bool back, wide;
  final List<Widget> slivers, foot;

  static const column = 440.0;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Paper.bg,
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, pad.top + 6, 16, 6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: back
                          ? GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).maybePop())
                          : null,
                    ),
                  ),
                  if (step case final n?) _Line(n),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: skip == null ? null : StepLink(skip!, onTap: onSkip, quiet: true),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: wide ? 900 : column),
                      child: CustomScrollView(slivers: [...slivers, const SliverToBoxAdapter(child: SizedBox(height: 28))]),
                    ),
                  ),
                ),
                // What scrolls fades out above the buttons.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 28,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Paper.bg.withValues(alpha: 0), Paper.bg],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (foot.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: column),
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, pad.bottom + 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: foot,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.step);

  final int step;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Step $step of 3',
    child: Row(
      spacing: 6,
      children: [
        for (var i = 1; i <= 3; i++)
          Container(
            width: 26,
            height: 4,
            decoration: BoxDecoration(color: i <= step ? Paper.accent : Paper.sep, borderRadius: BorderRadius.circular(2)),
          ),
      ],
    ),
  );
}

/// Words that do something: in accent, or [quiet] for Not Now.
class StepLink extends StatelessWidget {
  const StepLink(this.label, {super.key, required this.onTap, this.quiet = false});

  final String label;
  final VoidCallback? onTap;
  final bool quiet;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: Txt.button.copyWith(color: quiet ? Paper.fg2 : Paper.accent),
        ),
      ),
    ),
  );
}

/// A page's title and the lines under it.
class StepWords extends StatelessWidget {
  const StepWords(this.title, {super.key, this.text, this.centre = false});

  final String title;
  final String? text;
  final bool centre;

  @override
  Widget build(BuildContext context) {
    final align = centre ? TextAlign.center : TextAlign.start;
    return Column(
      crossAxisAlignment: centre ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(title, textAlign: align, style: Txt.largeTitle.copyWith(fontSize: 28, height: 34 / 28)),
        ),
        if (text != null) ...[
          const SizedBox(height: 10),
          Text(text!, textAlign: align, style: Txt.body.copyWith(color: Paper.fg2, height: 23 / 16)),
        ],
      ],
    );
  }
}
