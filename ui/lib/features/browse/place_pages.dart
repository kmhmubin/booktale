import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/catalog.dart';
import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover, openBook;
import '../library/spines.dart';
import 'browse.dart' show FeedGrid, InLibraryBadge;
import 'novel_page.dart' show Synopsis;
import 'places.dart';

/// Cloud & Catalogues (Claude Design "Booktale sources", v5): the cards in Browse › Sources, connecting a place, and
/// looking through its books.

Future<T?> _push<T>(BuildContext context, Widget page, {bool step = false}) {
  // A search's keyboard doesn't come back with its page.
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(context).push<T>(
    MaterialPageRoute<T>(
      settings: step ? const RouteSettings(name: _step) : null,
      builder: (_) => page,
    ),
  );
}

/// The pages of adding a place: gone once it is added, so Back returns to where Add was tapped.
const _step = 'add-place';

void _enter(NavigatorState nav, Widget page) => nav
    .pushAndRemoveUntil(MaterialPageRoute<void>(builder: (_) => page), (r) => r.isFirst || r.settings.name != _step)
    .ignore();

Future<void> openPlace(BuildContext context, Place p) =>
    p.locked ? _reconnect(context, p) : _push(context, p.kind.cloud ? FolderPage(place: p) : CataloguePage(place: p));

Future<void> addPlace(BuildContext context) => _push(context, const AddPlacePage(), step: true);

Future<void> _reconnect(BuildContext context, Place p) =>
    p.kind.cloud ? showCloudSheet(context, p.kind, place: p) : _push(context, ConnectPage(kind: p.kind, place: p));

/// Refresh, Edit and Remove for a place: held on its card, and its page's ⋯.
Future<void> placeMenu(
  BuildContext context,
  Place p,
  Rect anchor, {
  Widget? lifted,
  VoidCallback? onRefresh,
}) async {
  final v = await showPopover<String>(
    context,
    anchor: anchor,
    dim: lifted != null,
    lifted: lifted,
    items: (context) => [
      if (!p.kind.cloud && !p.locked)
        MenuRow(
          key: const Key('place-refresh'),
          label: 'Refresh',
          icon: 'refresh',
          onTap: () => Navigator.of(context).pop('refresh'),
        ),
      if (!p.kind.cloud || p.locked)
        MenuRow(
          key: const Key('place-edit'),
          label: p.kind.cloud ? 'Sign In Again' : 'Edit',
          icon: p.kind.cloud ? 'key' : 'pen',
          onTap: () => Navigator.of(context).pop('edit'),
        ),
      if (!p.kind.cloud || p.locked) const MenuGap(),
      MenuRow(
        key: const Key('place-remove'),
        label: 'Remove',
        icon: 'delete',
        color: Paper.danger,
        onTap: () => Navigator.of(context).pop('remove'),
      ),
    ],
  );
  if (!context.mounted) return;
  switch (v) {
    case 'refresh':
      onRefresh != null ? onRefresh() : await _refresh(context, p);
    case 'edit':
      await _reconnect(context, p);
    case 'remove':
      await _remove(context, p);
  }
}

Future<void> _refresh(BuildContext context, Place p) async {
  try {
    await Places.refresh(p);
    if (context.mounted) Toast.show(context, '${p.name} is up to date', icon: 'tick');
  } on PlaceProblem catch (e) {
    if (context.mounted) Toast.show(context, problemText(e), icon: 'wifi-off');
  }
}

Future<void> _remove(BuildContext context, Place p) => showDialog<void>(
  context: context,
  barrierColor: Paper.dim,
  builder: (dialog) => BtAlert(
    title: 'Remove ${p.name}?',
    message: 'Your downloaded books stay in your library.',
    action: 'Remove',
    actionKey: const Key('place-remove-yes'),
    destructive: true,
    onAction: () async {
      Navigator.of(dialog).pop();
      await Places.remove(p);
    },
  ),
);

String problemText(PlaceProblem e) => switch (e) {
  PlaceProblem.signIn => 'That user name or password didn’t work.',
  PlaceProblem.noAnswer => 'No answer. Check the address, and that this phone is on the same Wi‑Fi.',
  PlaceProblem.notCatalogue => 'This address answered, but it isn’t a catalogue. Check it and try again.',
  PlaceProblem.server => 'The server had a problem. Try again in a moment.',
};

// ---- Browse › Sources

/// "Cloud & Catalogues", "Novel Sources": a section's name and its one action.
class SourcesHead extends StatelessWidget {
  const SourcesHead(this.title, {super.key, this.action, this.actionKey, this.onTap});

  final String title;
  final String? action;
  final Key? actionKey;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: Row(
      children: [
        const SizedBox(width: 4),
        Expanded(
          child: Semantics(header: true, child: Text(title, style: Txt.section)),
        ),
        if (action != null)
          Semantics(
            button: true,
            child: Pressable(
              key: actionKey,
              onTap: onTap,
              child: Container(
                height: 44,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(action!, style: Txt.button.copyWith(color: Paper.accent)),
              ),
            ),
          ),
      ],
    ),
  );
}

List<BoxShadow> get _cardShadow => Paper.t.dark
    ? const [BoxShadow(color: Color(0x14FFFFFF), spreadRadius: 0.5)]
    : const [BoxShadow(color: Color(0x244F3D1F), offset: Offset(0, 1), blurRadius: 4)];

/// The Cloud & Catalogues half of Browse › Sources, in a list padded 16 at the sides.
class PlacesSection extends StatefulWidget {
  const PlacesSection({super.key});

  @override
  State<PlacesSection> createState() => _PlacesSectionState();
}

class _PlacesSectionState extends State<PlacesSection> {
  var _cloud = false;

  @override
  void initState() {
    super.initState();
    Places.look().ignore();
    Places.kinds().then((k) {
      if (mounted && k.any((k) => k.cloud)) setState(() => _cloud = true);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Places.changed,
    builder: (context, _) {
      final places = Places.list;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SourcesHead(
            'Cloud & Catalogues',
            action: places.isEmpty ? null : 'Add',
            actionKey: const Key('place-add'),
            onTap: () => addPlace(context),
          ),
          const SizedBox(height: 2),
          if (places.isEmpty) _first(context) else _cards(places),
          SizedBox(height: places.isEmpty ? 10 : 14),
        ],
      );
    },
  );

