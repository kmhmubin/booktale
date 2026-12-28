import 'package:flutter/foundation.dart' show ValueNotifier, kDebugMode, setEquals;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/extensions.dart';
import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../src/rust/api/sources.dart' show SourceInfo, setSourceWebsite, sourcePin, sourceWebsite, sourcesList;
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import '../library/shelves.dart' show showShelfNameDialog;
import 'browse.dart' show SourceLogo, SourcePage;
import 'links.dart' show openSite;
import 'place_pages.dart' show PlaceDetailPage, PlaceLogo, addPlace, reconnectPlace, showCloudSheet;
import 'places.dart' show Place, PlaceKind, Places;
import 'setup_parts.dart';
import '../library/library_page.dart' show libraryChanged, pickBookFiles;

const langNames = {
  'en': 'English',
  'multi': 'Multi',
  'zh': 'Chinese',
  'ko': 'Korean',
  'ja': 'Japanese',
  'id': 'Indonesian',
  'es': 'Spanish',
  'fr': 'French',
  'pt': 'Portuguese',
  'ru': 'Russian',
  'vi': 'Vietnamese',
  'bn': 'Bengali',
};

String langName(String code) => langNames[code] ?? code.toUpperCase();

/// Open a source's page by id, if it is installed and on.
Future<void> browseSource(BuildContext context, String id) async {
  final s = (await sourcesList()).where((s) => s.id == id).firstOrNull;
  if (s == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SourcePage(source: s)));
}

const _autoKey = 'sources.auto', _adultKey = 'sources.adult';

/// Update Automatically: whenever the repositories are asked for updates.
bool get autoUpdateSources => appPref(key: _autoKey) == 'on';

/// Show 18+ Sources in Browse, its search, and Add Novel Sources.
bool get showAdultSources => appPref(key: _adultKey) != 'off';

/// The sources to browse and search in.
Future<List<SourceInfo>> shownSources() async => [
  for (final s in await sourcesList())
    if (showAdultSources || !s.nsfw) s,
];

/// Bumped when Browse should look again: a source came, went, was pinned, or 18+ ones were turned off.
final sourcesChanged = ValueNotifier(0);

/// Source updates waiting: the count on Browse.
final sourceUpdates = ValueNotifier(0);

/// [extensionsView], keeping the count on Browse right.
Future<ExtensionsView> loadSources() async {
  final v = await extensionsView();
  sourceUpdates.value = v.updates.length;
  return v;
}

DateTime? _nextCheck;
Future<void>? _checking;

/// Ask the repositories for updates: when the app starts, and when it comes back after half a day (an hour when one
/// didn't answer). [now]: whatever the time.
Future<void> checkSources({bool now = false}) => _checking ??= _check(now).whenComplete(() => _checking = null);

Future<void> _check(bool now) async {
  if (!now && (_nextCheck?.isAfter(DateTime.now()) ?? false)) return;
  try {
    await loadSources(); // what is known already, also offline
    final int failed;
    if (autoUpdateSources) {
      // One that wants a new website stays as it is, and is offered as an update.
      final r = await extensionsUpdateAll(unasked: true);
      failed = r.unreachable + r.failed;
      if (r.updated > 0) sourcesChanged.value++;
    } else {
      failed = await extensionsRefresh();
    }
    _nextCheck = DateTime.now().add(Duration(hours: failed == 0 ? 12 : 1));
    await loadSources();
  } catch (_) {}
}

void _openRepos(BuildContext context) {
  if (context.mounted) Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ReposPage()));
}

var _warned = false;

/// Once per run, when a repository was stopped because someone else signs it now.
Future<void> warnChangedKeys(BuildContext context) async {
  if (_warned || !(await reposList()).any((r) => !r.off && r.keyChanged) || !context.mounted) return;
  _warned = true;
  Toast.show(context, _keyChanged, icon: 'alert', action: 'Show', undo: () => _openRepos(context));
}

const _keyChanged = 'A repository’s signing key changed';

/// Update All, wherever it is tapped: updates what it can, then says what happened and, when a repository didn't
/// answer, leads to it. [only]: one source.
Future<void> updateSources(BuildContext context, {String? only}) async {
  UpdateResult? r;
  try {
    r = await extensionsUpdateAll(only: only, unasked: false);
  } catch (_) {}
  if (!context.mounted) return;
  final n = r?.updated ?? 0, failed = r?.failed ?? 0, gone = r?.unreachable ?? 0, changed = r?.keyChanged ?? 0;
  if (r != null && failed == 0 && changed == 0) {
    final done = n == 0 ? 'Sources are up to date' : '$n source${n == 1 ? '' : 's'} updated';
    return Toast.show(context, done, icon: 'tick', done: true);
  }
  Toast.show(
    context,
    changed > 0
        ? (n > 0 ? '$n updated. $_keyChanged' : _keyChanged)
        : n > 0
        ? '$n updated, $failed couldn’t be'
        : gone > 0
        ? (gone == 1 ? 'A repository didn’t answer' : '$gone repositories didn’t answer')
        : l10n.couldntUpdate,
    icon: 'alert',
    action: 'Show',
    undo: gone + changed == 0 ? null : () => _openRepos(context),
  );
}

