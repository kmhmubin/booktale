import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../src/rust/api/sync.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show libraryChanged;
import 'backup_page.dart' show backupWhen;

/// Sync across devices through the person's own Google Drive or Dropbox (Figma 7.32–7.35b). The merge lives in
/// Rust (bt-core sync.rs); this signs in, picks when to sync and keeps the status the page shows.
class Sync {
  static const _drive = MethodChannel('booktale/drive');
  static const _screen = MethodChannel('booktale/screen');

  /// What Backup & Sync shows (7.32, 7.33); null until [load].
  static final status = ValueNotifier<SyncStatus?>(null);
  static final running = ValueNotifier(false);

  /// The Google account of the last sign-in ("Found in …'s Google Drive", 0.12).
  static String? email;
  static DateTime _last = DateTime(2000);

  /// When it runs (Sync Settings); null until [load].
  static final schedule = ValueNotifier<SyncSchedule?>(null);

  /// Read the status and schedule, and keep Android's background job in step with them.
  static Future<void> load() async {
    try {
      final st = await syncStatus();
      final sc = await syncSchedule();
      status.value = st;
      schedule.value = sc;
      await _drive
          .invokeMethod<void>('schedule', {'minutes': st.enabled ? sc.every : 0, 'wifi': sc.wifi})
          .catchError((_) {});
    } catch (_) {}
  }

  static Future<void> setSchedule(SyncSchedule s) async {
    await setSyncSchedule(schedule: s);
    await load();
  }

  /// A Drive access token. [interactive] may show Google's account and consent sheet (0.11); otherwise null
  /// when the person has to be asked. Throws [PlatformException] when this build has no OAuth client.
  static Future<String?> token({bool interactive = false}) async {
    final r = await _drive.invokeMapMethod<String, Object?>('token', {'interactive': interactive});
    if (r == null) return null;
    email = r['email'] as String? ?? email;
    return r['token'] as String?;
  }

  /// Whether this build has a Dropbox app key (docs/sync.md).
  static Future<bool> dropboxReady() async =>
      await _drive.invokeMethod<bool>('dropboxReady').catchError((_) => false) ?? false;

  /// "Google Drive" or "Dropbox".
  static String name(String? provider) => provider == 'dropbox' ? 'Dropbox' : 'Google Drive';

  /// How to reach [provider]; null when the person has to sign in and [interactive] is false, or they didn't.
  /// Dropbox keeps its refresh token sealed by the Android Keystore, like AI keys.
  static Future<CloudAuth?> auth(String provider, {bool interactive = false, bool change = false}) async {
    if (provider == 'drive') {
      final t = await token(interactive: interactive);
      return t == null ? null : CloudAuth(provider: 'drive', token: t, appKey: '');
    }
    final key = appPref(key: 'dropbox.key') ?? '';
    final sealed = appPref(key: 'dropbox.token') ?? '';
    final refresh = sealed.isEmpty ? null : await _screen.invokeMethod<String>('unseal', sealed);
    if (refresh != null && key.isNotEmpty) return CloudAuth(provider: 'dropbox', token: refresh, appKey: key);
    if (!interactive) return null;
    final r = await _drive.invokeMapMethod<String, String>('dropbox', {'change': change});
    if (r == null) return null;
    final fresh = await dropboxConnect(appKey: r['key']!, code: r['code']!, verifier: r['verifier']!, redirect: r['redirect']!);
    await setAppPref(key: 'dropbox.key', value: r['key']!);
    await setAppPref(key: 'dropbox.token', value: await _screen.invokeMethod<String>('seal', fresh) ?? '');
    return CloudAuth(provider: 'dropbox', token: fresh, appKey: r['key']!);
  }

  /// Not the right account? Change (0.12): forget the account in use and sign in again; null when the person
  /// closed the sign-in.
  static Future<CloudAuth?> changeAccount(String provider) async {
    if (provider == 'dropbox') {
      await setAppPref(key: 'dropbox.token', value: '');
      return auth(provider, interactive: true, change: true);
    }
    final was = email;
    if (was != null) await _drive.invokeMethod<void>('forget', {'email': was}).catchError((_) {});
    email = null;
    return auth(provider, interactive: true);
  }

  /// Drop a credential the service refused, so the next [auth] gets a new one.
  static Future<void> _forget(CloudAuth a) async {
    if (a.provider == 'dropbox') {
      await setAppPref(key: 'dropbox.token', value: '');
    } else {
      await _drive.invokeMethod<void>('clear', {'token': a.token}).catchError((_) {});
    }
  }

