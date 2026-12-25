import 'package:material_ui/material_ui.dart';

import '../features/browse/browse.dart' show openInBrowser;
import 'components.dart';
import 'paper.dart';

/// A question and its answer, with an optional link under the answer.
typedef Faq = ({String q, String a, String? link, String? url});

Faq faq(String q, String a, {String? link, String? url}) => (q: q, a: a, link: link, url: url);

/// One setup step: what to do, how, and an optional link that does it.
typedef SetupStep = ({String title, String body, String? link, String? url});

SetupStep step(String title, String body, {String? link, String? url}) =>
    (title: title, body: body, link: link, url: url);

Widget _link(String label, String url) => GestureDetector(
  onTap: () => openInBrowser(url),
  child: Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: Txt.footnote.copyWith(color: Paper.accent)),
        const SizedBox(width: 4),
        BtIcon('external', size: 14, color: Paper.accent),
      ],
    ),
  ),
);

/// FAQ (Tachimanga-style help on setup screens): questions that open one at a time, closed to start.
class FaqList extends StatefulWidget {
  const FaqList({super.key, required this.items, this.color});

  final List<Faq> items;

  /// Panel fill ([Paper.selected] inside a sheet).
  final Color? color;

  @override
  State<FaqList> createState() => _FaqListState();
}

class _FaqListState extends State<FaqList> {
  int? _open;

  @override
  Widget build(BuildContext context) => Panel(
    indent: 16,
    color: widget.color,
    children: [
      for (final (i, f) in widget.items.indexed)
        GestureDetector(
          key: Key('faq-$i'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _open = _open == i ? null : i),
          child: Semantics(
            button: true,
            expanded: _open == i,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(f.q, style: Txt.body)),
                      const SizedBox(width: 8),
                      BtIcon(_open == i ? 'chev-up' : 'chev-down', size: 16, color: Paper.fg2),
                    ],
                  ),
                  animatedSize(
                    duration: Motion.quick,
                    alignment: Alignment.topCenter,
                    child: _open != i
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(f.a, style: Txt.subhead.copyWith(color: Paper.fg2)),
                                if (f.link != null && f.url != null) _link(f.link!, f.url!),
                              ],
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

/// Numbered setup steps, each with what to tap and an optional link straight to that screen.
class StepList extends StatelessWidget {
  const StepList({super.key, required this.steps, this.color});

  final List<SetupStep> steps;
  final Color? color;

  @override
  Widget build(BuildContext context) => Panel(
    indent: 52,
    color: color,
    children: [
      for (final (i, s) in steps.indexed)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 24,
                height: 24,
                margin: const EdgeInsets.only(right: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
                child: Text(
                  '${i + 1}',
                  style: Txt.footnote.copyWith(color: Paper.accent, fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)]),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title, style: Txt.body),
                    const SizedBox(height: 2),
                    Text(s.body, style: Txt.subhead.copyWith(color: Paper.fg2)),
                    if (s.link != null && s.url != null) _link(s.link!, s.url!),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

/// The one place a screen's long help lives (HIG: the page keeps its controls and a short footer; the
/// detail is a tap away, never shown twice). Setup steps first when there are any, then questions.
Future<void> showHelp(
  BuildContext context,
  String title, {
  List<SetupStep> steps = const [],
  String stepsLabel = 'Get a Key',
  List<Faq> faq = const [],
}) => showBtSheet<void>(
  context,
  title: title,
  maxHeight: 0.85,
  builder: (context, _) => SingleChildScrollView(
    key: const Key('help-sheet'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (steps.isNotEmpty) ...[
          _sheetLabel(stepsLabel, first: true),
          StepList(key: const Key('help-steps'), steps: steps, color: Paper.selected),
        ],
        if (faq.isNotEmpty) ...[
          _sheetLabel('Questions', first: steps.isEmpty),
          FaqList(key: const Key('help-faq'), items: faq, color: Paper.selected),
        ],
      ],
    ),
  ),
);

Widget _sheetLabel(String text, {bool first = false}) => Padding(
  padding: EdgeInsets.fromLTRB(4, first ? 0 : 18, 4, 8),
  child: Text(text, style: Txt.footnote),
);

/// Nav-bar ? for a [TitlePage]: opens [showHelp]. [quiet] drops the glass, for a page with a main button beside it.
Widget helpButton(
  BuildContext context,
  String title, {
  List<SetupStep> steps = const [],
  String stepsLabel = 'Get a Key',
  List<Faq> faq = const [],
  bool quiet = false,
}) {
  void open() => showHelp(context, title, steps: steps, stepsLabel: stepsLabel, faq: faq);
  if (!quiet) return GlassButton(key: const Key('help'), icon: 'help', label: 'Help', onTap: open);
  return Semantics(
    button: true,
    label: 'Help',
    child: Pressable(
      key: const Key('help'),
      onTap: open,
      child: SizedBox.square(dimension: 44, child: Center(child: BtIcon('help', color: Paper.fg2))),
    ),
  );
}

/// Inline link under a field, for the question the field raises ("Don't have a key?"): opens [showHelp].
Widget helpLink(
  BuildContext context,
  String text,
  String title, {
  Key? key,
  List<SetupStep> steps = const [],
  List<Faq> faq = const [],
}) => GestureDetector(
  key: key,
  behavior: HitTestBehavior.opaque,
  onTap: () => showHelp(context, title, steps: steps, faq: faq),
  child: Padding(
    padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
    child: Text(text, style: Txt.footnote.copyWith(color: Paper.accent)),
  ),
);
