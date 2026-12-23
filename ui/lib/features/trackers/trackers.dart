import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../src/rust/api/trackers.dart';
import '../../src/rust/api/updates.dart' show historyPaused;
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// A tracking service (Settings › Tracking 7.55; tracker chips 2.24). Ported in spirit from Mihon's trackers
/// (Apache-2.0): one entry per novel per service, local first, sent after a short Undo window.
class Tracker {
  const Tracker(
    this.id,
    this.name,
    this.letter,
    this.colour,
    this.detail,
    this.site, {
    this.authorize,
    this.pkce = 'S256',
    this.scope,
    this.issuer,
    this.redirect,
    this.secret = false,
    this.paused = false,
  });

  final String id, name, letter, detail, site;
  final Color colour;

  /// OAuth authorize URL; null for NovelUpdates (signed in on its own page).
  final String? authorize;

  /// "S256", "plain" (MyAnimeList) or "none" (AniList: implicit grant).
  final String pkce;
  final String? scope, issuer;

  /// An https hand-off page for services that refuse app redirects (Hoshika); it passes the code on to
  /// `app.booktale://oauth/<id>`. Null: the app redirect itself.
  final String? redirect;

  /// The service only signs apps in with a client secret (Hoshika). Only debug builds carry one, so without
  /// it the service stays hidden.
  final bool secret;

  /// Kept but not offered: hidden from Settings and Add Tracking until the service works again. Its client,
  /// sign-in and links stay in place, so turning it back on is this one flag.
  final bool paused;
}

/// Every service Booktale knows, paused ones included (an existing link still resolves).
const allTrackers = [
  Tracker(
    'anilist',
    'AniList',
    'A',
    Color(0xFF02A9FF),
    'Light novels',
    'https://anilist.co',
    authorize: 'https://anilist.co/api/v2/oauth/authorize',
    pkce: 'none',
  ),
  Tracker(
    'myanimelist',
    'MyAnimeList',
    'M',
    Color(0xFF2E51A2),
    'Light novels',
    'https://myanimelist.net',
    authorize: 'https://myanimelist.net/v1/oauth2/authorize',
    pkce: 'plain',
  ),
  Tracker(
    'mangabaka',
    'MangaBaka',
    'B',
    Color(0xFFE5533D),
    'Novels and manga',
    'https://mangabaka.org',
    authorize: 'https://mangabaka.org/auth/oauth2/authorize',
    scope: 'openid library.read library.write offline_access',
  ),
  Tracker(
    'novilist',
    'NoviList',
    'L',
    Color(0xFF7C5CFF),
    'Web and light novels',
    'https://novilist.co',
    authorize: 'https://api.novilist.co/api/v1/oauth/authorize',
    scope: 'user:read readinglist:read readinglist:write catalog:read',
    // Paused 2026-12-23: NoviList's own Approve step (POST /oauth/authorize?/approve) refuses every registered
    // redirect URI ("Invalid callback destination." for custom schemes, 500 for loopback), so no app can get a
    // token. The client follows their docs; set this back to false once NoviList fixes it.
    paused: true,
  ),
  Tracker(
    'novelupdates',
    'NovelUpdates',
    'N',
    Color(0xFF2B7A78),
    'Web and light novels',
    'https://www.novelupdates.com',
  ),
  Tracker(
    'hardcover',
    'Hardcover',
    'H',
    Color(0xFF6466F1),
    'Books',
    'https://hardcover.app',
    authorize: 'https://hardcover.app/oauth2/authorize',
    scope: 'read:catalog read:library write:library read:me:content offline_access',
    issuer: 'https://api.hardcover.app',
  ),
  Tracker(
    'hoshika',
    'Hoshika',
    'K',
    Color(0xFFC9A86A),
    'Light novels and novels',
    'https://hoshika.app',
    authorize: 'https://hoshika.app/api/auth/oauth2/authorize',
    scope: 'openid profile offline_access',
    // Hoshika only redirects to https; this GitHub Pages page (gh-pages branch) hands the code to the app.
    redirect: 'https://kmhmubin.github.io/booktale/oauth/hoshika/',
    secret: true,
  ),
];

