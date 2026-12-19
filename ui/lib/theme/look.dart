import 'package:flutter/services.dart';
import '../l10n/l10n.dart';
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

  /// Text Size: null follows the phone, else a fixed scale (Figma 7.45).
  double? textScale;

  /// Reduce Motion: on top of the phone's own setting; everything that checks
  /// `MediaQuery.disableAnimationsOf` calms down.
  bool reduceMotion = false;

  /// Pure black when dark: the dark themes' page becomes black (OLED).
  bool pureBlack = false;

  static final textScales = <double?, String>{
    null: l10n.followsYourPhone,
    0.9: l10n.smaller,
    1.15: l10n.larger,
    1.3: l10n.largest,
  };

  /// Read the saved choice; call once after the library is open.
  void load() {
    theme = appPref(key: 'theme') ?? theme;
    mode = appPref(key: 'mode') ?? mode;
    textScale = double.tryParse(appPref(key: 'textScale') ?? '');
    reduceMotion = appPref(key: 'reduceMotion') == 'on';
    pureBlack = appPref(key: 'pureBlack') == 'on';
    WidgetsBinding.instance.addObserver(this);
    _apply(force: true);
  }

  Future<void> setTextScale(double? x) async {
    textScale = x;
    _apply(force: true);
    await setAppPref(key: 'textScale', value: x?.toString() ?? '');
  }

  Future<void> setReduceMotion(bool on) async {
    reduceMotion = on;
    _apply(force: true);
    await setAppPref(key: 'reduceMotion', value: on ? 'on' : '');
  }

  Future<void> setPureBlack(bool on) async {
    pureBlack = on;
    _apply(force: true);
    await setAppPref(key: 'pureBlack', value: on ? 'on' : '');
  }

  /// The text scale and motion setting applied over the phone's (MaterialApp builder).
  MediaQueryData media(MediaQueryData m) => m.copyWith(
    textScaler: textScale == null ? m.textScaler : TextScaler.linear(textScale!),
    disableAnimations: m.disableAnimations || reduceMotion,
  );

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

  void _apply({bool force = false}) {
    final pair = Tokens.themes[theme] ?? Tokens.themes['paper']!;
    final dark =
        mode == 'dark' ||
        mode == 'system' && WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
    final next = dark ? (pureBlack ? pair.$2.black : pair.$2) : pair.$1;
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
