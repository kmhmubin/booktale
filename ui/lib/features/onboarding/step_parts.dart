import 'dart:io';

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
    this.banner,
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

  /// Drawn over the whole width, above the column.
  final Widget? banner;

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
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final side = ((box.maxWidth - (wide ? 900 : column)) / 2).clamp(0.0, double.infinity);
                      return CustomScrollView(
                        slivers: [
                          // A tall tablet: not all of it at the very top.
                          if (!wide && box.maxHeight > 760) SliverToBoxAdapter(child: SizedBox(height: box.maxHeight * 0.1)),
                          if (banner != null) SliverToBoxAdapter(child: banner),
                          for (final s in slivers) SliverPadding(padding: EdgeInsets.symmetric(horizontal: side), sliver: s),
                          const SliverToBoxAdapter(child: SizedBox(height: 28)),
                        ],
                      );
                    },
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
  const StepWords(this.title, {super.key, this.text, this.centre = false, this.large = false});

  final String title;
  final String? text;
  final bool centre, large;

  @override
  Widget build(BuildContext context) {
    final align = centre ? TextAlign.center : TextAlign.start;
    return Column(
      crossAxisAlignment: centre ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(title, textAlign: align, style: large ? Txt.largeTitle.copyWith(fontSize: 34, height: 40 / 34) : Txt.largeTitle.copyWith(fontSize: 26, height: 32 / 26)),
        ),
        if (text != null) ...[
          const SizedBox(height: 10),
          Text(text!, textAlign: align, style: Txt.body.copyWith(color: Paper.fg2, height: 23 / 16)),
        ],
      ],
    );
  }
}

/// Folders of books are for Android and computers; an iPhone hands over files one by one.
bool get canPickFolder => !Platform.isIOS;

/// Choose Folder and Choose Files Instead, or the files alone where there are no folders. [busy]: files are being added.
List<Widget> folderButtons({required bool busy, required VoidCallback onFolder, required VoidCallback onFiles}) => [
  if (canPickFolder) PillButton(key: const Key('ob-next'), label: 'Choose Folder', height: 52, onTap: busy ? null : onFolder),
  if (canPickFolder)
    SoftButton(key: const Key('ob-files'), label: busy ? 'Adding Your Books' : 'Choose Files Instead', onTap: busy ? null : onFiles)
  else
    PillButton(key: const Key('ob-files'), label: busy ? 'Adding Your Books' : 'Choose Files', height: 52, onTap: busy ? null : onFiles),
];

/// A folder with books looking out of it.
class FolderArt extends StatelessWidget {
  const FolderArt({super.key});

  @override
  Widget build(BuildContext context) {
    Widget book(String title, Color color, double left, double top, double turn, {bool right = false}) => Positioned(
      left: left,
      top: top,
      width: 88,
      height: 120,
      child: Transform.rotate(
        angle: turn,
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), boxShadow: Paper.coverShadow),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              color: color,
              padding: const EdgeInsets.all(10),
              alignment: right ? Alignment.topRight : Alignment.topLeft,
              child: Text(
                title,
                textScaler: TextScaler.noScaling, // a picture
                style: Txt.novelTitleS.copyWith(color: const Color(0xFFFFFDF8), fontSize: 14, height: 1.2),
              ),
            ),
          ),
        ),
      ),
    );
    return ExcludeSemantics(
      child: Center(
        child: Container(
          width: 220,
          height: 216,
          margin: const EdgeInsets.only(top: 20),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(left: 10, top: 36, child: _piece(92, 60, const Color(0xFFB9693F), 14)),
              Positioned(left: 10, right: 10, top: 52, bottom: 0, child: _piece(null, null, const Color(0xFFB9693F), 18)),
              book('Tide', const Color(0xFF2C6E74), 14, 24, -0.16),
              book('Ember', const Color(0xFF9C4128), 118, 24, 0.16, right: true),
              book('Hollow Star', const Color(0xFF16305C), 66, 0, 0),
              Positioned(
                left: 0,
                right: 0,
                top: 104,
                bottom: 0,
                child: Container(
                  decoration: const BoxDecoration(
                    borderRadius: BorderRadius.vertical(top: Radius.circular(16), bottom: Radius.circular(22)),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFFDB9467), Color(0xFFCC7F52)],
                    ),
                    boxShadow: [
                      BoxShadow(color: Color(0x403C1E0A), blurRadius: 14, offset: Offset(0, -4), spreadRadius: -6),
                      BoxShadow(color: Color(0x553C1E0A), blurRadius: 24, offset: Offset(0, 16), spreadRadius: -14),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _piece(double? w, double? h, Color color, double r) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(r)),
  );
}
