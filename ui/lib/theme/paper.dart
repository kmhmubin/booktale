import 'package:material_ui/material_ui.dart';

/// Paper theme tokens, copied from the Figma variables ("Booktale Color" › Paper, `--kg-*`).
// ponytail: Paper light only; Mist, Sage, Harbor and the dark modes come from the same token names later.
abstract final class Paper {
  static const bg = Color(0xFFF6F1E7); // bg-base
  static const raised = Color(0xE6FFFDF8); // bg-raised
  static const panel = Color(0xFFFFFDF8); // bg-raised, opaque (alerts)
  static const glass = Color(0xB8FFFDF8); // bg-glass
  static const glassBorder = Color(0xF2FFFFFF); // border-glass
  static const fg = Color(0xFF1E1A15); // text-primary
  static const fg2 = Color(0xFF655B4C); // text-secondary
  static const accent = Color(0xFF9C4128); // fill-accent, text-accent
  static const accentTint = Color(0x1F9C4128); // fill-accent-tint
  static const danger = Color(0xFFC4302B); // text-danger
  static const inverse = Color(0xFF1E1A15); // fill-inverse
  static const onInverse = Color(0xFFF6F1E7); // text-on-inverse
  static const selected = Color(0x121E1A15); // fill-selected
  static const sep = Color(0xFFE3D9C8); // border-separator
  static const dim = Color(0x591F1A14); // Dim behind cover menu

  static const glassShadow = [BoxShadow(color: Color(0x244F3D1F), offset: Offset(0, 8), blurRadius: 26)];
  static const coverShadow = [
    BoxShadow(color: Color(0x333D2914), offset: Offset(0, 8), blurRadius: 18),
    BoxShadow(color: Color(0x263D2914), offset: Offset(0, 1), blurRadius: 2),
  ];

  static ThemeData theme() => ThemeData(
    fontFamily: Txt.ui,
    colorScheme: ColorScheme.fromSeed(
      seedColor: accent,
      primary: accent,
      surface: bg,
      onSurface: fg,
      onSurfaceVariant: fg2,
      outlineVariant: sep,
      error: danger,
    ),
    scaffoldBackgroundColor: bg,
    dividerColor: sep,
    textSelectionTheme: const TextSelectionThemeData(cursorColor: accent),
  );
}

/// Text styles from the Figma type styles (Display/*, UI/*, Novel/*).
abstract final class Txt {
  static const ui = 'Inter';
  static const book = 'Newsreader';

  static TextStyle _s(
    double size,
    double line,
    FontWeight w, {
    double ls = 0,
    String family = ui,
    Color c = Paper.fg,
  }) => TextStyle(
    fontFamily: family,
    fontSize: size,
    height: line / size,
    fontWeight: w,
    // Bundled fonts are variable: the weight axis must be set, fontWeight alone won't select it.
    fontVariations: [FontVariation.weight(w.value.toDouble())],
    letterSpacing: ls,
    color: c,
  );

  static final largeTitle = _s(32, 38, FontWeight.w700, ls: -0.4);
  static final section = _s(20, 25, FontWeight.w600, ls: -0.2);
  static final headline = _s(17, 22, FontWeight.w600);
  static final body = _s(16, 22, FontWeight.w400);
  static final button = _s(15, 20, FontWeight.w600);
  static final subhead = _s(14, 19, FontWeight.w400);
  static final footnote = _s(13, 18, FontWeight.w400, c: Paper.fg2);
  static final caption = _s(12, 16, FontWeight.w500, c: Paper.fg2);
  static final label = _s(11, 13, FontWeight.w600, ls: 0.1);
  static final novelTitleS = _s(14, 18, FontWeight.w600, family: book);
  static final novelTitleL = _s(26, 30, FontWeight.w600, family: book, ls: -0.2);
  static final reading = _s(19, 31, FontWeight.w400, family: book); // reader body (Figma 3.1)
}
