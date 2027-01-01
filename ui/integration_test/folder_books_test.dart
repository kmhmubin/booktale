import 'dart:io';

import 'package:booktale/features/library/folder_books.dart';
import 'package:booktale/src/rust/api/backup.dart';
import 'package:booktale/src/rust/api/found.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Books from the folder the person chose come into the library: once, in the background, whatever happens meanwhile.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp, books;
  setUpAll(RustLib.init);

  String fb2(String title) =>
      '<?xml version="1.0" encoding="utf-8"?><FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0"><description>'
      '<title-info><book-title>$title</book-title></title-info></description><body><section><title><p>One</p></title>'
      '<p>Some words of $title.</p></section></body></FictionBook>';
  Future<void> put(String rel, [String? text]) async {
    final f = File('${books.path}/$rel');
    await f.create(recursive: true);
    await f.writeAsString(text ?? fb2(rel.split('/').last.split('.').first));
  }

  Future<List<String>> titles() async => [for (final b in await libraryBooks(hidden: false)) b.title]..sort();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('bt-folder');
    books = await Directory('${tmp.path}/Books').create();
    await Directory('${books.path}/Booktale').create();
    await libraryOpen(dataDir: '${tmp.path}/data');
    await foundDir(path: books.path);
    FolderBooks.result.value = null;
    FolderBooks.lookAgain();
  });
  tearDown(() => tmp.delete(recursive: true));

  testWidgets('adds what was ticked and nothing else', (t) async {
    await t.runAsync(() async {
      for (final n in ['Ash.fb2', 'in/Birch.fb2', 'Cedar.fb2']) {
        await put(n);
      }
      await put('Broken.epub', 'junk');
      expect((await foundScan()).map((f) => f.rel), ['Ash.fb2', 'in/Birch.fb2', 'Broken.epub', 'Cedar.fb2']);
      await FolderBooks.confirm(['Ash.fb2', 'in/Birch.fb2', 'Broken.epub'], ['Cedar.fb2']);
      expect(await titles(), ['Ash', 'Birch']);
      expect(FolderBooks.result.value, (added: 2, failed: 1, back: false, missing: 0, cut: null));
      expect(await foundWaiting(), isEmpty);
      // Neither the one left out nor the broken one is tried again.
      await FolderBooks.resume();
      expect(await titles(), ['Ash', 'Birch']);
    });
  });

  testWidgets('a book already in the library is not added twice or counted', (t) async {
    await t.runAsync(() async {
      await put('Ash.fb2');
      await put('copy/Ash again.fb2', fb2('Ash'));
      await FolderBooks.confirm(['Ash.fb2', 'copy/Ash again.fb2'], []);
      expect(await titles(), ['Ash']);
      expect(FolderBooks.result.value, (added: 1, failed: 0, back: false, missing: 0, cut: null));
    });
  });

  testWidgets('a book added before by hand is not counted', (t) async {
    await t.runAsync(() async {
      await put('Ash.fb2');
      await put('Birch.fb2');
      final copy = await File('${books.path}/Ash.fb2').copy('${tmp.path}/Ash.fb2');
      await importBookFile(fileName: 'Ash.fb2', path: copy.path);
      await FolderBooks.confirm(['Ash.fb2', 'Birch.fb2'], []);
      expect(await titles(), ['Ash', 'Birch']);
      expect(FolderBooks.result.value!.added, 1);
    });
  });

  testWidgets('another folder, or erasing everything, while books are being added', (t) async {
    await t.runAsync(() async {
      final names = [for (var i = 10; i < 40; i++) 'Book $i.fb2'];
      for (final n in names) {
        await put(n);
      }
      // The same names in the next folder: nobody ticked those.
      final other = await Directory('${tmp.path}/Other/Booktale').create(recursive: true).then((d) => d.parent);
      for (final n in names) {
        await File('${other.path}/$n').writeAsString(fb2('Other $n'));
      }
      var adding = FolderBooks.confirm(names, []);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final left = await FolderBooks.paused(() async {
        final left = (await foundWaiting()).length;
        await foundDir(path: other.path);
        await foundMoved();
        return left;
      });
      await adding;
      await FolderBooks.resume();
      expect(left, greaterThan(0), reason: 'it was stopped part way');
      expect((await titles()).where((x) => x.startsWith('Other')), isEmpty);
      expect((await foundScan()).length, 30, reason: 'the old folder’s names mean nothing here');

      adding = FolderBooks.confirm(names, []);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await FolderBooks.paused(eraseAllData);
      await adding;
      await FolderBooks.resume();
      expect(await titles(), isEmpty);
      expect(foundOn(), isFalse);
    });
  });

  testWidgets('two runs nobody heard of yet are told as one', (t) async {
    await t.runAsync(() async {
      await put('Ash.fb2');
      await put('Birch.fb2');
      await put('Broken.epub', 'junk');
      await FolderBooks.confirm(['Ash.fb2', 'Birch.fb2', 'Broken.epub'], []);
      await FolderBooks.confirm(['Ash.fb2', 'Birch.fb2', 'Broken.epub'], []); // back, and again
      expect(FolderBooks.words(FolderBooks.result.value!), 'Added 2 books. 1 couldn’t be added.');
    });
  });

  testWidgets('a folder out of reach keeps its books waiting', (t) async {
    await t.runAsync(() async {
      await put('Ash.fb2');
      await put('Birch.fb2');
      final away = await books.rename('${tmp.path}/Away');
      await FolderBooks.confirm(['Ash.fb2', 'Birch.fb2'], []);
      expect(await titles(), isEmpty);
      expect([for (final w in await foundWaiting()) w.rel], ['Ash.fb2', 'Birch.fb2']);
      expect(FolderBooks.result.value, isNull, reason: 'nothing went wrong with the books');
      await away.rename(books.path);
      await FolderBooks.resume();
      expect(await titles(), ['Ash', 'Birch']);
    });
  });

  testWidgets('coming back while books are added makes one run', (t) async {
    await t.runAsync(() async {
      final names = [for (var i = 10; i < 30; i++) 'Book $i.fb2'];
      for (final n in names) {
        await put(n);
      }
      final first = FolderBooks.confirm(names, []);
      await put('Late.fb2');
      await Future.wait([first, FolderBooks.resume(), FolderBooks.resume()]);
      expect((await titles()).length, 21);
      expect(FolderBooks.result.value!.added, 21, reason: 'told once, at the end');
    });
  });

  testWidgets('new books come in by themselves; text files and removed books do not', (t) async {
    await t.runAsync(() async {
      await put('Ash.fb2');
      await FolderBooks.resume();
      expect(await titles(), isEmpty, reason: 'not before the person has looked');
      await FolderBooks.confirm(['Ash.fb2'], []);
      await put('Birch.fb2');
      await put('readme.txt', 'Chapter 1\n\nWords.');
      FolderBooks.lookAgain();
      await FolderBooks.resume();
      expect(await titles(), ['Ash', 'Birch']);

      final ash = (await libraryBooks(hidden: false)).firstWhere((b) => b.title == 'Ash');
      await removeBooks(bookIds: Int64List.fromList([ash.id]));
      await File('${books.path}/Ash.fb2').rename('${books.path}/Moved.fb2');
      FolderBooks.lookAgain();
      FolderBooks.result.value = null;
      await FolderBooks.resume();
      expect(await titles(), ['Birch']);
      expect(FolderBooks.result.value, isNull);
    });
  });

  testWidgets('restored books take their files back', (t) async {
    await t.runAsync(() async {
      await put('Ash.fb2');
      await put('Birch.fb2');
      await FolderBooks.confirm(['Ash.fb2', 'Birch.fb2'], []);
      await backupNow();
      final saved = '${tmp.path}/copy.booktale';
      await File((await backupList()).first.path).copy(saved);
      await libraryOpen(dataDir: '${tmp.path}/new phone');
      await restoreBackup(path: saved);
      expect(await missingCount(), 2);
      await File('${books.path}/Birch.fb2').delete();
      await put('Other.fb2');
      await FolderBooks.bringBack();
      expect(await missingCount(), 1);
      expect(FolderBooks.result.value, (added: 1, failed: 0, back: true, missing: 2, cut: null));
      expect(await titles(), ['Ash', 'Birch'], reason: 'other books in the folder are left alone');
      expect(foundOn(), isFalse);
    });
  });

  test('says how it went', () {
    String? w(int added, int failed, {bool back = false, int missing = 0, String? cut}) =>
        FolderBooks.words((added: added, failed: failed, back: back, missing: missing, cut: cut));
    expect(
      w(30, 0, back: true, missing: 32, cut: 'Emma'),
      'Brought back 30 of 32 books. Remove “Emma” and add it again: its chapters were split by hand.',
    );
    expect(w(31, 0), 'Added 31 books');
    expect(w(1, 0), 'Added 1 book');
    expect(w(31, 1), 'Added 31 books. 1 couldn’t be added.');
    expect(w(0, 2), '2 books couldn’t be added');
    expect(w(0, 0), isNull);
    expect(w(30, 0, back: true, missing: 32), 'Brought back 30 of 32 books');
    expect(w(1, 0, back: true, missing: 1), 'Brought back 1 book');
    expect(w(0, 0, back: true, missing: 3), 'None of your 3 books are in that folder');
    expect(w(0, 0, back: true, missing: 1), 'Your book isn’t in that folder');
  });
}
