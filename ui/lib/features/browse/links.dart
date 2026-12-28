import 'package:flutter/services.dart' show MethodChannel;
import '../../l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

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

/// The page at [url] in a sheet, to sign in or pass a check there; the cookies are kept for later requests to [home].
/// False when it was closed without Done.
Future<bool> openSite(String url, String name, {required String home}) async {
  final r = await const MethodChannel('booktale/challenge')
      .invokeMapMethod<String, Object?>('signIn', {'url': url, 'name': name})
      .catchError((_) => null);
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

/// Source Needs Sign-in (5.62): a card above the source's tools.
class SignInBanner extends StatelessWidget {
  const SignInBanner({super.key, required this.source, required this.onSignIn});

  final SourceInfo source;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) => Glass.notice(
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