  Widget _cards(List<Place> places) => LayoutBuilder(
    builder: (context, box) {
      // Tall enough for the reader's text size.
      final text = MediaQuery.textScalerOf(context);
      final height = 122 + 10 + text.scale(20) + text.scale(18) + 12;
      return SizedBox(
        height: height,
        child: OverflowBox(
          maxWidth: box.maxWidth + 32, // cards scroll to the screen's edges
          child: ListView.separated(
            key: const Key('places'),
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: places.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) => PlaceCard(places[i], key: Key('place-${places[i].id}')),
          ),
        ),
      );
    },
  );

  Widget _first(BuildContext context) => Container(
    key: const Key('places-first'),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16), boxShadow: _cardShadow),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ShelfWall(
          height: 136,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: EdgeInsets.only(left: 13),
              // Shrinks a little on a narrow phone, so the last book isn't cut.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: EdgeInsets.only(right: 14), // the leaning one's
                  child: SpineRow([98, 104, 92, 100, 96, 106, 90, 99, 95, 102, 88], lean: true),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Keep books somewhere else?', style: Txt.headline),
              const SizedBox(height: 4),
              Text(
                _cloud
                    ? 'Connect Calibre, Kavita, Komga, BookOrbit, Dropbox or OneDrive, and read them here.'
                    : 'Connect Calibre, Kavita, Komga, BookOrbit or another catalogue, and read them here.',
                style: _help,
              ),
              const SizedBox(height: 14),
              PillButton(
                key: const Key('place-add'),
                label: _cloud ? 'Add Cloud or Catalogue' : 'Add a Catalogue',
                onTap: () => addPlace(context),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Help text under a headline: 14 on 20.
TextStyle get _help => Txt.subhead.copyWith(height: 20 / 14, color: Paper.fg2);

class PlaceCard extends StatelessWidget {
  const PlaceCard(this.place, {super.key});

  final Place place;

  @override
  Widget build(BuildContext context) {
    final off = place.offline != null || place.locked;
    final face = Container(
      width: 160,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16), boxShadow: _cardShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              ShelfWall(height: 122, child: PlaceArtView(place)),
              if (off)
                Positioned(
                  left: 8,
                  top: 8,
                  child: Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: Paper.panel, shape: BoxShape.circle),
                    child: BtIcon(place.locked ? 'key' : 'wifi-off', size: 16, color: Paper.danger),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(place.name, style: Txt.button, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  place.line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Txt.footnote.copyWith(color: off ? Paper.danger : Paper.fg2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: true,
      label: '${place.name}, ${place.line}',
      excludeSemantics: true,
      child: Pressable(
        onTap: () => openPlace(context, place),
        onLongPress: () => placeMenu(
          context,
          place,
          rectOf(context),
          lifted: Transform.scale(
            scale: 1.035,
            child: Material(type: MaterialType.transparency, child: face),
          ),
        ),
        child: face,
      ),
    );
  }
}

/// Cloud & Catalogues in More › Sources: every place, and adding one.
class PlacesPanel extends StatefulWidget {
  const PlacesPanel({super.key});

  @override
  State<PlacesPanel> createState() => _PlacesPanelState();
}

class _PlacesPanelState extends State<PlacesPanel> {
  @override
  void initState() {
    super.initState();
    Places.look().ignore();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Places.changed,
    builder: (context, _) => Panel(
      indent: 56,
      radius: 20,
      children: [
        for (final p in Places.list)
          IconRow(
            key: Key('manage-${p.id}'),
            icon: p.kind.icon,
            label: p.name,
            value: p.trouble ?? p.books,
            onTap: () => _push(context, PlaceDetailPage(place: p)),
          ),
        IconRow(
          key: const Key('manage-add'),
          icon: 'add',
          label: 'Add Cloud or Catalogue',
          onTap: () => addPlace(context),
        ),
      ],
    ),
  );
}

/// One place in More › Sources, laid out like a novel source's page: what it is, then what can be done.
class PlaceDetailPage extends StatelessWidget {
  const PlaceDetailPage({super.key, required this.place});

  final Place place;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Places.changed,
    builder: (context, _) {
      final p = place, server = !place.kind.cloud;
      // Not an OptionRow: its label takes half the row, and an address needs more.
      Widget fact(String label, String value) => Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(label, style: Txt.body),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Txt.body.copyWith(color: Paper.fg2),
              ),
            ),
          ],
        ),
      );
      return TitlePage(
        children: [
          pageTitle(p.name, p.trouble ?? (p.name == p.kind.label ? null : p.kind.label)),
          Group(
            children: [
              if (p.host case final h? when server) fact('Address', h),
              if (p.user.isNotEmpty) fact('User Name', p.user),
              if (p.books != null) fact('Books', grouped(p.count!)),
              fact('In Your Library', grouped(p.got.length)),
            ],
          ),
          const SizedBox(height: 12),
          Group(
            children: [
              if (!p.locked)
                OptionRow(
                  key: const Key('place-open'),
                  label: 'Browse ${p.name}',
                  trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
                  onTap: () => openPlace(context, p),
                ),
              if (server || p.locked)
                OptionRow(
                  key: const Key('place-edit'),
                  label: p.locked ? 'Sign In Again' : 'Edit Connection',
                  trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
                  onTap: () => _reconnect(context, p),
                ),
              if (server && !p.locked)
                OptionRow(
                  key: const Key('place-refresh'),
                  label: 'Refresh',
                  onTap: () => _refresh(context, p),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Group(
            children: [
              OptionRow(
                key: const Key('place-remove'),
                label: 'Remove ${p.name}',
                color: Paper.danger,
                onTap: () async {
                  final nav = Navigator.of(context);
                  await _remove(context, p);
                  if (!Places.list.contains(p) && nav.mounted) nav.pop();
                },
              ),
            ],
          ),
        ],
      );
    },
  );
}

// ---- Connecting

class AddPlacePage extends StatefulWidget {
  const AddPlacePage({super.key});

  @override
  State<AddPlacePage> createState() => _AddPlacePageState();
}

class _AddPlacePageState extends State<AddPlacePage> {
  ({String name, String address})? _found;
  List<PlaceKind> _kinds = [...PlaceKind.all.where((k) => !k.cloud)];

  @override
  void initState() {
    super.initState();
    Places.kinds().then((k) => mounted ? setState(() => _kinds = k) : null, onError: (_) {});
    _search();
  }

  /// Keeps looking while the page is open.
  Future<void> _search() async {
    while (mounted && _found == null) {
      final f = await Places.findCalibre();
      if (!mounted) return;
      if (f != null) return setState(() => _found = f);
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  void _pick(PlaceKind k, {String? address}) =>
      k.cloud ? showCloudSheet(context, k) : _push<void>(context, ConnectPage(kind: k, address: address), step: true);

  Widget _group(List<PlaceKind> kinds) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: Panel(
      indent: 56,
      radius: 20,
      children: [
        for (final k in kinds)
          IconRow(key: Key('place-kind-${k.id}'), icon: k.icon, label: k.label, value: k.sub, onTap: () => _pick(k)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final mine = found == null ? null : Places.list.where((p) => !p.locked && p.host == found.address).firstOrNull;
    final clouds = _kinds.where((k) => k.cloud).toList();
    return TitlePage(
      children: [
        pageTitle('Add Books From'),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Paper.panel,
            borderRadius: BorderRadius.circular(16),
            boxShadow: _cardShadow,
          ),
          child: Column(
            children: [
              ShelfWall(
                height: 128,
                child: found == null
                    ? const Padding(padding: EdgeInsets.only(bottom: 38), child: _Radar())
                    : const SpineRow([88, 82, 94, 90, 98, 84, 92]),
              ),
              Semantics(
                liveRegion: true,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 68),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: found == null
                        ? [
                            Expanded(
                              child: Text('Looking on this Wi‑Fi…', style: Txt.body.copyWith(color: Paper.fg2)),
                            ),
                          ]
                        : [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(found.name, style: Txt.headline, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  Text(mine == null ? 'Found on this Wi‑Fi' : 'Already connected', style: Txt.footnote),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            TintButton(
                              key: const Key('place-found'),
                              label: mine == null ? 'Connect' : 'Open',
                              onTap: () => mine == null
                                  ? _pick(PlaceKind.of('calibre'), address: found.address)
                                  : openPlace(context, mine),
                            ),
                          ],
                  ),
                ),
              ),
            ],
          ),
        ),
        _group([..._kinds.where((k) => !k.cloud)]),
        if (clouds.isNotEmpty) _group(clouds),
        pageNote('For Google Drive, tap + in your library, then From Files.'),
      ],
    );
  }
}

