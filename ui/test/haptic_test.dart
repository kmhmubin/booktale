import 'package:booktale/theme/components.dart';
import 'package:booktale/theme/look.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Settings › Haptics off silences every haptic', () {
    final played = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
      call,
    ) async {
      if (call.method == 'HapticFeedback.vibrate') played.add(call.arguments);
      return null;
    });

    appLook.haptics = true;
    Haptic.tick();
    Haptic.done();
    expect(played, hasLength(2));

    appLook.haptics = false;
    Haptic.tick();
    Haptic.done();
    Haptic.error();
    Haptic.warning();
    holdTap();
    expect(played, hasLength(2));
    appLook.haptics = true;
  });
}
