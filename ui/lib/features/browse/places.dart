import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../src/rust/api/catalog.dart';
import '../../src/rust/api/library.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
import '../library/bookshelf.dart' show paintPlank;
import '../library/library_page.dart' show BookCover, libraryChanged;
import '../library/spines.dart';
import '../reader/pdf_import.dart';

/// Cloud & Catalogues: the servers and cloud drives a reader keeps their own books on, and getting books from them.

/// What a place can be.
class PlaceKind {
  const PlaceKind(
    this.id,
    this.label,
    this.icon, {
    this.sub,
    this.hint = '',
    this.steps = const [],
    this.cloud = false,
  });

  final String id, label, icon, hint;
  final String? sub;

  /// Where to find the address.
  final List<String> steps;
  final bool cloud;

  static const all = [
    PlaceKind(
      'calibre',
      'Calibre',
      'library',
      hint: '192.168.1.20:8080',
      steps: [
        'Open Calibre on your computer.',
        'Choose Connect/share, then Start Content server.',
        'The address appears beside Stop Content server.',
      ],
    ),
    PlaceKind(
      'kavita',
      'Kavita',
      'book-open',
      hint: 'OPDS link',
      steps: [
        'Open Kavita in a browser and sign in.',
        'Go to User Settings, then 3rd Party Clients.',
        'Copy the OPDS link and paste it here. It signs you in by itself.',
      ],
    ),
    PlaceKind(
      'komga',
      'Komga',
      'layers',
      hint: 'https://',
      steps: ['Open Komga in your browser.', 'Copy the address from the top of the page, and paste it here.'],
    ),
    PlaceKind(
      'bookorbit',
      'BookOrbit',
      'book',
      hint: '192.168.1.20:3000',
      steps: [
        'Open BookOrbit in a browser. Its address is at the top of the page.',
        'In its settings, choose OPDS and turn the server on.',
        'Add an OPDS account there. Sign in here with that one, not your BookOrbit login.',
      ],
    ),
    PlaceKind(
      'other',
      'Other Catalogue',
      'globe',
      sub: 'OPDS',
      hint: 'https://',
      steps: ['Look for “OPDS” in the service’s settings or help.', 'Copy that address and paste it here.'],
    ),
    PlaceKind('onedrive', 'OneDrive', 'cloud-download', cloud: true),
    PlaceKind('dropbox', 'Dropbox', 'folder', cloud: true),
  ];

  static PlaceKind of(String id) => all.firstWhere((k) => k.id == id, orElse: () => all.firstWhere((k) => k.id == 'other'));
}

/// A book shown on a place's card.
typedef PlaceArt = ({String title, String? cover});

class Place {
  Place({required this.id, required this.kind, required this.name});

  final String id;
  final PlaceKind kind;
  String name;

  // Kept sealed by the Android Keystore: an address or a cover's link can hold a key (Kavita).
  String address = '', user = '', pass = '';

  /// Cloud drives: the refresh token.
  String token = '';
  List<PlaceArt> art = [];
  String _sealed = '';

  /// The seal didn't open (another phone's, or the key was lost): it has to be connected again.
  var locked = false;
  int? count;

  /// When it stopped answering.
  DateTime? offline;

  /// Downloaded: the server's book id → ours.
  Map<String, int> got = {};

  /// "1,284 books", under its name.
  String get line => locked
      ? 'Sign in again'
      : offline != null
      ? 'Offline'
      : books ?? (kind.cloud ? 'Your files' : 'Catalogue');

  /// Something the reader has to know about; null when all is well.
  String? get trouble => locked || offline != null ? line : null;

  /// "192.168.1.20:8080". Never the whole address: Kavita's has a key in it.
  String? get host => switch (Uri.tryParse(address)) {
    final u? when u.host.isNotEmpty => u.hasPort ? '${u.host}:${u.port}' : u.host,
    _ => null,
  };

  /// "1,284 books", once known.
  String? get books => switch (count) {
    null => null,
    1 => '1 book',
    final n => '${grouped(n)} books',
  };
}

/// 1284 → "1,284".
String grouped(int n) => '$n'.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

abstract final class Places {
  static const _screen = MethodChannel('booktale/screen');
  static const _drive = MethodChannel('booktale/drive');
  static const _pref = 'places';

  static var list = <Place>[];

