import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import 'dial.dart';
import 'fonts.dart';

/// A reader theme (Figma 3.22 theme tiles): page and text colours. Custom ones (3.27) have ids `custom-<n>`.
class ReaderLook {
  const ReaderLook(this.id, this.name, this.bg, this.fg, {this.dark = false, this.paper});

  /// A theme made in Create Theme: dark when its page is.
  factory ReaderLook.custom(String id, String name, Color bg, Color fg) =>
      ReaderLook(id, name, bg, fg, dark: bg.computeLuminance() < 0.4);

  final String id, name;
  final Color bg, fg;
  final bool dark;

  /// A paper theme's other colours; [bg] is then the middle of its gradient.
  final PaperTone? paper;

  /// The frame printed on a page of the two-page view.
  Color get border => paper?.border ?? fg.withValues(alpha: 0.14);

  bool get isCustom => id.startsWith('custom-');

  Palette get palette {
    final base = dark ? Palette.dark : Palette.light, t = paper;
    // Kept, so the reader isn't rebuilt for an equal palette.
    return t == null ? base : _palettes[id] ??= base.copyWith(fg: fg, fg2: t.sub, accent: t.cap);
  }

  static final _palettes = <String, Palette>{};

  static const builtIn = [
    ReaderLook('paper', 'Paper', Color(0xFFF6F1E7), Color(0xFF1E1A15)),
    ReaderLook(
      'parchment', 'Parchment', Color(0xFFEDE0C2), Color(0xFF2B1C10),
      paper: PaperTone(Color(0xFFFCF6E8), Color(0xFFD8C199), Color(0xFF785838), Color(0xFF7A3F16), Color(0x526E4B28), Color(0x66503012)),
    ),
    ReaderLook(
      'aged-gold', 'Aged Gold', Color(0xFFE9DAB4), Color(0xFF22170D),
      paper: PaperTone(Color(0xFFF7EFD7), Color(0xFFCFB686), Color(0xFF6B5030), Color(0xFF69330E), Color(0x59644423), Color(0x734B2D0F)),
    ),
    ReaderLook(
      'clean', 'Clean White', Color(0xFFFCFCF9), Color(0xFF18181B),
      paper: PaperTone(Color(0xFFFFFFFF), Color(0xFFF2F2EE), Color(0xFF71717A), Color(0xFF09090B), Color(0x1A000000), Color(0x08000000)),
    ),
    ReaderLook('sepia', 'Sepia', Color(0xFFEFE2C6), Color(0xFF4A3A28)),
    ReaderLook('focus', 'Focus', Color(0xFFFDFCF9), Color(0xFF16140F)),
    ReaderLook('quiet', 'Quiet', Color(0xFF4B4A4F), Color(0xFFE9E6DF), dark: true),
    ReaderLook(
      'midnight', 'Midnight', Color(0xFF1C140E), Color(0xFFE5D5C3),
      dark: true,
      paper: PaperTone(Color(0xFF261D16), Color(0xFF100B07), Color(0xFF9E856F), Color(0xFFD49A63), Color(0x478C694B), Color(0xB3000000)),
    ),
    ReaderLook('night', 'Night', Color(0xFF1C1B1F), Color(0xFFE9E6DF), dark: true),
    ReaderLook('black', 'Black', Color(0xFF000000), Color(0xFFB9B6AE), dark: true),
  ];

  /// Themes the reader made, oldest first (app pref "reader.themes", JSON).
  static List<ReaderLook> mine = _load();

  static List<ReaderLook> get all => [...builtIn, ...mine];

  static List<ReaderLook> _load() {
    try {
      final raw = appPref(key: 'reader.themes');
      if (raw == null) return [];
      return [
        for (final t in jsonDecode(raw) as List)
          ReaderLook.custom(t['id'] as String, t['name'] as String, Color(t['bg'] as int), Color(t['fg'] as int)),
      ];
    } catch (_) {
      return []; // unreadable pref: start over rather than break the reader
    }
  }

