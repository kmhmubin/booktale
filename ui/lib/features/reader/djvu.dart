import 'dart:async';
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import '../../src/rust/api/djvu.dart';

/// A DjVu file as the page viewer wants it: Rust (crates/bt-ffi/src/api/djvu.rs) draws the pages and reads the words,
/// and everything made for PDFs works on it as it is.
class DjvuDocument extends PdfDocument {
  DjvuDocument._(this._file, String path) : super(sourceName: path) {
    pages = [
      for (var i = 0; i < _file.sizes.length ~/ 2; i++) _Page(this, i + 1, _file.sizes[i * 2], _file.sizes[i * 2 + 1]),
    ];
  }

  static Future<DjvuDocument> open(String path) async => DjvuDocument._(await djvuOpen(path: path), path);

  final DjvuFile _file;
  final _events = StreamController<PdfDocumentEvent>.broadcast();
  Future<void> _drawing = Future.value();
  bool _closed = false;

  @override
  late List<PdfPage> pages;

  @override
  PdfPermissions? get permissions => null;
  @override
  bool get isEncrypted => false;
  @override
  Stream<PdfDocumentEvent> get events => _events.stream;

  /// One page at a time: drawing takes memory, and one no longer wanted is dropped before its turn.
  Future<T> _inTurn<T>(Future<T> Function() draw) {
    final mine = _drawing.then((_) => draw());
    _drawing = mine.then((_) {}, onError: (_) {});
    return mine;
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    djvuClose(id: _file.id);
    await _events.close();
  }

  /// Every page is known from the start.
  @override
  Future<void> loadPagesProgressively<T>({
    PdfPageLoadingCallback<T>? onPageLoadProgress,
    T? data,
    Duration loadUnitDuration = const Duration(milliseconds: 250),
    int? startPageNumber,
  }) async {
    if (!_closed) _events.add(PdfDocumentLoadCompleteEvent(this));
  }

  @override
  Future<List<PdfOutlineNode>> loadOutline() async {
    var i = 0;
    List<PdfOutlineNode> level(int depth) {
      final nodes = <PdfOutlineNode>[];
      while (i < _file.entries.length && _file.entries[i].depth >= depth) {
        final e = _file.entries[i++];
        final dest = PdfDest(e.page + 1, PdfDestCommand.fit, null);
        nodes.add(PdfOutlineNode(title: e.title, dest: dest, children: level(depth + 1)));
      }
      return nodes;
    }

    return level(0);
  }

  @override
  bool isIdenticalDocumentHandle(Object? other) => other is DjvuDocument && other._file.id == _file.id;
  @override
  Future<bool> assemble() async => false;
  @override
  Future<void> reloadPages({List<int>? pageNumbersToReload}) async {}
  @override
  Future<Uint8List> encodePdf({bool incremental = false, bool removeSecurity = false}) =>
      throw UnsupportedError('A DjVu file is not a PDF');
  @override
  Future<T> useNativeDocumentHandle<T>(FutureOr<T> Function(int nativeDocumentHandle) task) =>
      throw UnsupportedError('A DjVu file is not a PDF');
}

class _Page extends PdfPage {
  _Page(this.document, this.pageNumber, this.width, this.height);

  @override
  final DjvuDocument document;
  @override
  final int pageNumber;
  @override
  final double width;
  @override
  final double height;

  int get _id => document._file.id;

  @override
  PdfPageRotation get rotation => PdfPageRotation.none;
  @override
  bool get isLoaded => true;

  @override
  Future<PdfImage?> render({
    int x = 0,
    int y = 0,
    int? width,
    int? height,
    double? fullWidth,
    double? fullHeight,
    int? backgroundColor,
    PdfPageRotation? rotationOverride,
    PdfAnnotationRenderingMode annotationRenderingMode = PdfAnnotationRenderingMode.annotationAndForms,
    int flags = PdfPageRenderFlags.none,
    PdfPageRenderCancellationToken? cancellationToken,
    PdfPageRenderPriority? priority,
  }) => document._inTurn(() async {
    if (document._closed || (cancellationToken?.isCanceled ?? false)) return null;
    final fw = (fullWidth ?? this.width).round(), fh = (fullHeight ?? this.height).round();
    final w = width ?? fw, h = height ?? fh;
    if (w <= 0 || h <= 0) return null;
    final pixels = await djvuRender(
      id: _id,
      page: pageNumber - 1,
      fullWidth: fw,
      fullHeight: fh,
      x: x,
      y: y,
      width: w,
      height: h,
      dark: flags & (PdfPageRenderFlags.darkMode | PdfPageRenderFlags.invertColors) != 0,
    );
    return PdfImage.createFromBgraData(pixels, width: w, height: h);
  });

  @override
  PdfPageRenderCancellationToken createCancellationToken() => _Token();

  @override
  Future<PdfPageRawText?> loadText() async {
    final t = await djvuText(id: _id, page: pageNumber - 1);
    final b = t.boxes;
    return PdfPageRawText(t.text, [
      for (var i = 0; i + 3 < b.length; i += 4) PdfRect(b[i], b[i + 1], b[i + 2], b[i + 3]),
    ]);
  }

  @override
  Future<List<PdfLink>> loadLinks({bool compact = false, bool enableAutoLinkDetection = true}) async => [
    for (final l in await djvuLinks(id: _id, page: pageNumber - 1))
      PdfLink(
        [PdfRect(l.area[0], l.area[1], l.area[2], l.area[3])],
        dest: l.page == null ? null : PdfDest(l.page! + 1, PdfDestCommand.fit, null),
        url: l.page == null ? Uri.tryParse(l.url) : null,
      ),
  ];

  @override
  Future<List<PdfPageImageObject>> loadImages() async => const [];
}

class _Token extends PdfPageRenderCancellationToken {
  bool _canceled = false;

  @override
  void cancel() => _canceled = true;
  @override
  bool get isCanceled => _canceled;
}
