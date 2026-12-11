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
  static final novelTitleM = _s(17, 22, FontWeight.w600, family: book);
  static final novelTitleL = _s(26, 30, FontWeight.w600, family: book, ls: -0.2);
  static final reading = _s(19, 31, FontWeight.w400, family: book); // reader body (Figma 3.1)
}

/// Chrome colours for glass, menus and sheets. Light is Paper; dark is the Figma night sheet
/// (3.26), used over the Quiet, Night and Black reader themes. Screens outside the reader stay light.
@immutable
class Palette {
  const Palette({
    required this.glass,
    required this.glassBorder,
    required this.raised,
    required this.sheet,
    required this.fg,
    required this.fg2,
    required this.sep,
    required this.fill,
    required this.accent,
    required this.onAccent,
    required this.dim,
    required this.segment,
    required this.segmentOn,
  });

  final Color glass, glassBorder, raised, sheet, fg, fg2, sep, fill, accent, onAccent, dim;

  /// Segmented control track and selected segment (Figma "Segmented").
  final Color segment, segmentOn;

  static const light = Palette(
    glass: Paper.glass,
    glassBorder: Paper.glassBorder,
    raised: Paper.raised,
    sheet: Color(0xF7FFFDF8),
    fg: Paper.fg,
    fg2: Paper.fg2,
    sep: Paper.sep,
    fill: Paper.selected,
    accent: Paper.accent,
    onAccent: Paper.onInverse,
    dim: Paper.dim,
    segment: Paper.bg,
    segmentOn: Color(0xFFFFFFFF),
  );

  static const dark = Palette(
    glass: Color(0xD94B4A4F),
    glassBorder: Color(0x1FFFFFFF),
    raised: Color(0xF22A282D),
    sheet: Color(0xF72A282D),
    fg: Color(0xFFE9E6DF),
    fg2: Color(0xFFA39F97),
    sep: Color(0xFF4B4A4F),
    fill: Color(0xFF38373D),
    accent: Color(0xFFF5B54A),
    onAccent: Color(0xFF1C1B1F),
    dim: Color(0x80000000),
    segment: Color(0xFF1C1B1F),
    segmentOn: Color(0xFF4B4A4F),
  );

  static Palette of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaletteScope>()?.palette ?? light;
}

class PaletteScope extends InheritedWidget {
  const PaletteScope({super.key, required this.palette, required super.child});

  final Palette palette;

  @override
  bool updateShouldNotify(PaletteScope old) => old.palette != palette;
}