  static Future<void> saveMade(List<ReaderLook> list) {
    mine = list;
    return setAppPref(
      key: 'reader.themes',
      value: jsonEncode([
        for (final t in list) {'id': t.id, 'name': t.name, 'bg': t.bg.toARGB32(), 'fg': t.fg.toARGB32()},
      ]),
    );
  }

  /// The theme to show: Night while the system is dark, if the user asked for that.
  static ReaderLook of(ReaderSettings s, Brightness system) {
    final id = s.nightInDarkMode && system == Brightness.dark ? 'night' : s.theme;
    return all.firstWhere((l) => l.id == id, orElse: () => all.first);
  }
}

/// [id] picked by hand. In dark mode with Night Theme on, nothing would change on screen: that switch goes off, so the
/// theme asked for is the one seen.
ReaderSettings pickTheme(ReaderSettings s, String id, Brightness system) =>
    s.copy(theme: id, nightInDarkMode: s.nightInDarkMode && (system != Brightness.dark || id == 'night'));

/// A paper theme beyond its middle and text colours: lit at the centre, darker toward the edges.
class PaperTone {
  const PaperTone(this.inner, this.outer, this.sub, this.cap, this.border, this.edge);

  /// Page colour at the centre and in the corners.
  final Color inner, outer;

  /// Small text, and the chapter's first letter (also this theme's accent).
  final Color sub, cap;

  /// The printed frame, and the shade at the sheet's edges.
  final Color border, edge;
}

/// WCAG contrast ratio between two colours (1–21), for Create Theme's "Text contrast" line.
double contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

/// Body and heading styles for the reader from the saved settings.
({TextStyle body, TextStyle heading, double side, double gap, TextAlign align}) readerText(ReaderSettings s, ReaderLook look) {
  final size = 19 * s.textScale;
  final w = s.bold ? FontWeight.w600 : FontWeight.w400;
  final body = Txt.reading.copyWith(
    fontFamily: readerFamily(s.font),
    fontSize: size,
    height: s.lineSpacing,
    fontWeight: w,
    fontVariations: [FontVariation.weight(w.value.toDouble())],
    color: look.fg,
    letterSpacing: size * s.letterSpacing / 100,
    wordSpacing: size * s.wordSpacing / 100,
  );
  final heading = Txt.novelTitleL.copyWith(fontFamily: readerFamily(s.font), fontSize: 26 * s.textScale, color: look.fg);
  return (body: body, heading: heading, side: s.margins, gap: s.paragraphSpacing, align: s.justify ? TextAlign.justify : TextAlign.start);
}

/// Night Warmth over the page: multiplied in, so white paper turns amber and black stays black. Empty rather than
/// null when off: Container drops a null one from the tree, and the page under it would lose its place.
Decoration warmthOver(ReaderSettings s) => s.warmth <= 0
    ? const BoxDecoration()
    : BoxDecoration(
        color: Color.lerp(const Color(0xFFFFFFFF), const Color(0xFFFFB066), s.warmth),
        backgroundBlendMode: BlendMode.multiply,
      );

const orientationLabels = {'auto': 'Match Device', 'portrait': 'Portrait', 'landscape': 'Landscape'};