/// More › Sources (Claude Design "Booktale sources", v9): every way to bring books in, and its settings. Reading from
/// them is Browse › Sources.
class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key});

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  ExtensionsView? _view;
  List<RepoRow>? _repos;
  var _clouds = const <PlaceKind>[];
  var _importing = false;

  @override
  void initState() {
    super.initState();
    Places.look().ignore();
    Places.kinds().then((k) => mounted ? setState(() => _clouds = [...k.where((k) => k.cloud)]) : null).ignore();
    _reload().then((_) => extensionsRefresh().then((_) => _reload())).ignore();
  }

  Future<void> _reload() async {
    final (v, repos) = (await loadSources(), await reposList());
    if (!mounted) return;
    setState(() {
      _view = v;
      _repos = repos;
    });
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    await _reload();
  }

  Future<void> _files() async {
    await pickBookFiles(context, onStart: () => setState(() => _importing = true));
    if (mounted) setState(() => _importing = false);
  }

  SetupRow _place(Place p) => SetupRow(
    key: Key('manage-${p.id}'),
    logo: PlaceLogo(p.kind),
    label: p.name,
    sub: p.locked
        ? 'Sign-in stopped working'
        : p.offline != null
        ? 'Offline'
        : p.kind.cloud
        ? 'Signed in'
        : p.host ?? p.kind.label,
    subColor: p.locked ? Paper.danger : null,
    action: p.locked ? 'Sign In' : null,
    onAction: () => reconnectPlace(context, p),
    chevron: !p.locked,
    onTap: () => _open(PlaceDetailPage(place: p)),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Places.changed,
    builder: (context, _) {
      final v = _view, repos = _repos;
      final clouds = [...Places.list.where((p) => p.kind.cloud)], servers = [...Places.list.where((p) => !p.kind.cloud)];
      final on = clouds.where((p) => !p.locked).length, connected = servers.where((p) => !p.locked).length;
      final mine = [...?v?.updates, ...?v?.installed]..sort((a, b) => b.inLibrary.compareTo(a.inLibrary));
      final updates = v?.updates.length ?? 0;
      final changed = repos?.where((r) => r.keyChanged && !r.off).firstOrNull;
      return TitlePage(
        children: [
          pageTitle('Sources', 'Bring your books into Booktale.'),
          SetupGroup(
            head: 'Import Books',
            first: true,
            children: [
              SetupRow(
                key: const Key('import-files'),
                icon: 'folder',
                label: 'From Files',
                sub: _importing ? 'Adding…' : 'EPUB, PDF, MOBI and more',
                busy: _importing,
                chevron: !_importing,
                onTap: _importing ? null : _files,
              ),
            ],
          ),
          // A drive needs this build to have its app key.
          if (_clouds.isNotEmpty || clouds.isNotEmpty)
            SetupGroup(
              head: 'Cloud Storage',
              state: on == 0 ? null : '$on signed in',
              children: [
                for (final p in clouds) _place(p),
                for (final k in _clouds)
                  if (!clouds.any((p) => p.kind == k))
                    SetupRow(
                      key: Key('manage-${k.id}'),
                      logo: PlaceLogo(k),
                      label: k.label,
                      sub: 'Sign in to import books',
                      chevron: true,
                      onTap: () => showCloudSheet(context, k),
                    ),
              ],
            ),
          SetupGroup(
            head: 'Your Catalogues',
            state: connected == 0 ? null : '$connected connected',
            children: [
              for (final p in servers) _place(p),
              SetupRow(
                key: const Key('manage-add'),
                icon: 'add',
                label: 'Add a Catalogue',
                sub: 'Calibre, Kavita, Komga and more',
                chevron: true,
                onTap: () => addPlace(context, catalogue: true),
              ),
            ],
          ),
          if (v != null && repos != null)
            SetupGroup(
              head: 'Novel Sources',
              state: mine.isEmpty ? null : '${mine.length} installed',
              children: [
                if (mine.isNotEmpty)
                  SetupRow(
                    key: const Key('ext-installed'),
                    icon: 'globe',
                    label: 'Installed',
                    sub: updates > 0
                        ? '$updates update${updates == 1 ? '' : 's'} available'
                        : mine.length > 2
                        ? '${mine.first.name} and ${mine.length - 1} more'
                        : mine.map((r) => r.name).join(' and '),
                    subColor: updates > 0 ? Paper.accent : null,
                    chevron: true,
                    onTap: () => _open(const NovelSourcesPage()),
                  ),
                if (repos.isNotEmpty)
                  SetupRow(
                    key: const Key('ext-more'),
                    icon: 'add',
                    label: 'Add Novel Sources',
                    sub: 'More websites from your repositories',
                    chevron: true,
                    onTap: () => _open(const NovelSourcesPage(more: true)),
                  ),
                if (repos.isNotEmpty)
                  SetupRow(
                    key: const Key('ext-repos'),
                    icon: 'layers',
                    label: 'Repositories',
                    sub: changed == null ? repos.map((r) => r.name).join(', ') : '${changed.name} needs your decision',
                    subColor: changed == null ? null : Paper.danger,
                    chevron: true,
                    onTap: () => _open(const ReposPage()),
                  )
                else
                  SetupRow(
                    key: const Key('ext-first-repo'),
                    icon: 'add',
                    label: 'Add a Repository',
                    sub: 'A list that novel sources come from',
                    chevron: true,
                    onTap: () async {
                      await addRepository(context);
                      await _reload();
                    },
                  ),
              ],
            ),
        ],
      );
    },
  );
}

