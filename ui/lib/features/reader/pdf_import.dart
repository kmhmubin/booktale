import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../src/rust/api/library.dart' show importBookFile;
import '../../src/rust/api/pdf.dart';
import '../../theme/components.dart';
import '../library/library_page.dart' show libraryChanged;
import '../more/booktale_folder.dart' show logLine;
import 'djvu.dart';

/// Getting book files into the library; most of this is about PDF and DjVu, the formats made of printed pages.
/// PDFium runs here (on its own isolate); files, chapters and text are kept by Rust
/// (crates/bt-core/src/pdf.rs). Adding a PDF only reads its contents list and draws its cover, whatever its size;
/// [PdfText] reads the words afterwards, in the background.

/// Why a PDF couldn't be added, in words for the person.
class PdfProblem implements Exception {
  const PdfProblem(this.message, {this.canceled = false});

  final String message;

  /// They closed the password question.
  final bool canceled;

  @override
  String toString() => message;
}

/// Every kind of book file Booktale opens, for messages.
const bookKinds = 'EPUB, PDF, MOBI, AZW3, FB2, DjVu or TXT';

final _bookFile = RegExp(r'\.(epub|pdf|mobi|azw3?|prc|fb2(\.zip)?|djvu?|txt)$', caseSensitive: false);

/// Add the book file at [path], whatever its kind; it must be our own copy, for it is moved into the library.
/// [password] as in [addPdf]. Returns the book id.
Future<int> addBookFile(String path, String name, {Future<String?> Function(bool wrong)? password}) async {
  if (!_bookFile.hasMatch(name)) {
    await _drop(path);
    throw const PdfProblem('Booktale opens $bookKinds files.');
  }
  final kind = await _kind(File(path));
  if (kind != _Kind.other) return addPdf(path, name, password: password);
  try {
    return await importBookFile(fileName: name, path: path);
  } finally {
    await _drop(path);
  }
}

/// Our copy, unless the library took it.
Future<void> _drop(String path) => File(path).delete().then((_) {}, onError: (_) {});

enum _Kind { pdf, djvu, other }

/// Told by the bytes: names lie. PDFs may start with a little junk before their header; the format allows 1,024 bytes.
Future<_Kind> _kind(File f) async {
  final r = await f.open();
  try {
    final head = String.fromCharCodes(await r.read(1100));
    if (head.startsWith('AT&TFORM')) return _Kind.djvu;
    return head.contains('%PDF-') && !head.startsWith('PK') ? _Kind.pdf : _Kind.other;
  } finally {
    await r.close();
  }
}

/// Open the printed pages at [path], PDF or DjVu.
Future<PdfDocument> openPages(String path, {PdfPasswordProvider? password}) async =>
    await _kind(File(path)) == _Kind.djvu
    ? DjvuDocument.open(path)
    : PdfDocument.openFile(path, useProgressiveLoading: true, passwordProvider: password);

/// [openPages] for the viewer. [opening] sets one opening apart from the next.
class PagesRef extends PdfDocumentRef {
  PagesRef(this.path, int opening) : super(key: PdfDocumentRefKey(path, [opening]));

  final String path;

  @override
  Future<PdfDocument> loadDocument(PdfDocumentLoaderProgressCallback progressCallback) async {
    pdfrxFlutterInitialize();
    return openPages(path);
  }

  @override
  PdfPasswordProvider? get passwordProvider => null;
  @override
  bool get firstAttemptByEmptyPassword => true;
}