/// Screen Rotation's choices, for Customize and Settings › Reader.
Future<String?> pickOrientation(BuildContext context, Rect anchor, String current, {bool above = false}) =>
    showPopover<String>(
      context,
      anchor: anchor,
      width: 220,
      above: above,
      items: (context) => [
        for (final MapEntry(:key, :value) in orientationLabels.entries)
          MenuRow(
            key: Key('orientation-$key'),
            label: value,
            trailing: key == current ? BtIcon('tick', size: 18, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(key),
          ),
      ],
    );

/// Held on a theme the reader made: Edit, Duplicate, Delete (with Undo).
Future<void> showThemeMenu(
  BuildContext anchor,
  ReaderLook look, {
  required void Function(bool copy) edit,
  required ReaderSettings Function() settings,
  required ValueChanged<ReaderSettings> onChanged,
}) async {
  final pick = await showPopover<String>(
    anchor,
    anchor: rectOf(anchor),
    width: 240,
    above: true,
    items: (context) => [
      MenuRow(label: 'Edit Theme', icon: 'text-font', onTap: () => Navigator.of(context).pop('edit')),
      MenuRow(label: 'Duplicate', icon: 'layers', onTap: () => Navigator.of(context).pop('copy')),
      const MenuGap(),
      MenuRow(
        key: const Key('theme-delete'),
        label: 'Delete Theme',
        icon: 'delete',
        color: Paper.danger,
        onTap: () => Navigator.of(context).pop('delete'),
      ),
    ],
  );
  if (pick == null || !anchor.mounted) return;
  if (pick != 'delete') return edit(pick == 'copy');
  // The tile goes with its theme, so the message needs the page around it.
  final page = Navigator.of(anchor).context;
  final before = ReaderLook.mine, was = settings();
  await ReaderLook.saveMade([...before]..removeWhere((t) => t.id == look.id));
  onChanged(was.theme == look.id ? was.copy(theme: 'paper') : was);
  if (!page.mounted) return;
  Toast.show(
    page,
    '“${look.name}” deleted',
    icon: 'delete',
    bottom: 28,
    undo: () async {
      await ReaderLook.saveMade(before);
      if (page.mounted) onChanged(settings());
    },
  );
}

/// Gets [name] onto the device if it isn't there yet. False (and says so) when it couldn't be downloaded.
Future<bool> loadFont(BuildContext context, String name) async {
  try {
    await Fonts.ensure(name);
  } catch (_) {
    if (context.mounted) {
      Toast.show(context, 'Couldn’t download $name. Check your connection.', icon: 'wifi-off', bottom: 28);
    }
    return false;
  }
  return context.mounted;
}

/// Text size, font, spacing and the rest back to how they came.
ReaderSettings resetText(ReaderSettings s) => s.copy(
  textScale: 1,
  font: readerFontList.first.name,
  lineSpacing: 1.6,
  margins: 24,
  paragraphSpacing: 16,
  wordSpacing: 0,
  letterSpacing: 0,
  justify: false,
  bold: false,
);

const _screen = MethodChannel('booktale/screen');

/// Give brightness back to the system when the reader closes.
void resetBrightness() => _screen.invokeMethod<void>('setBrightness', -1.0).catchError((_) {});

/// Themes & Text sheet (Figma 3.22, 3.26) and its Customize page (3.30).
/// Changes apply live to the reader behind it through [settings] and are saved right away.
/// Settings › Reader opens it at one page ([start]), in the app's colours; closing that page closes the sheet.
Future<void> showAppearanceSheet(
  BuildContext context,
  ValueNotifier<ReaderSettings> settings, {
  int? bookId,
  AppearanceStart? start,
}) {
  Toast.hide();
  return showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: sheetStyle,
    // In the reader the text behind previews each change: it holds still.
    routeSettings: start == null ? const RouteSettings(name: Recede.live) : null,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0x00000000),
    // In the reader the text behind stays visible while adjusting it.
    barrierColor: start == null ? const Color(0x00000000) : Paper.dim,
    elevation: 0,
    builder: (context) => _AppearanceSheet(settings, bookId, start),
  );
}

/// One page of the sheet: all the fonts, or making a theme ([edit] changes one, [copy] starts from one).
typedef AppearanceStart = ({bool fonts, ReaderLook? edit, bool copy});

class _AppearanceSheet extends StatefulWidget {
  const _AppearanceSheet(this.settings, this.bookId, this.start);

  final AppearanceStart? start;

  final ValueNotifier<ReaderSettings> settings;
  final int? bookId;

