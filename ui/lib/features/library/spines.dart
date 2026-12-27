import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_svg/flutter_svg.dart' show SvgFileLoader, vg;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../src/rust/api/library.dart' show BookItem;
import '../../src/rust/api/net.dart' show coverPixels, fetchImage;
import '../../theme/paper.dart';

/// The pictures on a Bookshelf (docs/superpowers/specs/2026-12-27-bookshelf-design.md): each spine is drawn once from
/// its book's own cover, then kept as an image, so a shelf of still books only places pictures.
enum Binding { cloth, leather, jacket }

/// How one book stands: size, binding and ornament come from its title, so a book always looks the same.
@immutable
class SpineShape {
  factory SpineShape.of(BookItem b) {
    // Not String.hashCode, which may change between runs of the app.
    final n = b.title.codeUnits.fold(7, (int a, c) => (a * 31 + c) & 0x3FFFFFFF);
    return SpineShape._(
      w: (44 + math.min(1, b.totalChapters / 2400) * 12).roundToDouble(),
      h: 156 + (n ~/ 7 % 5) * 5,
      binding: Binding.values[n % 3],
      ornament: n ~/ 35 % 5,
      caps: n ~/ 175 % 5 < 2,
    );
  }

  const SpineShape._({
    required this.w,
    required this.h,
    required this.binding,
    required this.ornament,
    required this.caps,
  });

  /// Spine width (thicker with more chapters) and height, before the Cover Size scale.
  final double w, h;
  final Binding binding;
  final int ornament;

  /// Title in condensed capitals rather than Newsreader.
  final bool caps;

  double get coverW => (h * 2 / 3).roundToDouble();
}

/// Colours read from a cover: eight down its left edge, where a jacket folds round the spine, and one main colour.
@immutable
class SpineColors {
  const SpineColors(this.edge, this.main);

  SpineColors.plain(Color c) : this(List.filled(8, c), c);

  final List<Color> edge;
  final Color main;

  /// From [w] x [h] RGBA pixels of the cover as shown (2:3).
  factory SpineColors.read(Uint8List px, int w, int h) {
    var (r, g, b, n) = (0.0, 0.0, 0.0, 0.0);
    // Main: the left quarter, vivid pixels counting most.
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < math.max(1, w ~/ 4); x++) {
        final i = (y * w + x) * 4;
        final hi = math.max(px[i], math.max(px[i + 1], px[i + 2])),
            lo = math.min(px[i], math.min(px[i + 1], px[i + 2]));
        final k = 0.12 + (hi == 0 ? 0 : (hi - lo) / hi) * hi / 255;
        r += px[i] * k;
        g += px[i + 1] * k;
        b += px[i + 2] * k;
        n += k;
      }
    }
    final main = Color.fromARGB(255, (r / n).round(), (g / n).round(), (b / n).round());
    final (x0, x1) = (w ~/ 100, math.max(w ~/ 100 + 1, w ~/ 16));
    final rows = <List<double>>[];
    for (var k = 0; k < 8; k++) {
      final sum = [0.0, 0.0, 0.0];
      var count = 0;
      // Each colour covers a third of the height, so they run into each other softly.
      for (var y = math.max(0, ((k - 0.85) * h / 8).floor()); y < math.min(h, ((k + 1.85) * h / 8).ceil()); y++) {
        for (var x = x0; x < x1; x++) {
          final i = (y * w + x) * 4;
          for (var c = 0; c < 3; c++) {
            sum[c] += px[i + c];
          }
          count++;
        }
      }
      rows.add([for (final s in sum) s / count]);
    }
    final mean = [for (var c = 0; c < 3; c++) rows.fold(0.0, (a, v) => a + v[c]) / 8];
    Color calm(List<double> v) {
      final near = [for (var c = 0; c < 3; c++) mean[c] + (v[c] - mean[c]) * 0.8];
      final grey = (near[0] + near[1] + near[2]) / 3;
      int at(int c) => (grey + (near[c] - grey) * 0.85).round().clamp(0, 255);
      return Color.fromARGB(255, at(0), at(1), at(2));
    }

    return SpineColors([for (final v in rows) calm(v)], main);
  }

  List<int> toJson() => [
    for (final c in [...edge, main]) c.toARGB32(),
  ];

  static SpineColors? fromJson(Object? v) => v is List && v.length == 9 && v.every((e) => e is int)
      ? SpineColors([for (final e in v.take(8)) Color(e as int)], Color(v[8] as int))
      : null;
}

