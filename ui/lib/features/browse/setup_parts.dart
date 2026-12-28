import 'package:material_ui/material_ui.dart';

import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import 'browse.dart' show AdultLabel;

/// The parts More › Sources and its pages are made of (Claude Design "Booktale sources", v9).

/// What each ⓘ says: one sentence, then the facts behind it.
const _about = <String, (String, List<String>)>{
  'Import Books': (
    'Add book files that are already on your phone.',
    [
      'Opens EPUB, PDF, MOBI, AZW3, FB2 and DjVu.',
      'Booktale keeps its own copy, so the original file stays where it is.',
      'For Google Drive, pick it in the file window that opens.',
    ],
  ),
  'Cloud Storage': (
    'Get books from your own Dropbox or OneDrive.',
    [
      'You sign in on their page. Booktale never sees your password.',
      'Booktale only reads. It never changes or deletes your files.',
      'Only the books you pick are downloaded.',
    ],
  ),
  'Your Catalogues': (
    'A catalogue is a server that holds a book collection, often your own.',
    [
      'Works with Calibre, Kavita, Komga, BookOrbit and any OPDS address.',
      'Browse it in Booktale and download the books you want.',
      'A server at home may only answer on your home Wi‑Fi.',
    ],
  ),
  'Novel Sources': (
    'A novel source lets Booktale read one website: search it, show its novels and load chapters.',
    [
      'Each website needs its own source.',
      'They come from repositories run by the community. Booktale doesn’t make, check or host them.',
    ],
  ),
  'Installed': (
    'The novel sources you have now.',
    [
      'Tap one to change its settings or remove it.',
      'Updates fix sources when their website changes.',
      'To read from a source, open Browse.',
    ],
  ),
  'Add Novel Sources': (
    'Everything your repositories offer that you don’t have yet.',
    [
      'Install one and it appears in Browse.',
      'You can remove it at any time. Novels you added stay in your library.',
    ],
  ),
  'Repositories': (
    'A repository is a list of novel sources that someone shares with a link.',
    [
      'Adding one lets you install its sources and get their updates.',
      'Sources run inside Booktale, so add only lists from people you trust.',
    ],
  ),
  'Use This Repository': (
    'When this is off, nothing is installed or updated from this list.',
    ['Sources you already have keep working.'],
  ),
  'Signed by Owner': (
    'The owner seals the list with a key only they have.',
    [
      'If someone else ever seals it, updates stop until you decide.',
      'It shows who sends the updates, not that the sources are safe.',
    ],
  ),
  'Pin to Top': ('Keeps this source first in Browse, above the others.', []),
  'Address': ('Where this source is found.', ['Change it only if it moved to a new address.']),
  'Open Website': (
    'Opens the site inside Booktale.',
    ['Use it when the site wants you to sign in or prove you’re not a robot.'],
  ),
  'Clear Cookies': (
    'Forgets what this website stored in Booktale. It fixes most sign-in and site-check problems.',
    ['You may need to sign in to the site again.'],
  ),
  'Clear Saved Pages': (
    'Deletes the lists and novel details saved from this website, so they load fresh. Try it when a list looks old or broken.',
    ['Your library, progress and downloaded chapters stay.'],
  ),
  'User Name': ('The account Booktale signs in with on this server.', []),
  'Refresh Now': ('Checks the server for new and changed books.', ['Books you already downloaded don’t change.']),
  'Repository': ('The list this source was installed from. Its updates come from there too.', []),
};

/// ⓘ right after a name: what it is, in a card from the bottom.
class InfoButton extends StatelessWidget {
  const InfoButton(this.topic, {super.key, this.size = 18, this.height = 44});

  final String topic;
  final double size, height;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'About $topic',
    child: Pressable(
      key: Key('info-$topic'),
      onTap: () => _showAbout(context, topic),
      child: SizedBox(
        width: 44,
        height: height,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 8),
            child: BtIcon('info', size: size, color: Paper.fg2),
          ),
        ),
      ),
    ),
  );
}

Future<void> _showAbout(BuildContext context, String topic) {
  Toast.hide();
  final (text, facts) = _about[topic]!;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    sheetAnimationStyle: sheetStyle,
    backgroundColor: Colors.transparent,
    barrierColor: Paper.dim,
    builder: (context) => SafeArea(
      child: Container(
        key: const Key('about-card'),
        margin: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(32)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 11, 11, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(header: true, child: Text(topic, style: Txt.section)),
                  ),
                  Semantics(
                    button: true,
                    label: 'Close',
                    child: Pressable(
                      onTap: () => Navigator.of(context).pop(),
                      child: SizedBox.square(
                        dimension: 44,
                        child: Center(
                          child: Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: Paper.selected, shape: BoxShape.circle),
                            child: BtIcon('close', size: 14, color: Paper.fg2),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 9),
                child: Text(text, style: Txt.body),
              ),
              for (final f in facts)
                Padding(
                  padding: const EdgeInsets.only(top: 14, right: 9),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        margin: const EdgeInsets.only(top: 8, right: 12),
                        decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
                      ),
                      Expanded(child: Text(f, style: Txt.body.copyWith(color: Paper.fg2))),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A page's title with its ⓘ.
class InfoTitle extends PageTitle {
  const InfoTitle(super.text, super.sub, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // One line, a little smaller on a narrow phone: on two, the ⓘ would drift from the name.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              Text(text, style: SplitDetail.rootOf(context) ? Txt.section : Txt.largeTitle),
              InfoButton(text, size: 20),
            ],
          ),
        ),
        if (sub != null) Text(sub!, style: Txt.subhead.copyWith(color: Paper.fg2)),
      ],
    ),
  );
}