/// Looking: a dot with a ring spreading from it.
class _Radar extends StatefulWidget {
  const _Radar();

  @override
  State<_Radar> createState() => _RadarState();
}

class _RadarState extends State<_Radar> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Still for E-ink screens and people who asked for less motion.
    Paper.eink || MediaQuery.disableAnimationsOf(context) ? _turn.value = 0.4 : _turn.repeat();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 44,
    child: Stack(
      alignment: Alignment.center,
      children: [
        AnimatedBuilder(
          animation: _turn,
          builder: (_, _) {
            final v = Curves.easeOut.transform(_turn.value);
            return Transform.scale(
              scale: 0.7 + 0.55 * v,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Paper.accent.withValues(alpha: 0.7 * (1 - v)), width: 1.5),
                ),
              ),
            );
          },
        ),
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: Paper.accent, shape: BoxShape.circle),
        ),
      ],
    ),
  );
}

/// A 52-high text field on its own panel.
class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.controller,
    this.first = true,
    this.hint,
    this.error = false,
    this.trailing,
    this.obscure = false,
    this.type,
    this.fieldKey,
    this.onSubmitted,
    this.autofill,
    this.next = false,
  });

  final String label;
  final TextEditingController controller;
  final bool first, error, obscure, next;
  final String? hint;
  final Widget? trailing;
  final TextInputType? type;
  final Key? fieldKey;
  final VoidCallback? onSubmitted;
  final String? autofill;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(4, first ? 0 : 18, 4, 8),
        child: Text(label, style: Txt.footnote),
      ),
      Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
        foregroundDecoration: error
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Paper.danger, width: 1.5, strokeAlign: BorderSide.strokeAlignOutside),
              )
            : null,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                label: label,
                child: TextField(
                  key: fieldKey,
                  controller: controller,
                  style: Txt.body,
                  obscureText: obscure,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: type,
                  autofillHints: autofill == null ? null : [autofill!],
                  textInputAction: next ? TextInputAction.next : null,
                  onSubmitted: (_) => onSubmitted?.call(),
                  decoration: InputDecoration.collapsed(
                    hintText: hint,
                    hintStyle: Txt.body.copyWith(color: Paper.fg2),
                  ),
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    ],
  );
}