  /// Bumped when anything shown about places changes: the list, a download, what's in the library.
  static final changed = ValueNotifier(0);
  static void _tell() => changed.value++;

  static Future<void>? _loading;
  static Future<void> load() => _loading ??= _load();

  static Future<void> _load() async {
    libraryChanged.addListener(() => _readLibrary().ignore());
    final raw = appPref(key: _pref) ?? '';
    if (raw.isNotEmpty) {
      list = [
        for (final m in (jsonDecode(raw) as List).cast<Map<String, dynamic>>())
          Place(id: m['id'] as String, kind: PlaceKind.of(m['kind'] as String), name: m['name'] as String)
            .._sealed = m['sealed'] as String? ?? ''
            ..count = m['count'] as int?
            ..offline = m['offline'] == null ? null : DateTime.fromMillisecondsSinceEpoch(m['offline'] as int)
            ..got = (m['got'] as Map? ?? {}).cast<String, int>(),
      ];
      for (final p in list) {
        final open = await _screen.invokeMethod<String>('unseal', p._sealed).catchError((_) => null);
        if (open == null) {
          p.locked = true;
          continue;
        }
        final m = jsonDecode(open) as Map<String, dynamic>;
        p
          ..address = m['address'] as String
          ..user = m['user'] as String
          ..pass = m['pass'] as String
          ..token = m['token'] as String
          ..art = [for (final a in m['art'] as List) (title: a[0] as String, cover: a[1] as String?)];
        if (!p.kind.cloud) placeLogin(address: p.address, user: p.user, pass: p.pass);
      }
    }
    await _readLibrary();
    _tell();
  }

  static Future<void> _seal(Place p) async {
    final private = jsonEncode({
      'address': p.address,
      'user': p.user,
      'pass': p.pass,
      'token': p.token,
      'art': [
        for (final a in p.art) [a.title, a.cover],
      ],
    });
    p._sealed = await _screen.invokeMethod<String>('seal', private) ?? '';
  }

  static Future<void> _save() async {
    _tell();
    await setAppPref(
      key: _pref,
      value: jsonEncode([
        for (final p in list)
          {
            'id': p.id,
            'kind': p.kind.id,
            'name': p.name,
            'sealed': p._sealed,
            'count': p.count,
            'offline': p.offline?.millisecondsSinceEpoch,
            'got': p.got,
          },
      ]),
    );
  }

  /// Keep a new place, or an edited one.
  static Future<void> keep(Place p) async {
    await _seal(p);
    if (!list.contains(p)) list = [...list, p];
    p.locked = false;
    p.offline = null;
    homes.remove(p.id);
    await _save();
  }

  static Place make(PlaceKind kind) => Place(
    id: DateTime.now().microsecondsSinceEpoch.toRadixString(36),
    kind: kind,
    name: list.any((p) => p.name == kind.label)
        ? '${kind.label} ${list.where((p) => p.kind == kind).length + 1}'
        : kind.label,
  );

  static Future<void> remove(Place p) async {
    list = [...list.where((x) => x != p)];
    homes.remove(p.id);
    // Another place on the same server keeps its sign-in.
    if (!p.kind.cloud) {
      placeLogin(address: p.address, user: '', pass: '');
      for (final o in list) {
        if (!o.kind.cloud) placeLogin(address: o.address, user: o.user, pass: o.pass);
      }
    }
    await _save();
  }

  // ---- What's there

  /// Front pages read this run.
  static final homes = <String, PlaceHome>{};

  /// Read [p]'s front page again. Throws the [PlaceProblem].
  static Future<PlaceHome> refresh(Place p) async {
    try {
      final h = await placeHome(address: p.address);
      homes[p.id] = h;
      final show = [...h.fresh, ...h.all.entries].where((e) => e.cover != null).take(4);
      final art = <PlaceArt>[for (final e in show) (title: e.title, cover: e.cover)];
      p
        ..count = h.total
        ..offline = null;
      if (art.toString() != p.art.toString()) {
        p.art = art;
        await _seal(p);
      }
      await _save();
      return h;
    } on PlaceProblem catch (e) {
      if (e == PlaceProblem.noAnswer || e == PlaceProblem.server) {
        p.offline ??= DateTime.now();
        await _save();
      }
      rethrow;
    }
  }

