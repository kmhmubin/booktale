import 'dart:io';
import 'dart:ui' as ui;

import 'package:booktale/features/ai/ai.dart';
import 'package:booktale/features/listen/listen.dart';
import 'package:booktale/features/listen/local_voice_page.dart';
import 'package:booktale/features/listen/voice_page.dart';
import 'package:booktale/features/more/more_page.dart';
import 'package:booktale/features/more/privacy_page.dart';
import 'package:booktale/features/more/settings_extras.dart';
import 'package:booktale/features/more/settings_pages.dart';
import 'package:booktale/features/more/storage_page.dart';
import 'package:booktale/features/reader/reader_settings_page.dart';
import 'package:booktale/features/recent/update_settings.dart';
import 'package:booktale/src/rust/api/downloads.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/tts.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/look.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Every Settings page: opens and scrolls to its end, light and dark, and with large text on a narrow phone (an
/// overflow fails the test); the reader's page saves what it shows.
/// Pictures of each: --dart-define=SETTINGS_SHOTS=/some/folder
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const shots = String.fromEnvironment('SETTINGS_SHOTS');
  final edge = GlobalKey();
  final more = GlobalKey<NavigatorState>();

  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-settings')).path);
    await setAppPref(key: 'ask.newChapters', value: 'done');
  });

  Future<void> pump(WidgetTester t) async {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// Always a phone's size: the desktop's window manager picks its own.
  void phone(WidgetTester t, [Size size = const Size(412, 915)]) {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(t.view.reset);
  }

  Widget app(Widget page, {double text = 1}) => RepaintBoundary(
    key: edge,
    child: MaterialApp(
      key: UniqueKey(),
      debugShowCheckedModeBanner: false,
      theme: Paper.theme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: page,
    ),
  );

  /// In the middle of the screen, clear of the floating header.
  Future<void> show(WidgetTester t, String key) async {
    await Scrollable.ensureVisible(t.element(find.byKey(Key(key))), alignment: 0.5);
    await pump(t);
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (shots.isEmpty) return;
    await t.runAsync(() async {
      final image = await (edge.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$shots/$name.png').writeAsBytes(png!.buffer.asUint8List());
    });
  }

  final pages = <String, Widget>{
    'settings': const SettingsPage(),
    'reader': const ReaderSettingsPage(),
    'listening': const ListeningPage(),
    'voice': const VoicePage(),
    'chapters': const NewChaptersPage(),
    'downloads': const DownloadSettingsPage(),
    'notifications': const NotificationsPage(),
    'tracking': const TrackingPage(),
    'ai': const AiPage(),
    'ai-text': const AiTextPage(),
    'ai-images': const AiImagesPage(),
    'ai-sent': const AiSentPage(),
    'add': const AddProviderPage(),
    'key': const ProviderKeyPage('gemini'),
    'kokoro': LocalVoicePage(localModels.last),
    'privacy': const PrivacySettingsPage(),
    'storage': const StoragePage(),
  };

  for (final (name, mode, size, text) in const [
    ('light', 'light', Size(412, 915), 1.0),
    ('dark', 'dark', Size(412, 915), 1.0),
    ('large', 'light', Size(360, 720), 1.6),
  ]) {
    testWidgets('Every page opens and scrolls: $name', (t) async {
      phone(t, size);
      await appLook.set(mode: mode);
      for (final e in pages.entries) {
        await t.pumpWidget(app(e.value, text: text));
        await pump(t);
        await shot(t, '${e.key}-$name');
        final list = t.state<ScrollableState>(
          find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first,
        );
        for (var y = 0.0; y < list.position.maxScrollExtent; y += 400) {
          list.position.jumpTo((y + 400).clamp(0, list.position.maxScrollExtent));
          await pump(t);
        }
        if (list.position.maxScrollExtent > 0) await shot(t, '${e.key}-$name-end');
        expect(t.takeException(), isNull, reason: '${e.key} $name');
      }
      await appLook.set(mode: 'light');
    });
  }

  // Xiaomi Pad 7 beside the app's own sidebar (240) or icon rail (88), as in the shell.
  Widget beside(double side, Widget page) => app(
    Row(
      children: [
        SizedBox(width: side),
        Expanded(
          child: NavigatorPopHandler(
            onPopWithResult: (_) => more.currentState?.maybePop(),
            child: Navigator(
              key: more,
              onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => page),
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> toEnd(WidgetTester t, Finder inside) async {
    final list = t.state<ScrollableState>(
      find
          .descendant(
            of: inside,
            matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
          )
          .first,
    );
    list.position.jumpTo(list.position.maxScrollExtent);
    await pump(t);
  }

  testWidgets('Tablet upright: every page beside the icon rail', (t) async {
    phone(t, const Size(777, 1164));
    for (final e in pages.entries) {
      await t.pumpWidget(beside(88, e.value));
      await pump(t);
      await shot(t, 'tall-${e.key}');
      await toEnd(t, find.byType(Navigator).last);
      expect(t.takeException(), isNull, reason: e.key);
    }
  });

  for (final mode in ['light', 'dark']) {
    testWidgets('Tablet on its side: each page opens beside the list, $mode', (t) async {
      phone(t, const Size(1164, 777));
      await appLook.set(mode: mode);
      final semantics = t.ensureSemantics();
      await t.pumpWidget(beside(240, const SettingsPage()));
      await pump(t);
      for (final (key, page) in const [
        ('appearance', AppearancePage),
        ('reader', ReaderSettingsPage),
        ('listening', ListeningPage),
        ('chapters', NewChaptersPage),
        ('downloads', DownloadSettingsPage),
        ('notifications', NotificationsPage),
        ('tracking', TrackingPage),
        ('ai', AiPage),
        ('privacy', PrivacySettingsPage),
        ('storage', StoragePage),
      ]) {
        await show(t, 'settings-$key');
        await t.tap(find.byKey(Key('settings-$key')));
        await pump(t);
        expect(find.byType(page), findsOneWidget);
        expect(find.byKey(const Key('settings-page')), findsOneWidget, reason: 'the list stays');
        expect(find.semantics.byLabel(RegExp('^New Chapters')), findsWidgets, reason: 'screen readers reach the list');
        await shot(t, 'wide-$key-$mode');
        await toEnd(t, find.byType(page));
        await shot(t, 'wide-$key-$mode-end');
        expect(t.takeException(), isNull, reason: key);
      }
      // A page further in opens on the same side; Back returns to the one before it.
      await show(t, 'settings-listening');
      await t.tap(find.byKey(const Key('settings-listening')));
      await pump(t);
      await t.tap(find.descendant(of: find.byType(ListeningPage), matching: find.text('Voice')));
      await pump(t);
      expect(find.byType(VoicePage), findsOneWidget);
      expect(find.byKey(const Key('settings-page')), findsOneWidget);
      await shot(t, 'wide-voice-$mode');
      await t.binding.handlePopRoute();
      await pump(t);
      expect(find.byType(VoicePage), findsNothing);
      expect(find.byType(ListeningPage), findsOneWidget);
      semantics.dispose();
      await appLook.set(mode: 'light');
    });
  }

  testWidgets('Reader: text options open, sliders and chips save, a theme picked in dark mode shows', (t) async {
    phone(t);
    await t.pumpWidget(app(const ReaderSettingsPage()));
    await pump(t);
    expect(find.byKey(const Key('dial-line')), findsNothing);
    await show(t, 'reader-more-text');
    await t.tap(find.byKey(const Key('reader-more-text')));
    await pump(t);
    await show(t, 'dial-line');
    await t.drag(find.byKey(const Key('dial-line')), const Offset(500, 0));
    await pump(t);
    expect((await readerSettings()).lineSpacing, 2.2);
    await shot(t, 'reader-more');
    await show(t, 'font-chip-Inter');
    await t.tap(find.byKey(const Key('font-chip-Inter')));
    await pump(t);
    expect((await readerSettings()).font, 'Inter');
    await show(t, 'reader-reset');
    await t.tap(find.byKey(const Key('reader-reset')));
    await pump(t);
    expect((await readerSettings()).lineSpacing, 1.6);
    await show(t, 'reader-all-fonts');
    await t.tap(find.byKey(const Key('reader-all-fonts')));
    await pump(t);
    await shot(t, 'reader-fonts');
    await t.binding.handlePopRoute();
    await pump(t);

    await appLook.set(mode: 'dark');
    await t.pumpWidget(app(const ReaderSettingsPage()));
    await pump(t);
    // Night is in the middle of the row, so Paper is off its left end.
    await t.drag(find.byKey(const Key('theme-night')), const Offset(1500, 0));
    await pump(t);
    await t.tap(find.byKey(const Key('theme-paper')));
    await pump(t);
    final s = await readerSettings();
    expect((s.theme, s.nightInDarkMode), ('paper', false));
    await shot(t, 'reader-paper-dark');
    await appLook.set(mode: 'light');
  });

  testWidgets('Reader: Pages shows its page turns, and the names follow the mode', (t) async {
    phone(t);
    await t.pumpWidget(app(const ReaderSettingsPage()));
    await pump(t);
    await t.scrollUntilVisible(find.byKey(const Key('reader-tap-edges')), 300, scrollable: find.byType(Scrollable).first);
    await pump(t);
    expect(find.text('Tap Edges to Scroll'), findsOneWidget);
    expect(find.text('Page Turn'), findsNothing);
    await show(t, 'reader-mode-pages');
    await t.tap(find.byKey(const Key('reader-mode-pages')));
    await pump(t);
    expect((await readerSettings()).paged, isTrue);
    expect(find.text('Tap Edges to Turn Page'), findsOneWidget);
    expect(find.text('Page Turn'), findsOneWidget);
    await shot(t, 'reader-pages');
  });

  testWidgets('A shelf for downloads is remembered, All Novels clears it', (t) async {
    phone(t);
    final shelf = await createShelf(name: 'Keep');
    await t.pumpWidget(app(const NewChaptersPage()));
    await pump(t);
    await t.scrollUntilVisible(find.byKey(const Key('update-download')), 300, scrollable: find.byType(Scrollable).first);
    await t.tap(find.byKey(const Key('update-download')));
    await pump(t);
    for (final (pick, saved) in [('Keep', shelf), ('All Novels', null)]) {
      await show(t, 'update-download-shelf');
      await t.tap(find.byKey(const Key('update-download-shelf')));
      await pump(t);
      await t.tap(find.text(pick).last);
      await pump(t);
      expect((await downloadPrefs()).autoShelf, saved);
    }
    await shot(t, 'chapters-download');
  });

  testWidgets('A key turns a feature on, and Text lists who can write', (t) async {
    phone(t);
    await setAppPref(key: 'ai.providers', value: '{"gemini":"k","claude":"k","eleven":"k"}');
    final voice = (await listenSettings()).voice;
    await setListenSettings(settings: (await listenSettings()).copyWith(voice: 'supertonic:0'));
    await t.pumpWidget(app(const AiPage()));
    await pump(t);
    expect(find.text('Supertonic'), findsOneWidget, reason: 'the voice in use, not the default');
    await setListenSettings(settings: (await listenSettings()).copyWith(voice: voice));
    await t.tap(find.byKey(const Key('ai-helper-recap')));
    await pump(t);
    expect(aiHelperOn('recap'), isTrue);
    await shot(t, 'ai-on');
    await t.pumpWidget(app(const AiTextPage()));
    await pump(t);
    expect(find.byKey(const Key('ai-use-eleven')), findsNothing);
    await t.tap(find.byKey(const Key('ai-use-claude')));
    await pump(t);
    expect(aiProvider, 'claude');
    await shot(t, 'ai-text-on');
    await setAppPref(key: 'ai.providers', value: '{}');
  });
}