/// Add the PDF or DjVu at [path], which must be our own copy: it is moved into the library. [password] is asked for a locked
/// one ([wrong] after a miss); null gives up. Returns the book id.
Future<int> addPdf(String path, String name, {Future<String?> Function(bool wrong)? password}) async {
  final file = File(path);
  if (await file.length() == 0) throw const PdfProblem('The file is empty.');
  final kind = await _kind(file);
  if (kind == _Kind.other) throw const PdfProblem('This isn’t a PDF.');
  pdfrxFlutterInitialize();
  // Hashing a big file takes as long as opening it: do both at once.
  final checking = pdfCheck(path: path);
  checking.ignore();
  PdfDocument? doc;
  File? unlocked;
  try {
    var asked = false, gaveUp = false;
    try {
      doc = await openPages(
        path,
        password: password == null
            ? null
            : () async {
                final known = (await checking).bookId;
                if (known != null) return null; // already in the library, unlocked
                final p = await password(asked);
                asked = true;
                gaveUp = p == null;
                return p;
              },
      );
    } on PdfPasswordException {
      final known = (await checking).bookId;
      if (known != null) return known;
      throw PdfProblem('This PDF is locked with a password.', canceled: gaveUp);
    } on PdfException {
      throw const PdfProblem('This PDF is damaged and can’t be opened.');
    } on String {
      // Rust's words, for a DjVu.
      throw const PdfProblem('This DjVu is damaged, or keeps its pages in separate files, and can’t be opened.');
    }
    final check = await checking;
    if (check.bookId case final known?) return known;
    if (doc.pages.isEmpty) throw const PdfProblem('This file has no pages.');
    final entries = <PdfEntry>[];
    void walk(List<PdfOutlineNode> nodes, int depth) {
      for (final n in nodes) {
        final d = n.dest;
        if (d != null && d.pageNumber > 0) {
          final top = switch (d.command) {
            PdfDestCommand.xyz => d.params?.elementAtOrNull(1),
            PdfDestCommand.fitH || PdfDestCommand.fitBH => d.params?.elementAtOrNull(0),
            _ => null,
          };
          entries.add(PdfEntry(title: n.title, page: d.pageNumber - 1, top: top, depth: depth));
        }
        // ponytail: 4 levels; nothing deeper is ever a chapter.
        if (depth < 3) walk(n.children, depth + 1);
      }
    }

    // Broken contents or a page that won't draw don't stop a PDF from being read.
    walk(await doc.loadOutline().catchError((_) => const <PdfOutlineNode>[]), 0);
    final cover = await _cover(doc.pages.first).catchError((_) => null);
    var from = path;
    if (asked) {
      unlocked = File('${(await getTemporaryDirectory()).path}/unlocked-${DateTime.now().microsecondsSinceEpoch}.pdf');
      await _saveUnlocked(doc, unlocked);
      from = unlocked.path;
    }
    final pages = doc.pages.length;
    await doc.dispose();
    doc = null;
    final id = await pdfImport(
      path: from,
      sha: check.sha,
      fileName: name,
      pages: pages,
      entries: entries,
      cover: cover,
    );
    PdfText.start();
    return id;
  } finally {
    await doc?.dispose();
    for (final f in [file, ?unlocked]) {
      f.delete().ignore(); // moved already, unless something went wrong or it was a duplicate
    }
  }
}

Future<Uint8List?> _cover(PdfPage page) async {
  const width = 480.0;
  final height = (width * page.height / page.width).clamp(100.0, 1200.0);
  final image = await page.render(fullWidth: width, fullHeight: height, backgroundColor: 0xFFFFFFFF);
  if (image == null) return null;
  final drawn = await image.createImage();
  image.dispose();
  final png = await drawn.toByteData(format: ImageByteFormat.png);
  drawn.dispose();
  return png?.buffer.asUint8List();
}

/// Written piece by piece: a locked PDF can be larger than memory.
Future<void> _saveUnlocked(PdfDocument doc, File to) async {
  final out = await to.open(mode: FileMode.write);
  try {
    await doc.saveTo((bytes, _) async {
      await out.writeFrom(bytes);
      return bytes.length;
    }, removeSecurity: true);
  } finally {
    await out.close();
  }
}