  static var _looked = false;

  /// Once a run, quietly: new counts and covers on the cards, and which servers are off.
  static Future<void> look() async {
    await load();
    if (_looked) return;
    _looked = true;
    for (final p in [...list]) {
      if (!p.kind.cloud && !p.locked) refresh(p).then((_) {}, onError: (_) {});
    }
  }

  static Future<({String name, String address})?> findCalibre() async {
    final m = await _drive.invokeMapMethod<String, String>('findCalibre').catchError((_) => null);
    if (m == null) return null;
    final host = RegExp(r'\(on (\S+)').firstMatch(m['name']!)?.group(1);
    return (name: host == null ? 'Calibre' : 'Calibre on $host', address: m['address']!);
  }

  // ---- Cloud drives (docs/sync.md: keys)

  static Future<String> _key(PlaceKind k) async =>
      await _drive.invokeMethod<String>('trackerClient', {'service': 'books_${k.id}'}).catchError((_) => '') ?? '';

  /// The kinds this build can connect to: a cloud drive needs its app key.
  static Future<List<PlaceKind>> kinds() async => [
    for (final k in PlaceKind.all)
      if (!k.cloud || (await _key(k)).isNotEmpty) k,
  ];

  /// Sign in to a cloud drive in the browser. Null when the person came back without allowing it.
  static Future<String?> signIn(PlaceKind k) async {
    final r = await _drive.invokeMapMethod<String, Object?>('tracker', {
      'service': 'books_${k.id}',
      'authorize': k.id == 'dropbox'
          ? 'https://www.dropbox.com/oauth2/authorize?token_access_type=offline'
          : 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize',
      'pkce': 'S256',
      'scope': k.id == 'dropbox' ? 'files.metadata.read files.content.read' : 'Files.Read offline_access',
    });
    if (r == null) return null;
    return cloudConnect(
      service: k.id,
      key: await _key(k),
      code: r['code']! as String,
      verifier: r['verifier']! as String,
      redirect: r['redirect'] as String? ?? 'app.booktale://oauth/books_${k.id}',
    );
  }

  static final _access = <String, (String, DateTime)>{};

  static Future<String> access(Place p) async {
    final known = _access[p.id];
    if (known != null && DateTime.now().difference(known.$2).inMinutes < 40) return known.$1;
    final pass = await cloudAccess(service: p.kind.id, key: await _key(p.kind), refresh: p.token);
    if (pass.refresh != p.token) {
      p.token = pass.refresh;
      await _seal(p);
      await _save();
    }
    _access[p.id] = (pass.access, DateTime.now());
    return pass.access;
  }

  // ---- Downloads

  static var _library = <int>{};
  static Future<void> _readLibrary() async {
    final all = await Future.wait([libraryBooks(hidden: false), libraryBooks(hidden: true)]);
    _library = {
      for (final l in all)
        for (final b in l) b.id.toInt(),
    };
    _tell();
  }

  /// Our id of a downloaded book that is still in the library.
  static int? mine(Place p, String key) {
    final id = p.got[key];
    return id != null && _library.contains(id) ? id : null;
  }

  static final _percent = <String, int>{};

  /// Percent done; null when it isn't downloading.
  static int? percent(Place p, String key) => _percent['${p.id} $key'];

  static Future<void> _queue = Future.value();

  /// Fetch a book into the library, after any already on the way. Says how it went.
  static Future<void> get(
    BuildContext context,
    Place p, {
    required String key,
    required String title,
    required String format,
    PlaceFile? file,
    CloudEntry? cloud,
  }) {
    final k = '${p.id} $key';
    if (_percent.containsKey(k) || mine(p, key) != null) return Future.value();
    _percent[k] = 0;
    _tell();
    // The app's own context: the sheet or page this was tapped on may be gone by the end.
    final app = Navigator.of(context, rootNavigator: true).context;
    return _queue = _queue.then((_) => _get(app, context, p, k, key, title, format, file, cloud));
  }

