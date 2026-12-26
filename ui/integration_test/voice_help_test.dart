import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/more/more_page.dart' show appVersion;
import 'package:booktale/features/browse/extensions.dart';
import 'package:booktale/features/listen/cloud_voices.dart' show migrateVoiceKeys;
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
    await setAppPref(key: 'whats-new-seen', value: appVersion); // its sheet would cover the first test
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
    expect(find.textContaining('Device Voices are built into your device'), findsNothing);
    await t.tap(find.descendant(of: sheet, matching: find.byKey(const Key('faq-0'))));
    await t.pumpAndSettle();
    expect(find.textContaining('Device Voices are built into your device'), findsOneWidget);
    await t.tap(find.descendant(of: sheet, matching: find.byKey(const Key('faq-2'))));
    await t.pumpAndSettle();
    expect(find.textContaining('Device Voices are built into your device'), findsNothing);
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
    await t.tap(find.byKey(const Key('voice-src-supertonic')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('supertonic-download')), findsOneWidget);
    expect(find.byKey(const Key('voice-supertonic:0')), findsOneWidget);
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

    // Old voice keys move to AI Providers once (values stay sealed).
    await setAppPref(key: 'voice.keys', value: jsonEncode({'eleven': 'ks1:x', 'azure': 'ks1:y'}));
    await migrateVoiceKeys();
    expect(aiProviders()['eleven'], 'ks1:x');
    expect(aiProviders().containsKey('azure'), isFalse);
    expect(appPref(key: 'voice.keys'), '');
    await setAppPref(key: 'ai.providers', value: '{}');

    // Each service without a key: a sheet sends the reader to its key form in AI Providers, with the steps behind
    // "Don't have a key?".
    for (final (id, name, steps, firstStep) in [
      ('gemini', 'Gemini', 3, 'Open Google AI Studio'),
      ('eleven', 'ElevenLabs', 5, 'Sign up at ElevenLabs'),
    ]) {
      await t.scrollUntilVisible(find.byKey(Key('voice-cloud-$id')), 300, scrollable: find.byType(Scrollable).first);
      await t.tap(find.byKey(Key('voice-cloud-$id')));
      await t.pumpAndSettle();
      expect(find.text('$name voices need your $name key'), findsOneWidget);
      await t.tap(find.byKey(const Key('need-key-add')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('add-provider')), findsOneWidget);
      expect(find.byKey(const Key('provider-gemini')), findsNothing, reason: 'opened at one service');
      await t.tap(find.byKey(const Key('provider-how')));
      await t.pumpAndSettle();
      expect(find.text(firstStep), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('help-steps')), matching: find.text('$steps')), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      if (id == 'gemini') {
        // A wrong key shows a plain sentence and isn't saved.
        await t.enterText(find.byKey(const Key('provider-key')), 'not-a-real-key');
        await t.tap(find.byKey(const Key('provider-save')));
        for (var i = 0; i < 40 && find.byKey(const Key('provider-error')).evaluate().isEmpty; i++) {
          await t.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
          await t.pump();
        }
        expect(t.widget<Text>(find.byKey(const Key('provider-error'))).data, contains('That key didn’t work'));
        expect(aiProviders(), isEmpty);
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pumpAndSettle();
      }
      // Back without a key: the voices page closes too.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(Key('cloud-$id')), findsNothing);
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
