import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';

/// A reader theme (Figma 3.22 theme tiles): page and text colours.
class ReaderLook {
  const ReaderLook(this.id, this.name, this.bg, this.fg, {this.dark = false});

  final String id, name;
  final Color bg, fg;
  final bool dark;

  Palette get palette => dark ? Palette.dark : Palette.light;

  static const all = [
    ReaderLook('paper', 'Paper', Color(0xFFF6F1E7), Color(0xFF1E1A15)),
    ReaderLook('sepia', 'Sepia', Color(0xFFEFE2C6), Color(0xFF4A3A28)),
    ReaderLook('focus', 'Focus', Color(0xFFFDFCF9), Color(0xFF16140F)),
    ReaderLook('quiet', 'Quiet', Color(0xFF4B4A4F), Color(0xFFE9E6DF), dark: true),
    ReaderLook('night', 'Night', Color(0xFF1C1B1F), Color(0xFFE9E6DF), dark: true),
    ReaderLook('black', 'Black', Color(0xFF000000), Color(0xFFB9B6AE), dark: true),
  ];

  /// The theme to show: Night while the system is dark, if the user asked for that.
  static ReaderLook of(ReaderSettings s, Brightness system) {
    final id = s.nightInDarkMode && system == Brightness.dark ? 'night' : s.theme;
    return all.firstWhere((l) => l.id == id, orElse: () => all.first);
  }
}

/// Fonts bundled with the app (Figma 3.24 lists more; they come with the font download screen).
const readerFonts = ['Newsreader', 'Inter'];

/// Body and heading styles for the reader from the saved settings.
({TextStyle body, TextStyle heading, double side, TextAlign align}) readerText(ReaderSettings s, ReaderLook look) {
  final size = 19 * s.textScale;
  final line = switch (s.lineSpacing) {
    Spacing.tight => 1.45,
    Spacing.normal => 31 / 19,
    Spacing.loose => 1.85,
  };
  final w = s.bold ? FontWeight.w600 : FontWeight.w400;
  final body = Txt.reading.copyWith(
    fontFamily: s.font,
    fontSize: size,
    height: line,
    fontWeight: w,
    fontVariations: [FontVariation.weight(w.value.toDouble())],
    color: look.fg,
  );
  final heading = Txt.novelTitleL.copyWith(fontFamily: s.font, fontSize: 26 * s.textScale, color: look.fg);
  final side = switch (s.margins) {
    Margins.narrow => 16.0,
    Margins.normal => 24.0,
    Margins.wide => 40.0,
  };
  return (body: body, heading: heading, side: side, align: s.justify ? TextAlign.justify : TextAlign.start);
}

const _screen = MethodChannel('booktale/screen');

/// Give brightness back to the system when the reader closes.
void resetBrightness() => _screen.invokeMethod<void>('setBrightness', -1.0).catchError((_) {});

/// Themes & Text sheet (Figma 3.22, 3.26) and its Customize page (3.30).
/// Changes apply live to the reader behind it through [settings] and are saved right away.
Future<void> showAppearanceSheet(BuildContext context, ValueNotifier<ReaderSettings> settings, {int? bookId}) {
  Toast.hide();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0x00000000),
    barrierColor: const Color(0x00000000), // the text behind stays visible while adjusting it
    elevation: 0,
    builder: (context) => _AppearanceSheet(settings, bookId),
  );
}

class _AppearanceSheet extends StatefulWidget {
  const _AppearanceSheet(this.settings, this.bookId);

  final ValueNotifier<ReaderSettings> settings;
  final int? bookId;

  @override
  State<_AppearanceSheet> createState() => _AppearanceSheetState();
}

class _AppearanceSheetState extends State<_AppearanceSheet> {
  bool _customize = false;
  double? _brightness;