  static Future<void> _get(
    BuildContext context,
    BuildContext from,
    Place p,
    String k,
    String key,
    String title,
    String format,
    PlaceFile? file,
    CloudEntry? cloud,
  ) async {
    final watch = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final now = placeProgress(id: file?.url ?? cloud!.id);
      if (now != null && now != _percent[k]) {
        _percent[k] = now;
        _tell();
      }
    });
    File? to;
    try {
      final safe = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').trim();
      final name = '${safe.isEmpty ? 'Book' : safe.substring(0, math.min(80, safe.length))}.${format.toLowerCase()}';
      to = File('${(await getTemporaryDirectory()).path}/place-${DateTime.now().microsecondsSinceEpoch}.part');
      if (file != null) {
        await placeDownload(url: file.url, size: file.size, to: to.path);
      } else {
        await cloudDownload(service: p.kind.id, access: await access(p), id: cloud!.id, size: cloud.size, to: to.path);
      }
      watch.cancel();
      _percent[k] = 100; // here, and going into the library
      _tell();
      final int id;
      if (format == 'PDF') {
        id = await addPdf(
          to.path,
          name,
          password: (wrong) async => context.mounted ? await askPdfPassword(context, name, wrong) : null,
        );
      } else {
        id = (await importBookFile(fileName: name, path: to.path)).toInt();
      }
      p.got[key] = id;
      _library.add(id);
      await _save();
      libraryChanged.value++;
      // Where it was tapped already shows it's there.
      if (context.mounted && !from.mounted) Toast.show(context, '$title is in your library', icon: 'tick', done: true);
    } catch (e) {
      if (e is PdfProblem && e.canceled || !context.mounted) return;
      final why = switch (e) {
        PlaceProblem.signIn => '${p.name} needs you to sign in again',
        PlaceProblem.noAnswer => 'The download stopped. Check the connection and try again',
        PdfProblem(:final message) => message,
        _ => 'Couldn’t add $title',
      };
      Toast.show(context, why, icon: 'alert');
    } finally {
      watch.cancel();
      _percent.remove(k);
      _tell();
      if (to != null && to.existsSync()) to.deleteSync();
    }
  }
}

// ---- Art: books on a board

/// The wall, board and folder colours of the current theme.
({Color well, Color top, Color front, Color edge, Color folder, Color folderBack, Color page, Color ink}) placeTones() {
  final t = Paper.t;
  final edge = t.dark ? const Color(0x29FFFFFF) : const Color(0x80FFFFFF);
  final page = t.dark ? const Color(0xFFE9E4DA) : const Color(0xFFFFFFFF);
  final ink = t.dark ? const Color(0xFFACA595) : const Color(0xFFCFC6B6);
  Color c(int v) => Color(0xFF000000 | v);
  final set = switch (t) {
    Tokens.paper => (0xEDE4D3, 0xE2D3B8, 0xC9B48F, 0xC98A5E, 0xA5683F),
    Tokens.sage => (0xE4E8DB, 0xD6DAC8, 0xB3BBA1, 0x87A58A, 0x5F7F64),
    Tokens.harbor => (0xE7E1D9, 0xD9D3CB, 0xAEB2B8, 0x7F9CB8, 0x587897),
    Tokens.midnight => (0x26252E, 0x4A4553, 0x332F3B, 0xC4903F, 0x8A632A),
    _ => null,
  };
  if (set != null) {
    return (
      well: c(set.$1),
      top: c(set.$2),
      front: c(set.$3),
      folder: c(set.$4),
      folderBack: c(set.$5),
      edge: edge,
      page: page,
      ink: ink,
    );
  }
  // Every other theme: the same steps from its own page and accent.
  final bg = HSLColor.fromColor(t.bg), accent = HSLColor.fromColor(t.accent);
  final s = (bg.saturation * (t.dark ? 0.5 : 0.8)).clamp(0.05, 0.5);
  Color wood(double l) => HSLColor.fromAHSL(1, bg.hue, s, l.clamp(0, 1)).toColor();
  Color fold(double l) => HSLColor.fromAHSL(1, accent.hue, (accent.saturation * 0.7).clamp(0, 0.55), l).toColor();
  return (
    well: wood(t.dark ? bg.lightness + 0.11 : 0.88),
    top: wood(t.dark ? bg.lightness + 0.24 : 0.8),
    front: wood(t.dark ? bg.lightness + 0.15 : 0.67),
    folder: fold(t.dark ? 0.51 : 0.6),
    folderBack: fold(t.dark ? 0.35 : 0.44),
    edge: edge,
    page: page,
    ink: ink,
  );
}