/// The password of a locked PDF.
Future<String?> askPdfPassword(BuildContext context, String name, bool wrong) {
  final field = TextEditingController();
  return showBtDialog<String>(
    context: context,
    barrierColor: Colors.black54,
    builder: (context) => BtAlert(
      title: 'Locked PDF',
      message: '“$name” needs a password. Booktale keeps an unlocked copy in the app, so you’re asked only once.',
      field: AlertField(
        fieldKey: const Key('pdf-password'),
        controller: field,
        hint: 'Password',
        obscure: true,
        error: wrong ? 'That password didn’t work.' : null,
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      action: 'Unlock',
      actionKey: const Key('pdf-unlock'),
      onAction: () => Navigator.of(context).pop(field.text),
    ),
  );
}

/// Book files dropped in Booktale/Local. Returns how many came in.
Future<int> bringLocalFiles() async {
  // Asked at start and each time the app comes back: a big file may still be on its way in.
  if (_bringing) return 0;
  _bringing = true;
  try {
    return await _bringLocalFiles();
  } finally {
    _bringing = false;
  }
}

bool _bringing = false;

Future<int> _bringLocalFiles() async {
  var added = 0;
  for (final f in await localBooks()) {
    try {
      await addBookFile(await localBookCopy(name: f.name), f.name);
      added++;
    } on PdfProblem catch (e) {
      logLine('Local: ${f.name}: $e');
    } on String catch (e) {
      logLine('Local: ${f.name}: $e'); // Rust's words
    }
    // Only now: a copy cut short (the app was closed, no space left) is tried again next time.
    await localBookSeen(name: f.name, size: f.size);
  }
  return added;
}

/// Reads the words of added PDFs in the background, one book at a time, so Read as Text, Listen and search inside the
/// text work. Page drawing always goes first ([Pdfrx.runAsBackgroundWork]). Starts over if the app closes half way.
abstract final class PdfText {
  /// The book being read and how far (0–1); null when idle.
  static final progress = ValueNotifier<(int, double)?>(null);

  /// The book finished last; listeners look up what came of it.
  static final finished = ValueNotifier<int?>(null);

  static bool _running = false, _again = false;
  static int? _first;

  /// Read whatever is waiting; [first] before the others.
  static Future<void> start({int? first}) async {
    if (first != null) _first = first;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    final failed = <int>{};
    try {
      do {
        _again = false;
        while (true) {
          final jobs = [
            for (final j in await pdfWaiting())
              if (!failed.contains(j.bookId)) j,
          ];
          if (jobs.isEmpty) break;
          final job = jobs.where((j) => j.bookId == _first).firstOrNull ?? jobs.first;
          final done = await Pdfrx.runAsBackgroundWork(() => _read(job)).catchError((Object e) {
            logLine('PDF text: $e');
            return pdfTextFailed(bookId: job.bookId).then((_) => true, onError: (_) => true);
          });
          if (done) {
            failed.add(job.bookId); // never twice in one run, even if saving failed
            finished.value = null;
            finished.value = job.bookId;
            libraryChanged.value++;
          }
        }
      } while (_again);
    } catch (e) {
      logLine('PDF text: $e');
    } finally {
      _running = false;
      progress.value = null;
    }
  }

  static Future<(PdfPage, PdfPageRawText?)> _words(PdfDocument doc, int i) async {
    try {
      await doc.loadPageMetadata(pageNumbers: [i + 1]); // only this page, never the whole file
      final page = doc.pages[i];
      return (page, await page.loadText());
    } catch (_) {
      return (doc.pages[i], null); // a damaged page: the others still have text
    }
  }

  /// False when another book was asked for first.
  static Future<bool> _read(PdfJob job) async {
    pdfrxFlutterInitialize();
    progress.value = (job.bookId, 0);
    var doc = await openPages(job.path);
    try {
      final n = doc.pages.length;
      // An open document keeps the pictures of every page it has been through: a big scan would fill the memory.
      final perPage = await File(job.path).length() / n;
      final reopenEvery = max(8, (64 << 20) ~/ max(1, perPage));
      if (n > 24) {
        // A scan has no words anywhere: a few pages tell, without going through hundreds of MB.
        var words = false;
        for (var k = 0; k < 24 && !words; k++) {
          words = ((await _words(doc, k * n ~/ 24)).$2?.fullText.trim().length ?? 0) > 4;
        }
        if (!words) {
          await pdfTextFailed(bookId: job.bookId);
          return true;
        }
      }
      for (var i = 0; i < n; i++) {
        if (i > 0 && i % reopenEvery == 0) {
          await doc.dispose();
          doc = await openPages(job.path);
        }
        if (_first != null && _first != job.bookId) {
          if ((await pdfWaiting()).any((j) => j.bookId == _first)) return false;
          _first = null;
        }
        final (page, raw) = await _words(doc, i);
        final boxes = Float32List((raw?.charRects.length ?? 0) * 4);
        if (raw != null) {
          var k = 0;
          for (final r in raw.charRects) {
            boxes[k++] = r.left;
            boxes[k++] = r.top;
            boxes[k++] = r.right;
            boxes[k++] = r.bottom;
          }
        }
        await pdfTextAdd(
          bookId: job.bookId,
          page: i,
          width: page.width,
          height: page.height,
          text: raw?.fullText ?? '',
          boxes: boxes,
        );
        if (i % 8 == 0) progress.value = (job.bookId, i / n);
      }
      progress.value = (job.bookId, 1);
      await pdfTextDone(bookId: job.bookId);
      return true;
    } finally {
      await doc.dispose();
    }
  }
}
