import 'package:booktale/features/more/settings_pages.dart';
import 'package:booktale/src/rust/api/stats.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/components.dart' show NavFade;
import 'package:booktale/theme/liquid.dart';
import 'package:booktale/theme/look.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Rust implements RustLibApi {
  final prefs = <String, String>{};

  @override
  String? crateApiLibraryAppPref({required String key}) => prefs[key];

  @override
  Future<void> crateApiLibrarySetAppPref({required String key, required String value}) async => prefs[key] = value;

  @override
  Future<StatsView> crateApiStatsStatsView({required StatsRange range, required int offsetMinutes}) =>
      Future.error('no stats');

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    RustLib.initMock(api: _Rust());
    // The app's own letters: the test font's are twice as wide.
    for (final family in ['Inter', 'Newsreader']) {
      await (FontLoader(family)..addFont(rootBundle.load('assets/fonts/$family.ttf'))).load();
    }
  });

  Future<void> open(WidgetTester tester, {double width = 390}) async {
    tester.view
      ..physicalSize = Size(width * 2, 1600 * 2)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await appLook.set(theme: 'paper', mode: 'light');
    await tester.pumpWidget(
      MaterialApp(
        theme: Paper.theme(),
        builder: (context, child) => MediaQuery(
          data: appLook.media(MediaQuery.of(context)),
          child: RepaintBoundary(key: liquidPage, child: child),
        ),
        home: const AppearancePage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  final fade = find.byKey(const Key('look-fade'));

  testWidgets('Theme, light or dark, and Pure Black work from one card at the top', (tester) async {
    await open(tester);
    final theme = tester.getTopLeft(find.byKey(const Key('theme-paper'))).dy;
    final mode = tester.getTopLeft(find.byKey(const Key('segment-dark'))).dy;
    final black = tester.getTopLeft(find.byKey(const Key('appearance-pure-black'))).dy;
    expect([theme, mode, black], orderedEquals([theme, mode, black]..sort()));

    await tester.tap(find.byKey(const Key('theme-sage')));
    await tester.pumpAndSettle();
    expect(Paper.t, Tokens.sage);
    await tester.tap(find.byKey(const Key('segment-dark')));
    await tester.pumpAndSettle();
    expect(Paper.t, Tokens.sageDark);
    await tester.tap(find.byKey(const Key('appearance-pure-black')));
    await tester.pumpAndSettle();
    expect(Paper.t.bg, const Color(0xFF000000));
    await appLook.setPureBlack(false);
  });

  testWidgets('A new theme fades in over the old one; with Reduce Motion it just changes', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('theme-mist')));
    await tester.pump();
    expect(fade, findsOneWidget);
    await tester.pumpAndSettle();
    expect(fade, findsNothing);

    await tester.tap(find.byKey(const Key('theme-mist')));
    await tester.pump();
    expect(fade, findsNothing, reason: 'nothing changed');

    await appLook.setReduceMotion(true);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('theme-paper')));
    await tester.pump();
    expect(fade, findsNothing);
    await appLook.setReduceMotion(false);
  });

  testWidgets('Night Ink is always dark: light or dark rests, the other themes show what you would get', (
    tester,
  ) async {
    await open(tester);
    await appLook.set(theme: 'nightink');
    await tester.pumpAndSettle();
    expect(find.text('Night Ink is always dark.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('segment-dark')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(appLook.mode, 'light');
    await tester.tap(find.byKey(const Key('theme-paper')));
    await tester.pumpAndSettle();
    expect(Paper.t, Tokens.paper);
  });

  for (final width in [320.0, 360.0, 840.0]) {
    testWidgets('Fits ${width.round()} points wide', (tester) async {
      await open(tester, width: width);
      await appLook.set(theme: 'nightink');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('"Match Device" keeps clear of its pill on a small phone, also with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, width: 360);
    final pill = tester.getRect(find.byKey(const Key('segment-match device')));
    final box = tester.renderObject<RenderBox>(find.text('Match Device'));
    final label = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
    expect(label.left - pill.left, greaterThanOrEqualTo(5));
    expect((box as RenderParagraph).didExceedMaxLines, isFalse);
  });

  testWidgets('The four themes fit a small phone, so picking one never nudges the row', (tester) async {
    await open(tester, width: 360);
    final before = tester.getTopLeft(find.byKey(const Key('theme-paper')));
    await tester.tap(find.byKey(const Key('theme-harbor')));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(const Key('theme-paper'))), before);
  });

  testWidgets('The strip behind the navigation buttons changes with the page, not at once', (tester) async {
    Paper.t = Tokens.paper;
    late StateSetter set;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(padding: EdgeInsets.only(bottom: 48)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: StatefulBuilder(
            builder: (context, s) {
              set = s;
              return NavFade(child: Container());
            },
          ),
        ),
      ),
    );
    Color strip() {
      final box = tester.widget<DecoratedBox>(
        find.descendant(of: find.byType(NavFade), matching: find.byType(DecoratedBox)),
      );
      return ((box.decoration as BoxDecoration).gradient! as LinearGradient).colors.last;
    }

    set(() => Paper.t = Tokens.midnight);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(strip().computeLuminance(), inExclusiveRange(0.05, 0.85));
    await tester.pumpAndSettle();
    expect(strip(), Tokens.midnight.bg);
    Paper.t = Tokens.paper;
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