class _WallPainter extends CustomPainter {
  _WallPainter() : tones = placeTones();

  final ({Color well, Color top, Color front, Color edge, Color folder, Color folderBack, Color page, Color ink}) tones;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = tones.well);
    paintPlank(canvas, size.width, size.height - 14, 6, 8, top: tones.top, front: tones.front, edge: tones.edge);
  }

  @override
  bool shouldRepaint(_WallPainter old) => old.tones != tones;
}

/// A piece of wall with a shelf along its foot; [child] stands on the board.
class ShelfWall extends StatefulWidget {
  const ShelfWall({super.key, required this.height, this.child});

  final double height;
  final Widget? child;

  @override
  State<ShelfWall> createState() => _ShelfWallState();
}

class _ShelfWallState extends State<ShelfWall> {
  @override
  void initState() {
    super.initState();
    // The wood grain is a picture: draw again once it's read.
    if (Spines.grain == null) Spines.ready().then((_) => mounted ? setState(() {}) : null, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRect(
      child: CustomPaint(
        painter: _WallPainter(),
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Align(alignment: Alignment.bottomCenter, child: widget.child),
          ),
        ),
      ),
    ),
  );
}

const _standing = [BoxShadow(color: Color(0x571E1206), offset: Offset(2, 1), blurRadius: 4)];

/// A small book, spine out, drawn like the Bookshelf's.
class SpineArt extends StatefulWidget {
  const SpineArt(this.art, {super.key, required this.width, required this.height});

  final PlaceArt art;
  final double width, height;

  @override
  State<SpineArt> createState() => _SpineArtState();
}

class _SpineArtState extends State<SpineArt> {
  late var _book = _of(widget.art);

  static BookItem _of(PlaceArt a) => BookItem(
    id: 0,
    title: a.title,
    coverUrl: a.cover,
    totalChapters: 0,
    addedAt: 0,
    latestChapterAt: 0,
    unread: 0,
    downloaded: false,
    pdf: false,
    pdfAsText: false,
  );

  double get _px => MediaQuery.devicePixelRatioOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _draw();
  }

  @override
  void didUpdateWidget(SpineArt old) {
    super.didUpdateWidget(old);
    if (old.art == widget.art) return;
    _book = _of(widget.art);
    _draw();
  }

  void _draw() {
    if (Spines.spine(_book, ribbon: false, px: _px) != null) return;
    Spines.loadSpine(_book, ribbon: false, px: _px, onDrawn: () => mounted ? setState(() {}) : null).ignore();
  }

  @override
  Widget build(BuildContext context) {
    final image = Spines.spine(_book, ribbon: false, px: _px);
    return Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(color: Spines.toneOf(widget.art.title), boxShadow: _standing),
      child: image == null ? null : RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
    );
  }
}

/// Spines for the cards with no books of their own yet: titles anyone may use.
const classics = <PlaceArt>[
  (title: 'Emma', cover: null),
  (title: 'Dracula', cover: null),
  (title: 'The Time Machine', cover: null),
  (title: 'Jane Eyre', cover: null),
  (title: 'Moby-Dick', cover: null),
  (title: 'Little Women', cover: null),
  (title: 'Frankenstein', cover: null),
  (title: 'Middlemarch', cover: null),
  (title: 'Treasure Island', cover: null),
  (title: 'The Secret Garden', cover: null),
  (title: 'Persuasion', cover: null),
];

/// A row of [classics] with these heights; [lean] tips the last one over.
class SpineRow extends StatelessWidget {
  const SpineRow(this.heights, {super.key, this.lean = false});

  final List<double> heights;
  final bool lean;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      for (final (i, h) in heights.indexed) ...[
        if (i > 0) const SizedBox(width: 2),
        if (lean && i == heights.length - 1)
          Transform.translate(
            offset: const Offset(14, 0),
            child: Transform.rotate(
              angle: -9 * math.pi / 180,
              alignment: Alignment.bottomRight,
              child: SpineArt(classics[i], width: (h * 0.285).roundToDouble(), height: h),
            ),
          )
        else
          SpineArt(classics[i], width: (h * 0.285).roundToDouble(), height: h),
      ],
    ],
  );
}

/// What stands on a place's card: a cover among spines, or a folder.
class PlaceArtView extends StatelessWidget {
  const PlaceArtView(this.place, {super.key});