/// The novel sources that are installed, A to Z; or, for [more], the ones there are to get, from [repo] or from all.
class NovelSourcesPage extends StatefulWidget {
  const NovelSourcesPage({super.key, this.more = false, this.repo});

  final bool more;
  final RepoRow? repo;

  @override
  State<NovelSourcesPage> createState() => _NovelSourcesPageState();
}

class _NovelSourcesPageState extends State<NovelSourcesPage> {
  ExtensionsView? _view;

  /// [NovelSourcesPage.repo]'s whole list.
  var _listed = const <ExtensionRow>[];
  final _busy = <String>{}; // installing or updating
  final _done = <String, ExtensionRow>{}; // just now
  var _updating = false;
  var _query = '';

  @override
  void initState() {
    super.initState();
    _reload().then((_) => extensionsRefresh().then((_) => _reload())).ignore();
  }

  Future<void> _reload() async {
    final v = await loadSources();
    final listed = widget.repo == null ? _listed : await repoExtensions(url: widget.repo!.url);
    if (!mounted) return;
    Set<String> on(ExtensionsView? v) => {
      for (final r in [...?v?.updates, ...?v?.installed])
        if (!r.needsReview) r.id,
    };
    // Browse, the library's banner and For You depend on which sources there are.
    if (_view != null && !setEquals(on(_view), on(v))) {
      libraryChanged.value++;
      sourcesChanged.value++;
    }
    setState(() {
      _view = v;
      _listed = listed;
    });
  }

  Future<void> _install(ExtensionRow r) async {
    setState(() => _busy.add(r.id));
    try {
      await extensionInstall(id: r.id);
    } catch (e) {
      if (mounted) Toast.show(context, 'Couldn’t install ${r.name}', icon: 'alert');
    }
    if (!mounted) return;
    _busy.remove(r.id);
    await _reload();
    if (!mounted) return;
    final on = _view!.installed.any((i) => i.id == r.id && !i.needsReview);
    if (on) {
      setState(() => _done[r.id] = r);
      Toast.show(
        context,
        '${r.name} is ready',
        icon: 'tick',
        action: 'Browse',
        undo: () => browseSource(context, r.id),
        done: true,
      );
    } else if (_view!.installed.any((i) => i.id == r.id)) {
      // From an untrusted repository: installed off, so the Review tap goes straight on to the review.
      await _review(r);
    }
  }

  Future<void> _updateAll() async {
    final had = [..._view!.updates];
    setState(() {
      _updating = true;
      _busy.addAll(had.map((r) => r.id));
    });
    await updateSources(context);
    if (!mounted) return;
    _busy.clear();
    _updating = false;
    await _reload();
    if (!mounted) return;
    final left = {for (final r in _view!.updates) r.id};
    setState(() => _done.addAll({for (final r in had) if (!left.contains(r.id)) r.id: r}));
  }

  Future<void> _review(ExtensionRow r) async {
    await reviewExtension(context, r.id);
    await _reload();
  }