  static Future<String> device() async =>
      await _drive.invokeMethod<String>('device').catchError((_) => null) ?? 'This device';

  /// Sync now with [provider] (default: the one in use); also turns sync on. Returns why it failed, or null. A
  /// refused credential is dropped and asked for once more before giving up, so an expired one never shows.
  static Future<String?> now({String? provider, bool interactive = false}) async {
    if (running.value) return null;
    final where = provider ?? (status.value?.provider.isNotEmpty == true ? status.value!.provider : 'drive');
    running.value = true;
    _last = DateTime.now();
    try {
      final name = await device();
      for (var attempt = 0; ; attempt++) {
        final a = await auth(where, interactive: interactive);
        if (a == null) {
          // Closing the sign-in when turning sync on isn't a problem; losing access once on is.
          if (status.value?.enabled != true) return null;
          _needsSignIn(where);
          return '${Sync.name(where)} needs you to sign in again.';
        }
        try {
          final n = await syncNow(auth: a, device: name);
          if (n > 0) libraryChanged.value++;
          return null;
        } catch (e) {
          if (!'$e'.contains('signin:') || attempt > 0) return _clean(e);
          await _forget(a);
          if (where == 'dropbox' && !interactive) return _clean(e);
        }
      }
    } catch (e) {
      return problem(e);
    } finally {
      await load();
      running.value = false;
    }
  }

  /// A moment Sync Settings can sync at: 'start', 'resume', 'leave' (the app) or 'close' (a novel). Syncs when
  /// sync is on and that moment is chosen, at most every 2 minutes. Never shows a sheet.
  static Future<void> auto(String when) async {
    if (status.value == null) await load();
    final s = schedule.value;
    final chosen = switch (when) {
      'start' => s?.onStart,
      'resume' => s?.onResume,
      'leave' => s?.onLeave,
      _ => s?.onClose,
    };
    if (status.value?.enabled != true || chosen != true || DateTime.now().difference(_last).inMinutes < 2) return;
    await now();
  }

  /// Turn Off Sync? (7.35). True when turned off.
  static Future<bool> askOff(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      animationStyle: einkStyle,
      barrierColor: Paper.dim,
      builder: (context) => BtAlert(
        title: 'Turn Off Sync?',
        message:
            'This device stops syncing. The copy in your ${name(status.value?.provider)} stays, so you can turn sync back on later.',
        action: 'Turn Off',
        actionKey: const Key('sync-off'),
        destructive: true,
        onAction: () => Navigator.of(context).pop(true),
      ),
    );
    if (ok != true) return false;
    await syncOff();
    await load();
    return true;
  }

  static void _needsSignIn(String provider) {
    final s = status.value;
    if (s == null || !s.enabled) return;
    status.value = SyncStatus(
      enabled: true,
      provider: provider,
      last: s.last,
      problem: '${name(provider)} needs you to sign in again.',
      signIn: true,
    );
  }

  static String _clean(Object e) => '$e'
      .replaceFirst(RegExp(r'^\w*Exception: '), '')
      .replaceFirst('signin:', '')
      .replaceFirst(RegExp(r'^busy:\d+:'), ''); // a "slow down" from Choose a Backup or Restore

  /// A failure in words. Play services' DEVELOPER_ERROR (10) = this build isn't registered with Google (no
  /// OAuth client for its package and signing key).
  static String problem(Object e) {
    if (e is! PlatformException) return _clean(e);
    final m = e.message ?? '';
    if (m.contains('10:') || m.contains('DEVELOPER_ERROR')) return 'Google Drive sign-in isn’t set up in this version of Booktale.';
    if (e.code == 'nokey') return m;
    if (m.contains('7:') || m.contains('NETWORK')) return 'No connection. Try again when you’re online.';
    debugPrint('sign-in: ${e.code} $m');
    return 'Couldn’t sign in to Google. Try again.';
  }
}

/// Couldn't sync (Figma 7.33): why, and the one thing that fixes it.
class SyncBanner extends StatelessWidget {
  const SyncBanner({super.key, required this.status, required this.onFix});

  final SyncStatus status;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('sync-banner'),
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
    decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(16)),
    child: Row(
      children: [
        BtIcon('alert', size: 20, color: Paper.accent),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Couldn’t sync', style: Txt.headline),
              Text(status.problem, style: Txt.footnote),
            ],
          ),
        ),
        TextButton(
          key: const Key('sync-fix'),
          onPressed: onFix,
          child: Text(status.signIn ? 'Sign In' : 'Try Again', style: Txt.body.copyWith(color: Paper.accent)),
        ),
      ],
    ),
  );
}