/// The address of a server, then a name and password if it asks. [place]: edit that one.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.kind, this.address, this.place});

  final PlaceKind kind;
  final String? address;
  final Place? place;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  late final _address = TextEditingController(text: widget.address ?? widget.place?.address);
  late final _name = TextEditingController(text: widget.place?.name);
  late final _user = TextEditingController(text: widget.place?.user);
  final _pass = TextEditingController();
  String? _error;
  var _asked = false, _busy = false, _ok = false, _shown = false;

  bool get _editing => widget.place != null;

  @override
  void initState() {
    super.initState();
    for (final c in [_address, _user, _pass]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_address, _name, _user, _pass]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fail(String why) {
    Haptic.error();
    setState(() {
      _busy = false;
      _error = why;
    });
  }

  Future<void> _go() async {
    if (_busy) return;
    final typed = _address.text.trim();
    if (typed.isEmpty) return _fail('Enter the address of your server.');
    if (_asked && (_user.text.trim().isEmpty || _pass.text.isEmpty)) return _fail('Enter your user name and password.');
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final old = widget.place;
    // A saved password is only ever sent to the address it was saved for.
    final same = old != null && old.address == typed;
    final (user, pass) = _asked ? (_user.text.trim(), _pass.text) : (same ? (old.user, old.pass) : ('', ''));
    try {
      final found = await placeConnect(kind: widget.kind.id, address: typed, user: user, pass: pass);
      final p = old ?? Places.make(widget.kind);
      final name = _name.text.trim();
      if (old != null && !same) placeLogin(address: old.address, user: '', pass: '');
      p
        ..address = found.address
        ..user = user
        ..pass = pass
        ..name = name.isEmpty ? p.name : name;
      await Places.keep(p);
      if (!mounted) return;
      Haptic.done();
      setState(() => _ok = true);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
      if (_editing) return Navigator.of(context).pop();
      _enter(Navigator.of(context), CataloguePage(place: p));
    } on PlaceProblem catch (e) {
      if (old != null) placeLogin(address: old.address, user: old.user, pass: old.pass);
      if (!mounted) return;
      if (e == PlaceProblem.noAnswer && RegExp(r'^(https?://)?(localhost|127\.)').hasMatch(typed)) {
        // What servers show for themselves, Kavita's OPDS link included.
        _fail('127.0.0.1 and localhost mean this phone. Put your computer’s address there, like 192.168.1.20.');
      } else if (widget.kind.id == 'kavita' && (e == PlaceProblem.signIn || e == PlaceProblem.notCatalogue)) {
        // Kavita's link carries its own key: a password never helps.
        _fail('Kavita didn’t accept this. Paste its OPDS link, the one with /api/opds/ in it.');
      } else if (e == PlaceProblem.signIn && !_asked) {
        setState(() {
          _busy = false;
          _asked = true;
        });
      } else {
        _fail(problemText(e));
      }
    } catch (_) {
      if (mounted) _fail(problemText(PlaceProblem.server));
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    return PopScope(
      canPop: !_asked || _ok,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        setState(() {
          _asked = false;
          _error = null;
        });
      },
      child: TitlePage(
        bottom: PillButton(
          key: const Key('place-connect'),
          label: _ok
              ? 'Connected'
              : _busy
              ? (_asked ? 'Signing In…' : 'Connecting…')
              : _asked
              ? 'Sign In'
              : _editing
              ? 'Save'
              : 'Connect',
          onTap: _busy ? null : _go,
        ),
        children: [
          pageTitle(
            _asked
                ? 'Sign In to ${k.id == 'other' ? 'Catalogue' : k.label}'
                : _editing
                ? 'Edit ${widget.place!.name}'
                : 'Connect ${k.label}',
          ),
          if (_asked) ...[
            _Field(
              label: 'User name',
              fieldKey: const Key('place-user'),
              controller: _user,
              autofill: AutofillHints.username,
              next: true,
            ),
            _Field(
              label: 'Password',
              fieldKey: const Key('place-pass'),
              first: false,
              controller: _pass,
              obscure: !_shown,
              error: _error != null,
              autofill: AutofillHints.password,
              onSubmitted: _go,
              trailing: Transform.translate(
                offset: const Offset(12, 0),
                child: Semantics(
                  button: true,
                  label: _shown ? 'Hide password' : 'Show password',
                  child: Pressable(
                    onTap: () => setState(() => _shown = !_shown),
                    child: SizedBox.square(
                      dimension: 44,
                      child: Center(child: BtIcon(_shown ? 'eye-off' : 'eye', size: 20, color: Paper.fg2)),
                    ),
                  ),
                ),
              ),
            ),
          ] else ...[
            _Field(
              label: 'Address',
              fieldKey: const Key('place-address'),
              controller: _address,
              hint: k.hint,
              error: _error != null,
              type: TextInputType.url,
              onSubmitted: _go,
              trailing: _address.text.isNotEmpty || _editing
                  ? null
                  : Transform.translate(
                      offset: const Offset(4, 0),
                      child: TintButton(
                        label: 'Paste',
                        onTap: () async {
                          final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
                          if (text.isNotEmpty && mounted) _address.text = text.split(RegExp(r'\s')).first;
                        },
                      ),
                    ),
            ),
            if (_editing) _Field(label: 'Name', first: false, controller: _name, hint: k.label),
          ],
          if (_error != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                child: Text(_error!, style: Txt.footnote.copyWith(color: Paper.danger)),
              ),
            ),
          if (!_asked && !_editing) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 28, 4, 12),
              child: Text('Where to find it', style: Txt.section),
            ),
            for (final (i, step) in k.steps.indexed)
              Padding(
                padding: EdgeInsets.fromLTRB(4, i == 0 ? 0 : 14, 4, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      // As tall as its line, so a one-line step stays on the 14 rhythm.
                      width: 24,
                      height: 22,
                      child: OverflowBox(
                        maxHeight: 24,
                        child: Container(
                          width: 24,
                          height: 24,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Color.alphaBlend(Paper.accentTint, Paper.panel),
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${i + 1}',
                            style: Txt.button.copyWith(fontSize: 13, height: 18 / 13, color: Paper.accent),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(step, style: Txt.body)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// A sheet with art on a shelf above its text: a cloud drive's sign-in, a book.
Future<void> _showArtSheet(
  BuildContext context, {
  required double height,
  required Widget art,
  required Widget Function(BuildContext) body,
}) {
  Toast.hide();
  return showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: Paper.eink ? AnimationStyle.noAnimation : null,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0x00000000),
    barrierColor: Paper.dim,
    elevation: 0,
    builder: (context) => Padding(
      padding: EdgeInsets.fromLTRB(8, 0, 8, sheetGap(context)),
      child: Material(
        color: Paper.panel,
        borderRadius: BorderRadius.circular(36),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ShelfWall(height: height, child: art),
                Flexible(
                  child: Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 24), child: body(context)),
                ),
              ],
            ),
            Positioned(
              left: 20,
              top: 18,
              child: GlassButton(
                icon: 'close',
                label: 'Close',
                size: 40,
                iconSize: 18,
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Dropbox or OneDrive: what Booktale can do there, then their own sign-in page. [place]: sign in to it again.
Future<void> showCloudSheet(BuildContext context, PlaceKind k, {Place? place}) => _showArtSheet(
  context,
  height: 164,
  art: const FolderArt(width: 132),
  body: (sheet) {
    Widget fact(String icon, String text) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BtIcon(icon, size: 22, color: Paper.accent),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: Txt.body)),
      ],
    );
    var busy = false;
    return StatefulBuilder(
      builder: (sheet, setState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Connect ${k.label}', style: Txt.section),
          const SizedBox(height: 12),
          fact('key', 'You sign in on ${k.label}’s own page. Booktale never sees your password.'),
          const SizedBox(height: 14),
          fact('eye', 'Booktale only reads. It never changes or deletes your files.'),
          const SizedBox(height: 18),
          PillButton(
            label: busy ? 'Connecting…' : 'Continue to ${k.label}',
            onTap: busy
                ? null
                : () async {
                    setState(() => busy = true);
                    try {
                      final token = await Places.signIn(k);
                      if (token != null) {
                        final p = place ?? Places.make(k);
                        p.token = token;
                        await Places.keep(p);
                        if (!sheet.mounted) return;
                        final nav = Navigator.of(sheet)..pop();
                        if (place == null) _enter(nav, FolderPage(place: p));
                        return;
                      }
                    } catch (_) {
                      if (sheet.mounted) Toast.show(sheet, 'Couldn’t connect ${k.label}', icon: 'alert');
                    }
                    if (sheet.mounted) setState(() => busy = false);
                  },
          ),
        ],
      ),
    );
  },
);

// ---- Looking through a catalogue

/// A pushed page: large title, slivers, and its glass buttons.
class _Page extends StatefulWidget {
  const _Page({required this.title, this.sub, required this.slivers, this.action});

  final String title;
  final String? sub;
  final List<Widget> slivers;
  final Widget? action;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final _edge = ValueNotifier(false);

  @override
  void dispose() {
    _edge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Paper.bg,
      body: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: watchScroll(_edge, after: 38),
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(20, pad.top + 60, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title, style: Txt.largeTitle),
                        if (widget.sub != null) ...[
                          const SizedBox(height: 6),
                          Text(widget.sub!, style: Txt.subhead.copyWith(color: Paper.fg2)),
                        ],
                      ],
                    ),
                  ),
                ),
                ...widget.slivers,
                SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 32)),
              ],
            ),
          ),
          ScrollEdge(shown: _edge, title: widget.title),
          Positioned(
            top: pad.top + 6,
            left: 16,
            child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).maybePop()),
          ),
          if (widget.action != null) Positioned(top: pad.top + 6, right: 16, child: widget.action!),
        ],
      ),
    );
  }
}

Widget _box(Widget child, {EdgeInsets padding = EdgeInsets.zero}) => SliverToBoxAdapter(
  child: Padding(padding: padding, child: child),
);

Widget _section(String text) =>
    _box(Text(text, style: Txt.section), padding: const EdgeInsets.fromLTRB(20, 28, 20, 12));

Widget _note(String text, {double top = 0}) =>
    _box(Text(text, style: _help), padding: EdgeInsets.fromLTRB(20, top, 20, 0));

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.hint, required this.label});

  final TextEditingController controller;
  final String hint, label;

  @override
  Widget build(BuildContext context) => Container(
    height: 40,
    padding: const EdgeInsets.only(left: 12),
    decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(20)),
    child: Row(
      children: [
        BtIcon('search', size: 17, color: Paper.fg2),
        const SizedBox(width: 8),
        Expanded(
          child: Semantics(
            label: label,
            child: TextField(
              key: const Key('place-search'),
              controller: controller,
              style: Txt.body,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration.collapsed(
                hintText: hint,
                hintStyle: Txt.body.copyWith(color: Paper.fg2),
              ),
            ),
          ),
        ),
        if (controller.text.isEmpty)
          const SizedBox(width: 12)
        else
          Semantics(
            button: true,
            label: 'Clear search',
            child: Pressable(
              onTap: controller.clear,
              child: SizedBox(
                width: 44,
                height: 40,
                child: Center(child: BtIcon('close', size: 18, color: Paper.fg2)),
              ),
            ),
          ),
      ],
    ),
  );
}