  Future<void> _detail(ExtensionRow r) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ExtensionDetailPage(id: r.id)));
    await _reload();
  }

  /// ⋯ on Installed: what is set for all of them.
  Future<void> _menu(Rect anchor) async {
    Widget tick(bool on) => SizedBox(width: 20, child: on ? BtIcon('tick', color: Paper.accent) : null);
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 290,
      items: (context) => [
        Semantics(
          checked: autoUpdateSources,
          child: MenuRow(
            key: const Key('sources-auto'),
            leading: tick(autoUpdateSources),
            label: 'Update Automatically',
            detail: 'When you open Booktale',
            onTap: () => Navigator.of(context).pop('auto'),
          ),
        ),
        Semantics(
          checked: showAdultSources,
          child: MenuRow(
            key: const Key('sources-adult'),
            leading: tick(showAdultSources),
            label: 'Show 18+ Sources',
            detail: 'In Browse and Add Novel Sources',
            onTap: () => Navigator.of(context).pop('adult'),
          ),
        ),
        const MenuGap(),
        MenuRow(
          key: const Key('sources-check'),
          leading: tick(false),
          label: 'Check for Updates',
          onTap: () => Navigator.of(context).pop('check'),
        ),
      ],
    );
    switch (v) {
      case 'auto':
        await setAppPref(key: _autoKey, value: autoUpdateSources ? '' : 'on');
        if (autoUpdateSources) checkSources(now: true).then((_) => _reload()).ignore();
      case 'adult':
        await setAppPref(key: _adultKey, value: showAdultSources ? 'off' : '');
        sourcesChanged.value++;
      case 'check':
        await _check();
    }
    if (mounted) setState(() {});
  }

  Future<void> _check() async {
    Toast.show(context, 'Checking for updates…', icon: 'refresh');
    final failed = await extensionsRefresh().catchError((_) => 1);
    await _reload();
    if (!mounted) return;
    final n = _view!.updates.length;
    Toast.show(
      context,
      n > 0
          ? '$n update${n == 1 ? ' is' : 's are'} ready'
          : failed > 0
          ? 'A repository didn’t answer'
          : 'Sources are up to date',
      icon: n == 0 && failed > 0 ? 'alert' : 'tick',
      done: n > 0 || failed == 0,
    );
  }

  SetupRow _mine(ExtensionRow r) {
    final busy = _busy.contains(r.id), done = _done.containsKey(r.id), n = r.inLibrary;
    final news = r.updateTo != null;
    final review = r.needsReview && !busy;
    return SetupRow(
      key: Key('ext-${r.id}'),
      logo: SourceLogo(r.id, r.name, size: 30),
      label: r.name,
      adult: r.nsfw,
      sub: busy
          ? 'Updating…'
          : review
          ? 'Off until you review it'
          : done
          ? 'Updated'
          : news
          ? (r.changes == null ? 'Update available' : 'Update: ${r.changes}')
          : n == 0
          ? 'No novels in your library'
          : '$n novel${n == 1 ? '' : 's'} in your library',
      subColor: review
          ? Paper.danger
          : news && !busy
          ? Paper.accent
          : null,
      busy: busy,
      done: done && !busy && !review,
      action: review ? 'Review' : null,
      actionKey: Key('ext-review-${r.id}'),
      onAction: () => _review(r),
      chevron: !busy && !done && !review,
      onTap: () => _detail(r),
    );
  }

  SetupRow _new(ExtensionRow r, Set<String> have) {
    final busy = _busy.contains(r.id), done = have.contains(r.id);
    return SetupRow(
      key: Key('ext-${r.id}'),
      logo: SourceLogo(r.id, r.name, size: 30),
      label: r.name,
      adult: r.nsfw,
      sub: busy ? 'Installing…' : langName(r.lang),
      busy: busy,
      done: done,
      action: busy || done
          ? null
          : r.needsReview
          ? 'Review'
          : 'Install',
      actionKey: Key('ext-${r.needsReview ? 'review' : 'install'}-${r.id}'),
      onAction: () => _install(r),
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = _view, more = widget.more, repo = widget.repo;
    final mine = [...?v?.updates, ...?v?.installed], have = {for (final r in mine) r.id};
    final all = !more
        ? mine
        : [
            for (final r in repo != null ? _listed : {for (final r in [..._done.values, ...?v?.available]) r.id: r}.values)
              if (showAdultSources || !r.nsfw) r,
          ];
    all.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final q = _query.trim().toLowerCase();
    final found = [
      for (final r in all)
        if (r.name.toLowerCase().contains(q) || more && langName(r.lang).toLowerCase().contains(q)) r,
    ];
    final updates = v?.updates.length ?? 0;
    final from = {for (final r in all) r.repo};
    return TitlePage(
      action: more
          ? null
          : Builder(
              builder: (b) => GlassButton(
                key: const Key('sources-menu'),
                icon: 'more',
                label: 'Options',
                onTap: () => _menu(rectOf(b)),
              ),
            ),
      children: [
        InfoTitle(
          more ? 'Add Novel Sources' : 'Installed',
          v == null || all.isEmpty
              ? null
              : more
              ? 'From ${repo?.name ?? (from.length == 1 ? from.first : 'your repositories')}'
              : updates == 0
              ? '${all.length} novel source${all.length == 1 ? '' : 's'}, all up to date'
              : null,
        ),
        if (v == null)
          const Padding(
            padding: EdgeInsets.only(top: 80),
            child: Center(child: LoadingCat()),
          ),
        if (!more && updates > 0 && q.isEmpty)
          SetupGroup(
            first: true,
            children: [
              SetupRow(
                label: _updating ? 'Updating…' : '$updates Update${updates == 1 ? '' : 's'} Available',
                busy: _updating,
                action: _updating ? null : 'Update All',
                actionKey: const Key('ext-update-all'),
                onAction: _updateAll,
              ),
            ],
          ),
        // A list that fits on the screen is quicker to look over than to search.
        if (all.length > 8)
          Container(
            height: 40,
            margin: EdgeInsets.only(top: more || updates == 0 || q.isNotEmpty ? 8 : 22, bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(20)),
            child: Row(
              children: [
                BtIcon('search', size: 18, color: Paper.fg2),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('ext-search'),
                    onChanged: (q) => setState(() => _query = q),
                    style: Txt.body,
                    decoration: InputDecoration.collapsed(
                      hintText: 'Search',
                      hintStyle: Txt.body.copyWith(color: Paper.fg2),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (found.isNotEmpty) ...[
          if (all.length > 8) const SizedBox(height: 8) else SizedBox(height: !more && updates > 0 ? 22 : 8),
          Panel(indent: 56, radius: 20, children: [for (final r in found) more ? _new(r, have) : _mine(r)]),
        ],
        if (v != null && found.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 60, bottom: 20),
            child: Text(
              all.isNotEmpty
                  ? 'Nothing called “${_query.trim()}”'
                  : more && mine.isNotEmpty
                  ? 'You have every source from your repositories.'
                  : more
                  ? 'Add a repository to find novel sources.'
                  : 'No novel sources yet.',
              textAlign: TextAlign.center,
              style: Txt.subhead.copyWith(color: Paper.fg2),
            ),
          ),
        // From Browse there is no other way to one.
        if (v != null && more && all.isEmpty)
          Center(
            child: TintButton(
              key: const Key('ext-add-repo'),
              label: 'Repositories',
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ReposPage()));
                await _reload();
              },
            ),
          ),
      ],
    );
  }
}

