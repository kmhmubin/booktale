import 'dart:io';

import 'package:booktale/features/browse/extensions.dart';
import 'package:booktale/features/more/backup_page.dart';
import 'package:booktale/features/more/settings_extras.dart';
import 'package:booktale/main.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Help: one sheet per screen (? or an inline link), never repeated on the page. Voice, online services, settings.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-help')).path);
    await setAppPref(key: 'ask.newChapters', value: 'done');
  });

  testWidgets('Voice help and online voice setup guides', (t) async {
    await t.pumpWidget(const BooktaleApp());
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-more')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('more-settings')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('settings-voice')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('voice-page')), findsOneWidget);

    // ? opens the questions in a sheet; answers start closed and open one at a time.
    await t.tap(find.byKey(const Key('help')));
    await t.pumpAndSettle();
    final sheet = find.byKey(const Key('help-faq'));
    expect(sheet, findsOneWidget);
    expect(find.textContaining('Phone Voices are built into your phone'), findsNothing);
    await t.tap(find.descendant(of: sheet, matching: find.byKey(const Key('faq-0'))));
    await t.pumpAndSettle();
    expect(find.textContaining('Phone Voices are built into your phone'), findsOneWidget);
    await t.tap(find.descendant(of: sheet, matching: find.byKey(const Key('faq-2'))));
    await t.pumpAndSettle();
    expect(find.textContaining('Phone Voices are built into your phone'), findsNothing);
    expect(find.textContaining('covers about half a chapter a month'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();

    // Help lives only in the sheet: no second copy at the bottom of the page.
    expect(find.byKey(const Key('voice-faq')), findsNothing);

    // Sources, not long lists: each opens its own page.
    expect(find.byKey(const Key('voice-src-device')), findsOneWidget);
    expect(find.byKey(const Key('voice-src-online')), findsOneWidget); // Google's network voices
    await t.tap(find.byKey(const Key('voice-src-device')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('device-voices')), findsOneWidget);
    expect(find.byKey(const Key('voice-language')), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const Key('voice-system')), 300, scrollable: find.byType(Scrollable).first);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('voice-src-online')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('device-voices-online')), findsOneWidget);
    expect(find.byKey(const Key('voice-system')), findsNothing);
    final online = find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.endsWith('-network'),
    );
    expect(online, findsWidgets);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('voice-src-kokoro')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('kokoro-download')), findsOneWidget);
    expect(find.text('Voices You’ll Get'), findsOneWidget);
    await t.scrollUntilVisible(
      find.byKey(const Key('voice-kokoro:7')), // Emma, British
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();

    // Each service: the key field comes first, with "Don't have a key?" under it opening the steps + questions.
    for (final (id, steps, firstStep) in [
      ('gemini', 4, 'Open Google AI Studio'),
      ('eleven', 5, 'Sign up at ElevenLabs'),
    ]) {
      await t.scrollUntilVisible(find.byKey(Key('voice-cloud-$id')), 300, scrollable: find.byType(Scrollable).first);
      await t.tap(find.byKey(Key('voice-cloud-$id')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('cloud-key')).hitTestable(), findsOneWidget);
      expect(find.text(firstStep), findsNothing); // steps aren't on the page
      expect(find.byKey(const Key('cloud-faq')), findsNothing);
      await t.tap(find.byKey(const Key('cloud-how')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('help-steps')), findsOneWidget);
      expect(find.text(firstStep), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('help-steps')), matching: find.text('$steps')), findsOneWidget);
      expect(find.byKey(const Key('help-faq')), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      if (id == 'gemini') {
        // A wrong key shows the service's answer and isn't saved.
        await t.enterText(find.byKey(const Key('cloud-key')), 'not-a-real-key');
        await t.tap(find.byKey(const Key('cloud-save')));
        for (var i = 0; i < 40 && find.byKey(const Key('cloud-error')).evaluate().isEmpty; i++) {
          await t.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
          await t.pump();
        }
        expect(t.widget<Text>(find.byKey(const Key('cloud-error'))).data, contains('the key was refused'));
        expect(appPref(key: 'voice.keys'), anyOf(isNull, '{}'));
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pumpAndSettle();
      }
      // ? opens the same sheet.
      await t.tap(find.byKey(const Key('help')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('help-steps')), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    }
  });

  testWidgets('Settings screens have their own help', (t) async {
    await t.pumpWidget(const BooktaleApp());
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-more')));
    await t.pumpAndSettle();
    final nav = Navigator.of(t.element(find.byKey(const Key('more-page'))));
    for (final (page, firstQ) in <(Widget, String)>[
      (const BackupPage(), 'What’s in a backup?'),
      (const TrackingPage(), 'What does tracking do?'),
      (const ExtensionsPage(), 'What is an extension?'),
      (const ReposPage(), 'What is a repository?'),
      (const AddProviderPage(), 'What does an AI provider do in Booktale?'),
    ]) {
      nav.push(MaterialPageRoute<void>(builder: (_) => page));
      await t.pumpAndSettle();
      expect(find.text(firstQ), findsNothing);
      await t.tap(find.byKey(const Key('help')));
      await t.pumpAndSettle();
      expect(find.text(firstQ), findsOneWidget);
      if (page is AddProviderPage) {
        expect(find.text('Open Google AI Studio'), findsOneWidget);
      }
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    }
  });
}
