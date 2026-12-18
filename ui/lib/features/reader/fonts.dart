import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:path_provider/path_provider.dart';

/// A reader font (Figma 3.23b): bundled, downloaded on first use, or one the phone already has.
class ReaderFont {
  const ReaderFont(this.name, this.group, {this.google, this.files, this.system, this.note});

  final String name, group;

  /// Google Fonts family to fetch, when it differs from [name] or [name] is not on Google Fonts.
  final String? google;

  /// Direct regular + bold file URLs (fonts not on Google Fonts).
  final (String, String?)? files;

  /// Android generic family (serif, sans-serif, monospace): nothing to download.
  final String? system;

  /// "Default" / "App Font" beside the name.
  final String? note;

  bool get bundled => group == 'Booktale';
}

const _gh = 'https://raw.githubusercontent.com';

/// Every font in Figma 3.23b, in its order and groups.
// ponytail: Lexie Readable has no public download; Andika (same goal, SIL OFL) stands in under its own name.
const readerFontList = [
  ReaderFont('Newsreader', 'Booktale', note: 'Default'),
  ReaderFont('Inter', 'Booktale', note: 'App Font'),
  ReaderFont('Literata', 'Serif'),
  ReaderFont('Merriweather', 'Serif'),
  ReaderFont('Lora', 'Serif'),
  ReaderFont('Crimson Pro', 'Serif'),
  ReaderFont('Source Serif Pro', 'Serif', google: 'Source Serif 4'),
  ReaderFont('Libre Baskerville', 'Serif'),
  ReaderFont('Charter', 'Serif', google: 'Charis SIL'), // Charis SIL is Bitstream Charter, extended
  ReaderFont('Spectral', 'Serif'),
  ReaderFont('Roboto', 'Sans Serif'),
  ReaderFont('Open Sans', 'Sans Serif'),
  ReaderFont('Lato', 'Sans Serif'),
  ReaderFont('Source Sans Pro', 'Sans Serif', google: 'Source Sans 3'),
  ReaderFont('Nunito', 'Sans Serif'),
  ReaderFont('Lexend', 'Sans Serif'),
  ReaderFont('IBM Plex Sans', 'Sans Serif'),
  ReaderFont('Noto Sans', 'Sans Serif'),
  ReaderFont('Work Sans', 'Sans Serif'),
  ReaderFont('JetBrains Mono', 'Monospace'),
  ReaderFont('Fira Code', 'Monospace'),
  ReaderFont('Source Code Pro', 'Monospace'),
  ReaderFont('Roboto Mono', 'Monospace'),
  ReaderFont('IBM Plex Mono', 'Monospace'),
  ReaderFont('Cousine', 'Monospace'),
  ReaderFont('Caveat', 'Handwriting'),
  ReaderFont('Indie Flower', 'Handwriting'),
  ReaderFont('Kalam', 'Handwriting'),
  ReaderFont('Patrick Hand', 'Handwriting'),
  ReaderFont('Atkinson Hyperlegible', 'Accessibility'),
  ReaderFont(
    'OpenDyslexic',
    'Accessibility',
    files: (
      '$_gh/antijingoist/opendyslexic/master/compiled/OpenDyslexic-Regular.otf',
      '$_gh/antijingoist/opendyslexic/master/compiled/OpenDyslexic-Bold.otf',
    ),
  ),
  ReaderFont('Lexie Readable', 'Accessibility', google: 'Andika'),
  ReaderFont(
    'iA Writer',
    'Specialty',
    files: (
      '$_gh/iaolo/iA-Fonts/master/iA%20Writer%20Quattro/Static/iAWriterQuattroS-Regular.ttf',
      '$_gh/iaolo/iA-Fonts/master/iA%20Writer%20Quattro/Static/iAWriterQuattroS-Bold.ttf',
    ),
  ),
  ReaderFont('Vollkorn', 'Specialty'),
  ReaderFont('Alegreya', 'Specialty'),
  ReaderFont('Cormorant Garamond', 'Specialty'),
  ReaderFont('EB Garamond', 'Specialty'),
  ReaderFont('System Default', 'System', system: 'sans-serif'),
  ReaderFont('System Serif', 'System', system: 'serif'),
  ReaderFont('System Sans', 'System', system: 'sans-serif'),
  ReaderFont('System Mono', 'System', system: 'monospace'),
];

