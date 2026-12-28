import 'package:flutter/foundation.dart' show ValueNotifier, kDebugMode, setEquals;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/extensions.dart';
import '../../src/rust/api/sources.dart' show setSourceWebsite, sourceWebsite, sourcesList;
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import '../library/shelves.dart' show showShelfNameDialog;
import 'place_pages.dart' show PlacesPanel;
import 'browse.dart' show AdultLabel, SourceLogo, SourcePage, openInBrowser;
import '../library/library_page.dart' show libraryChanged;
import '../more/settings_help.dart';
import '../../theme/faq.dart';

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
/// didn't answer).
Future<void> checkSources() => _checking ??= _check().whenComplete(() => _checking = null);

Future<void> _check() async {
  if (_nextCheck?.isAfter(DateTime.now()) ?? false) return;
  try {
    await loadSources(); // what is known already, also offline
    final failed = await extensionsRefresh();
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
/// answer, leads to it.
Future<void> updateSources(BuildContext context) async {
  UpdateResult? r;
  try {
    r = await extensionsUpdateAll();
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

/// More › Sources: every place books come from. Only the ways in; each list has a page of its own.
class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key});

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  ExtensionsView? _view;
  int? _repos;

  @override
  void initState() {
    super.initState();
    _reload().then((_) => extensionsRefresh().then((_) => _reload())).catchError((_) {});
  }

  Future<void> _reload() async {
    final (v, repos) = (await loadSources(), await reposList());
    if (!mounted) return;
    setState(() {
      _view = v;
      _repos = repos.length;
    });
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final v = _view;
    return TitlePage(
      action: helpButton(context, 'About Sources', faq: extensionsFaq, quiet: true),
      children: [
        pageTitle('Sources'),
        pageLabel('Cloud & Catalogues'),
        const PlacesPanel(),
        const SizedBox(height: 6),
        pageLabel('Novel Sources'),
        Panel(
          indent: 56,
          radius: 20,
          children: [
            IconRow(
              key: const Key('ext-installed'),
              icon: 'extension',
              label: 'Installed',
              value: v == null ? null : '${v.updates.length + v.installed.length}',
              badge: v?.updates.length,
              onTap: () => _open(const NovelSourcesPage()),
            ),
            IconRow(
              key: const Key('ext-more'),
              icon: 'download',
              label: 'Get More',
              value: v == null ? null : '${v.available.length}',
              onTap: () => _open(const NovelSourcesPage(more: true)),
            ),
            IconRow(
              key: const Key('ext-repos'),
              icon: 'folder',
              label: 'Repositories',
              value: _repos == null ? null : '$_repos',
              onTap: () => _open(const ReposPage()),
            ),
          ],
        ),
      ],
    );
  }
}

/// The novel sources that are installed, updates first; or, for [more], the ones there are to get.
class NovelSourcesPage extends StatefulWidget {
  const NovelSourcesPage({super.key, this.more = false});

  final bool more;

  @override
  State<NovelSourcesPage> createState() => _NovelSourcesPageState();
}

class _NovelSourcesPageState extends State<NovelSourcesPage> {
  ExtensionsView? _view;
  final _busy = <String>{}; // ids installing
  var _updating = false;
  String? _lang; // null = All
  var _query = '';

  @override
  void initState() {
    super.initState();
    _reload().then((_) => extensionsRefresh().then((_) => _reload()).catchError((_) {}));
  }

  Future<void> _reload() async {
    final v = await loadSources();
    if (!mounted) return;
    Set<String> on(ExtensionsView? v) => {
      for (final r in [...?v?.updates, ...?v?.installed])
        if (!r.needsReview) r.id,
    };
    // Library's banner and For You depend on which sources there are.
    if (_view != null && !setEquals(on(_view), on(v))) libraryChanged.value++;
    setState(() => _view = v);
  }

  List<ExtensionRow> _filter(List<ExtensionRow> rows) => [
    for (final r in rows)
      if ((_lang == null || r.lang == _lang) && r.name.toLowerCase().contains(_query.toLowerCase())) r,
  ];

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
      Toast.show(
        context,
        '${r.name} is ready',
        icon: 'tick',
        action: 'Browse',
        undo: () => browseSource(context, r.id), done: true);
    } else if (_view!.installed.any((i) => i.id == r.id)) {
      // From an untrusted repository: installed off, so the Review tap goes straight on to the review.
      await _review(r);
    }
  }

  Future<void> _updateAll() async {
    setState(() => _updating = true);
    await updateSources(context);
    if (!mounted) return;
    setState(() => _updating = false);
    await _reload();
  }

  Future<void> _review(ExtensionRow r) async {
    await reviewExtension(context, r.id);
    _reload();
  }

  Future<void> _detail(ExtensionRow r) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ExtensionDetailPage(id: r.id)));
    _reload();
  }

  Widget _row(ExtensionRow r, {required String kind}) {
    final busy = _busy.contains(r.id);
    // Only what sets a row apart: a version on each says nothing.
    String? detail;
    Color? detailColor;
    final Widget trailing;
    if (busy) {
      detail = 'Installing…';
      trailing = LoadingCat.small(color: Paper.accent);
    } else if (kind == 'update') {
      detail = 'v${r.version} → v${r.updateTo}${r.changes != null ? ' · ${r.changes}' : ''}';
      trailing = BtIcon('chev-right', size: 15, color: Paper.fg2);
    } else if (r.needsReview) {
      detail = 'Not from a trusted source';
      detailColor = Paper.danger;
      trailing = TintButton(
        key: Key('ext-review-${r.id}'),
        label: 'Review',
        onTap: () => kind == 'installed' ? _review(r) : _install(r),
      );
    } else if (kind == 'available') {
      trailing = Semantics(
        button: true,
        label: 'Install ${r.name}',
        excludeSemantics: true,
        child: Pressable(
          key: Key('ext-install-${r.id}'),
          onTap: () => _install(r),
          child: SizedBox(
            width: 44,
            height: 60,
            child: Align(alignment: Alignment.centerRight, child: BtIcon('download', size: 20, color: Paper.accent)),
          ),
        ),
      );
    } else {
      trailing = BtIcon('chev-right', size: 15, color: Paper.fg2);
    }
    return GestureDetector(
      key: Key('ext-${r.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: kind == 'available' ? null : () => _detail(r),
      child: SizedBox(
        height: 60,
        child: Row(
          children: [
            const SizedBox(width: 14),
            SourceLogo(r.id, r.name),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: Text(r.name, style: Txt.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      if (r.nsfw) const AdultLabel(),
                    ],
                  ),
                  if (detail != null)
                    Row(
                      children: [
                        if (detailColor != null) ...[
                          BtIcon('alert', size: 12, color: detailColor),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Txt.caption.copyWith(fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)], color: detailColor ?? Paper.fg),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing,
            const SizedBox(width: 14),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = _view, more = widget.more;
    final all = v == null ? <ExtensionRow>[] : (more ? v.available : [...v.updates, ...v.installed]);
    final langs = {for (final r in all) r.lang}.toList()..sort();
    final updates = _filter(more ? [] : v?.updates ?? []), rest = _filter((more ? v?.available : v?.installed) ?? []);
    return TitlePage(
      children: [
        pageTitle(more ? 'Get More' : 'Installed'),
        // A list that fits on the screen is quicker to look over than to search.
        if (all.length > 8) ...[
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(20)),
            child: Row(
              children: [
                BtIcon('search', size: 17, color: Paper.fg2),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('ext-search'),
                    onChanged: (q) => setState(() => _query = q),
                    style: Txt.body,
                    decoration: InputDecoration.collapsed(
                      hintText: 'Search novel sources',
                      hintStyle: Txt.body.copyWith(color: Paper.fg2),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (langs.length > 1) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                OptionChip(label: 'All', on: _lang == null, onTap: () => setState(() => _lang = null)),
                for (final l in langs) ...[
                  const SizedBox(width: 8),
                  OptionChip(label: langName(l), on: _lang == l, onTap: () => setState(() => _lang = l)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (v == null)
          const Padding(
            padding: EdgeInsets.only(top: 80),
            child: Center(child: LoadingCat()),
          ),
        if (updates.isNotEmpty) ...[
          pageLabel(
            'Updates',
            trailing: _updating
                ? Text('Updating…', style: Txt.footnote)
                : GestureDetector(
                    key: const Key('ext-update-all'),
                    onTap: _updateAll,
                    child: Text('Update All', style: Txt.footnote.copyWith(color: Paper.accent)),
                  ),
          ),
          Panel(children: [for (final r in updates) _row(r, kind: 'update')]),
          if (rest.isNotEmpty) pageLabel('Up to Date'),
        ],
        if (rest.isNotEmpty) Panel(children: [for (final r in rest) _row(r, kind: more ? 'available' : 'installed')]),
        if (v != null && updates.isEmpty && rest.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 60, bottom: 20),
            child: Text(
              all.isNotEmpty
                  ? 'No sources match.'
                  : more && v.installed.isNotEmpty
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
                _reload();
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

/// Extension Detail (Figma 5.29).
class ExtensionDetailPage extends StatefulWidget {
  const ExtensionDetailPage({super.key, required this.id});

  final String id;

  @override
  State<ExtensionDetailPage> createState() => _ExtensionDetailPageState();
}

class _ExtensionDetailPageState extends State<ExtensionDetailPage> {
  ExtensionDetail? _d;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await extensionDetail(id: widget.id);
    if (mounted) setState(() => _d = d);
  }

  /// Figma 5.33.
  Future<void> _uninstall(ExtensionDetail d) async {
    final n = d.inLibrary;
    final v = await _cardSheet(
      context,
      tile: SourceLogo(d.id, d.name, size: 64),
      title: 'Uninstall ${d.name}?',
      subtitle: n == 0
          ? 'You can install it again from Sources.'
          : '$n novel${n == 1 ? '' : 's'} in your library use${n == 1 ? 's' : ''} it. They stay in your library but won’t get new chapters.',
      primary: 'Uninstall',
      danger: true,
      link: 'Cancel',
      linkColor: Paper.accent,
    );
    if (v != 'primary') return;
    await extensionUninstall(id: d.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final pad = MediaQuery.paddingOf(context);
    String host(String url) => Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? url;
    return Scaffold(
      backgroundColor: Paper.bg,
      body: Stack(
        children: [
          if (d != null)
            ListView(
              padding: EdgeInsets.fromLTRB(16, pad.top + 50, 16, pad.bottom + 32),
              children: [
                Center(child: SourceLogo(d.id, d.name, size: 64)),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(child: Text(d.name, textAlign: TextAlign.center, style: Txt.section)),
                    if (d.nsfw) const AdultLabel(),
                  ],
                ),
                const SizedBox(height: 6),
                Text('v${d.version} · ${langName(d.lang)}', textAlign: TextAlign.center, style: Txt.footnote),
                const SizedBox(height: 22),
                Group(
                  children: [
                    OptionRow(
                      label: 'Website',
                      trailing: Text(host(d.baseUrl), style: Txt.body.copyWith(color: Paper.fg2)),
                      onTap: () => openInBrowser(d.baseUrl),
                    ),
                    OptionRow(
                      label: 'Repository',
                      trailing: Text(d.repo, style: Txt.body.copyWith(color: Paper.fg2)),
                    ),
                    OptionRow(
                      label: 'In Your Library',
                      trailing: Text(
                        '${d.inLibrary} novel${d.inLibrary == 1 ? '' : 's'}',
                        style: Txt.body.copyWith(color: Paper.fg2),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (d.installed && !d.needsReview)
                  Group(
                    children: [
                      OptionRow(
                        label: 'Browse ${d.name}',
                        trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
                        onTap: () => browseSource(context, d.id),
                      ),
                      OptionRow(
                        key: const Key('ext-settings'),
                        label: 'Source Settings',
                        trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
                        onTap: () =>
                            Navigator.of(context)
                                .push(MaterialPageRoute<void>(builder: (_) => SourceSettingsPage(detail: d))),
                      ),
                    ],
                  )
                else if (d.installed)
                  Group(
                    children: [
                      OptionRow(
                        label: 'Review',
                        trailing: BtIcon('chev-right', size: 15, color: Paper.fg2),
                        onTap: () async {
                          await reviewExtension(context, d.id);
                          _load();
                        },
                      ),
                    ],
                  ),
                const SizedBox(height: 12),
                if (d.installed)
                  Group(
                    children: [
                      OptionRow(
                        key: const Key('ext-uninstall'),
                        label: 'Uninstall Source',
                        color: Paper.danger,
                        onTap: () => _uninstall(d),
                      ),
                    ],
                  ),
              ],
            ),
          Positioned(
            top: pad.top + 6,
            left: 16,
            child: GlassButton(icon: 'back', label: 'Back', onTap: () => Navigator.of(context).pop()),
          ),
        ],
      ),
    );
  }
}

/// Source Settings (Figma 5.30–5.32). Website can move the source to a new address; Language is the plugin's.
class SourceSettingsPage extends StatefulWidget {
  const SourceSettingsPage({super.key, required this.detail});

  final ExtensionDetail detail;

  @override
  State<SourceSettingsPage> createState() => _SourceSettingsPageState();
}

class _SourceSettingsPageState extends State<SourceSettingsPage> {
  Future<void> _website() async {
    final d = widget.detail;
    await showShelfNameDialog(
      context,
      title: 'Website',
      message: 'Where ${d.name} lives now. Leave empty to use ${Uri.tryParse(d.baseUrl)?.host ?? d.baseUrl}.',
      action: 'Save',
      hint: 'novel-site.com',
      initial: sourceWebsite(id: d.id) ?? d.baseUrl,
      save: (v) => setSourceWebsite(id: d.id, url: v.trim() == d.baseUrl ? '' : v),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detail;
    final site = sourceWebsite(id: d.id) ?? d.baseUrl;
    final host = Uri.tryParse(site)?.host.replaceFirst('www.', '') ?? site;
    Widget action(String label, Future<void> Function() onTap, Key key) =>
        OptionRow(key: key, label: label, color: Paper.accent, onTap: onTap);
    return TitlePage(
      children: [
        pageTitle('Source Settings', d.name),
        Group(
          children: [
            OptionRow(
              key: const Key('source-website'),
              label: 'Website',
              trailing: Text(host, style: Txt.body.copyWith(color: Paper.fg2)),
              onTap: _website,
            ),
            OptionRow(
              label: 'Language',
              trailing: Text(langName(d.lang), style: Txt.body.copyWith(color: Paper.fg2)),
            ),
          ],
        ),
        pageNote('Change the website if the source moves to a new address.'),
        const SizedBox(height: 16),
        Group(
          children: [
            action('Clear Cookies', () async {
              await sourceClearCookies(id: d.id);
              if (context.mounted) Toast.show(context, 'Cookies cleared for ${d.name}', icon: 'tick');
            }, const Key('clear-cookies')),
            action('Clear Saved Pages', () async {
              final bytes = (await sourceClearSaved(id: d.id)).toInt();
              final size = bytes >= 1 << 20 ? '${(bytes / (1 << 20)).round()} MB' : '${(bytes / 1024).ceil()} KB';
              if (context.mounted) Toast.show(context, 'Cleared $size of saved pages', icon: 'tick');
            }, const Key('clear-saved')),
          ],
        ),
        pageNote('Clearing cookies can fix sign-in and site-check problems.'),
      ],
    );
  }
}

/// Repositories (Figma 5.55, 5.57–5.59).
class ReposPage extends StatefulWidget {
  const ReposPage({super.key});

  @override
  State<ReposPage> createState() => _ReposPageState();
}

class _ReposPageState extends State<ReposPage> {
  List<RepoRow>? _repos;
  final _links = <String, String>{};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final r = await reposList();
    for (final x in r) {
      _links[x.url] = await repoLink(url: x.url);
    }
    if (mounted) setState(() => _repos = r);
  }

  /// Review Repository (Figma 5.59), or, once its signing key changed, whether to take the new one.
  Future<void> _review(RepoRow r) async {
    final link = _links[r.url] ?? await repoLink(url: r.url);
    if (!mounted) return;
    if (r.keyChanged) {
      final v = await _cardSheet(
        context,
        tile: LetterTile('', size: 64, child: BtIcon('alert', size: 30, color: Paper.danger)),
        title: 'Signing Key Changed',
        subtitle:
            'Updates from ${r.name} stopped because it’s no longer signed by the same owner. '
            'Check with the owner before you trust it again.',
        facts: [
          ('folder', link, false),
          ('tick', 'Your installed sources keep working', false),
          ('alert', 'Someone else may have taken it over', true),
        ],
        primary: 'Trust New Key',
        danger: true,
        link: 'Remove Repository',
      );
      if (v == 'primary') {
        try {
          await repoTrust(url: r.url);
          await loadSources();
        } catch (_) {
          if (mounted) Toast.show(context, 'The repository didn’t answer. Try again later.', icon: 'alert');
        }
      }
      if (v == 'link') await repoRemove(url: r.url);
      return _reload();
    }
    final host = link.split('/').first;
    final v = await _cardSheet(
      context,
      tile: LetterTile('', size: 64, child: BtIcon('folder', size: 30, color: Paper.accent)),
      title: link.contains('/') ? link.substring(link.indexOf('/') + 1) : link,
      subtitle: '$host · ${r.count} source${r.count == 1 ? '' : 's'}',
      facts: [
        ('globe', 'Lets you install ${r.count} source${r.count == 1 ? '' : 's'}', false),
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
    _reload();
  }

  /// Add Repository (Figma 5.57, 5.58).
  Future<void> _add() async {
    final field = TextEditingController();
    String? error;
    RepoRow? added;
    StateSetter? redraw;
    await showBtSheet<void>(
      context,
      title: 'Add Repository',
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
    await _reload();
    final r = added;
    if (r != null && !r.trusted && mounted) await _review(r);
  }

  /// Debug builds: the plugins a laptop serves over adb (`tools/serve.sh` in a plugins checkout), to test them
  /// before they're published.
  Future<void> _addDev() async {
    try {
      final r = await repoAdd(link: 'http://127.0.0.1:8000/index.json');
      await _reload();
      if (!r.trusted && mounted) await _review(r);
    } catch (_) {
      if (mounted) Toast.show(context, 'Run tools/serve.sh on your computer first', icon: 'alert');
    }
  }

  Widget _row(RepoRow r) {
    final link = _links[r.url] ?? r.name;
    final warn = !r.trusted || r.keyChanged;
    final state = r.off
        ? 'Off'
        : r.keyChanged
        ? 'Key changed'
        : !r.trusted
        ? 'Not verified'
        : r.signed
        ? 'Signed'
        : 'Not signed';
    return GestureDetector(
      key: Key('repo-${r.name}'),
      behavior: HitTestBehavior.opaque,
      onTap: r.keyChanged
          ? () => _review(r)
          : r.trusted
          ? () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RepoDetailPage(repo: r)));
              _reload();
            }
          : null,
      child: SizedBox(
        height: 62,
        child: Row(
          children: [
            const SizedBox(width: 14),
            LetterTile(
              '',
              size: 30,
              tint: true,
              child: BtIcon(
                warn ? 'alert' : 'folder',
                size: 16,
                color: warn ? Paper.danger : Paper.accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.trusted ? r.name : link, style: Txt.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    '${r.count} source${r.count == 1 ? '' : 's'} · $state',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.caption.copyWith(
                      fontWeight: FontWeight.w400, fontVariations: const [FontVariation.weight(400)],
                      color: warn ? Paper.danger : Paper.fg2,
                    ),
                  ),
                ],
              ),
            ),
            if (r.keyChanged)
              TintButton(key: Key('repo-key-${r.name}'), label: 'Review…', onTap: () => _review(r))
            else if (r.trusted)
              BtIcon('chev-right', size: 15, color: Paper.fg2)
            else
              TintButton(key: Key('repo-trust-${r.name}'), label: 'Trust…', onTap: () => _review(r)),
            const SizedBox(width: 14),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repos = _repos ?? [];
    final trusted = [
          for (final r in repos)
            if (r.trusted) r,
        ],
        untrusted = [
          for (final r in repos)
            if (!r.trusted) r,
        ];
    return TitlePage(
      action: helpButton(context, 'About Repositories', faq: reposFaq),
      children: [
        pageTitle('Repositories', 'A repository is a list of sources. Add only ones you trust.'),
        if (trusted.isNotEmpty) ...[
          pageLabel('Trusted'),
          Panel(indent: 56, children: [for (final r in trusted) _row(r)]),
        ],
        if (untrusted.isNotEmpty) ...[
          pageLabel('Not Trusted'),
          Panel(indent: 56, children: [for (final r in untrusted) _row(r)]),
          pageNote('Sources from untrusted repositories stay off until you review them.'),
        ],
        const SizedBox(height: 22),
        Panel(
          children: [
            GestureDetector(
              key: const Key('repo-add'),
              behavior: HitTestBehavior.opaque,
              onTap: _add,
              child: SizedBox(
                height: 50,
                child: Row(
                  children: [
                    const SizedBox(width: 14),
                    LetterTile('', size: 30, tint: true, child: BtIcon('add', size: 16, color: Paper.accent)),
                    const SizedBox(width: 12),
                    Text('Add Repository…', style: Txt.body.copyWith(color: Paper.accent)),
                  ],
                ),
              ),
            ),
            if (kDebugMode)
              GestureDetector(
                key: const Key('repo-add-dev'),
                behavior: HitTestBehavior.opaque,
                onTap: _addDev,
                child: SizedBox(
                  height: 50,
                  child: Row(
                    children: [
                      const SizedBox(width: 14),
                      LetterTile('', size: 30, tint: true, child: BtIcon('extension', size: 16, color: Paper.accent)),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          'Add Developer Repository',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Txt.body.copyWith(color: Paper.accent),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Repository Detail (Figma 5.56).
class RepoDetailPage extends StatefulWidget {
  const RepoDetailPage({super.key, required this.repo});

  final RepoRow repo;

  @override
  State<RepoDetailPage> createState() => _RepoDetailPageState();
}

class _RepoDetailPageState extends State<RepoDetailPage> {
  List<ExtensionRow>? _exts;
  var _installed = <String>{};
  var _link = '';
  late var _on = !widget.repo.off;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _toggle() async {
    setState(() => _on = !_on);
    await repoSetOff(url: widget.repo.url, off: !_on);
    await loadSources();
    if (_on) extensionsRefresh().then((_) => loadSources()).ignore();
  }

  Future<void> _load() async {
    final e = await repoExtensions(url: widget.repo.url);
    final ids = await installedIds();
    final link = await repoLink(url: widget.repo.url);
    if (mounted) {
      setState(() {
        _exts = e;
        _installed = ids.toSet();
        _link = link;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.repo;
    return TitlePage(
      children: [
        pageTitle(r.name, '${r.count} source${r.count == 1 ? '' : 's'} · Trusted · ${r.signed ? 'Signed' : 'Not signed'}'),
        Group(
          children: [
            OptionRow(
              label: 'Link',
              // A long link shrinks to fit beside its label.
              trailing: Flexible(
                flex: 5,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_link, style: Txt.body.copyWith(color: Paper.fg2)),
                ),
              ),
            ),
            OptionRow(
              key: const Key('repo-on'),
              label: 'Use This Repository',
              trailing: BtSwitch(on: _on),
              onTap: _toggle,
            ),
          ],
        ),
        pageNote('When off, its sources aren’t offered or updated. Installed ones keep working.'),
        pageLabel('Sources'),
        Group(
          children: [
            for (final e in _exts ?? <ExtensionRow>[])
              OptionRow(
                label: e.name,
                trailing: _installed.contains(e.id)
                    ? Text('Installed', style: Txt.body.copyWith(color: Paper.fg2))
                    : _on
                    ? Text('Install', style: Txt.body.copyWith(color: Paper.accent))
                    : const SizedBox(),
                onTap: _installed.contains(e.id) || !_on
                    ? null
                    : () async {
                        await extensionInstall(id: e.id);
                        _load();
                      },
              ),
          ],
        ),
        const SizedBox(height: 16),
        Group(
          children: [
            OptionRow(
              label: 'Remove Repository',
              color: Paper.danger,
              onTap: () async {
                await repoRemove(url: r.url);
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          ],
        ),
        pageNote('Installed sources stay, but won’t get updates from this repository.'),
      ],
    );
  }
}
