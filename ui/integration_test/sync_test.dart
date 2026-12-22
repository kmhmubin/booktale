import 'dart:io';

import 'package:booktale/features/more/backup_page.dart';
import 'package:booktale/features/more/sync.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sync.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Backup & Sync › Sync (Figma 7.32–7.35). Google's sign-in sheet can't be driven from a test, so the signed-in
/// states are set directly; the merge itself is covered by bt-core's sync tests.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-sync')).path);
  });

  Future<void> pump(WidgetTester tester, [int ms = 200]) async {
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> until(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 80 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
    }
    expect(f, findsWidgets);
  }

  testWidgets('Sync: sheet, Couldn’t sync banner, Sync Now, Turn Off Sync?', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: Paper.theme(), home: const BackupPage()));
    await until(tester, find.byKey(const Key('sync-toggle')));
    expect((await syncStatus()).enabled, isFalse);
    expect(find.byKey(const Key('sync-now')), findsNothing);

    // Off: the switch opens Sync (7.34); closing it leaves sync off.
    await tester.tap(find.byKey(const Key('sync-toggle')));
    await pump(tester, 400);
    expect(find.byKey(const Key('sync-sheet')), findsOneWidget);
    expect(find.text('Continue with Google Drive'), findsOneWidget);
    // Use Dropbox Instead only when the build has a Dropbox app key.
    expect(find.byKey(const Key('sync-dropbox')), (await Sync.dropboxReady()) ? findsOneWidget : findsNothing);
    await tester.tapAt(const Offset(20, 40));
    await pump(tester, 500);
    expect(find.byKey(const Key('sync-sheet')), findsNothing);

    // On, signed out: Couldn't sync with Sign In (7.33), and Sync Now (7.32).
    Sync.status.value = SyncStatus(
      enabled: true,
      provider: 'drive',
      last: 1766400000,
      problem: 'Google Drive needs you to sign in again.',
      signIn: true,
    );
    await pump(tester);
    expect(find.byKey(const Key('sync-banner')), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.byKey(const Key('sync-now')), findsOneWidget);
    expect(find.textContaining('Google Drive · Synced'), findsOneWidget);

    // The same page on Dropbox names it.
    Sync.status.value = SyncStatus(enabled: true, provider: 'dropbox', last: 1766400000, problem: '', signIn: false);
    await pump(tester);
    expect(find.textContaining('Dropbox · Synced'), findsOneWidget);
    expect(find.textContaining('Uses your own Dropbox'), findsOneWidget);
    expect(find.byKey(const Key('sync-banner')), findsNothing);
    Sync.status.value = SyncStatus(
      enabled: true,
      provider: 'drive',
      last: 1766400000,
      problem: 'Google Drive needs you to sign in again.',
      signIn: true,
    );
    await pump(tester);

    // Sync Settings: Komikku's intervals, Wi-Fi only, and the moments that also sync. ✓ saves.
    expect(find.text('12 Hours'), findsOneWidget); // default
    await tester.tap(find.byKey(const Key('sync-settings')));
    await pump(tester, 400);
    await tester.tap(find.byKey(const Key('sync-interval')));
    await pump(tester, 400);
    expect(find.text('Every 30 Minutes'), findsOneWidget);
    expect(find.text('Every Week'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sync-every-1440')));
    await pump(tester, 400);
    await tester.tap(find.byKey(const Key('sync-wifi')));
    await tester.tap(find.byKey(const Key('sync-on-close')));
    expect((await syncSchedule()).reader, false); // Reader Settings: off by default
    await tester.ensureVisible(find.byKey(const Key('sync-reader')));
    await tester.tap(find.byKey(const Key('sync-reader')));
    await pump(tester);
    await tester.tap(find.byKey(const Key('sync-settings-save')));
    await pump(tester, 600);
    final sc = await syncSchedule();
    expect((sc.every, sc.wifi, sc.onClose, sc.onStart, sc.reader), (1440, true, false, true, true));
    // Saving reloads the real status (off here); put the signed-in one back.
    Sync.status.value = SyncStatus(
      enabled: true,
      provider: 'drive',
      last: 1766400000,
      problem: 'Google Drive needs you to sign in again.',
      signIn: true,
    );
    await pump(tester);
    expect(find.text('Daily'), findsOneWidget);

    // Turn Off Sync? (7.35): Cancel keeps it, Turn Off ends it and the banner goes.
    await tester.tap(find.byKey(const Key('sync-toggle')));
    await pump(tester, 400);
    expect(find.text('Turn Off Sync?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sync-off')));
    await pump(tester, 600);
    expect((await syncStatus()).enabled, isFalse);
    expect(find.byKey(const Key('sync-banner')), findsNothing);
    expect(find.byKey(const Key('sync-now')), findsNothing);
  });
}