/// Inset card sheet: tile, title, subtitle, fact rows, a primary button and a link (Figma 5.33, 5.36, 5.59).
Future<String?> _cardSheet(
  BuildContext context, {
  required Widget tile,
  required String title,
  String? subtitle,
  List<(String, String, bool)> facts = const [], // icon, text, warning
  required String primary,
  bool danger = false,
  required String link,
  Color? linkColor,
}) => showModalBottomSheet<String>(
  context: context,
  // Without it the sheet stops at 9/16 of the screen and a three-fact card overflows; the card sizes itself.
  isScrollControlled: true,
  sheetAnimationStyle: einkStyle,
  backgroundColor: Colors.transparent,
  barrierColor: Paper.dim,
  builder: (context) => SafeArea(
    child: Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
      decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(36)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          tile,
          const SizedBox(height: 14),
          Text(title, style: Txt.headline, textAlign: TextAlign.center),
          if (subtitle != null) ...[
            const SizedBox(height: 10),
            Text(subtitle, style: Txt.footnote, textAlign: TextAlign.center),
          ],
          if (facts.isNotEmpty) ...[
            const SizedBox(height: 14),
            Group(
              children: [
                for (final (icon, text, warn) in facts)
                  SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        const SizedBox(width: 16),
                        BtIcon(icon, size: 18, color: warn ? Paper.danger : (icon == 'tick' ? Paper.accent : Paper.fg)),
                        const SizedBox(width: 12),
                        Expanded(child: Text(text, style: Txt.subhead, maxLines: 2)),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: GestureDetector(
              key: const Key('sheet-primary'),
              onTap: () => Navigator.of(context).pop('primary'),
              child: Container(
                height: 50,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: danger ? Paper.danger : Paper.inverse,
                  borderRadius: BorderRadius.circular(25),
                ),
                child: Text(primary, style: Txt.button.copyWith(color: Paper.onInverse)),
              ),
            ),
          ),
          const SizedBox(height: 6),
          TextButton(
            key: const Key('sheet-link'),
            onPressed: () => Navigator.of(context).pop('link'),
            child: Text(link, style: Txt.body.copyWith(color: linkColor ?? Paper.danger)),
          ),
        ],
      ),
    ),
  ),
);

/// Review Extension (Figma 5.36): Trust and Turn On, or Remove. Returns true when the extension is on.
Future<bool> reviewExtension(BuildContext context, String id) async {
  final d = await extensionDetail(id: id);
  final from = await repoLink(url: d.repoUrl);
  if (!context.mounted) return false;
  final v = await _cardSheet(
    context,
    tile: SourceLogo(d.id, d.name, size: 64),
    title: d.name,
    subtitle: 'From $from · v${d.version}',
    facts: [
      ('globe', 'Reads pages from ${d.domains.join(', ')}', false),
      ('tick', 'Can’t see your library, notes or files', false),
      if (!d.repoTrusted)
        ('alert', 'Not signed by a trusted repository', true)
      else
        ('alert', 'Update reaches a new website', true),
    ],
    primary: 'Trust and Turn On',
    link: 'Remove Source',
  );
  if (v == 'primary') {
    await extensionTrust(id: id);
    return true;
  }
  if (v == 'link') await extensionUninstall(id: id);
  return false;
}

/// One novel source: what it is, its settings, and removing it.
class ExtensionDetailPage extends StatefulWidget {
  const ExtensionDetailPage({super.key, required this.id});

  final String id;

  @override
  State<ExtensionDetailPage> createState() => _ExtensionDetailPageState();
}

