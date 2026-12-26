import 'package:flutter/services.dart' show MethodChannel;
import '../../l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/golpo.dart';
import '../../theme/paper.dart';
import 'browse.dart' show failureText, openInBrowser;
import 'extensions.dart' show ExtensionsPage;
import 'novel_page.dart';

String _host(String url) => (Uri.tryParse(url)?.host ?? '').replaceFirst(RegExp(r'^www\.'), '');

/// The link as the sheet shows it: host and path, no scheme (5.60).
String _bare(String url) => url.replaceFirst(RegExp(r'^https?://(www\.)?'), '').replaceFirst(RegExp(r'/$'), '');

Widget _linkChip(String url) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(18)),
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      BtIcon('globe', size: 16, color: Paper.fg2),
      const SizedBox(width: 8),
      Flexible(
        child: Text(_bare(url), style: Txt.subhead, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ],
  ),
);

/// Opening a novel link from another app (Figma 5.60): find the source that reads the site, load the novel and
/// open its page; no source for the site: 5.61.
Future<void> openLink(BuildContext context, String url) async {
  final sources = await sourcesList().catchError((_) => <SourceInfo>[]);
  if (!context.mounted) return;
  final source = sources.where((s) => _host(s.baseUrl) == _host(url)).firstOrNull;
  if (source == null) return _noSource(context, url);

  var open = true;
  BuildContext? sheet;
  final closed = showBtSheet<void>(
    context,
    title: '',
    header: (_, _) => const SizedBox.shrink(),
    builder: (c, _) {
      sheet = c;
      return Column(
        key: const Key('link-finding'),
        mainAxisSize: MainAxisSize.min,
        children: [
          _linkChip(url),
          const SizedBox(height: 22),
          SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2, color: Paper.accent)),
          const SizedBox(height: 18),
          Text('Finding this novel on ${source.name}…', style: Txt.headline, textAlign: TextAlign.center),
          const SizedBox(height: 10),
          LinkButton(label: l10n.cancel, onTap: () => Navigator.of(c).pop()),
        ],
      );
    },
  ).whenComplete(() => open = false);

  NovelInfo? info;
  Object? error;
  try {
    info = await sourceNovel(sourceId: source.id, url: url);
  } catch (e) {
    error = e;
  }
  if (!open) return; // Cancel
  if (sheet case final s? when s.mounted) Navigator.of(s).pop();
  await closed;
  if (!context.mounted) return;
  if (info == null) {
    Toast.show(
      context,
      failureText(error ?? 'no novel', source.name),
      icon: 'alert',
      action: l10n.openInBrowser,
      undo: () => openInBrowser(url),
    );
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<bool>(
      builder: (_) => NovelPage(source: source, url: url, title: info!.title, cover: info.cover),
    ),
  );
}

/// No Source for This Site (5.61).
Future<void> _noSource(BuildContext context, String url) => showBtSheet<void>(
  context,
  title: '',
  header: (_, _) => const SizedBox.shrink(),
  builder: (c, _) => Column(
    key: const Key('link-no-source'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Center(child: Golpo('Add Source', size: 110)),
      const SizedBox(height: 12),
      Center(child: _linkChip(url)),
      const SizedBox(height: 16),
      Text(l10n.noSourceReadsThisSiteYet, style: Txt.section, textAlign: TextAlign.center),
      const SizedBox(height: 10),
      Text(
        l10n.findACommunitySourceForIt,
        style: Txt.subhead.copyWith(color: Paper.fg2),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 20),
      PillButton(
        key: const Key('link-find-source'),
        label: l10n.findASource,
        onTap: () {
          Navigator.of(c).pop();
          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ExtensionsPage()));
        },
      ),
      const SizedBox(height: 10),
      GestureDetector(
        onTap: () {
          Navigator.of(c).pop();
          openInBrowser(url);
        },
        child: Container(
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(24)),
          child: Text(l10n.openInBrowser, style: Txt.button),
        ),
      ),
    ],
  ),
);

/// Signed in on the source's own page (5.64).
bool signedIn(SourceInfo s) => appPref(key: 'signin.${s.id}') == 'yes';

/// Sign In on the source's site (5.63): its own page in a sheet; the account's cookies are kept for later requests.
Future<bool> signIn(BuildContext context, SourceInfo s) async {
  final url = s.signInUrl ?? s.baseUrl;
  final r = await const MethodChannel('booktale/challenge')
      .invokeMapMethod<String, Object?>('signIn', {'url': url, 'name': s.name})
      .catchError((_) => null);
  final cookie = r?['cookie'] as String?;
  if (cookie == null) return false;
  // Kept for the source's own site: a sign-in page on another host (passport.webnovel.com) signs in the whole site.
  await saveClearance(url: s.baseUrl, cookie: cookie, userAgent: r!['userAgent'] as String);
  await setAppPref(key: 'signin.${s.id}', value: 'yes');
  if (context.mounted) Toast.show(context, 'Signed in to ${s.name}', icon: 'tick', done: true);
  return true;
}

/// The page needs the reader signed in to its site (a plugin's `bt.needSignIn`). Listings fail with a
/// [SourceFailure]; chapter fetches with its plain text.
bool needsSignIn(Object e) =>
    e is SourceFailure ? e.problem == SourceProblem.signIn : '$e'.contains('sign in required');

/// [signIn] for the source with this id or name; false when it isn't installed or the sheet was closed.
Future<bool> signInTo(BuildContext context, {String? id, String? name}) async {
  final all = await sourcesList().catchError((_) => <SourceInfo>[]);
  final s = all.where((s) => s.id == id || s.name == name).firstOrNull;
  if (s == null || !context.mounted) return false;
  return signIn(context, s);
}

/// Source Needs Sign-in (5.62): a card above the source's tools.
class SignInBanner extends StatelessWidget {
  const SignInBanner({super.key, required this.source, required this.onSignIn});

  final SourceInfo source;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) => Glass(
    radius: 24,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Row(
        children: [
          BtIcon('user', size: 22, color: Paper.fg2),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Some chapters need a ${source.name} account', style: Txt.headline),
                const SizedBox(height: 2),
                Text(l10n.signInOnceOnTheirPage, style: Txt.footnote),
              ],
            ),
          ),
          const SizedBox(width: 10),
          PillButton(key: const Key('source-sign-in'), label: 'Sign In', height: 38, padding: 16, onTap: onSignIn),
        ],
      ),
    ),
  );
}
