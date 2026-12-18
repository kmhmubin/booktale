import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/library.dart' show appPref, setAppPref;
import 'paper.dart';

/// Theme and Light / Dark / Match System (Figma 7.45), saved in app prefs. Changing either swaps [Paper.t] and
/// rebuilds every widget in place, so open pages keep their state.
final appLook = AppLook._();

class AppLook with WidgetsBindingObserver {
  AppLook._();

  /// paper, mist, sage, harbor.
  String theme = 'paper';

  /// light, dark, system.
  String mode = 'system';

  /// Read the saved choice; call once after the library is open.
  void load() {
    theme = appPref(key: 'theme') ?? theme;
    mode = appPref(key: 'mode') ?? mode;
    WidgetsBinding.instance.addObserver(this);
    _apply();
  }

  Future<void> set({String? theme, String? mode}) async {
    this.theme = theme ?? this.theme;
    this.mode = mode ?? this.mode;
    _apply();
    await setAppPref(key: 'theme', value: this.theme);
    await setAppPref(key: 'mode', value: this.mode);
  }

  @override
  void didChangePlatformBrightness() {
    if (mode == 'system') _apply();
  }

  void _apply() {
    final pair = Tokens.themes[theme] ?? Tokens.themes['paper']!;
    final dark =
        mode == 'dark' ||
        mode == 'system' && WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
    final next = dark ? pair.$2 : pair.$1;
    if (identical(next, Paper.t)) return;
    Paper.t = next;
    SystemChrome.setSystemUIOverlayStyle(barStyle);
    final root = WidgetsBinding.instance.rootElement;
    if (root != null) _rebuild(root);
  }

  static void _rebuild(Element e) {
    e.markNeedsBuild();
    e.visitChildren(_rebuild);
  }
}

/// Clear system bars with icons that suit the theme. Also re-applied every frame through an AnnotatedRegion,
/// since Flutter's per-frame bar update would otherwise leave the navigation bar unset.
SystemUiOverlayStyle get barStyle {
  final icons = Paper.t.dark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: const Color(0x00000000),
    statusBarIconBrightness: icons,
    systemNavigationBarColor: const Color(0x00000000),
    systemNavigationBarIconBrightness: icons,
    systemNavigationBarContrastEnforced: false,
  );
}
