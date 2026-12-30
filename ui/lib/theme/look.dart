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

  /// Reduce Motion: on top of the phone's own setting; everything that checks
  /// `MediaQuery.disableAnimationsOf` calms down.
  bool reduceMotion = false;

  /// E-ink screen (7.47): every app motion off, not only the reader's. Saved by the E-ink sheet.
  bool get eink => Paper.eink;

  /// Pure black when dark: the dark themes' page becomes black (OLED).
  bool pureBlack = false;

  /// Haptics (Settings › Appearance): every tap the app plays goes through [Haptic], which checks this. On by
  /// default; the phone's own vibration setting still applies on top.
  bool haptics = true;

  /// Read the saved choice; call once after the library is open.
  void load() {
    theme = appPref(key: 'theme') ?? theme;
    mode = appPref(key: 'mode') ?? mode;
    reduceMotion = appPref(key: 'reduceMotion') == 'on';
    Paper.eink = appPref(key: 'eink') == 'on';
    pureBlack = appPref(key: 'pureBlack') == 'on';
    haptics = appPref(key: 'haptics') != 'off';
    WidgetsBinding.instance.addObserver(this);
    _apply(force: true);
  }

  Future<void> setReduceMotion(bool on) async {
    reduceMotion = on;
    _apply(force: true);
    await setAppPref(key: 'reduceMotion', value: on ? 'on' : '');
  }

  void setEink(bool on) {
    Paper.eink = on;
    _apply(force: true);
  }

  Future<void> setHaptics(bool on) async {
    haptics = on;
    await setAppPref(key: 'haptics', value: on ? '' : 'off');
  }

  Future<void> setPureBlack(bool on) async {
    pureBlack = on;
    _apply(force: true);
    await setAppPref(key: 'pureBlack', value: on ? 'on' : '');
  }

  /// The motion setting applied over the phone's (MaterialApp builder).
  MediaQueryData media(MediaQueryData m) => m.copyWith(disableAnimations: m.disableAnimations || reduceMotion || eink);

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

  /// Whether [mode] comes out dark right now. A theme with no light version is dark either way.
  bool get dark =>
      mode == 'dark' ||
      mode == 'system' && WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;

  /// The colours theme [id] has with the choices as they are.
  Tokens tokens(String id) {
    final (light, night) = Tokens.themes[id] ?? Tokens.themes['paper']!;
    return dark ? (pureBlack ? night.black : night) : light;
  }

  void _apply({bool force = false}) {
    final next = tokens(theme);
    if (!force && identical(next, Paper.t)) return;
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