ReaderFont? readerFont(String name) => readerFontList.where((f) => f.name == name).firstOrNull;

/// The family to put in a TextStyle for a saved font name.
String readerFamily(String name) => readerFont(name)?.system ?? name;

/// Downloaded fonts: files in app support/fonts, registered with the engine once per run.
class Fonts {
  Fonts._();

  static final ready = ValueNotifier<Set<String>>({'Newsreader', 'Inter', for (final f in readerFontList) if (f.system != null) f.name});
  static final busy = ValueNotifier<Set<String>>({});
  static Directory? _dir;

  static Future<Directory> _folder() async =>
      _dir ??= Directory('${(await getApplicationSupportDirectory()).path}/fonts')..createSync(recursive: true);

  static String _file(String name, int weight) => '${name.replaceAll(' ', '_')}-$weight.ttf';

  /// Register every font downloaded before (cheap: they are small and few). Call when the reader opens.
  static Future<void> loadSaved() async {
    final dir = await _folder();
    for (final f in readerFontList) {
      if (ready.value.contains(f.name)) continue;
      if (File('${dir.path}/${_file(f.name, 400)}').existsSync()) await _register(f.name, dir);
    }
  }

  static Future<void> _register(String name, Directory dir) async {
    final loader = FontLoader(name);
    for (final w in [400, 700]) {
      final file = File('${dir.path}/${_file(name, w)}');
      if (file.existsSync()) loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
    ready.value = {...ready.value, name};
  }

  /// Download (if needed) and register [name]. Throws when offline or the site changed.
  static Future<void> ensure(String name) async {
    if (ready.value.contains(name)) return;
    final f = readerFont(name);
    if (f == null) return;
    busy.value = {...busy.value, name};
    try {
      final dir = await _folder();
      if (!File('${dir.path}/${_file(name, 400)}').existsSync()) {
        final urls = f.files ?? await _googleUrls(f.google ?? f.name);
        final regular = await _get(Uri.parse(urls.$1));
        final bold = urls.$2 == null ? null : await _get(Uri.parse(urls.$2!));
        if (bold != null) await File('${dir.path}/${_file(name, 700)}').writeAsBytes(bold);
        await File('${dir.path}/${_file(name, 400)}').writeAsBytes(regular); // written last: marks it complete
      }
      await _register(name, dir);
    } finally {
      busy.value = {...busy.value}..remove(name);
    }
  }

  static final _http = HttpClient()..connectionTimeout = const Duration(seconds: 15);

  static Future<Uint8List> _get(Uri url) async {
    final req = await _http.getUrl(url);
    final res = await req.close();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: url);
    final b = BytesBuilder(copy: false);
    await for (final chunk in res) {
      b.add(chunk);
    }
    return b.takeBytes();
  }

  /// Google Fonts' CSS API hands plain clients TrueType links, one per weight.
  static Future<(String, String?)> _googleUrls(String family) async {
    final css = String.fromCharCodes(
      await _get(Uri.https('fonts.googleapis.com', '/css2', {'family': '$family:wght@400;700'})),
    );
    final urls = parseFontCss(css);
    if (urls.isEmpty) {
      // Single-weight families (Indie Flower, Patrick Hand) reject the 400;700 request.
      final one = parseFontCss(String.fromCharCodes(await _get(Uri.https('fonts.googleapis.com', '/css2', {'family': family}))));
      if (one.isEmpty) throw const FormatException('No font files');
      return (one[400] ?? one.values.first, null);
    }
    return (urls[400] ?? urls.values.first, urls[700]);
  }
}

/// weight → ttf url from a Google Fonts css2 response.
@visibleForTesting
Map<int, String> parseFontCss(String css) => {
  for (final m in RegExp(r'font-weight:\s*(\d+);\s*src:\s*url\((\S+?\.ttf)\)').allMatches(css))
    int.parse(m[1]!): m[2]!,
};
