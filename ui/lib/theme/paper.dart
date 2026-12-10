import 'package:material_ui/material_ui.dart';

/// Paper (light) colours.
// ponytail: hand-copied from mockups/v11; replaced by the Figma "Booktale Color" token export
// (Paper, Mist, Sage, Harbor + dark) in slice 1e.
abstract final class Paper {
  static const bg = Color(0xFFF6F1E7);
  static const bg2 = Color(0xFFEFE8DA);
  static const panel = Color(0xFFFFFDF8);
  static const fg = Color(0xFF1E1A15);
  static const fg2 = Color(0xFF655B4C);
  static const sep = Color(0xFFE3D9C8);
  static const accent = Color(0xFF9C4128);

  static ThemeData theme() => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: accent,
      primary: accent,
      surface: bg,
      onSurface: fg,
      onSurfaceVariant: fg2,
      outlineVariant: sep,
    ),
    scaffoldBackgroundColor: bg,
    dividerColor: sep,
  );
}