/// Background sync choices, minutes → menu label, as Komikku offers them.
const syncIntervals = [
  (0, 'Off'),
  (30, 'Every 30 Minutes'),
  (60, 'Every Hour'),
  (180, 'Every 3 Hours'),
  (360, 'Every 6 Hours'),
  (720, 'Every 12 Hours'),
  (1440, 'Every Day'),
  (2880, 'Every 2 Days'),
  (10080, 'Every Week'),
];

/// Short form for rows ("12 Hours").
String syncIntervalLabel(int minutes) => switch (minutes) {
  0 => 'Off',
  30 => '30 Minutes',
  60 => 'Hourly',
  1440 => 'Daily',
  2880 => '2 Days',
  10080 => 'Weekly',
  _ => '${minutes ~/ 60} Hours',
};

/// Sync Settings (Figma 7.35b, 7.35c): how often in the background, Wi-Fi only, and the moments in the app that also sync.
/// ✓ saves and reschedules the background job.
Future<void> showSyncSettings(BuildContext context) async {
  var s = await syncSchedule();
  if (!context.mounted) return;
  SyncSchedule copy({
    int? every,
    bool? wifi,
    bool? onStart,
    bool? onResume,
    bool? onLeave,
    bool? onClose,
    bool? reader,
  }) => SyncSchedule(
    every: every ?? s.every,
    wifi: wifi ?? s.wifi,
    onStart: onStart ?? s.onStart,
    onResume: onResume ?? s.onResume,
    onLeave: onLeave ?? s.onLeave,
    onClose: onClose ?? s.onClose,
    reader: reader ?? s.reader,
  );
  await showBtSheet<void>(
    context,
    title: 'Sync Settings',
    confirmKey: const Key('sync-settings-save'),
    onConfirm: (context) async {
      await Sync.setSchedule(s);
      if (context.mounted) Navigator.of(context).pop();
    },
    builder: (context, setState) {
      final p = Palette.of(context);
      Widget toggle(String key, String label, bool on, SyncSchedule Function(bool) next) => OptionRow(
        key: Key('sync-$key'),
        label: label,
        onTap: () => setState(() => s = next(!on)),
        trailing: BtSwitch(on: on),
      );
      final last = Sync.status.value?.last.toInt() ?? 0;
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const MenuLabel('In the Background'),
            const SizedBox(height: 14),
            Group(
              children: [
                Builder(
                  builder: (row) => OptionRow(
                    key: const Key('sync-interval'),
                    label: 'Sync Automatically',
                    onTap: () async {
                      final v = await showPopover<(int,)>(
                        context,
                        anchor: rectOf(row),
                        width: 220,
                        items: (context) => [
                          for (final (value, label) in syncIntervals)
                            MenuRow(
                              key: Key('sync-every-$value'),
                              label: label,
                              trailing: value == s.every ? BtIcon('tick', size: 18, color: Paper.accent) : null,
                              onTap: () => Navigator.of(context).pop((value,)),
                            ),
                        ],
                      );
                      if (v != null) setState(() => s = copy(every: v.$1));
                    },
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(syncIntervalLabel(s.every), style: Txt.body.copyWith(color: p.fg2)),
                        const SizedBox(width: 8),
                        BtIcon('chev-right', size: 15, color: p.fg2),
                      ],
                    ),
                  ),
                ),
                toggle('wifi', 'Wi-Fi Only', s.wifi, (v) => copy(wifi: v)),
              ],
            ),
            const SizedBox(height: 14),
            const MenuLabel('Also Sync When'),
            const SizedBox(height: 14),
            Group(
              children: [
                toggle('on-start', 'Opening the App', s.onStart, (v) => copy(onStart: v)),
                toggle('on-resume', 'Coming Back to the App', s.onResume, (v) => copy(onResume: v)),
                toggle('on-leave', 'Leaving the App', s.onLeave, (v) => copy(onLeave: v)),
                toggle('on-close', 'Closing a Novel', s.onClose, (v) => copy(onClose: v)),
              ],
            ),
            const SizedBox(height: 14),
            const MenuLabel('What Else to Sync'),
            const SizedBox(height: 14),
            Group(children: [toggle('reader', 'Reader Settings', s.reader, (v) => copy(reader: v))]),
            const SizedBox(height: 12),
            Text(
              'Theme, font, size and layout.',
              style: Txt.footnote,
            ),
            const SizedBox(height: 12),
            Text(
              last == 0
                  ? 'Not synced yet.'
                  : 'Last synced ${backupWhen(context, last)}.',
              style: Txt.footnote,
            ),
          ],
        ),
      );
    },
  );
}