  final Place place;

  @override
  Widget build(BuildContext context) {
    if (place.kind.cloud) {
      return const Align(
        alignment: Alignment.bottomLeft,
        child: Padding(padding: EdgeInsets.only(left: 26), child: FolderArt(width: 108)),
      );
    }
    final own = place.art;
    PlaceArt at(int i) => i < own.length ? own[i] : classics[i];
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        SpineArt(at(1), width: 24, height: 86),
        const SizedBox(width: 2),
        Container(
          width: 63,
          height: 94,
          decoration: const BoxDecoration(boxShadow: _standing),
          child: ClipRRect(
            borderRadius: const BorderRadius.horizontal(left: Radius.circular(1), right: Radius.circular(3)),
            child: BookCover(title: at(0).title, url: at(0).cover, radius: 0),
          ),
        ),
        const SizedBox(width: 2),
        SpineArt(at(2), width: 25, height: 90),
        const SizedBox(width: 2),
        SpineArt(at(3), width: 22, height: 80),
      ],
    );
    if (place.offline == null && !place.locked) return row;
    return Opacity(
      opacity: 0.45,
      child: ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          0.2126, 0.7152, 0.0722, 0, 0, //
          0.2126, 0.7152, 0.0722, 0, 0, //
          0.2126, 0.7152, 0.0722, 0, 0, //
          0, 0, 0, 1, 0,
        ]),
        child: row,
      ),
    );
  }
}

/// An open folder with pages in it, for the cloud drives.
class FolderArt extends StatelessWidget {
  const FolderArt({super.key, required this.width});

  final double width;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(width, width * 92 / 108), painter: _FolderPainter(placeTones()));
}

class _FolderPainter extends CustomPainter {
  const _FolderPainter(this.t);

  final ({Color well, Color top, Color front, Color edge, Color folder, Color folderBack, Color page, Color ink}) t;

  @override
  void paint(Canvas canvas, Size size) {
    final back = Path()
      ..moveTo(34, 38)
      ..arcToPoint(const Offset(41, 31), radius: const Radius.circular(7))
      ..relativeLineTo(20, 0)
      ..relativeCubicTo(3, 0, 5, 1, 7, 3)
      ..relativeLineTo(5, 5)
      ..relativeLineTo(42, 0)
      ..relativeArcToPoint(const Offset(7, 7), radius: const Radius.circular(7))
      ..relativeLineTo(0, 62)
      ..lineTo(34, 108)
      ..close();
    final front = Path()
      ..moveTo(28, 65)
      ..relativeArcToPoint(const Offset(7, -8), radius: const Radius.circular(7))
      ..relativeLineTo(86, 0)
      ..relativeArcToPoint(const Offset(7, 8), radius: const Radius.circular(7))
      ..relativeLineTo(-5, 43)
      ..lineTo(33, 108)
      ..close();
    canvas
      ..scale(size.width / 108)
      ..translate(-24, -16)
      ..drawPath(
        Path.from(back)..addPath(front, Offset.zero),
        Paint()
          ..color = const Color(0x4D1E1206)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
      )
      ..drawPath(back, Paint()..color = t.folderBack);
    void turned(double degrees, Offset at, VoidCallback draw) {
      canvas
        ..save()
        ..translate(at.dx, at.dy)
        ..rotate(degrees * math.pi / 180)
        ..translate(-at.dx, -at.dy);
      draw();
      canvas.restore();
    }

    final page = Paint()..color = t.page;
    RRect sheet(double x, double y) => RRect.fromRectAndRadius(Rect.fromLTWH(x, y, 50, 70), const Radius.circular(3));
    turned(-5, const Offset(70, 60), () => canvas.drawRRect(sheet(45, 24), page));
    turned(5, const Offset(90, 60), () => canvas.drawRRect(sheet(64, 22), page));
    final ink = Paint()
      ..color = t.ink
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(const Offset(75, 38), const Offset(105, 40.6), ink)
      ..drawLine(const Offset(74.4, 45), const Offset(104.4, 47.6), ink)
      ..drawLine(const Offset(73.8, 52), const Offset(92.8, 53.7), ink)
      ..drawPath(front, Paint()..color = t.folder);
  }

  @override
  bool shouldRepaint(_FolderPainter old) => old.t != t;
}