/// The services offered in the app.
/// The services offered: not paused, and secret-bound ones only in debug builds (the only ones with a secret).
final trackers = [
  for (final t in allTrackers)
    if (!t.paused && (!t.secret || kDebugMode)) t,
];

Tracker trackerOf(String id) => allTrackers.firstWhere((t) => t.id == id);

/// A service's letter chip (2.24 header, 3.57 toast). Overlapping chips get a ring of [ring].
class TrackerChip extends StatelessWidget {
  const TrackerChip(this.id, {super.key, this.size = 22, this.ring});

  final String id;
  final double size;
  final Color? ring;

  @override
  Widget build(BuildContext context) => TrackerLogo(trackerOf(id), size: size, circle: true, ring: ring);
}

/// The service's own logo (`assets/trackers/<id>.png`), on white for logos with a clear background.
class TrackerLogo extends StatelessWidget {
  const TrackerLogo(this.t, {super.key, required this.size, this.radius = 8, this.circle = false, this.ring});

  final Tracker t;
  final double size, radius;
  final bool circle;
  final Color? ring;

  @override
  Widget build(BuildContext context) {
    final shape = circle ? null : BorderRadius.circular(radius);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: shape,
        border: ring == null ? null : Border.all(color: ring!, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/trackers/${t.id}.png',
        fit: BoxFit.cover,
        semanticLabel: t.name,
        // A missing asset falls back to the letter tile.
        errorBuilder: (_, _, _) => ColoredBox(
          color: t.colour,
          child: Center(
            child: Text(
              t.letter,
              style: Txt.caption.copyWith(color: const Color(0xFFFFFFFF), fontSize: size * 0.5, fontWeight: FontWeight.w700, fontVariations: const [FontVariation.weight(700)]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Chips side by side, each tucked under the one before (2.24, 3.57).
Widget trackerChips(List<String> ids, {double size = 22, Color? ring}) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    for (final (i, s) in ids.indexed)
      Transform.translate(
        offset: Offset(-size * 0.27 * i, 0),
        child: TrackerChip(s, size: size, ring: ring),
      ),
  ],
);

/// A connected account: who, and how they score. The tokens are sealed apart (`tracker.<id>.token`).
class TrackerLogin {
  const TrackerLogin({required this.id, required this.name, required this.scale, required this.expired});

  final String id, name, scale;

  /// The service turned the sign-in down (7.58 Sign-in expired).
  final bool expired;
}

String _today() => DateTime.now().toIso8601String().substring(0, 10);

abstract final class Trackers {
  static const _drive = MethodChannel('booktale/drive');
  static const _screen = MethodChannel('booktale/screen');

  /// Bumped on connect, disconnect and expiry, so open screens redraw.
  static final changed = ValueNotifier(0);

  static TrackerLogin? login(String service) {
    final raw = appPref(key: 'tracker.$service') ?? '';
    if (raw.isEmpty) return null;
    final m = jsonDecode(raw) as Map<String, Object?>;
    return TrackerLogin(
      id: m['id'] as String,
      name: m['name'] as String,
      scale: m['scale'] as String,
      expired: m['expired'] == true,
    );
  }

  static Future<bool> available(Tracker t) async =>
      t.authorize == null ||
      ((await _drive.invokeMethod<String>('trackerClient', {'service': t.id}).catchError((_) => '')) ?? '').isNotEmpty &&
          (!t.secret || (await _secret(t.id)).isNotEmpty);

  static Future<void> _save(String service, TrackerAccount me, Map<String, Object?> token) async {
    await setAppPref(
      key: 'tracker.$service.token',
      value: await _screen.invokeMethod<String>('seal', jsonEncode(token)) ?? '',
    );
    await setAppPref(key: 'tracker.$service', value: jsonEncode({'id': me.id, 'name': me.name, 'scale': me.scale}));
    changed.value++;
  }

  static Future<void> _expire(String service) async {
    final l = login(service);
    if (l == null || l.expired) return;
    await setAppPref(
      key: 'tracker.$service',
      value: jsonEncode({'id': l.id, 'name': l.name, 'scale': l.scale, 'expired': true}),
    );
    changed.value++;
  }

  /// Sign in (7.56, 2.24i). Returns the account name, or null when the person backed out. Throws on failure.
  static Future<String?> signIn(Tracker t) async {
    installWeb();
    if (t.authorize == null) {
      // NovelUpdates has no API: sign in on its own page and keep that cookie (like a source's sign-in, 5.63).
      final r = await const MethodChannel('booktale/challenge')
          .invokeMapMethod<String, Object?>('signIn', {'url': '${t.site}/login/', 'name': t.name});
      final cookie = r?['cookie'] as String?;
      if (cookie == null) return null;
      final token = {'access': cookie, 'agent': r!['userAgent'] as String};
      final me = await trackerMe(
        service: t.id,
        auth: TrackerAuth(token: cookie, userId: '', agent: token['agent']!),
      );
      await _save(t.id, me, token);
      return me.name;
    }
    final r = await _drive.invokeMapMethod<String, Object?>('tracker', {
      'service': t.id,
      'authorize': t.authorize,
      'pkce': t.pkce,
      'implicit': t.pkce == 'none',
      if (t.scope != null) 'scope': t.scope,
      if (t.issuer != null) 'issuer': t.issuer,
      if (t.redirect != null) 'redirect': t.redirect,
    });
    if (r == null) return null;
    final Map<String, Object?> token;
    if (r['token'] != null) {
      final secs = int.tryParse(r['expiresIn'] as String? ?? '') ?? 0;
      token = {
        'access': r['token'],
        'refresh': '',
        'expires': secs == 0 ? 0 : DateTime.now().millisecondsSinceEpoch ~/ 1000 + secs,
      };
    } else {
      final client = await _drive.invokeMethod<String>('trackerClient', {'service': t.id}) ?? '';
      final tk = await trackerExchange(
        service: t.id,
        clientId: client,
        clientSecret: await _secret(t.id),
        code: r['code'] as String,
        verifier: r['verifier'] as String,
        redirect: r['redirect'] as String,
      );
      token = {'access': tk.access, 'refresh': tk.refresh, 'expires': tk.expiresAt.toInt()};
    }
    final me = await trackerMe(
      service: t.id,
      auth: TrackerAuth(token: token['access'] as String, userId: '', agent: ''),
    );
    await _save(t.id, me, token);
    return me.name;
  }

  /// Disconnect (7.59): forget the tokens. Links stay, so reconnecting picks them up.
  static Future<void> signOut(String service) async {
    _refreshing.remove(service);
    await setAppPref(key: 'tracker.$service.token', value: '');
    await setAppPref(key: 'tracker.$service', value: '');
    changed.value++;
  }

  // One refresh at a time per service: MangaBaka and Hardcover rotate refresh tokens, so a second refresh
  // with the old one would sign the person out.
  static final _refreshing = <String, Future<TrackerAuth?>>{};

  /// A working sign-in for [service], refreshed when it's about to run out; null when not connected or expired.
  static Future<TrackerAuth?> auth(String service) {
    final l = login(service);
    if (l == null || l.expired) return Future.value();
    // A block body: returning the removed future (this one) from whenComplete would make it wait on itself.
    return _refreshing[service] ??= _auth(service, l).whenComplete(() {
      _refreshing.remove(service);
    });
  }

  static Future<TrackerAuth?> _auth(String service, TrackerLogin l) async {
    final sealed = appPref(key: 'tracker.$service.token') ?? '';
    final raw = sealed.isEmpty ? null : await _screen.invokeMethod<String>('unseal', sealed).catchError((_) => null);
    if (raw == null) {
      await _expire(service); // sealed on another phone, or the key was lost
      return null;
    }
    final token = jsonDecode(raw) as Map<String, Object?>;
    final expires = (token['expires'] as num?)?.toInt() ?? 0;
    final refresh = token['refresh'] as String? ?? '';
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (expires > 0 && now > expires - 120) {
      if (refresh.isEmpty) {
        await _expire(service);
        return null;
      }
      try {
        final client = await _drive.invokeMethod<String>('trackerClient', {'service': service}) ?? '';
        final tk = await trackerRefresh(
          service: service,
          clientId: client,
          clientSecret: await _secret(service),
          refresh: refresh,
        );
        token
          ..['access'] = tk.access
          ..['refresh'] = tk.refresh
          ..['expires'] = tk.expiresAt.toInt();
        await setAppPref(
          key: 'tracker.$service.token',
          value: await _screen.invokeMethod<String>('seal', jsonEncode(token)) ?? '',
        );
      } catch (e) {
        if ('$e'.contains('signin')) await _expire(service);
        return null; // offline: try again later
      }
    }
    return TrackerAuth(token: token['access'] as String, userId: l.id, agent: token['agent'] as String? ?? '');
  }

  /// A failed call said "sign in again": mark that service expired (7.58).
  static Future<void> failed(String service, Object e) async {
    if ('$e'.contains('signin')) await _expire(service);
  }

  static bool _flushing = false;

  /// The client secret for services that only register confidential clients (Hoshika); '' for the rest.
  static Future<String> _secret(String service) async =>
      await _drive.invokeMethod<String>('trackerSecret', {'service': service}).catchError((_) => '') ?? '';

  static bool _web = false;

  /// Give the core a real browser for NovelUpdates (Cloudflare challenges plain HTTP there): requests run as
  /// fetch() in a hidden WebView on the site's page.
  static void installWeb() {
    if (_web) return;
    _web = true;
    const channel = MethodChannel('booktale/webfetch');
    trackersWeb(
      fetch: (json) async {
        final r = jsonDecode(json) as Map<String, Object?>;
        try {
          final out = await channel.invokeMapMethod<String, Object?>('request', {
            'url': r['url'],
            'method': r['method'],
            'form': (r['form'] as Map?)?.isEmpty ?? true ? null : r['form'],
            'cookie': r['cookie'],
          });
          return jsonEncode(out ?? {'error': 'No answer'});
        } catch (e) {
          return jsonEncode({'error': '$e'});
        }
      },
    );
  }

  /// Send what's waiting (after the Undo window, at start, back in the app). Quiet: problems show on the novel.
  static Future<void> flush() async {
    installWeb();
    if (_flushing) return;
    _flushing = true;
    try {
      final auths = <(String, TrackerAuth)>[];
      for (final s in await trackersDue()) {
        final a = await auth(s);
        if (a != null) auths.add((s, a));
      }
      if (auths.isEmpty) return;
      for (final s in await trackersFlush(auths: auths)) {
        await _expire(s);
      }
    } catch (_) {
      // offline; the outbox keeps it
    } finally {
      _flushing = false;
      // Offline (a sign-in couldn't refresh, or a send failed) or a service asked to slow down: the outbox
      // keeps those; try again later. Changes for a signed-out service wait for the next sign-in instead.
      final waiting = await trackersWaiting().catchError((_) => <String>[]);
      if (waiting.any((s) => login(s)?.expired == false)) _retryLater();
    }
  }

  static Timer? _retry;

  static void _retryLater() {
    _retry?.cancel();
    _retry = Timer(retryAfter, flush);
  }

  /// How long a send that failed (offline, busy) waits before trying again; tests shorten it.
  static Duration retryAfter = const Duration(minutes: 1);

  static final _synced = <int, DateTime>{};

  /// Two-way sync for one novel (Mihon/Komikku's refresh): lists further ahead mark chapters read here when
  /// "Get progress from trackers" is on; lists behind move up to Booktale. [force] skips the 10-minute rest per
  /// novel (after linking, library update). Returns the chapter now read through here, or 0.
  static Future<int> sync(int bookId, {bool force = false}) async {
    installWeb();
    final last = _synced[bookId];
    if (!force && last != null && DateTime.now().difference(last) < const Duration(minutes: 10)) return 0;
    _synced[bookId] = DateTime.now();
    try {
      final auths = <(String, TrackerAuth)>[];
      for (final s in await trackedServices(bookId: bookId)) {
        final a = await auth(s);
        if (a != null) auths.add((s, a));
      }
      if (auths.isEmpty) return 0;
      final r = await trackerSync(bookId: bookId, auths: auths, pull: _pref('track.pull', true));
      for (final s in r.signin) {
        await _expire(s);
      }
      return r.readTo;
    } catch (_) {
      return 0; // offline: next time
    }
  }

  /// Library update: sync every tracked novel in [bookIds] (Komikku's "update trackers" on library update).
  static Future<void> syncLibrary(Iterable<int> bookIds) async {
    if (!_pref('track.library', true) || !trackers.any((t) => login(t.id) != null)) return;
    for (final id in bookIds) {
      await sync(id, force: true);
    }
    changed.value++;
  }

  static Timer? _timer;

  static bool _pref(String key, bool def) => (appPref(key: key) ?? (def ? 'on' : 'off')) == 'on';

  /// Chapter [chapter] (1-based) was read ([marked]: marked read on the novel page). Behind links move to it
  /// after the Undo window, with "Updated to chapter N · Undo" (3.57, 2.44), or after asking (2.45).
  /// Returns whether any tracker moved. [toast] false: the caller shows one toast for both (Figma 2.56).
  static Future<bool> chapterRead(
    BuildContext context,
    int bookId,
    int chapter, {
    bool marked = false,
    double? bottom,
    bool toast = true,
  }) async {
    if (!_pref(marked ? 'track.marked' : 'track.each', true)) return false;
    if (await historyPaused().catchError((_) => false)) return false; // Incognito sends nothing
    if (_pref('track.ask', false)) {
      final behind = await trackersBehind(bookId: bookId, chapter: chapter.toDouble());
      if (behind.isEmpty || !context.mounted) return false;
      final names = behind.map((s) => trackerOf(s).name).toList();
      final what = names.length == 1
          ? names.first
          : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
      final go = await showDialog<bool>(
        context: context,
        animationStyle: einkStyle,
        builder: (c) => BtAlert(
          key: const Key('tracker-ask'),
          title: 'Update to Chapter $chapter?',
          message:
              '$what still ${names.length == 1 ? 'shows' : 'show'} chapter ${chapter - 1}.',
          action: 'Update',
          actionKey: const Key('tracker-ask-update'),
          onAction: () => Navigator.of(c).pop(true),
        ),
      );
      if (go != true || !context.mounted) return false;
    }
    final moved = await trackerChapterRead(bookId: bookId, chapter: chapter.toDouble(), today: _today());
    if (moved.isEmpty) return false;
    // "Show Undo after updates" off: the same update, sent after the same wait, without the toast.
    if (toast && context.mounted && _pref('track.toast', true)) {
      Toast.show(
        context,
        'Updated to chapter $chapter',
        bottom: bottom,
        undo: () => trackerUndo(bookId: bookId).ignore(),
        leading: trackerChips(moved, ring: Paper.inverse),
      );
    }
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 7), flush); // bt-core UNDO_SECS = 6
    return true;
  }

  static String today() => _today();
}
