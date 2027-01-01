import 'package:flutter/services.dart' show MethodChannel;
import '../../l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/extensions.dart' show extensionDetail, sourceClearCookies;
import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../src/rust/api/sources.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// Signed in on the source's own page (5.64).
bool signedIn(SourceInfo s) => appPref(key: 'signin.${s.id}') == 'yes';

/// Sign In on the source's site (5.63): its own page in a sheet; the account's cookies are kept for later requests.
Future<bool> signIn(BuildContext context, SourceInfo s) async {
  if (!await openSite(s.signInUrl ?? s.baseUrl, s.name, home: s.baseUrl)) return false;
  await setAppPref(key: 'signin.${s.id}', value: 'yes');
  if (context.mounted) Toast.show(context, 'Signed in to ${s.name}', icon: 'tick', done: true);
  return true;
}

/// The platform's web page sheet ([method]: signIn, solve, render), in the app's own colours.
Future<Map<String, Object?>?> webSheet(String method, Map<String, Object?> args) =>
    const MethodChannel('booktale/challenge').invokeMapMethod<String, Object?>(method, {
      ...args,
      'colors': [
        for (final c in [Paper.bg, Paper.panel, Paper.fg, Paper.fg2, Paper.accent, Paper.onInverse]) c.toARGB32(),
      ],
    });

/// The page at [url] in a sheet, to sign in or pass a check there; the cookies are kept for later requests to [home].
/// False when it was closed without Done.
Future<bool> openSite(String url, String name, {required String home}) async {
  final r = await webSheet('signIn', {'url': url, 'name': name, 'home': home}).catchError((_) => null);
  final cookie = r?['cookie'] as String?;
  if (cookie == null) return false;
  // Kept for the source's own site: a sign-in page on another host (passport.site.com) signs in the whole site.
  await saveClearance(url: home, cookie: cookie, userAgent: r!['userAgent'] as String);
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

/// Forgets the account for this source: the cookies its requests use, and those of the sign-in page's own browser
/// (only this site's: an account used to sign in to several, like Google, stays).
Future<void> signOut(String id) async {
  final page = (await sourcesList()).where((s) => s.id == id).firstOrNull?.signInUrl;
  final hosts = {...(await extensionDetail(id: id)).domains, if (page != null) Uri.parse(page).host};
  await sourceClearCookies(id: id);
  await setAppPref(key: 'signin.$id', value: '');
  await webSheet('forget', {
    'urls': [for (final h in hosts) 'https://$h/'],
  });
}

/// A chapter its site only opens for an account: why, and Sign In. In a sheet ([showLockedChapter]), as the whole page,
/// or where the chapter would start.
class LockedChapter extends StatefulWidget {
  const LockedChapter({super.key, required this.sourceId, required this.onSignedIn, this.link, this.onLink});

  final String? sourceId, link;
  final VoidCallback onSignedIn;
  final VoidCallback? onLink;

  @override
  State<LockedChapter> createState() => _LockedChapterState();
}

class _LockedChapterState extends State<LockedChapter> {
  SourceInfo? _source;

  @override
  void initState() {
    super.initState();
    sourcesList()
        .then((all) {
          if (mounted) setState(() => _source = all.where((s) => s.id == widget.sourceId).firstOrNull);
        })
        .catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final s = _source, name = s?.name ?? 'the novel’s site';
    final again = s != null && signedIn(s); // the account is there, but this chapter isn't open to it
    return StateView(
      key: const Key('locked-chapter'),
      art: const StateIcon('lock'),
      title: l10n.thisChapterIsLocked,
      text: again
          ? 'Your $name account can’t open it. It may need to be unlocked on the site, or you may need to sign in again.'
          : 'Sign in to $name to read it.',
      primary: true,
      action: again ? l10n.signInAgain : l10n.signIn,
      onAction: () async {
        if (await signInTo(context, id: widget.sourceId) && mounted) widget.onSignedIn();
      },
      link: widget.link,
      onLink: widget.onLink,
    );
  }
}

/// [LockedChapter] in a sheet; true once signed in.
Future<bool> showLockedChapter(BuildContext context, String? sourceId) async =>
    await showBtSheet<bool>(
      context,
      title: l10n.thisChapterIsLocked,
      header: (_, _) => const SizedBox(height: 10),
      builder: (context, _) => LockedChapter(
        sourceId: sourceId,
        onSignedIn: () => Navigator.of(context).pop(true),
        link: 'Not Now',
        onLink: () => Navigator.of(context).pop(),
      ),
    ) ??
    false;