class _ExtensionDetailPageState extends State<ExtensionDetailPage> {
  ExtensionDetail? _d;
  ExtensionRow? _update;
  RepoRow? _repo;
  bool? _pinned; // null: it is off, so it isn't in Browse
  var _updating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await extensionDetail(id: widget.id);
    final (v, all, repos) = (await loadSources(), await sourcesList(), await reposList());
    if (!mounted) return;
    setState(() {
      _d = d;
      _update = v.updates.where((r) => r.id == d.id).firstOrNull;
      _pinned = all.where((s) => s.id == d.id).firstOrNull?.pinned;
      _repo = repos.where((r) => r.url == d.repoUrl).firstOrNull;
    });
  }

  Future<void> _pin() async {
    final on = !_pinned!;
    setState(() => _pinned = on);
    await sourcePin(sourceId: widget.id, pinned: on);
    sourcesChanged.value++;
  }

  Future<void> _updateNow() async {
    setState(() => _updating = true);
    await updateSources(context, only: widget.id);
    await _load();
    if (mounted) setState(() => _updating = false);
  }

  /// A source that moved: its requests go to the new address.
  Future<void> _website(ExtensionDetail d) async {
    await showShelfNameDialog(
      context,
      title: 'Website Address',
      message: 'Where ${d.name} lives now, if it moved. Leave empty to use ${_host(d.baseUrl)}.',
      action: 'Save',
      hint: 'novel-site.com',
      initial: sourceWebsite(id: d.id) ?? d.baseUrl,
      save: (v) => setSourceWebsite(id: d.id, url: v.trim() == d.baseUrl ? '' : v),
    );
    if (mounted) setState(() {});
  }

  Future<void> _remove(ExtensionDetail d) async {
    final n = d.inLibrary;
    final yes = await confirm(
      context,
      title: 'Remove ${d.name}?',
      message: n == 0
          ? 'You can install it again from Add Novel Sources.'
          : '$n novel${n == 1 ? ' stays' : 's stay'} in your library but won’t get new chapters.',
      action: 'Remove',
    );
    if (!yes) return;
    await extensionUninstall(id: d.id);
    libraryChanged.value++;
    sourcesChanged.value++;
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (d == null) return const TitlePage(children: []);
    final site = sourceWebsite(id: d.id) ?? d.baseUrl, repo = _repo;
    return TitlePage(
      top: 48,
      children: [
        LogoTitle(
          d.name,
          'Website · ${langName(d.lang)} · Version ${d.version}',
          logo: SourceLogo(d.id, d.name, size: 64),
          adult: d.nsfw,
        ),
        if (d.needsReview)
          SetupGroup(
            children: [
              SetupRow(
                label: 'Off Until You Review It',
                color: Paper.danger,
                sub: d.repoTrusted ? 'It wants to reach a new website' : 'Its repository isn’t trusted',
                action: 'Review',
                onAction: () async {
                  await reviewExtension(context, d.id);
                  sourcesChanged.value++;
                  final gone = !(await installedIds()).contains(d.id);
                  if (!context.mounted) return;
                  gone ? Navigator.of(context).pop() : await _load();
                },
              ),
            ],
          )
        else if (_update != null)
          SetupGroup(
            children: [
              SetupRow(
                label: _updating ? 'Updating…' : 'Update Available',
                sub: _update!.changes ?? 'Version ${_update!.updateTo}',
                busy: _updating,
                action: _updating ? null : 'Update',
                actionKey: const Key('ext-update'),
                onAction: _updateNow,
              ),
            ],
          ),
        if (_pinned != null)
          SetupGroup(
            children: [SetupRow(key: const Key('ext-pin'), label: 'Pin to Top', info: true, on: _pinned, onTap: _pin)],
          ),
        SetupGroup(
          label: 'Website',
          children: [
            SetupRow(
              key: const Key('source-website'),
              label: 'Address',
              info: true,
              value: _host(site),
              chevron: true,
              onTap: () => _website(d),
            ),
            SetupRow(
              key: const Key('source-open'),
              label: 'Open Website',
              info: true,
              chevron: true,
              onTap: () async {
                final ok = await openSite(site, d.name, home: site);
                if (ok && context.mounted) Toast.show(context, '${d.name} is ready', icon: 'tick', done: true);
              },
            ),
          ],
        ),
        SetupGroup(
          label: 'If Something’s Wrong',
          children: [
            SetupRow(
              key: const Key('clear-cookies'),
              label: 'Clear Cookies',
              info: true,
              color: Paper.accent,
              onTap: () async {
                await sourceClearCookies(id: d.id);
                await setAppPref(key: 'signin.${d.id}', value: '');
                if (context.mounted) Toast.show(context, 'Cookies cleared for ${d.name}', icon: 'tick');
              },
            ),
            SetupRow(
              key: const Key('clear-saved'),
              label: 'Clear Saved Pages',
              info: true,
              color: Paper.accent,
              onTap: () async {
                final bytes = (await sourceClearSaved(id: d.id)).toInt();
                final size = bytes >= 1 << 20 ? '${(bytes / (1 << 20)).round()} MB' : '${(bytes / 1024).ceil()} KB';
                if (context.mounted) Toast.show(context, 'Cleared $size of saved pages', icon: 'tick');
              },
            ),
          ],
        ),
        SetupGroup(
          children: [
            SetupRow(label: 'In Your Library', value: '${d.inLibrary} novel${d.inLibrary == 1 ? '' : 's'}'),
            SetupRow(
              label: 'Repository',
              info: true,
              value: d.repo,
              chevron: repo != null,
              onTap: repo == null
                  ? null
                  : () async {
                      await Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => RepoDetailPage(repo: repo)));
                      await _load();
                    },
            ),
          ],
        ),
        SetupGroup(
          children: [
            SetupRow(
              key: const Key('ext-uninstall'),
              label: 'Remove ${d.name}',
              color: Paper.danger,
              onTap: () => _remove(d),
            ),
          ],
        ),
      ],
    );
  }
}