/// The title split into the lines that let it be largest: up to three, in [room] long by [across] wide.
/// [width] measures text at size 1. Returns the lines and the size; a title too long for [smallest] ends in "…".
({List<String> lines, double size}) fitTitle(
  String title,
  double Function(String) width, {
  required double room,
  required double across,
  double largest = 20,
  double smallest = 9,
}) {
  var words = title.trim().split(RegExp(r'\s+'));
  // Chinese and Japanese titles have no spaces: any character can end a line.
  final joined = words.length == 1 && title.runes.length > 6 && title.runes.any((r) => r > 0x2E7F);
  if (joined) words = [for (final r in words.single.runes) String.fromCharCode(r)];
  final gap = joined ? '' : ' ';
  // ponytail: tries every split; 24 words keeps that to a few hundred, and no spine shows more.
  final cut = words.length > 24;
  if (cut) words = words.sublist(0, 24);
  if (cut) words.last += '…';
  final n = words.length;
  final at = [0.0];
  final space = gap.isEmpty ? 0.0 : width(' ');
  for (final w in words) {
    at.add(at.last + width(w) + space);
  }
  ({List<String> lines, double size})? best;
  void offer(List<int> cuts) {
    final ends = [...cuts, n];
    var (a, widest) = (0, 0.0);
    for (final b in ends) {
      widest = math.max(widest, at[b] - at[a] - space);
      a = b;
    }
    final size = [largest - (ends.length - 1) * 3, room / widest, across / (ends.length * 1.03)].reduce(math.min);
    // One line more has to earn its place.
    final now = best;
    if (now != null && size <= now.size + 0.9 * (ends.length - now.lines.length)) return;
    a = 0;
    final lines = <String>[];
    for (final b in ends) {
      lines.add(words.sublist(a, b).join(gap));
      a = b;
    }
    best = (lines: lines, size: size);
  }

  offer([]);
  for (var i = 1; i < n; i++) {
    offer([i]);
  }
  for (var i = 1; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      offer([i, j]);
    }
  }
  return best!.size >= smallest ? best! : _shorter(words, gap, width, room, across, smallest);
}

/// As many words as fit in lines of [size], then "…".
({List<String> lines, double size}) _shorter(
  List<String> words,
  String gap,
  double Function(String) width,
  double room,
  double across,
  double size,
) {
  final count = math.max(1, (across / (size * 1.03)).floor()).clamp(1, 3);
  final lines = <String>[];
  var i = 0;
  while (i < words.length && lines.length < count) {
    var line = words[i++];
    while (i < words.length && width('$line$gap${words[i]}') * size <= room) {
      line = '$line$gap${words[i++]}';
    }
    lines.add(line);
  }
  var last = lines.removeLast();
  while (last.length > 1 && width('$last…') * size > room) {
    last = last.substring(0, last.length - 1).trimRight();
  }
  lines.add('$last…');
  // One word longer than the spine is cut too.
  return (
    lines: [
      for (final l in lines)
        width(l) * size <= room
            ? l
            : '${l.substring(0, math.max(1, (l.length * room / (width(l) * size)).floor() - 1))}…',
    ],
    size: size,
  );
}

