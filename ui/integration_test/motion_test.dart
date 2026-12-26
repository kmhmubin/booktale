import 'dart:io';

import 'package:booktale/features/more/downloads_page.dart' show WaveProgress;
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/components.dart';
import 'package:booktale/theme/loading_cat.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/look.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// E-ink (7.47) and Reduce Motion app-wide: with E-ink on, pages, menus and sheets arrive in one frame and
/// looping animations hold still; without it they still move.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Golpo.animate = false;
    await RustLib.init();
    await libraryOpen(dataDir: (await Directory.systemTemp.createTemp('bt-motion')).path);
    appLook.load();
  });

  final nav = GlobalKey<NavigatorState>();
  Widget app() => MaterialApp(
    key: UniqueKey(),
    navigatorKey: nav,
    theme: Paper.theme(),
    builder: (context, child) => MediaQuery(data: appLook.media(MediaQuery.of(context)), child: child!),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(child: TextButton(key: const Key('anchor'), onPressed: () {}, child: const Text('Here'))),
      ),
    ),
  );

  /// Pushes a page, a menu and a sheet; returns whether each had finished arriving after one frame.
  Future<List<bool>> arrivals(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final ctx = nav.currentContext!;
    final done = <bool>[];
    bool shown(Finder f) => f.evaluate().isNotEmpty && ModalRoute.of(tester.element(f))!.animation!.isCompleted;

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Page', key: Key('page')))));
    await tester.pump();
    await tester.pump();
    done.add(shown(find.byKey(const Key('page'))));
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();

    showPopover<void>(
      ctx,
      anchor: const Rect.fromLTWH(100, 300, 40, 40),
      items: (_) => [const MenuRow(key: Key('menu'), label: 'One')],
    );
    await tester.pump();
    await tester.pump();
    done.add(shown(find.byKey(const Key('menu'))));
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();

    showBtSheet<void>(ctx, title: 'Sheet', builder: (_, _) => const SizedBox(key: Key('sheet'), height: 80));
    await tester.pump();
    await tester.pump();
    done.add(shown(find.byKey(const Key('sheet'))));
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();

    // As every showDialog in the app does.
    showDialog<void>(
      context: ctx,
      animationStyle: einkStyle,
      builder: (c) => BtAlert(key: const Key('alert'), title: 'Alert', action: 'OK', onAction: () => Navigator.of(c).pop()),
    );
    await tester.pump();
    await tester.pump();
    done.add(shown(find.byKey(const Key('alert'))));
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();

    // Ripples and scrollbars come from the theme.
    final theme = Theme.of(tester.element(find.byKey(const Key('anchor'))));
    done.add(theme.splashFactory == NoSplash.splashFactory);
    done.add(theme.scrollbarTheme.thumbVisibility?.resolve({}) ?? false);
    return done;
  }

  /// Whether a loading cat and a moving download wave keep ticking.
  Future<bool> looping(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: Paper.theme(),
        builder: (context, child) => MediaQuery(data: appLook.media(MediaQuery.of(context)), child: child!),
        home: const Scaffold(body: Column(children: [LoadingCat(), WaveProgress(value: 0.4)])),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    final ticking = SchedulerBinding.instance.transientCallbackCount > 0;
    await tester.pumpWidget(const SizedBox());
    return ticking;
  }

  /// How far a list glides on after a fling's finger lifts, through the app's scroll behaviour.
  Future<double> glide(WidgetTester tester) async {
    final scroll = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: Paper.theme(),
        scrollBehavior: einkScroll,
        home: Scaffold(
          body: ListView.builder(controller: scroll, itemCount: 500, itemBuilder: (_, i) => SizedBox(height: 60, child: Text('$i'))),
        ),
      ),
    );
    await tester.fling(find.byType(ListView), const Offset(0, -300), 3000);
    final lifted = scroll.offset;
    await tester.pumpAndSettle();
    final glided = scroll.offset - lifted;
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
    return glided;
  }

  testWidgets('E-ink turns motion off across the app', (tester) async {
    appLook.setEink(false);
    expect(await arrivals(tester), [false, false, false, false, false, false], reason: 'normally pages, menus and sheets animate in');
    expect(await looping(tester), isTrue);
    expect(await glide(tester), greaterThan(100), reason: 'normally a fling glides on');

    appLook.setEink(true);
    expect(await arrivals(tester), [true, true, true, true, true, true], reason: 'E-ink: no in-between frames');
    expect(await looping(tester), isFalse, reason: 'E-ink: nothing keeps ticking');
    expect(motion(220), Duration.zero);
    expect(await glide(tester), 0, reason: 'E-ink: the list stops where the finger lifts');

    // Reduce Motion alone: loops hold still too, while pages still take their (cross-fade) time.
    appLook.setEink(false);
    await appLook.setReduceMotion(true);
    expect(await looping(tester), isFalse);
    expect(motion(220), const Duration(milliseconds: 220));
    await appLook.setReduceMotion(false);
    debugPrint('MOTION OK');
  });
}