/// A list that grows page by page.
class _Feed extends ChangeNotifier {
  _Feed(this._first);

  /// Starts from a page already read.
  _Feed.from(PlacePage p) : _first = (() async => p) {
    _take(p);
  }

  final Future<PlacePage> Function() _first;
  final entries = <PlaceEntry>[];
  int? total;
  String? _next;
  var loading = false, started = false, _gone = false;
  PlaceProblem? problem;
  final _seen = <String>{};

  void _take(PlacePage p) {
    started = true;
    entries.addAll(p.entries);
    total ??= p.total;
    // A server that points a page at itself doesn't loop.
    _next = p.next != null && _seen.add(p.next!) ? p.next : null;
  }

  Future<void> more() async {
    if (loading || started && _next == null) return;
    loading = true;
    problem = null;
    try {
      _take(started ? await placePage(url: _next!) : await _first());
    } on PlaceProblem catch (e) {
      problem = e;
    }
    loading = false;
    if (!_gone) notifyListeners();
  }

  /// The grid is drawing entry [i]: fetch on when the end is near. A failed page waits for Try Again.
  void near(int i) {
    if (i >= entries.length - 12 && !loading && problem == null && _next != null) scheduleMicrotask(more);
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

/// A cover with what's known about it: in the library, or on its way.
class _Cover extends StatelessWidget {
  const _Cover({required this.place, required this.entry});

  final Place place;
  final PlaceEntry entry;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      BookCover(title: entry.title, url: entry.cover),
      Positioned(
        top: 6,
        right: 6,
        child: ListenableBuilder(
          listenable: Places.changed,
          builder: (context, _) {
            final percent = Places.percent(place, entry.id);
            if (percent != null) {
              return Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Paper.panel,
                  shape: BoxShape.circle,
                  boxShadow: const [BoxShadow(color: Color(0x4D000000), offset: Offset(0, 1), blurRadius: 4)],
                ),
                child: _Ring(percent, size: 22, stroke: 2.4),
              );
            }
            return Places.mine(place, entry.id) != null ? const InLibraryBadge() : const SizedBox.shrink();
          },
        ),
      ),
    ],
  );
}

class _Ring extends StatelessWidget {
  const _Ring(this.percent, {required this.size, required this.stroke});

  final int percent;
  final double size, stroke;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Padding(
      padding: EdgeInsets.all(size / 8),
      child: CircularProgressIndicator(
        value: percent / 100,
        strokeWidth: stroke,
        strokeCap: StrokeCap.round,
        color: Paper.accent,
        backgroundColor: Paper.sep,
        semanticsLabel: 'Downloading',
      ),
    ),
  );
}

void _open(BuildContext context, Place place, PlaceEntry e) => e.files.isEmpty
    ? _push<void>(context, EntriesPage(place: place, title: e.title, href: e.href!))
    : showPlaceBook(context, place, e);

String _said(Place p, PlaceEntry e) =>
    [e.title, if (e.author != null) 'by ${e.author}', if (Places.mine(p, e.id) != null) 'in your library'].join(', ');

/// Three, so "High School DxD - Volume 22" keeps its number on a phone.
const _titleLines = 3;

