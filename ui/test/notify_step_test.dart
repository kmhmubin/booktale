// What should we tell you? Three switches, one question from Android.
import 'dart:async';

import 'package:booktale/features/onboarding/notify_step.dart';
import 'package:booktale/src/rust/api/updates.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/golpo.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Rust implements RustLibApi {
  final prefs = <String, String>{};
  UpdateSettings? saved;

  @override
  String? crateApiLibraryAppPref({required String key}) => prefs[key];
  @override
  Future<void> crateApiLibrarySetAppPref({required String key, required String value}) async => prefs[key] = value;
  @override
  Future<UpdateSettings> crateApiUpdatesUpdateSettings() async => const UpdateSettings(
    intervalHours: 12, wifiOnly: true, chargingOnly: false, skipCompleted: true, skipUnstarted: false, //
    notify: true, notifyProblems: true,
  );
  @override
  Future<void> crateApiUpdatesSetUpdateSettings({required UpdateSettings settings}) async => saved = settings;

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

void main() {
  final rust = _Rust();
  final calls = <MethodCall>[];
  var answer = Completer<bool?>();
  var done = 0;
  setUpAll(() {
    Golpo.animate = false;
    RustLib.initMock(api: rust);
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('booktale/screen'),
      (c) async {
        calls.add(c);
        return switch (c.method) {
          'askNotifications' => answer.future,
          'notifyPrefs' => {'backup': true, 'reminder': -1, 'quietFrom': -1, 'quietTo': 420},
          _ => null,
        };
      },
    );
  });
  List<MethodCall> sent(String m) => [for (final c in calls) if (c.method == m) c];

  Future<void> open(WidgetTester t, {String? book = 'Dune', double text = 1, Size size = const Size(390, 844)}) async {
    calls.clear();
    rust.prefs.clear();
    rust.saved = null;
    answer = Completer();
    done = 0;
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: Paper.theme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: NotifyStep(book: book, onDone: () => done++),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(Key(key)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key(key)));
    await t.pumpAndSettle();
  }

  testWidgets('asks Android once, and waits for the answer', (t) async {
    await open(t);
    expect(find.text('What should we tell you?'), findsOneWidget);
    expect(find.text('Dune'), findsOneWidget);
    await tap(t, 'ob-next');
    await t.tap(find.byKey(const Key('ob-next')));
    await t.pump();
    expect(sent('askNotifications'), hasLength(1));
    final a = sent('setNotifyPrefs').single.arguments as Map;
    expect((a['reminder'], a['backup']), (21 * 60, true));
    expect(rust.saved!.notify, isTrue);
    expect(done, 0);
    answer.complete(true);
    await t.pumpAndSettle();
    expect(done, 1);
    expect(rust.prefs, {'ask.newChapters': 'done', 'ask.background': 'due'});
  });

  testWidgets('a refusal goes on too, and the first web novel may ask again', (t) async {
    await open(t);
    await tap(t, 'ob-next');
    answer.complete(false);
    await t.pumpAndSettle();
    expect(done, 1);
    expect(rust.prefs, isEmpty);
  });

  testWidgets('the time can be changed', (t) async {
    await open(t);
    expect(find.text('Every day at 9 PM'), findsOneWidget);
    await tap(t, 'notify-time');
    await tap(t, 'time-480');
    expect(find.text('Every day at 8 AM'), findsOneWidget);
    expect(find.text('8 AM'), findsOneWidget, reason: 'on the sample');
    await tap(t, 'ob-next');
    expect((sent('setNotifyPrefs').single.arguments as Map)['reminder'], 480);
  });

  testWidgets('all off: saved, and Android is not asked', (t) async {
    await open(t);
    for (final k in ['notify-reminder', 'notify-chapters', 'notify-backup']) {
      await tap(t, k);
    }
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('Not Now'), findsNothing);
    await tap(t, 'ob-next');
    expect(sent('askNotifications'), isEmpty);
    final a = sent('setNotifyPrefs').single.arguments as Map;
    expect((a['reminder'], a['backup'], rust.saved!.notify), (-1, false, false));
    expect(rust.prefs, {'ask.newChapters': 'done'});
    expect(done, 1);
  });

  testWidgets('Not Now changes nothing', (t) async {
    await open(t, book: null);
    expect(find.text('Time to read'), findsOneWidget);
    await tap(t, 'notify-skip');
    expect([...sent('setNotifyPrefs'), ...sent('askNotifications')], isEmpty);
    expect((rust.saved, done), (null, 1));
  });

  testWidgets('fits a small phone with large text', (t) async {
    await open(t, text: 2, size: const Size(360, 640));
    expect(t.takeException(), isNull);
    expect(find.byKey(const Key('ob-next')).hitTestable(), findsOneWidget);
  });
}