  ReaderSettings get _s => widget.settings.value;

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_changed);
    _screen.invokeMethod<double>('brightness').then((v) {
      if (mounted && v != null) setState(() => _brightness = v.clamp(0.0, 1.0));
    }, onError: (_) {}); // no channel off Android: the slider stays hidden
  }

  @override
  void dispose() {
    widget.settings.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  void _set(ReaderSettings s) {
    widget.settings.value = s;
    // Rust clamps the same way; the UI value is already in range. A novel with its own look keeps it.
    setReaderSettings(bookId: widget.bookId, settings: s);
  }

  ReaderSettings _with({
    String? theme,
    bool? nightInDarkMode,
    String? font,
    double? textScale,
    Spacing? lineSpacing,
    Margins? margins,
    bool? justify,
    bool? bold,
  }) => _s.copy(
    theme: theme,
    nightInDarkMode: nightInDarkMode,
    font: font,
    textScale: textScale,
    lineSpacing: lineSpacing,
    margins: margins,
    justify: justify,
    bold: bold,
  );

  void _size(int steps) {
    final next = ((_s.textScale * 10).round() + steps).clamp(7, 20) / 10;
    if (next != _s.textScale) _set(_with(textScale: next));
  }

  @override
  Widget build(BuildContext context) {
    final look = ReaderLook.of(_s, Paper.t.dark ? Brightness.dark : Brightness.light);
    final p = look.palette;
    return PaletteScope(
      palette: p,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Glass(
          radius: 36,
          color: p.sheet,
          child: Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: _customize ? _customizePage(p) : _themesPage(p, look),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(Palette p, String title, {required Widget leading, Widget? trailing}) => SizedBox(
    height: 44,
    child: Row(
      children: [
        SizedBox(
          width: 88,
          child: Align(alignment: Alignment.centerLeft, child: leading),
        ),
        Expanded(
          child: Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 1,
            style: Txt.headline.copyWith(color: p.fg),
          ),
        ),
        SizedBox(
          width: 88,
          child: Align(alignment: Alignment.centerRight, child: trailing),
        ),
      ],
    ),
  );

  Widget _themesPage(Palette p, ReaderLook look) {
    final small = Txt.footnote.copyWith(color: p.fg);
    return Column(
      key: const ValueKey('themes'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(
          p,
          'Themes & Text',
          leading: GlassButton(
            icon: 'close',
            label: 'Close',
            size: 40,
            iconSize: 18,
            onTap: () => Navigator.of(context).pop(),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _Capsule(
                child: Row(
                  children: [
                    _Tap(
                      key: const Key('text-smaller'),
                      label: 'Smaller Text',
                      onTap: _s.textScale > 0.7 ? () => _size(-1) : null,
                      child: SizedBox(
                        width: 52,
                        child: Center(child: Text('A', style: small)),
                      ),
                    ),
                    Container(width: 1, height: 20, color: p.sep),
                    Expanded(
                      child: Center(
                        child: Text(
                          '${(_s.textScale * 100).round()}%',
                          key: const Key('text-size'),
                          style: Txt.footnote.copyWith(color: p.fg2),
                        ),
                      ),
                    ),
                    Container(width: 1, height: 20, color: p.sep),
                    _Tap(
                      key: const Key('text-larger'),
                      label: 'Larger Text',
                      onTap: _s.textScale < 2 ? () => _size(1) : null,
                      child: SizedBox(
                        width: 52,
                        child: Center(
                          child: Text('A', style: Txt.headline.copyWith(color: p.fg)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Builder(
                builder: (context) => _Tap(
                  key: const Key('font-menu'),
                  label: 'Font, ${_s.font}',
                  onTap: () => _fontMenu(context),
                  child: _Capsule(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            _s.font,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Txt.body.copyWith(color: p.fg),
                          ),
                        ),
                        const SizedBox(width: 6),
                        BtIcon('chev-down', size: 14, color: p.fg2),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_brightness != null) ...[
          const SizedBox(height: 14),
          _Capsule(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  BtIcon('sun', size: 16, color: p.fg2),
                  Expanded(
                    child: SliderTheme(
                      data: SliderThemeData(
                        trackHeight: 4,
                        activeTrackColor: p.fg,
                        inactiveTrackColor: p.sep,
                        thumbColor: const Color(0xFFFFFFFF),
                        overlayShape: SliderComponentShape.noOverlay,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10, elevation: 2),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Slider(
                          value: _brightness!,
                          semanticFormatterCallback: (v) => 'Brightness ${(v * 100).round()}%',
                          onChanged: (v) {
                            setState(() => _brightness = v);
                            _screen.invokeMethod<void>('setBrightness', max(v, 0.01));
                          },
                        ),
                      ),
                    ),
                  ),
                  BtIcon('sun', size: 20, color: p.fg),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, box) {
            final w = (box.maxWidth - 20) / 3;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final l in ReaderLook.all)
                  _ThemeTile(
                    look: l,
                    width: w,
                    selected: l.id == look.id,
                    onTap: () => _set(_with(theme: l.id)),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 14),
        _Options(
          children: [
            OptionRow(
              label: 'Night Theme in Dark Mode',
              onTap: () => _set(_with(nightInDarkMode: !_s.nightInDarkMode)),
              trailing: BtSwitch(on: _s.nightInDarkMode),
            ),
            OptionRow(
              key: const Key('customize'),
              label: 'Customize',
              onTap: () => setState(() => _customize = true),
              trailing: BtIcon('chev-right', size: 15, color: p.fg2),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _fontMenu(BuildContext anchor) async {
    final font = await showPopover<String>(
      anchor,
      anchor: rectOf(anchor),
      width: 240,
      above: true,
      items: (context) => [
        for (final f in readerFonts)
          MenuRow(
            label: f,
            leading: SizedBox(width: 18, child: f == _s.font ? const BtIcon('tick', size: 16) : null),
            onTap: () => Navigator.of(context).pop(f),
          ),
      ],
    );
    if (font != null && font != _s.font) _set(_with(font: font));
  }

  // ponytail: no Mode (Scroll/Pages) or Page Turn rows until the paged reader; Create Theme later too.
  Widget _customizePage(Palette p) => Column(
    key: const ValueKey('customize'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _header(
        p,
        'Customize',
        leading: GlassButton(
          icon: 'back',
          label: 'Back',
          size: 40,
          iconSize: 18,
          onTap: () => setState(() => _customize = false),
        ),
        trailing: GlassButton(
          key: const Key('customize-reset'),
          icon: 'refresh',
          label: 'Reset Text Settings',
          size: 40,
          iconSize: 18,
          onTap: () => _set(
            _with(
              textScale: 1,
              lineSpacing: Spacing.normal,
              margins: Margins.normal,
              justify: false,
              bold: false,
              font: readerFonts.first,
            ),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text('Reading', style: Txt.footnote.copyWith(color: p.fg2)),
      ),
      const SizedBox(height: 14),
      _Options(
        children: [
          OptionRow(
            key: const Key('customize-tap-edges'),
            label: 'Tap Edges to Turn Page',
            onTap: () => _set(_s.copy(tapEdges: !_s.tapEdges)),
            trailing: BtSwitch(on: _s.tapEdges),
          ),
          OptionRow(
            label: 'Volume Buttons Turn Page',
            onTap: () => _set(_s.copy(volumeKeys: !_s.volumeKeys)),
            trailing: BtSwitch(on: _s.volumeKeys),
          ),
          OptionRow(
            label: 'Keep Screen On',
            onTap: () => _set(_s.copy(keepScreenOn: !_s.keepScreenOn)),
            trailing: BtSwitch(on: _s.keepScreenOn),
          ),
        ],
      ),
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text('Text', style: Txt.footnote.copyWith(color: p.fg2)),
      ),
      const SizedBox(height: 14),
      _Options(
        children: [
          OptionRow(
            label: 'Line Spacing',
            trailing: _Segmented(
              key: const Key('line-spacing'),
              labels: const ['Tight', 'Normal', 'Loose'],
              index: _s.lineSpacing.index,
              onChanged: (i) => _set(_with(lineSpacing: Spacing.values[i])),
            ),
          ),
          OptionRow(
            label: 'Margins',
            trailing: _Segmented(
              labels: const ['Narrow', 'Normal', 'Wide'],
              index: _s.margins.index,
              onChanged: (i) => _set(_with(margins: Margins.values[i])),
            ),
          ),
          OptionRow(
            label: 'Alignment',
            trailing: _Segmented(
              labels: const ['Left', 'Justified'],
              index: _s.justify ? 1 : 0,
              onChanged: (i) => _set(_with(justify: i == 1)),
            ),
          ),
          OptionRow(
            label: 'Bold Text',
            onTap: () => _set(_with(bold: !_s.bold)),
            trailing: BtSwitch(on: _s.bold),
          ),
        ],
      ),
    ],
  );
}

/// 44-high rounded fill (Figma "Text size", "Font menu", "Brightness").
class _Capsule extends StatelessWidget {
  const _Capsule({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    height: 44,
    decoration: BoxDecoration(color: Palette.of(context).fill, borderRadius: BorderRadius.circular(22)),
    child: child,
  );
}

class _Tap extends StatelessWidget {
  const _Tap({super.key, required this.label, required this.onTap, required this.child});

  final String label;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Opacity(opacity: onTap == null ? 0.35 : 1, child: child),
    ),
  );
}

class _ThemeTile extends StatelessWidget {
  const _ThemeTile({required this.look, required this.width, required this.selected, required this.onTap});

  final ReaderLook look;
  final double width;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '${look.name} theme',
    child: GestureDetector(
      key: Key('theme-${look.id}'),
      onTap: onTap,
      child: Container(
        width: width,
        height: 76,
        decoration: BoxDecoration(
          color: look.bg,
          borderRadius: BorderRadius.circular(16),
          border: selected
              ? Border.all(color: Palette.of(context).accent, width: 2.5)
              : look.dark
              ? null
              : Border.all(color: const Color(0x0F000000)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Aa',
              style: Txt.novelTitleS.copyWith(fontSize: 17, height: 22 / 17, color: look.fg),
            ),
            const SizedBox(height: 2),
            Text(look.name, style: Txt.caption.copyWith(color: look.fg)),
          ],
        ),
      ),
    ),
  );
}

/// Grouped rows (Figma "Options"): 14 radius fill, 52-high rows, inset separators.
class _Options extends StatelessWidget {
  const _Options({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(14)),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Container(height: 1, margin: const EdgeInsets.only(left: 16), color: p.sep),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Figma "Segmented": 176×32 track, selected segment raised.
class _Segmented extends StatelessWidget {
  const _Segmented({super.key, required this.labels, required this.index, required this.onChanged});

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      width: min(176, MediaQuery.sizeOf(context).width * 0.44), // Figma 176 at 412 wide; narrower phones shrink it
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: p.segment, borderRadius: BorderRadius.circular(9)),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == index,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    decoration: i == index
                        ? BoxDecoration(
                            color: p.segmentOn,
                            borderRadius: BorderRadius.circular(7),
                            boxShadow: const [
                              BoxShadow(color: Color(0x1F000000), offset: Offset(0, 1), blurRadius: 1.5),
                            ],
                          )
                        : null,
                    alignment: Alignment.center,
                    child: Text(labels[i], maxLines: 1, style: Txt.footnote.copyWith(color: i == index ? p.fg : p.fg2)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

extension ReaderSettingsCopy on ReaderSettings {
  ReaderSettings copy({
    String? theme,
    bool? nightInDarkMode,
    String? font,
    double? textScale,
    Spacing? lineSpacing,
    Margins? margins,
    bool? justify,
    bool? bold,
    bool? keepScreenOn,
    bool? volumeKeys,
    bool? tapEdges,
    bool? showProgress,
    bool? hideStatusBar,
  }) => ReaderSettings(
    theme: theme ?? this.theme,
    nightInDarkMode: nightInDarkMode ?? this.nightInDarkMode,
    font: font ?? this.font,
    textScale: textScale ?? this.textScale,
    lineSpacing: lineSpacing ?? this.lineSpacing,
    margins: margins ?? this.margins,
    justify: justify ?? this.justify,
    bold: bold ?? this.bold,
    keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    volumeKeys: volumeKeys ?? this.volumeKeys,
    tapEdges: tapEdges ?? this.tapEdges,
    showProgress: showProgress ?? this.showProgress,
    hideStatusBar: hideStatusBar ?? this.hideStatusBar,
  );
}