/// The top of one source's page: its logo, name, and what it is.
class LogoTitle extends PageTitle {
  const LogoTitle(super.text, super.sub, {super.key, required this.logo, this.adult = false});

  final Widget logo;
  final bool adult;

  @override
  double get gone => 98;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Column(
      children: [
        ExcludeSemantics(child: logo),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Semantics(
                header: true,
                child: Text(text, style: Txt.section, textAlign: TextAlign.center),
              ),
            ),
            if (adult) const AdultLabel(),
          ],
        ),
        const SizedBox(height: 3),
        Text(sub ?? '', style: Txt.subhead.copyWith(color: Paper.fg2), textAlign: TextAlign.center),
      ],
    ),
  );
}

/// A card of rows. [head] is a big name with its ⓘ and [state] at the right end; [label] a small gray one.
class SetupGroup extends StatelessWidget {
  const SetupGroup({super.key, this.head, this.state, this.label, this.first = false, required this.children});

  final String? head, state, label;

  /// Right under a [PageTitle], which leaves room of its own.
  final bool first;
  final List<SetupRow> children;

  @override
  Widget build(BuildContext context) {
    final near = first ? 14.0 : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (head case final h?) ...[
          SizedBox(height: 16 - near),
          SizedBox(
            height: 42,
            child: Row(
              children: [
                const SizedBox(width: 4),
                Semantics(header: true, child: Text(h, style: Txt.headline)),
                InfoButton(h, height: 42),
                Expanded(
                  child: Text(
                    state ?? '',
                    style: Txt.footnote,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ] else if (label case final l?)
          Padding(
            padding: EdgeInsets.fromLTRB(4, 26 - near, 4, 8),
            child: Semantics(header: true, child: Text(l, style: Txt.subhead.copyWith(color: Paper.fg2))),
          )
        else
          SizedBox(height: 22 - near),
        Panel(indent: children.any((r) => r.logo != null || r.icon != null) ? 56 : 16, radius: 20, children: children),
      ],
    );
  }
}

/// One row: 60 high with a second line, else 52. What it can do shows at its right end.
class SetupRow extends StatelessWidget {
  const SetupRow({
    super.key,
    required this.label,
    this.icon,
    this.logo,
    this.sub,
    this.subColor,
    this.value,
    this.color,
    this.on,
    this.info = false,
    this.adult = false,
    this.chevron = false,
    this.busy = false,
    this.done = false,
    this.action,
    this.actionKey,
    this.onAction,
    this.onTap,
  });

  final String label;
  final String? icon, sub, value;
  final Widget? logo;
  final Color? color, subColor;

  /// A switch.
  final bool? on;

  /// Has an ⓘ, under its [label].
  final bool info;
  final bool adult, chevron, busy, done;

  /// A button in the row.
  final String? action;
  final Key? actionKey;
  final VoidCallback? onAction, onTap;

  @override
  Widget build(BuildContext context) {
    final name = Text(
      label,
      style: Txt.body.copyWith(color: color),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return Semantics(
      button: onTap != null && on == null,
      child: Pressable(
        onTap: onTap,
        highlight: Paper.selected,
        child: Container(
          constraints: BoxConstraints(minHeight: sub == null ? 52 : 60),
          padding: EdgeInsets.only(left: icon == null && logo == null ? 16 : 14, right: 14),
          child: Row(
            children: [
              if (logo ?? (icon == null ? null : _tile(icon!)) case final w?) ...[w, const SizedBox(width: 12)],
              // A value is what may be long, so it takes the room its label leaves.
              if (value != null) ...[
                name,
                if (info) InfoButton(label) else const SizedBox(width: 16),
                Expanded(
                  // A long address shrinks to fit: its end is what tells it apart.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(value!, style: Txt.body.copyWith(color: Paper.fg2)),
                  ),
                ),
              ] else
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(child: name),
                          if (adult) const AdultLabel(),
                          if (info) InfoButton(label),
                        ],
                      ),
                      if (sub != null)
                        Text(
                          sub!,
                          style: Txt.footnote.copyWith(color: subColor),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
              if (on != null) ...[const SizedBox(width: 12), BtSwitch(on: on!)],
              if (busy) ...[const SizedBox(width: 12), LoadingCat.small(color: Paper.accent)],
              if (done) ...[
                const SizedBox(width: 12),
                Semantics(label: 'Done', child: BtIcon('tick', color: Paper.accent)),
              ],
              if (action != null) ...[
                const SizedBox(width: 12),
                Semantics(
                  button: true,
                  label: '$action $label',
                  excludeSemantics: true,
                  onTap: onAction,
                  child: TintButton(key: actionKey, label: action!, onTap: onAction),
                ),
              ],
              if (chevron) ...[const SizedBox(width: 8), BtIcon('chev-right', size: 15, color: Paper.fg2)],
            ],
          ),
        ),
      ),
    );
  }

  static Widget _tile(String icon) => Container(
    width: 30,
    height: 30,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(8)),
    child: BtIcon(icon, size: 17, color: Paper.accent),
  );
}

/// Ask before something is taken away or trusted. True on yes.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool destructive = true,
}) async =>
    await showDialog<bool>(
      context: context,
      animationStyle: einkStyle,
      barrierColor: Paper.dim,
      builder: (dialog) => BtAlert(
        title: title,
        message: message,
        action: action,
        actionKey: const Key('confirm-yes'),
        destructive: destructive,
        onAction: () => Navigator.of(dialog).pop(true),
      ),
    ) ??
    false;