String _host(String url) => Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? url;

/// Trust a repository, once it has been looked over; or, when someone else signs it now, take the new owner.
Future<void> reviewRepository(BuildContext context, RepoRow r) async {
  if (r.keyChanged) {
    final yes = await confirm(
      context,
      title: 'Trust the New Owner?',
      message: 'Only do this if the owner has told you their signing key changed.',
      action: 'Trust',
      destructive: false,
    );
    if (!yes) return;
    try {
      await repoTrust(url: r.url);
      await loadSources();
      if (context.mounted) Toast.show(context, '${r.name} is back in use', icon: 'tick', done: true);
    } catch (_) {
      if (context.mounted) Toast.show(context, 'The repository didn’t answer. Try again later.', icon: 'alert');
    }
    return;
  }
  final link = await repoLink(url: r.url);
  if (!context.mounted) return;
  final n = _sources(r.count);
  final v = await _cardSheet(
    context,
    tile: LetterTile('', size: 64, child: BtIcon('layers', size: 30, color: Paper.accent)),
    title: link.contains('/') ? link.substring(link.indexOf('/') + 1) : link,
    subtitle: '${link.split('/').first} · $n',
    facts: [
      ('globe', 'Lets you install $n', false),
      ('tick', 'Can’t see your library, notes or files', false),
      if (r.signed)
        ('tick', 'Signed: only its owner can send updates', false)
      else
        ('alert', 'Not signed: anyone who takes it over can send updates', true),
      ('alert', 'Not verified by Booktale', true),
    ],
    primary: 'Trust Repository',
    link: 'Remove Repository',
  );
  if (v == 'primary') await repoTrust(url: r.url);
  if (v == 'link') await repoRemove(url: r.url);
}

String _sources(int n) => '$n novel source${n == 1 ? '' : 's'}';

/// Paste a repository's link; a new one is then looked over.
Future<void> addRepository(BuildContext context) async {
  final field = TextEditingController();
  String? error;
  RepoRow? added;
  StateSetter? redraw;
  await showBtSheet<void>(
    context,
    title: 'Add a Repository',
    confirmKey: const Key('repo-add-confirm'),
    onConfirm: (sheet) async {
      try {
        added = await repoAdd(link: field.text);
        if (sheet.mounted) Navigator.of(sheet).pop();
      } catch (e) {
        redraw?.call(
          () => error = '$e'.contains('signature')
              ? 'This repository’s signature doesn’t match. If it was just updated, try again in a few minutes.'
              : 'That link isn’t a repository. Check it and try again.',
        );
      }
    },
    builder: (context, setState) {
      redraw = setState;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 50,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(14)),
              alignment: Alignment.centerLeft,
              child: TextField(
                key: const Key('repo-add-field'),
                controller: field,
                autofocus: true,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                style: Txt.body,
                decoration: InputDecoration.collapsed(
                  hintText: 'github.com/owner/repo',
                  hintStyle: Txt.body.copyWith(color: Paper.fg2),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              error ?? 'Paste a repository link. You’ll review it before any of its sources turn on.',
              style: Txt.footnote.copyWith(color: error != null ? Paper.danger : Paper.fg2),
            ),
          ],
        ),
      );
    },
  );
  final r = added;
  if (r != null && !r.trusted && context.mounted) await reviewRepository(context, r);
}

/// The lists novel sources are installed from.
class ReposPage extends StatefulWidget {
  const ReposPage({super.key});

  @override
  State<ReposPage> createState() => _ReposPageState();
}