  @override
  State<_AppearanceSheet> createState() => _AppearanceSheetState();
}

enum _Page { themes, customize, fonts, create }

/// Create Theme swatches (Figma 3.27).
const _bgSwatches = [Color(0xFFFDFCF9), Color(0xFFEFE2C6), Color(0xFFDFE8D8), Color(0xFF1F2A36), Color(0xFF1C1B1F), Color(0xFF000000)];
const _fgSwatches = [Color(0xFF16140F), Color(0xFF4A3A28), Color(0xFF2C3B2A), Color(0xFFE8E2D6), Color(0xFFB9B6AE), Color(0xFFF5B54A)];

class _AppearanceSheetState extends State<_AppearanceSheet> {
  _Page _page = _Page.themes;
  double? _brightness;

  // Fonts page (3.23b–d).
  final _fontQuery = TextEditingController();

  // Create / Edit Theme (3.27).
  ReaderLook? _editing; // null: a new theme
  Color _bg = _bgSwatches[3], _fg = _fgSwatches[3];
  final _name = TextEditingController();
  final _hex = TextEditingController();
  bool? _hexForBg; // which "+" row is open for a hex colour

  ReaderSettings get _s => widget.settings.value;

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_changed);
    if (widget.start case final s?) {
      s.fonts ? _page = _Page.fonts : _create(s.edit, copy: s.copy);
      if (s.fonts) Fonts.loadSaved();
      return;
    }
    _screen.invokeMethod<double>('brightness').then((v) {
      if (mounted && v != null) setState(() => _brightness = v.clamp(0.0, 1.0));
    }, onError: (_) {}); // no channel off Android: the slider stays hidden
  }

  @override
  void dispose() {
    widget.settings.removeListener(_changed);
    _fontQuery.dispose();
    _name.dispose();
    _hex.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  void _go(_Page page) => setState(() => _page = page);

  /// Back from Fonts or Create Theme: to the themes, or out when the sheet opened there.
  void _home() => widget.start == null ? _go(_Page.themes) : Navigator.of(context).pop();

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
    bool? justify,
    bool? bold,
  }) => _s.copy(
    theme: theme,
    nightInDarkMode: nightInDarkMode,
    font: font,
    textScale: textScale,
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
    final p = widget.start == null ? look.palette : Palette.app;
    return PaletteScope(
      palette: p,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, sheetGap(context)),
        child: ConstrainedBox(
          // Some of the page stays in view: to see a change on it, and to tap to close.
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: Glass(
            radius: 36,
            color: p.sheet,
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
                child: animatedSize(
                  duration: Motion.quick,
                  alignment: Alignment.bottomCenter,
                  // Narrow phones with the keyboard up: the page scrolls inside the sheet.
                  child: _page == _Page.fonts
                      ? _fontsPage(p)
                      : SingleChildScrollView(
                          child: switch (_page) {
                            _Page.themes => _themesPage(p, look),
                            _Page.customize => _customizePage(p),
                            _ => _createPage(p),
                          },
                        ),
                ),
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
                  onTap: () {
                    Fonts.loadSaved();
                    _go(_Page.fonts);
                  },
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
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: _slider(
                        p,
                        value: _brightness!,
                        label: 'Brightness',
                        onChanged: (v) {
                          setState(() => _brightness = v);
                          _screen.invokeMethod<void>('setBrightness', max(v, 0.01));
                        },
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
                  Builder(
                    builder: (context) => _ThemeTile(
                      look: l,
                      width: w,
                      selected: l.id == look.id,
                      onTap: () => _pickLook(l.id),
                      onLongPress: l.isCustom ? () => _themeMenu(context, l) : null,
                    ),
                  ),
                _NewThemeTile(width: w, onTap: () => _startCreate(null)),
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
            _dial(warmthDial),
            OptionRow(
              key: const Key('customize'),
              label: 'Customize',
              onTap: () => _go(_Page.customize),
              trailing: BtIcon('chev-right', size: 15, color: p.fg2),
            ),
          ],
        ),
      ],
    );
  }

  Widget _slider(
    Palette p, {
    Key? key,
    required double value,
    required String label,
    required ValueChanged<double> onChanged,
    ValueChanged<double>? onChangeEnd,
  }) => SliderTheme(
    data: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: p.fg,
      inactiveTrackColor: p.sep,
      thumbColor: const Color(0xFFFFFFFF),
      overlayShape: SliderComponentShape.noOverlay,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10, elevation: 2),
    ),
    child: Slider(
      key: key,
      value: value,
      semanticFormatterCallback: (v) => '$label ${(v * 100).round()}%',
      onChanged: onChanged,
      onChangeEnd: onChangeEnd,
    ),
  );

  Widget _dial(DialSpec d) => Dial(
    d,
    key: Key('dial-${d.id}'),
    settings: _s,
    onChanged: (v) => widget.settings.value = d.set(_s, v),
    onDone: (v) => _set(d.set(_s, v)),
  );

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
          onTap: () => _go(_Page.themes),
        ),
        trailing: GlassButton(
          key: const Key('customize-reset'),
          icon: 'refresh',
          label: 'Reset Text Settings',
          size: 40,
          iconSize: 18,
          onTap: () => _set(resetText(_s)),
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
            label: 'Mode',
            trailing: _Segmented(
              key: const Key('reader-mode'),
              labels: const ['Scroll', 'Pages'],
              index: _s.paged ? 1 : 0,
              onChanged: (i) => _set(_s.copy(paged: i == 1)),
            ),
          ),
          if (_s.paged)
            OptionRow(
              label: 'Page Turn',
              trailing: _Segmented(
                key: const Key('page-turn'),
                labels: const ['Slide', 'Curl', 'Fade'],
                index: max(0, const ['slide', 'curl', 'fade'].indexOf(_s.pageTurn)),
                onChanged: (i) => _set(_s.copy(pageTurn: const ['slide', 'curl', 'fade'][i])),
              ),
            ),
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
          Builder(
            builder: (cx) => OptionRow(
              key: const Key('customize-orientation'),
              label: 'Screen Rotation',
              onTap: () async {
                final v = await pickOrientation(cx, rectOf(cx), _s.orientation, above: true);
                if (v != null && mounted) _set(_s.copy(orientation: v));
              },
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(orientationLabels[_s.orientation]!, style: Txt.body.copyWith(color: p.fg2)),
                  const SizedBox(width: 6),
                  BtIcon('chev-right', size: 15, color: p.fg2),
                ],
              ),
            ),
          ),
          OptionRow(
            key: const Key('customize-hide-bloat'),
            label: 'Hide Repeated Titles & Credits',
            onTap: () => _set(_s.copy(hideBloat: !_s.hideBloat)),
            trailing: BtSwitch(on: _s.hideBloat),
          ),
        ],
      ),
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text('Spacing', style: Txt.footnote.copyWith(color: p.fg2)),
      ),
      const SizedBox(height: 14),
      _Options(
        children: [
          for (final d in spacingDials) _dial(d),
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

  // --- Fonts (Figma 3.23b–d) ---

  Future<void> _pickFont(String name) async {
    if (await loadFont(context, name) && mounted) _set(_with(font: name));
  }

  Widget _fontsPage(Palette p) {
    final q = _fontQuery.text.trim().toLowerCase();
    final shown = [for (final f in readerFontList) if (q.isEmpty || f.name.toLowerCase().contains(q)) f];
    final groups = <String, List<ReaderFont>>{};
    for (final f in shown) {
      (groups[f.group] ??= []).add(f);
    }
    return SizedBox(
      key: const ValueKey('fonts'),
      height: min(MediaQuery.sizeOf(context).height * 0.72, MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom - 140),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(
            p,
            'Fonts',
            leading: GlassButton(
              icon: widget.start == null ? 'back' : 'close',
              label: widget.start == null ? 'Back' : 'Close',
              size: 40,
              iconSize: 18,
              onTap: _home,
            ),
          ),
          const SizedBox(height: 14),
          _Capsule(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  BtIcon('search', size: 18, color: p.fg2),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      key: const Key('font-search'),
                      controller: _fontQuery,
                      onChanged: (_) => setState(() {}),
                      cursorColor: p.accent,
                      style: Txt.body.copyWith(color: p.fg),
                      decoration: InputDecoration.collapsed(
                        hintText: 'Search Fonts',
                        hintStyle: Txt.body.copyWith(color: p.fg2),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: Fonts.ready,
              builder: (context, ready, _) => ValueListenableBuilder(
                valueListenable: Fonts.busy,
                builder: (context, busy, _) => groups.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.only(top: 32),
                        child: Text(
                          'No fonts match “${_fontQuery.text.trim()}”',
                          textAlign: TextAlign.center,
                          style: Txt.footnote.copyWith(color: p.fg2),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.only(bottom: 8),
                        children: [
                          for (final MapEntry(key: group, value: fonts) in groups.entries) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                              child: Text(group, style: Txt.footnote.copyWith(color: p.fg2)),
                            ),
                            _Options(
                              children: [
                                for (final f in fonts)
                                  Semantics(
                                    button: true,
                                    selected: f.name == _s.font,
                                    child: GestureDetector(
                                      key: Key('font-${f.name}'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: busy.contains(f.name) ? null : () => _pickFont(f.name),
                                      child: Container(
                                        height: 52,
                                        padding: const EdgeInsets.symmetric(horizontal: 16),
                                        child: _fontRow(p, f, ready.contains(f.name), busy.contains(f.name)),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Name in its own face once it is on the phone; a cloud until then (it downloads on tap).
  Widget _fontRow(Palette p, ReaderFont f, bool ready, bool busy) => Row(
    children: [
      Expanded(
        child: Text(
          f.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Txt.body.copyWith(
            fontFamily: ready ? readerFamily(f.name) : null,
            fontSize: 17,
            color: p.fg,
          ),
        ),
      ),
      if (f.note != null) Text(f.note!, style: Txt.footnote.copyWith(color: p.fg2)),
      const SizedBox(width: 12),
      SizedBox(
        width: busy ? 26 : 18,
        child: busy
            ? LoadingCat.small(color: p.fg2)
            : f.name == _s.font
            ? BtIcon('tick', size: 16, color: p.fg)
            : ready
            ? null
            : BtIcon('cloud-download', size: 16, color: p.fg2),
      ),
    ],
  );

  // --- Create Theme (Figma 3.27–3.29) ---

  void _pickLook(String id) => _set(pickTheme(_s, id, Paper.t.dark ? Brightness.dark : Brightness.light));

  void _startCreate(ReaderLook? edit, {bool copy = false}) {
    _create(edit, copy: copy);
    _go(_Page.create);
  }

  void _create(ReaderLook? edit, {bool copy = false}) {
    _page = _Page.create;
    _editing = copy ? null : edit;
    _bg = edit?.bg ?? _bgSwatches[3];
    _fg = edit?.fg ?? _fgSwatches[3];
    _name.text = edit == null ? '' : (copy ? '${edit.name} Copy' : edit.name);
    _hexForBg = null;
  }

  Future<void> _saveTheme() async {
    final name = _name.text.trim().isEmpty ? 'My Theme' : _name.text.trim();
    final list = [...ReaderLook.mine];
    final edit = _editing;
    final String id;
    if (edit != null) {
      id = edit.id;
      list[list.indexWhere((t) => t.id == id)] = ReaderLook.custom(id, name, _bg, _fg);
    } else {
      final n = list.fold(0, (m, t) => max(m, int.tryParse(t.id.substring(7)) ?? 0)) + 1;
      id = 'custom-$n';
      list.add(ReaderLook.custom(id, name, _bg, _fg));
    }
    await ReaderLook.saveMade(list);
    if (!mounted) return;
    _pickLook(id); // 3.28: the new theme is picked
    _home();
  }

  Future<void> _themeMenu(BuildContext anchor, ReaderLook look) => showThemeMenu(
    anchor,
    look,
    edit: (copy) => _startCreate(look, copy: copy),
    settings: () => _s,
    onChanged: (s) => s == _s ? setState(() {}) : _set(s),
  );

  Widget _swatches(Palette p, List<Color> colours, Color on, bool bg) {
    final custom = !colours.contains(on);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final c in [...colours, if (custom) on])
          _Swatch(colour: c, selected: c == on, onTap: () => setState(() => bg ? _bg = c : _fg = c)),
        Semantics(
          button: true,
          label: bg ? 'Other Background Colour' : 'Other Text Colour',
          child: GestureDetector(
            onTap: () => setState(() {
              _hexForBg = _hexForBg == bg ? null : bg;
              _hex.text = (bg ? _bg : _fg).toARGB32().toRadixString(16).substring(2).toUpperCase();
            }),
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: p.fill, shape: BoxShape.circle),
              child: Center(child: BtIcon('add', size: 18, color: p.fg)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _hexField(Palette p) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: _Capsule(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text('#', style: Txt.body.copyWith(color: p.fg2)),
            const SizedBox(width: 4),
            Expanded(
              child: TextField(
                key: const Key('theme-hex'),
                controller: _hex,
                autofocus: true,
                maxLength: 6,
                cursorColor: p.accent,
                style: Txt.body.copyWith(color: p.fg),
                decoration: InputDecoration.collapsed(
                  hintText: 'Hex colour, e.g. 1F2A36',
                  hintStyle: Txt.body.copyWith(color: p.fg2),
                ).copyWith(counterText: ''),
                onChanged: (v) {
                  final n = int.tryParse(v, radix: 16);
                  if (v.length != 6 || n == null) return;
                  setState(() => _hexForBg! ? _bg = Color(0xFF000000 | n) : _fg = Color(0xFF000000 | n));
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _createPage(Palette p) {
    final ratio = contrast(_bg, _fg);
    final verdict = ratio >= 7 ? 'Good' : (ratio >= 4.5 ? 'OK' : 'Too low');
    final label = Txt.footnote.copyWith(color: p.fg2);
    return Column(
      key: const ValueKey('create'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(
          p,
          _editing == null ? 'New Theme' : 'Edit Theme',
          leading: GlassButton(icon: 'close', label: 'Cancel', size: 40, iconSize: 18, onTap: _home),
          trailing: Semantics(
            button: true,
            label: 'Save Theme',
            child: GestureDetector(
              key: const Key('theme-save'),
              onTap: _saveTheme,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle, boxShadow: Paper.glassShadow),
                child: Center(child: BtIcon('tick', size: 18, color: p.onAccent)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          decoration: BoxDecoration(color: _bg, borderRadius: BorderRadius.circular(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'The Prince and the Father',
                style: Txt.novelTitleS.copyWith(fontFamily: readerFamily(_s.font), fontSize: 17, color: _fg),
              ),
              const SizedBox(height: 6),
              Text(
                'Cale set the cup down without a sound. Across the table, the Count watched him.',
                style: Txt.reading.copyWith(fontFamily: readerFamily(_s.font), fontSize: 16, height: 1.5, color: _fg),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text('Background', style: label),
        const SizedBox(height: 8),
        _swatches(p, _bgSwatches, _bg, true),
        if (_hexForBg == true) _hexField(p),
        const SizedBox(height: 14),
        Text('Text', style: label),
        const SizedBox(height: 8),
        _swatches(p, _fgSwatches, _fg, false),
        if (_hexForBg == false) _hexField(p),
        const SizedBox(height: 14),
        _Capsule(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextField(
                key: const Key('theme-name'),
                controller: _name,
                textCapitalization: TextCapitalization.words,
                cursorColor: p.accent,
                style: Txt.body.copyWith(color: p.fg),
                decoration: InputDecoration.collapsed(hintText: 'Theme Name', hintStyle: Txt.body.copyWith(color: p.fg2)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Text contrast: $verdict (${ratio.toStringAsFixed(1)}:1)',
          key: const Key('theme-contrast'),
          style: Txt.caption.copyWith(color: ratio >= 4.5 ? p.fg2 : Paper.danger),
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.colour, required this.selected, required this.onTap});

  final Color colour;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: selected ? p.accent : const Color(0x00000000), width: 2.5),
        ),
        child: Container(
          decoration: BoxDecoration(color: colour, shape: BoxShape.circle, border: Border.all(color: p.sep)),
        ),
      ),
    );
  }
}

/// Figma 3.28 "New Theme": dashed tile after the themes.
class _NewThemeTile extends StatelessWidget {
  const _NewThemeTile({required this.width, required this.onTap});

  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      label: 'New Theme',
      child: GestureDetector(
        key: const Key('theme-new'),
        onTap: onTap,
        child: CustomPaint(
          painter: DashedBorder(p.sep),
          child: SizedBox(
            width: width,
            height: 76,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                BtIcon('add', size: 20, color: p.fg2),
                const SizedBox(height: 4),
                Text('New Theme', style: Txt.caption.copyWith(color: p.fg2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A dashed rounded frame: something to add goes here.
class DashedBorder extends CustomPainter {
  const DashedBorder(this.colour, {this.radius = 16});

  final Color colour;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorder old) => old.colour != colour;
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
  const _ThemeTile({
    required this.look,
    required this.width,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });

  final ReaderLook look;
  final double width;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '${look.name} theme',
    child: GestureDetector(
      key: Key('theme-${look.id}'),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        width: width,
        height: 76,
        decoration: BoxDecoration(
          color: look.bg,
          gradient: look.paper == null
              ? null
              : RadialGradient(colors: [look.paper!.inner, look.bg, look.paper!.outer], stops: const [0, 0.75, 1], radius: 0.9),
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
      child: Stack(
        fit: StackFit.expand,
        children: [
          SlidingDrop(
            index: index,
            count: labels.length,
            decoration: BoxDecoration(
              color: p.segmentOn,
              borderRadius: BorderRadius.circular(7),
              boxShadow: const [BoxShadow(color: Color(0x1F000000), offset: Offset(0, 1), blurRadius: 1.5)],
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < labels.length; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: i == index,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(i),
                      child: Center(
                        child: Text(
                          labels[i],
                          maxLines: 1,
                          style: Txt.footnote.copyWith(color: i == index ? p.fg : p.fg2),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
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
    double? lineSpacing,
    double? margins,
    bool? justify,
    bool? bold,
    bool? keepScreenOn,
    bool? volumeKeys,
    bool? tapEdges,
    bool? showProgress,
    bool? hideStatusBar,
    bool? paged,
    String? pageTurn,
    double? paragraphSpacing,
    double? letterSpacing,
    double? wordSpacing,
    double? warmth,
    String? orientation,
    bool? hideBloat,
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
    paged: paged ?? this.paged,
    pageTurn: pageTurn ?? this.pageTurn,
    paragraphSpacing: paragraphSpacing ?? this.paragraphSpacing,
    letterSpacing: letterSpacing ?? this.letterSpacing,
    wordSpacing: wordSpacing ?? this.wordSpacing,
    warmth: warmth ?? this.warmth,
    orientation: orientation ?? this.orientation,
    hideBloat: hideBloat ?? this.hideBloat,
  );
}