/// Covers, or plain rows for ways deeper that have none.
Widget _entries(BuildContext context, Place place, List<PlaceEntry> entries, {ValueChanged<int>? near}) {
  if (entries.isNotEmpty && entries.every((e) => e.files.isEmpty && e.cover == null)) {
    return _GroupRows(place: place, groups: entries, covers: false, near: near);
  }
  final width = MediaQuery.sizeOf(context).width;
  final cols = ((width - 32 + 16) / (150 + 16)).ceil(); // as on a novel source's page
  final cell = (width - 32 - (cols - 1) * 16) / cols;
  return SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: SliverGrid.builder(
      gridDelegate: FeedGrid(
        count: entries.length,
        crossAxisCount: cols,
        mainAxisExtent: cell * 1.5 + 8 + MediaQuery.textScalerOf(context).scale(18.0 * _titleLines),
      ),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        near?.call(i);
        final e = entries[i];
        return Semantics(
          button: true,
          label: _said(place, e),
          excludeSemantics: true,
          child: Pressable(
            key: Key('place-book-$i'),
            onTap: () => _open(context, place, e),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 2 / 3,
                  child: _Cover(place: place, entry: e),
                ),
                const SizedBox(height: 8),
                Text(e.title, style: Txt.novelTitleS, maxLines: _titleLines, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Authors, series, tags or libraries: 68-high rows with a cover from inside, or 52-high plain ones.
class _GroupRows extends StatelessWidget {
  const _GroupRows({required this.place, required this.groups, this.covers = true, this.near});

  final Place place;
  final List<PlaceEntry> groups;
  final bool covers;
  final ValueChanged<int>? near;

  // ponytail: one small request per row that has been on screen, kept for the run.
  static final _inside = <String, Future<PlaceEntry?>>{};
  static Future<PlaceEntry?> _peek(String href) =>
      _inside[href] ??= placePage(url: href)
          .then((p) => p.entries.where((e) => e.cover != null).firstOrNull, onError: (_) => null);

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: DecoratedSliver(
      decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
      sliver: SliverList.builder(
        itemCount: groups.length,
        itemBuilder: (context, i) {
          near?.call(i);
          final g = groups[i];
          return Pressable(
            key: Key('place-group-$i'),
            onTap: () => _open(context, place, g),
            highlight: Paper.selected,
            child: Semantics(
              button: true,
              child: Container(
                constraints: BoxConstraints(minHeight: covers ? 68 : 52),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                foregroundDecoration: i == groups.length - 1 ? null : _Line(covers ? 60 : 14),
                child: Row(
                  children: [
                    if (covers) ...[
                      SizedBox(
                        width: 34,
                        height: 51,
                        child: FutureBuilder(
                          future: _peek(g.href!),
                          builder: (context, s) => BookCover(title: g.title, url: s.data?.cover, radius: 3),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(g.title, style: Txt.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                    ),
                    if (g.count case final n? when n > 1) ...[
                      const SizedBox(width: 12),
                      Text(grouped(n), style: Txt.subhead.copyWith(color: Paper.fg2)),
                    ],
                    const SizedBox(width: 12),
                    BtIcon('chev-right', size: 15, color: Paper.fg2),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// A row's hairline, from [left] to the edge.
class _Line extends Decoration {
  const _Line(this.left);

  final double left;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _LinePainter(left, Paper.sep);
}

class _LinePainter extends BoxPainter {
  _LinePainter(this.left, this.color);

  final double left;
  final Color color;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final s = configuration.size!;
    canvas.drawRect(
      Rect.fromLTRB(offset.dx + left, offset.dy + s.height - 1, offset.dx + s.width, offset.dy + s.height),
      Paint()..color = color,
    );
  }
}

/// The end of a growing list: loading, or what stopped it.
Widget _tail(_Feed f) => _box(
  f.loading
      ? const SizedBox(height: 80, child: Center(child: LoadingCat()))
      : f.problem != null
      ? Column(
          children: [
            Text(problemText(f.problem!), style: _help, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            SoftButton(label: 'Try Again', onTap: f.more),
          ],
        )
      : const SizedBox.shrink(),
  padding: f.problem != null && !f.loading ? const EdgeInsets.fromLTRB(20, 24, 20, 0) : EdgeInsets.zero,
);

/// A catalogue's front page.
class CataloguePage extends StatefulWidget {
  const CataloguePage({super.key, required this.place});

  final Place place;

  @override
  State<CataloguePage> createState() => _CataloguePageState();
}

class _CataloguePageState extends State<CataloguePage> {
  Place get _p => widget.place;
  final _query = TextEditingController();
  Timer? _typing;
  PlaceHome? _home;
  _Feed? _all, _results;
  var _trying = false;
  List<BookItem> _kept = [];

  @override
  void initState() {
    super.initState();
    _query.addListener(_typed);
    Places.changed.addListener(_gone);
    final known = Places.homes[_p.id];
    if (known != null && _p.offline == null) {
      _show(known);
    } else {
      _refresh();
    }
  }

  /// Removed from its own menu: leave.
  void _gone() {
    if (!mounted) return;
    if (!Places.list.contains(_p)) {
      Places.changed.removeListener(_gone);
      Navigator.of(context).pop();
    } else {
      setState(() {}); // name, count, offline
    }
  }

  @override
  void dispose() {
    Places.changed.removeListener(_gone);
    _typing?.cancel();
    _query.dispose();
    _all?.dispose();
    _results?.dispose();
    super.dispose();
  }

  void _redraw() => mounted ? setState(() {}) : null;

  void _show(PlaceHome h) {
    _all?.dispose();
    _home = h;
    _all = _Feed.from(h.all)..addListener(_redraw);
  }

  Future<void> _refresh() async {
    setState(() => _trying = true);
    try {
      final h = await Places.refresh(_p);
      if (mounted) setState(() => _show(h));
    } on PlaceProblem catch (e) {
      if (!mounted) return;
      if (e == PlaceProblem.signIn) {
        // The password changed on the server: ask for it, then come back.
        await _push<void>(context, ConnectPage(kind: _p.kind, place: _p));
        if (mounted && _p.offline == null && Places.homes[_p.id] == null) return Navigator.of(context).pop();
      } else {
        if (e == PlaceProblem.notCatalogue) Toast.show(context, problemText(e), icon: 'alert');
        await _readKept();
      }
    }
    if (mounted) setState(() => _trying = false);
  }

  /// Offline: what was already downloaded from here.
  Future<void> _readKept() async {
    final ids = _p.got.values.toSet();
    final books = await libraryBooks(hidden: false);
    if (mounted) setState(() => _kept = [...books.where((b) => ids.contains(b.id))]);
  }

  void _typed() {
    _typing?.cancel();
    final words = _query.text.trim();
    if (words.isEmpty) {
      return setState(() {
        _results?.dispose();
        _results = null;
      });
    }
    setState(() {});
    _typing = Timer(const Duration(milliseconds: 350), () {
      final search = _home?.search;
      if (!mounted || search == null) return;
      _results?.dispose();
      _results = _Feed(() => placeSearch(search: search, words: words))
        ..addListener(_redraw)
        ..more();
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final h = _home;
    final offline = h == null && _p.offline != null;
    return _Page(
      title: _p.name,
      sub: _p.books ?? (offline ? null : Uri.tryParse(_p.address)?.host ?? 'Catalogue'),
      action: Builder(
        builder: (b) => GlassButton(
          key: const Key('place-more'),
          icon: 'more',
          label: 'More for ${_p.name}',
          onTap: () => placeMenu(
            context,
            _p,
            rectOf(b),
            onRefresh: () {
              setState(() => _home = null);
              _refresh();
            },
          ),
        ),
      ),
      slivers: offline
          ? _offline(context)
          : h == null
          ? _waiting(context)
          : _landing(context, h),
    );
  }

  List<Widget> _landing(BuildContext context, PlaceHome h) {
    final searching = _query.text.trim().isNotEmpty, results = _results;
    return [
      if (h.search != null)
        _box(
          _SearchField(controller: _query, hint: 'Title or author', label: 'Search this catalogue'),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        ),
      if (searching) ...[
        _section('Results'),
        if (results != null) ...[
          if (results.started && results.entries.isEmpty)
            _note('Nothing here matches “${_query.text.trim()}”. Try part of the title, or the author’s name.'),
          _entries(context, _p, results.entries, near: results.near),
          _tail(results),
        ],
      ] else ...[
        if (h.facets.isNotEmpty)
          _box(
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    for (final (i, f) in h.facets.indexed) ...[
                      if (i > 0) Center(child: Container(width: 1, height: 34, color: Paper.sep)),
                      Expanded(
                        child: Pressable(
                          key: Key('place-facet-${f.label}'),
                          onTap: () => _push<void>(context, GroupsPage(place: _p, facet: f)),
                          highlight: Paper.selected,
                          child: Semantics(
                            button: true,
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 62),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(f.count == null ? '…' : grouped(f.count!), style: Txt.headline),
                                  Text(f.label, style: Txt.footnote),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          ),
        if (h.fresh.isNotEmpty) ...[
          _section('New'),
          _box(
            SizedBox(
              height: 168,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                itemCount: h.fresh.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, i) => Semantics(
                  button: true,
                  label: _said(_p, h.fresh[i]),
                  excludeSemantics: true,
                  child: Pressable(
                    onTap: () => _open(context, _p, h.fresh[i]),
                    child: SizedBox(
                      width: 108,
                      child: _Cover(place: _p, entry: h.fresh[i]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (_all!.entries.isNotEmpty) ...[
          _section('All Books'),
          _entries(context, _p, _all!.entries, near: _all!.near),
          _tail(_all!),
        ],
        if (h.rows.isNotEmpty) ...[_section('Browse'), _entries(context, _p, h.rows)],
        if (h.fresh.isEmpty && _all!.entries.isEmpty && h.rows.isEmpty)
          _note('No EPUB, PDF or TXT books here yet.', top: 20),
      ],
    ];
  }

  List<Widget> _waiting(BuildContext context) {
    final bone = Color.alphaBlend(Paper.selected, Paper.bg);
    Widget block(double? w, double h, double r) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: bone, borderRadius: BorderRadius.circular(r)),
    );
    final width = MediaQuery.sizeOf(context).width;
    final cols = ((width - 32 + 16) / (150 + 16)).ceil();
    final cell = (width - 32 - (cols - 1) * 16) / cols;
    return [
      _box(
        Semantics(
          label: 'Loading books',
          child: _Breathing(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                block(null, 40, 20),
                const SizedBox(height: 14),
                block(null, 62, 16),
                const SizedBox(height: 28),
                Padding(padding: const EdgeInsets.only(left: 4), child: block(64, 18, 6)),
                const SizedBox(height: 13),
                SizedBox(
                  height: 162,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    physics: const NeverScrollableScrollPhysics(),
                    clipBehavior: Clip.none,
                    itemCount: 8,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (_, _) => block(108, 162, 6),
                  ),
                ),
                const SizedBox(height: 34),
                Padding(padding: const EdgeInsets.only(left: 4), child: block(96, 18, 6)),
                const SizedBox(height: 15),
                Wrap(
                  spacing: 16,
                  runSpacing: 20,
                  children: [for (var i = 0; i < cols * 2; i++) block(cell - 0.01, cell * 1.5, 6)],
                ),
              ],
            ),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      ),
    ];
  }

  List<Widget> _offline(BuildContext context) {
    final since = _p.offline!, now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(since.year, since.month, since.day)).inDays;
    return [
      _box(
        Container(
          key: const Key('place-offline'),
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
          decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  BtIcon('wifi-off', size: 22, color: Paper.danger),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(switch (days) {
                      <= 0 => 'Offline',
                      1 => 'Offline since yesterday',
                      _ => 'Offline for $days days',
                    }, style: Txt.headline),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text('Check that the server is on and that this phone is on the same network.', style: _help),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  PillButton(
                    key: const Key('place-retry'),
                    label: _trying ? 'Trying…' : 'Try Again',
                    onTap: _trying ? null : _refresh,
                  ),
                  SoftButton(
                    label: 'Edit Address',
                    onTap: () async {
                      await _push<void>(context, ConnectPage(kind: _p.kind, place: _p));
                      if (mounted && _p.offline == null) await _refresh();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      ),
      if (_kept.isNotEmpty) ...[
        _section('On This Phone'),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverLayoutBuilder(
            builder: (context, box) {
              final cols = ((box.crossAxisExtent + 16) / (150 + 16)).ceil();
              final cell = (box.crossAxisExtent - (cols - 1) * 16) / cols;
              return SliverGrid.builder(
                gridDelegate: FeedGrid(
                  count: _kept.length,
                  crossAxisCount: cols,
                  mainAxisExtent: cell * 1.5 + 8 + MediaQuery.textScalerOf(context).scale(18.0 * _titleLines),
                ),
                itemCount: _kept.length,
                itemBuilder: (context, i) {
                  final b = _kept[i];
                  return Pressable(
                    onTap: () => openBook(context, b, reader: true),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AspectRatio(
                          aspectRatio: 2 / 3,
                          child: BookCover(title: b.title, path: b.coverPath, url: b.coverUrl),
                        ),
                        const SizedBox(height: 8),
                        Text(b.title, style: Txt.novelTitleS, maxLines: _titleLines, overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ];
  }
}

/// Fades its child in and out while something loads.
class _Breathing extends StatefulWidget {
  const _Breathing({required this.child});

  final Widget child;

  @override
  State<_Breathing> createState() => _BreathingState();
}

class _BreathingState extends State<_Breathing> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
    lowerBound: 0.45,
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Paper.eink || MediaQuery.disableAnimationsOf(context) ? _a.value = 1 : _a.repeat(reverse: true);
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _a, child: widget.child);
}

/// Every author, series or tag.
class GroupsPage extends StatefulWidget {
  const GroupsPage({super.key, required this.place, required this.facet});

  final Place place;
  final PlaceFacet facet;

  @override
  State<GroupsPage> createState() => _GroupsPageState();
}

class _GroupsPageState extends State<GroupsPage> {
  final _query = TextEditingController();
  List<PlaceEntry>? _groups;
  PlaceProblem? _problem;

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _problem = null);
    try {
      final g = await placeGroups(href: widget.facet.href);
      if (mounted) setState(() => _groups = g);
    } on PlaceProblem catch (e) {
      if (mounted) setState(() => _problem = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = _query.text.trim().toLowerCase();
    final shown = [...?_groups?.where((g) => g.title.toLowerCase().contains(words))];
    return _Page(
      title: widget.facet.label,
      slivers: [
        _box(
          _SearchField(
            controller: _query,
            hint: 'Find in ${widget.facet.label}',
            label: 'Find in ${widget.facet.label}',
          ),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        ),
        if (_problem != null)
          _box(
            Column(
              children: [
                Text(problemText(_problem!), style: _help, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                SoftButton(label: 'Try Again', onTap: _load),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          )
        else if (_groups == null)
          _box(const SizedBox(height: 160, child: Center(child: LoadingCat())))
        else if (shown.isEmpty)
          _note(words.isEmpty ? 'Nothing here yet.' : 'Nothing matches “${_query.text.trim()}”.', top: 4)
        else
          _GroupRows(place: widget.place, groups: shown),
      ],
    );
  }
}

/// The books of one author, series, tag or list.
class EntriesPage extends StatefulWidget {
  const EntriesPage({super.key, required this.place, required this.title, required this.href});

  final Place place;
  final String title, href;

  @override
  State<EntriesPage> createState() => _EntriesPageState();
}

class _EntriesPageState extends State<EntriesPage> {
  late final _feed = _Feed(() => placePage(url: widget.href))
    ..addListener(() => setState(() {}))
    ..more();

  @override
  void dispose() {
    _feed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = _feed, books = f.entries.any((e) => e.files.isNotEmpty);
    final n = f.total ?? (f._next == null && f.started ? f.entries.length : null);
    return _Page(
      title: widget.title,
      sub: books && n != null ? '${grouped(n)} book${n == 1 ? '' : 's'}' : null,
      slivers: [
        _box(const SizedBox(height: 14)),
        if (f.started && f.entries.isEmpty) _note('No EPUB, PDF or TXT books here.'),
        _entries(context, widget.place, f.entries, near: f.near),
        _tail(f),
      ],
    );
  }
}

String _size(int bytes) => bytes >= 10 * 1000 * 1000
    ? '${(bytes / 1e6).round()} MB'
    : bytes >= 100 * 1000
    ? '${(bytes / 1e6).toStringAsFixed(1)} MB'
    : '${(bytes / 1000).ceil()} KB';

Future<void> _read(BuildContext context, int id) async {
  final b = await bookItem(bookId: id);
  if (b != null && context.mounted) await openBook(context, b, reader: true);
}

/// A book in a catalogue: what it is, which format, and getting it.
Future<void> showPlaceBook(BuildContext context, Place place, PlaceEntry e) {
  // The keyboard doesn't come back when the book closes.
  FocusManager.instance.primaryFocus?.unfocus();
  var pick = 0, whole = false;
  return _showArtSheet(
    context,
    height: 236,
    art: Container(
      width: 128,
      height: 192,
      decoration: const BoxDecoration(
        boxShadow: [
          BoxShadow(color: Color(0x5C1E1206), offset: Offset(5, 2), blurRadius: 9),
          BoxShadow(color: Color(0x661E1206), offset: Offset(0, 2), blurRadius: 2),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(2), right: Radius.circular(5)),
        child: BookCover(title: e.title, url: e.cover, radius: 0),
      ),
    ),
    body: (sheet) => StatefulBuilder(
      builder: (sheet, setState) => ListenableBuilder(
        listenable: Places.changed,
        builder: (sheet, _) {
          final percent = Places.percent(place, e.id), mine = Places.mine(place, e.id);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(e.title, style: Txt.novelTitleL),
                      if (e.author != null) ...[
                        const SizedBox(height: 3),
                        Text(e.author!, style: Txt.subhead.copyWith(color: Paper.fg2)),
                      ],
                      if (e.about.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Synopsis(
                          text: e.about,
                          style: Txt.body,
                          expanded: whole,
                          onTap: () => setState(() => whole = !whole),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (percent == null && mine == null)
                Padding(
                  padding: const EdgeInsets.only(top: 14, bottom: 5),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (i, f) in e.files.indexed)
                        OptionChip(
                          label: f.size == null ? f.format : '${f.format} · ${_size(f.size!.toInt())}',
                          on: i == pick,
                          onTap: () => setState(() => pick = i),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 13),
              if (percent != null)
                _Filling(percent)
              else
                PillButton(
                  key: const Key('place-get'),
                  label: mine == null ? 'Download' : 'Read',
                  onTap: () {
                    if (mine != null) {
                      Navigator.of(sheet).pop();
                      _read(context, mine);
                      return;
                    }
                    final f = e.files[pick];
                    Places.get(sheet, place, key: e.id, title: e.title, format: f.format, file: f);
                  },
                ),
            ],
          );
        },
      ),
    ),
  );
}

/// The Download pill filling up.
class _Filling extends StatelessWidget {
  const _Filling(this.percent);

  final int percent;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      height: 48,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(24)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: percent / 100,
            child: ColoredBox(color: Paper.accentTint),
          ),
          Center(child: Text(
              switch (percent) {
                0 => 'Downloading…',
                100 => 'Adding to Library…',
                _ => 'Downloading $percent%',
              },
              style: Txt.button,
            )),
        ],
      ),
    ),
  );
}

// ---- Looking through a cloud drive

/// A folder of the reader's Dropbox or OneDrive.
class FolderPage extends StatefulWidget {
  const FolderPage({super.key, required this.place, this.folder});

  final Place place;

  /// Null = the top.
  final CloudEntry? folder;

  @override
  State<FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<FolderPage> {
  Place get _p => widget.place;
  List<CloudEntry>? _all;
  PlaceProblem? _problem;

  @override
  void initState() {
    super.initState();
    _load();
    Places.changed.addListener(_redraw);
  }

  @override
  void dispose() {
    Places.changed.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (!mounted) return;
    if (Places.list.contains(_p)) return setState(() {});
    Places.changed.removeListener(_redraw);
    Navigator.of(context).pop(); // removed from its menu
  }

  Future<void> _load() async {
    setState(() => _problem = null);
    try {
      final all = await cloudList(
        service: _p.kind.id,
        access: await Places.access(_p),
        folder: widget.folder?.id ?? '',
      );
      if (mounted) setState(() => _all = all);
    } on PlaceProblem catch (e) {
      if (mounted) setState(() => _problem = e);
    }
  }

  void _get(CloudEntry f) => Places.get(context, _p, key: f.id, title: f.name, format: f.format, cloud: f);

  static String _many(int n, String one) => '$n $one${n == 1 ? '' : 's'}';

  @override
  Widget build(BuildContext context) {
    final dirs = [...?_all?.where((e) => e.folder)], files = [...?_all?.where((e) => !e.folder)];
    final left = files.where((f) => Places.mine(_p, f.id) == null && Places.percent(_p, f.id) == null).toList();
    return _Page(
      title: widget.folder?.name ?? _p.name,
      sub: _all == null
          ? null
          : [if (dirs.isNotEmpty) _many(dirs.length, 'folder'), _many(files.length, 'book')].join(', '),
      action: widget.folder != null
          ? null
          : Builder(
              builder: (b) => GlassButton(
                key: const Key('place-more'),
                icon: 'more',
                label: 'More for ${_p.name}',
                onTap: () => placeMenu(context, _p, rectOf(b)),
              ),
            ),
      slivers: [
        if (_problem != null)
          _box(
            Column(
              children: [
                Text(
                  _problem == PlaceProblem.signIn
                      ? '${_p.kind.label} needs you to sign in again.'
                      : 'Couldn’t reach ${_p.kind.label}. Check the connection and try again.',
                  style: _help,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                SoftButton(
                  label: _problem == PlaceProblem.signIn ? 'Sign In' : 'Try Again',
                  onTap: () async {
                    if (_problem == PlaceProblem.signIn) await showCloudSheet(context, _p.kind, place: _p);
                    if (mounted) await _load();
                  },
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(20, 40, 20, 0),
          )
        else if (_all == null)
          _box(const SizedBox(height: 160, child: Center(child: LoadingCat())))
        else ...[
          if (dirs.isNotEmpty)
            _box(
              Panel(
                indent: 56,
                radius: 20,
                children: [
                  for (final d in dirs)
                    IconRow(
                      icon: 'folder',
                      label: d.name,
                      value: d.count == null ? null : grouped(d.count!),
                      onTap: () => _push<void>(context, FolderPage(place: _p, folder: d)),
                    ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            ),
          if (files.isNotEmpty) ...[
            _box(
              SourcesHead('Books', action: left.isEmpty ? null : 'Download All', onTap: () => left.forEach(_get)),
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 2),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: DecoratedSliver(
                decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(16)),
                sliver: SliverList.builder(
                  itemCount: files.length,
                  itemBuilder: (context, i) => _file(files[i], last: i == files.length - 1),
                ),
              ),
            ),
          ],
          _box(
            Text(
              'Only EPUB, PDF and TXT files are shown.',
              style: Txt.caption.copyWith(
                fontWeight: FontWeight.w400,
                fontVariations: const [FontVariation.weight(400)],
              ),
            ),
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          ),
        ],
      ],
    );
  }

  Widget _file(CloudEntry f, {required bool last}) {
    final percent = Places.percent(_p, f.id), mine = Places.mine(_p, f.id);
    return Container(
      constraints: const BoxConstraints(minHeight: 68),
      padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
      foregroundDecoration: last ? null : const _Line(60),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 51,
            decoration: BoxDecoration(
              color: Spines.toneOf(f.name),
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(2), right: Radius.circular(4)),
              boxShadow: Paper.coverShadow,
            ),
            foregroundDecoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0x33000000), Color(0x33000000), Color(0x2EFFFFFF), Color(0x00FFFFFF)],
                stops: [0, 0.06, 0.08, 0.16],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f.name, style: Txt.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text('${f.format} · ${_size(f.size.toInt())}', style: Txt.footnote),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            button: true,
            label: mine != null
                ? 'Open ${f.name}, in your library'
                : percent != null
                ? 'Downloading ${f.name}, $percent%'
                : 'Download ${f.name}',
            child: Pressable(
              onTap: mine != null ? () => _read(context, mine) : (percent != null ? null : () => _get(f)),
              child: SizedBox.square(
                dimension: 44,
                child: Center(
                  child: percent != null
                      ? _Ring(percent, size: 24, stroke: 2.4)
                      : BtIcon(mine != null ? 'check-circle' : 'download', size: 22, color: Paper.accent),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