class _ReposPageState extends State<ReposPage> {
  List<RepoRow>? _repos;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final r = await reposList();
    if (mounted) setState(() => _repos = r);
  }

  Future<void> _then(Future<void> done) async {
    await done;
    await _reload();
  }

  /// Debug builds: the plugins a laptop serves over adb (`tools/serve.sh` in a plugins checkout), to test them
  /// before they're published.
  Future<void> _addDev() async {
    try {
      final r = await repoAdd(link: 'http://127.0.0.1:8000/index.json');
      if (!r.trusted && mounted) await reviewRepository(context, r);
    } catch (_) {
      if (mounted) Toast.show(context, 'Run tools/serve.sh on your computer first', icon: 'alert');
    }
  }

  SetupRow _row(RepoRow r) {
    final waits = !r.trusted && !r.keyChanged;
    return SetupRow(
      key: Key('repo-${r.name}'),
      icon: 'layers',
      label: r.name,
      sub: r.off
          ? 'Turned off'
          : r.keyChanged
          ? 'Paused: its owner may have changed'
          : waits
          ? 'Not in use until you trust it'
          : '${_sources(r.count)}${r.installed == 0 ? '' : ', ${r.installed} installed'}',
      subColor: r.keyChanged && !r.off ? Paper.danger : null,
      action: waits ? 'Trust…' : null,
      actionKey: Key('repo-trust-${r.name}'),
      onAction: () => _then(reviewRepository(context, r)),
      chevron: !waits,
      onTap: () =>
          _then(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RepoDetailPage(repo: r)))),
    );
  }

  @override
  Widget build(BuildContext context) => TitlePage(
    children: [
      const InfoTitle('Repositories', 'The lists your novel sources are installed from.'),
      SetupGroup(
        first: true,
        children: [
          for (final r in _repos ?? <RepoRow>[]) _row(r),
          SetupRow(
            key: const Key('repo-add'),
            icon: 'add',
            label: 'Add a Repository',
            sub: 'Paste its link',
            chevron: true,
            onTap: () => _then(addRepository(context)),
          ),
          if (kDebugMode)
            SetupRow(
              key: const Key('repo-add-dev'),
              icon: 'extension',
              label: 'Add Developer Repository',
              onTap: () => _then(_addDev()),
            ),
        ],
      ),
      pageNote('Sources run inside Booktale, so add only repositories from people you trust.'),
    ],
  );
}

/// One repository: whether it is used, what it offers, and who signs it.
class RepoDetailPage extends StatefulWidget {
  const RepoDetailPage({super.key, required this.repo});

  final RepoRow repo;

  @override
  State<RepoDetailPage> createState() => _RepoDetailPageState();
}

class _RepoDetailPageState extends State<RepoDetailPage> {
  late var _r = widget.repo;
  var _link = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final link = await repoLink(url: _r.url);
    final r = (await reposList()).where((r) => r.url == _r.url).firstOrNull;
    if (!mounted) return;
    if (r == null) return Navigator.of(context).pop(); // removed
    setState(() {
      _r = r;
      _link = link;
    });
  }

  Future<void> _toggle() async {
    await repoSetOff(url: _r.url, off: !_r.off);
    await loadSources();
    await _load();
    if (!_r.off) extensionsRefresh().then((_) => loadSources()).ignore();
  }

  Future<void> _review() async {
    await reviewRepository(context, _r);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final r = _r, moved = r.keyChanged, waits = !r.trusted && !moved;
    return TitlePage(
      top: 48,
      children: [
        LogoTitle(
          r.name,
          moved
              ? 'Paused: its owner may have changed'
              : waits
              ? 'Not in use yet'
              : _sources(r.count),
          logo: LetterTile('', size: 64, tint: true, child: BtIcon('layers', size: 32, color: Paper.accent)),
        ),
        if (moved || waits) ...[
          SetupGroup(
            children: [
              SetupRow(
                key: const Key('repo-trust'),
                label: moved ? 'Trust the New Owner…' : 'Trust ${r.name}…',
                color: Paper.accent,
                onTap: _review,
              ),
            ],
          ),
          pageNote(
            moved
                ? 'This list is now signed with a different key. The owner may have replaced it, or someone else may be '
                      'sending updates. Nothing is installed or updated from it until you decide.'
                : 'Nothing can be installed from it until you trust it.',
          ),
        ] else
          SetupGroup(
            children: [
              SetupRow(key: const Key('repo-on'), label: 'Use This Repository', info: true, on: !r.off, onTap: _toggle),
            ],
          ),
        SetupGroup(
          children: [
            if (!moved && !waits && !r.off)
              SetupRow(
                key: const Key('repo-sources'),
                label: 'Novel Sources',
                value: r.installed == 0 ? '${r.count}' : '${r.installed} of ${r.count} installed',
                chevron: true,
                onTap: () async {
                  await Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => NovelSourcesPage(more: true, repo: r)));
                  await _load();
                },
              ),
            SetupRow(label: 'Address', value: _link),
            SetupRow(
              label: 'Signed by Owner',
              info: true,
              value: moved
                  ? 'Key changed'
                  : r.signed
                  ? 'Yes'
                  : 'No',
            ),
          ],
        ),
        SetupGroup(
          children: [
            SetupRow(
              key: const Key('repo-remove'),
              label: 'Remove ${r.name}',
              color: Paper.danger,
              onTap: () async {
                final yes = await confirm(
                  context,
                  title: 'Remove ${r.name}?',
                  message: 'Its installed sources keep working, but won’t get updates.',
                  action: 'Remove',
                );
                if (!yes) return;
                await repoRemove(url: r.url);
                await loadSources();
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          ],
        ),
      ],
    );
  }
}