double _linear(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
double _lum(Color c) => 0.2126 * _linear(c.r) + 0.7152 * _linear(c.g) + 0.0722 * _linear(c.b);

/// Draws and keeps the pictures.
abstract final class Spines {
  /// Light and weave for each [Binding], page edges, wood grain.
  static final _art = <String, ui.Image>{};
  static Future<void>? _ready;
  static ui.Image? get grain => _art['grain'];
  static ui.Image? get pages => _art['pages'];

  /// Textures and the colours saved by earlier runs.
  static Future<void> ready() => _ready ??= () async {
    for (final name in ['grain', for (final b in Binding.values) b.name]) {
      final data = await rootBundle.load('assets/shelf/$name.webp');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      _art[name] = (await codec.getNextFrame()).image;
    }
    _art['pages'] = await _drawPages();
    await _readColors();
  }();

  // ---- Colours, saved so a shelf doesn't fetch every cover again to draw its spines.

  static final _colors = <String, SpineColors>{};
  static File? _file;
  static Timer? _saving;

  static Future<void> _readColors() async {
    try {
      _file = File('${(await getApplicationCacheDirectory()).path}/spine-colors.json');
      final saved = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
      for (final e in saved.entries) {
        final c = SpineColors.fromJson(e.value);
        if (c != null) _colors[e.key] ??= c;
      }
    } catch (_) {} // none yet, or unreadable: read from the covers again
  }

  static void _saveColors() {
    _saving ??= Timer(const Duration(seconds: 2), () async {
      _saving = null;
      // ponytail: one small file, rewritten whole; covers no longer in the library stay until the cache is cleared.
      try {
        await _file?.writeAsString(jsonEncode({for (final e in _colors.entries) e.key: e.value.toJson()}));
      } catch (_) {}
    });
  }

  static String? _coverKey(BookItem b) => b.coverPath ?? b.coverUrl;

  static const _tones = [Color(0xFF9C4128), Color(0xFF3F5E5A), Color(0xFF4A5578), Color(0xFF7A5C2E), Color(0xFF5E4A6B)];

  /// The colour a book without artwork gets on its text cover, too.
  static Color toneOf(String title) => _tones[title.codeUnits.fold(0, (a, c) => a + c) % _tones.length];

  // ---- Pictures. Image memory is freed with the Dart object, so dropping one from here is enough.

  static final _spines = <Object, ui.Image>{}, _covers = <Object, ui.Image>{};
  static final _boards = <Object, Color>{};

  static void _keep(Map<Object, ui.Image> map, Object key, ui.Image image, int most) {
    map.remove(key);
    map[key] = image;
    if (map.length > most) map.remove(map.keys.first);
  }

  static Object _spineKey(BookItem b, bool ribbon, double px) => (b.title, _coverKey(b), b.totalChapters, ribbon, px);
  static Object _coverImageKey(BookItem b, double px) => (b.title, _coverKey(b), px);

  static ui.Image? spine(BookItem b, {required bool ribbon, required double px}) => _spines[_spineKey(b, ribbon, px)];
  static ui.Image? cover(BookItem b, {required double px}) => _covers[_coverImageKey(b, px)];

  /// Board edges, a shade darker than the spine.
  static Color board(BookItem b) => _boards[(b.title, _coverKey(b))] ?? const Color(0xFF6B5A44);

  static Future<void> _slot = Future.value();

  /// The caller's turn to draw: one picture a frame, right after it, so scrolling stays smooth.
  static Future<void> slot() => _slot = _slot.then((_) => WidgetsBinding.instance.endOfFrame);

  /// Draws [b]'s spine; [onDrawn] after each picture. When the cover is slow to come the spine is drawn in the
  /// book's plain tone first, then again.
  static Future<void> loadSpine(
    BookItem b, {
    required bool ribbon,
    required double px,
    required VoidCallback onDrawn,
  }) async {
    await ready();
    final key = _coverKey(b);
    final plain = SpineColors.plain(toneOf(b.title));
    Future<void> draw(SpineColors c) async {
      final image = await _drawSpine(b, c, ribbon, px);
      _keep(_spines, _spineKey(b, ribbon, px), image, 240);
      onDrawn();
    }

    final known = key == null ? plain : _colors[key];
    if (known != null) return draw(known);
    final reading = _readCover(b);
    final quick = await reading.timeout(const Duration(milliseconds: 900), onTimeout: () => null);
    await slot();
    await draw(quick ?? plain);
    if (quick != null) return;
    final late = await reading;
    if (late != null) await draw(late);
  }

  static Future<SpineColors?> _readCover(BookItem b) async {
    try {
      final px = await coverPixels(path: b.coverPath, url: b.coverUrl);
      if (px == null) return null;
      final colors = SpineColors.read(px, 64, 96);
      _colors[_coverKey(b)!] = colors;
      _saveColors();
      return colors;
    } catch (_) {
      return null;
    }
  }

  /// Draws [b]'s cover, bound: hinge, board edges and light.
  static Future<void> loadCover(BookItem b, {required double px}) async {
    final shape = SpineShape.of(b);
    final size = Size(shape.coverW, shape.h);
    final raw = await _rawCover(b, (size.height * px).round());
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(px);
    final all = Offset.zero & size;
    if (raw != null) {
      _fill(c, raw, all);
    } else {
      c.drawRect(all, Paint()..color = toneOf(b.title));
      final text = TextPainter(
        text: TextSpan(
          text: b.title,
          style: Txt.novelTitleS.copyWith(color: const Color(0xFFFFFDF8), fontSize: 14, height: 1.2),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 5,
        ellipsis: '…',
      )..layout(maxWidth: size.width - 26);
      text.paint(c, Offset(15, size.height - 14 - text.height));
      text.dispose();
    }
    void across(double x0, double x1, List<Color> colors, List<double> stops) => c.drawRect(
      Rect.fromLTRB(x0, 0, x1, size.height),
      Paint()..shader = ui.Gradient.linear(Offset(x0, 0), Offset(x1, 0), colors, stops),
    );
    // The groove where the board hinges, lit on its far side.
    across(
      0,
      11,
      const [
        Color(0x59000000),
        Color(0x00000000),
        Color(0x00000000),
        Color(0x57000000),
        Color(0x2EFFFFFF),
        Color(0x00FFFFFF),
      ],
      const [0, 0.1, 0.32, 0.5, 0.68, 1],
    );
    across(size.width - 2, size.width, const [Color(0x00000000), Color(0x47000000)], const [0, 1]);
    c.drawRect(Rect.fromLTWH(0, 0, size.width, 0.7), Paint()..color = const Color(0x40FFFFFF));
    c.drawRect(Rect.fromLTWH(0, size.height - 0.9, size.width, 0.9), Paint()..color = const Color(0x4D000000));
    // Light falls from the upper left.
    c.drawRect(
      all,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(size.width, size.height),
          const [Color(0x17FFFFFF), Color(0x1CFFFFFF), Color(0x00FFFFFF), Color(0x1F000000)],
          const [0, 0.3, 0.55, 1],
        ),
    );
    final image = await rec.endRecording().toImage((size.width * px).round(), (size.height * px).round());
    raw?.dispose();
    _keep(_covers, _coverImageKey(b, px), image, 40);
  }

  /// [image] centred over [to], cropped to its shape.
  static void _fill(Canvas c, ui.Image image, Rect to) {
    final from = Size(image.width.toDouble(), image.height.toDouble());
    final fit = applyBoxFit(BoxFit.cover, from, to.size);
    c.drawImageRect(
      image,
      Alignment.center.inscribe(fit.source, Offset.zero & from),
      to,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  /// The cover's own picture about [height] pixels tall; null when it has none or can't be had.
  static Future<ui.Image?> _rawCover(BookItem b, int height) async {
    final (path, url) = (b.coverPath, b.coverUrl);
    try {
      if (path != null && path.endsWith('.svg')) {
        final svg = await vg.loadPicture(SvgFileLoader(File(path)), null);
        final k = height / svg.size.height;
        final rec = ui.PictureRecorder();
        Canvas(rec)
          ..scale(k)
          ..drawPicture(svg.picture);
        return await rec.endRecording().toImage(math.max(1, (svg.size.width * k).round()), height);
      }
      if (path != null) return await _decode(FileImage(File(path)), height);
      if (url == null) return null;
      try {
        return await _decode(NetworkImage(url), height);
      } catch (_) {
        // Sites behind a browser check, as in BookCover.
        return await _decode(MemoryImage(await fetchImage(url: url)), height);
      }
    } catch (_) {
      return null;
    }
  }

  static Future<ui.Image> _decode(ImageProvider from, int height) {
    final done = Completer<ui.Image>();
    final stream = ResizeImage(from, height: height).resolve(ImageConfiguration.empty);
    late final ImageStreamListener l;
    l = ImageStreamListener(
      (info, _) {
        if (!done.isCompleted) done.complete(info.image.clone());
        info.dispose();
        stream.removeListener(l);
      },
      onError: (e, s) {
        if (!done.isCompleted) done.completeError(e, s);
        stream.removeListener(l);
      },
    );
    stream.addListener(l);
    return done.future;
  }

  static Future<ui.Image> _drawPages() {
    const w = 46.0, h = 114.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(3);
    const all = Rect.fromLTWH(0, 0, w, h);
    c.drawRect(all, Paint()..color = const Color(0xFFF4EAD5));
    for (var x = 1.1; x < w; x += 1.8) {
      c.drawRect(Rect.fromLTWH(x, 0, 0.7, h), Paint()..color = const Color(0xFFE2D4B5));
    }
    void shade(Offset to, List<Color> colors, List<double> stops) =>
        c.drawRect(all, Paint()..shader = ui.Gradient.linear(Offset.zero, to, colors, stops));
    shade(
      const Offset(w, 0),
      const [Color(0x593C240C), Color(0x003C240C), Color(0x003C240C), Color(0x593C240C)],
      const [0, 0.14, 0.86, 1],
    );
    shade(
      const Offset(0, h),
      const [Color(0x6B3C240C), Color(0x0F3C240C), Color(0x29FFFFFF), Color(0x243C240C)],
      const [0, 0.14, 0.52, 1],
    );
    return rec.endRecording().toImage((w * 3).round(), (h * 3).round());
  }

  static Future<ui.Image> _drawSpine(BookItem b, SpineColors colors, bool ribbon, double px) async {
    final s = SpineShape.of(b);
    final (w, h) = (s.w, s.h);
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(px);
    final all = Rect.fromLTWH(0, 0, w, h);
    Color scale(Color v, double k) =>
        Color.from(alpha: 1, red: (v.r * k).clamp(0, 1), green: (v.g * k).clamp(0, 1), blue: (v.b * k).clamp(0, 1));

    var cloth = s.binding == Binding.jacket ? colors.edge : [colors.main];
    if (s.binding == Binding.leather) cloth = [scale(colors.main, 0.72)];
    final dark = cloth.fold(0.0, (a, v) => a + _lum(v)) / cloth.length < 0.22;
    // One title colour has to read against every part of the spine.
    cloth = [
      for (var v in cloth)
        () {
          for (var i = 0; i < 24 && (dark ? _lum(v) > 0.17 : _lum(v) < 0.34); i++) {
            v = dark ? scale(v, 0.94) : Color.lerp(v, const Color(0xFFFFFFFF), 0.07)!;
          }
          return v;
        }(),
    ];
    c.drawRect(
      all,
      cloth.length == 1
          ? (Paint()..color = cloth.single)
          : (Paint()
              ..shader = ui.Gradient.linear(Offset(0, h / 16), Offset(0, h * 15 / 16), cloth, [
                for (var i = 0; i < 8; i++) i / 7,
              ])),
    );
    _boards[(b.title, _coverKey(b))] = scale(cloth.first, 0.82);
    final light = _art[s.binding.name]!;
    c.drawImageRect(
      light,
      Offset.zero & Size(light.width.toDouble(), light.height.toDouble()),
      all,
      Paint()..filterQuality = FilterQuality.medium,
    );

    // Lettering: foil on dark cloth and leather, white on dark jackets, dark ink on pale books.
    final foil = dark && s.binding != Binding.jacket;
    final ink = Paint();
    if (foil) {
      ink.shader = ui.Gradient.linear(
        Offset.zero,
        const Offset(34, 14),
        const [Color(0xFFDDB265), Color(0xFFFFEBB8), Color(0xFFDDB265)],
        const [0, 0.5, 1],
        TileMode.repeated,
      );
    } else {
      ink.color = dark ? const Color(0xFFFFF8E8) : const Color(0xF22B1A0E);
    }
    final pressed = Paint()..color = dark ? const Color(0x80000000) : const Color(0x59FFFFFF);
    // Leave the ribbon its strip on the right.
    final cx = w / 2 - (ribbon ? 3.5 : 0);
    final (top, bottom) = switch (s.binding) {
      Binding.cloth => (16.0, h - 32),
      Binding.leather => (h * 40 / 170, h * 117 / 170),
      Binding.jacket => (13.0, h - 31),
    };
    if (s.binding == Binding.cloth) {
      for (final (y, t) in [(6.5, 1.3), (9.3, 0.6), (h - 10, 1.3), (h - 11.8, 0.6)]) {
        final r = Rect.fromLTWH(7.5, y, w - 15, t);
        c.drawRect(r.translate(0.25, 0.35), pressed);
        c.drawRect(r, ink);
      }
    }
    TextPainter text(String t, double size, Paint paint) {
      final caps = s.caps;
      return TextPainter(
        text: TextSpan(
          text: t,
          style: TextStyle(
            fontFamily: caps ? 'NotoSerifCondensed' : Txt.book,
            fontFamilyFallback: const [Txt.book, Txt.ui],
            fontSize: size,
            height: 1,
            fontVariations: caps ? null : const [FontVariation.weight(640)],
            foreground: paint,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
    }

    final widths = <String, double>{};
    final measure = Paint();
    final fit = fitTitle(
      s.caps ? b.title.toUpperCase() : b.title,
      (t) => widths[t] ??= () {
        final p = text(t, 20, measure);
        final v = p.width / 20;
        p.dispose();
        return v;
      }(),
      room: bottom - top - 2,
      across: w - (ribbon ? 19 : 13),
    );
    final step = fit.size * 1.03;
    c.save();
    c.translate(cx, (top + bottom) / 2);
    c.rotate(math.pi / 2);
    for (final (i, line) in fit.lines.indexed) {
      final y = (i - (fit.lines.length - 1) / 2) * step;
      for (final (paint, dx, dy) in [(pressed, 0.35, -0.3), (ink, 0.0, 0.0)]) {
        final p = text(line, fit.size, paint);
        p.paint(c, Offset(-p.width / 2 + dx, y - p.height / 2 + dy));
        p.dispose();
      }
    }
    c.restore();
    final mark = _ornament(s.ornament).shift(Offset(w / 2, s.binding == Binding.leather ? h * 139.5 / 170 : h - 21.5));
    c.drawPath(mark.shift(const Offset(0.25, 0.35)), pressed);
    c.drawPath(mark, ink);
    return rec.endRecording().toImage((w * px).round(), (h * px).round());
  }

  /// A small printer's ornament about 11 across, centred on zero.
  static Path _ornament(int kind) {
    const r = 5.4;
    Offset at(double angle, double k) => Offset(math.cos(angle), math.sin(angle)) * r * k;
    Path ring(int n, double k, [double turn = 0]) =>
        Path()..addPolygon([for (var i = 0; i < n; i++) at(turn + i * 2 * math.pi / n, k)], true);
    Path dot(Offset c, double k) => Path()..addOval(Rect.fromCircle(center: c, radius: r * k));
    switch (kind) {
      case 0: // star
        return Path()
          ..addPolygon([for (var i = 0; i < 8; i++) at(-math.pi / 2 + i * math.pi / 4, i.isEven ? 1 : 0.27)], true);
      case 1: // sun
        final p = dot(Offset.zero, 0.42);
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          p.addPolygon([at(a - 0.14, 0.58), at(a + 0.14, 0.58), at(a, 1)], true);
        }
        return p;
      case 2: // moon
        return Path.combine(PathOperation.difference, dot(Offset.zero, 0.85), dot(const Offset(1.9, -1.4), 0.76));
      case 3: // diamond
        return Path.combine(PathOperation.difference, ring(4, 1), ring(4, 0.62))..addPath(ring(4, 0.36), Offset.zero);
      default: // flower
        var p = dot(Offset.zero, 0.3);
        for (var i = 0; i < 6; i++) {
          p = Path.combine(PathOperation.union, p, dot(at(i * math.pi / 3, 0.62), 0.34));
        }
        return Path.combine(PathOperation.difference, p, dot(Offset.zero, 0.17));
    }
  }
}
