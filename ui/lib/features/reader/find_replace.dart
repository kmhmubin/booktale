import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// Find & Replace: a novel's own rules, used wherever its text is shown, searched or read aloud.
class FindReplacePage extends StatefulWidget {
  const FindReplacePage({super.key, required this.bookId, required this.title});

  final int bookId;
  final String title;

  /// True when the rules are different afterwards.
  static Future<bool> open(BuildContext context, {required int bookId, required String title}) async {
    Future<String> now() async => [for (final r in await novelRules(bookId: bookId)) '${r.find}\n${r.replace}'].join('\n');
    final before = await now();
    if (!context.mounted) return false;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => FindReplacePage(bookId: bookId, title: title)),
    );
    return await now() != before;
  }

  @override
  State<FindReplacePage> createState() => _FindReplacePageState();
}

class _FindReplacePageState extends State<FindReplacePage> {
  List<ReplaceRule>? _rules;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await novelRules(bookId: widget.bookId);
    if (mounted) setState(() => _rules = r);
  }

  Future<void> _save(List<ReplaceRule> rules) async {
    try {
      await setNovelRules(bookId: widget.bookId, rules: rules);
    } catch (e) {
      if (mounted) Toast.show(context, '$e', icon: 'alert');
    }
    await _load();
  }

  Future<void> _delete(ReplaceRule rule) async {
    final before = _rules!;
    await _save([...before]..remove(rule));
    if (mounted) Toast.show(context, l10n.ruleDeleted, icon: 'delete', undo: () => _save(before));
  }

  /// Add a rule, or change [old] in its place.
  Future<void> _edit([ReplaceRule? old]) async {
    final find = TextEditingController(text: old?.find);
    final to = TextEditingController(text: old?.replace);
    Future<void> done(BuildContext context) async {
      // ponytail: spaces at the ends are dropped, because keyboards add one after a suggestion and nothing would match.
      final rule = ReplaceRule(find: find.text.trim(), replace: to.text.trim());
      if (rule.find.isEmpty) return;
      Navigator.of(context).pop();
      await _save([
        for (final r in _rules!)
          if (r == old) rule else if (r.find != rule.find) r,
        if (old == null) rule,
      ]);
    }

    Widget field(BuildContext context, String label, Key key, TextEditingController text, {bool last = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 6), child: Text(label, style: Txt.footnote)),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: Palette.of(context).fill, borderRadius: BorderRadius.circular(14)),
          child: TextField(
            key: key,
            controller: text,
            autofocus: !last,
            autocorrect: false,
            textInputAction: last ? TextInputAction.done : TextInputAction.next,
            onSubmitted: last ? (_) => done(context) : null,
            style: Txt.body,
            cursorColor: Paper.accent,
            decoration: InputDecoration(
              border: InputBorder.none,
              isDense: true,
              hintText: last ? l10n.leaveEmptyToRemove : null,
              hintStyle: Txt.body.copyWith(color: Paper.fg2),
            ),
          ),
        ),
      ],
    );

    await showBtSheet<void>(
      context,
      title: old == null ? l10n.addRule : l10n.editRule,
      confirmKey: const Key('rule-done'),
      onConfirm: done,
      builder: (context, _) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            field(context, l10n.findLabel, const Key('rule-find'), find),
            const SizedBox(height: 6),
            field(context, l10n.replaceWithLabel, const Key('rule-replace'), to, last: true),
          ],
        ),
      ),
    );
  }

  Widget _row(int i, ReplaceRule r) => Row(
    children: [
      Expanded(
        child: Semantics(
          button: true,
          child: Pressable(
            key: Key('rule-$i'),
            onTap: () => _edit(r),
            highlight: Palette.of(context).fill,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 0, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.find, maxLines: 2, overflow: TextOverflow.ellipsis, style: Txt.body),
                  Text(
                    '→ ${r.replace.isEmpty ? l10n.removedText : r.replace}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.footnote,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      Semantics(
        button: true,
        label: l10n.deleteRule,
        child: GestureDetector(
          key: Key('rule-delete-$i'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _delete(r),
          child: SizedBox.square(dimension: 52, child: Center(child: BtIcon('close', size: 16, color: Paper.fg2))),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final rules = _rules;
    return TitlePage(
      key: const Key('find-replace'),
      bottom: rules == null
          ? null
          : PillButton(key: const Key('rule-add'), label: l10n.addRule, padding: 14, onTap: _edit),
      children: [
        pageTitle(l10n.findReplace, l10n.findReplaceAbout),
        if (rules != null && rules.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 18),
            child: Text(l10n.findReplaceEmpty, style: Txt.body.copyWith(color: Paper.fg2)),
          ),
        if (rules != null && rules.isNotEmpty) Panel(indent: 16, children: [for (final (i, r) in rules.indexed) _row(i, r)]),
        pageNote(l10n.findReplaceNote),
      ],
    );
  }
}
