// Cloud & Catalogues: adding a server that asks for a password, looking through it, downloading, offline, removing.
import 'dart:convert';
import 'dart:io';

import 'package:booktale/features/browse/browse.dart';
import 'package:booktale/features/browse/setup_parts.dart';
import 'package:booktale/features/browse/extensions.dart';
import 'package:booktale/features/browse/place_pages.dart' show shortTitle;
import 'package:booktale/features/browse/places.dart';
import 'package:booktale/src/rust/api/catalog.dart';
import 'package:booktale/src/rust/api/extensions.dart';
import 'package:booktale/src/rust/api/library.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _titles = ['Moonwell', 'Salt Road Heir', 'Paper Dragons', 'Star-Eater'];

class _Rust implements RustLibApi {
  final prefs = <String, String>{'browse.tab': 'sources'};
  final library = <int>[];
  final asked = <String>[];
  var up = true;

  @override
  String? crateApiLibraryAppPref({required String key}) => prefs[key];
  @override
  Future<void> crateApiLibrarySetAppPref({required String key, required String value}) async => prefs[key] = value;
  @override
  Future<List<BookItem>> crateApiLibraryLibraryBooks({required bool hidden, int? shelfId}) async => [
    if (!hidden)
      for (final id in library)
        BookItem(
          id: id,
          title: 'Moonwell',
          totalChapters: 1,
          addedAt: 0,
          latestChapterAt: 0,
          unread: 1,
          downloaded: true,
          pdf: false,
          pdfAsText: false,
        ),
  ];
  @override
  Future<int> crateApiLibraryImportBookFile({required String fileName, required String path}) async {
    asked.add('import $fileName ${File(path).readAsStringSync()}');
    library.add(7);
    return 7;
  }

  @override
  Future<PlaceFound> crateApiCatalogPlaceConnect({
    required String kind,
    required String address,
    required String user,
    required String pass,
  }) async {
    asked.add('$kind $address $user:$pass');
    if (address == 'nowhere' || address.contains('127.0.0.1')) throw PlaceProblem.noAnswer;
    if (pass != 'secret') throw PlaceProblem.signIn;
    return PlaceFound(address: 'http://$address/opds', title: 'Library');
  }

  @override
  void crateApiCatalogPlaceLogin({required String address, required String user, required String pass}) {}
  @override
  Future<bool> crateApiSourcesBrowseListView() async => false;
  @override
  Future<void> crateApiSourcesSetBrowseListView({required bool on_}) async => asked.add('list $on_');
  @override
  int? crateApiCatalogPlaceProgress({required String id}) => 40;

  static PlaceEntry _book(int i) => PlaceEntry(
    id: 'b$i',
    title: _titles[i],
    author: 'Ines Varga',
    about: 'A village draws its water from the sky.',
    tags: const ['Fantasy', 'Rain'],
    series: i < 3 ? 'The Well Cycle' : null,
    number: i < 3 ? '${3 - i}' : null,
    files: [
      PlaceFile(format: 'EPUB', url: 'http://pc/$i.epub', size: BigInt.from(2400000)),
      PlaceFile(format: 'PDF', url: 'http://pc/$i.pdf', size: BigInt.from(11000000)),
    ],
  );

  @override
  Future<PlaceHome> crateApiCatalogPlaceHome({required String address}) async {
    if (!up) throw PlaceProblem.noAnswer;
    return PlaceHome(
      title: 'Library',
      total: 1284,
      facets: const [PlaceFacet(label: 'Authors', href: 'http://pc/authors', count: 412)],
      fresh: PlacePage(title: '', entries: [_book(1)], next: 'http://pc/new/2'),
      all: PlacePage(title: '', entries: [for (var i = 0; i < 4; i++) _book(i)]),
      rows: const [],
      search: 'http://pc/{searchTerms}',
    );
  }

  @override
  Future<PlacePage> crateApiCatalogPlaceSearch({required String search, required String words}) async => PlacePage(
    title: '',
    entries: switch (words) {
      'moon' => [_book(0)],
      'series:"=The Well Cycle"' => [for (var i = 0; i < 4; i++) _book(i)],
      _ => [],
    },
  );
  @override
  Future<BookItem?> crateApiLibraryBookItem({required int bookId}) async => null;
  @override
  Future<PlacePage> crateApiCatalogPlacePage({required String url}) async =>
      PlacePage(title: '', entries: [_book(2), _book(3)]);
  @override
  Future<List<PlaceEntry>> crateApiCatalogPlaceGroups({required String href}) async => const [
    PlaceEntry(id: '1', title: 'Ines Varga', about: '', href: 'http://pc/a/1', count: 2, files: [], tags: []),
    PlaceEntry(id: '2', title: 'Chen Yao', about: '', href: 'http://pc/a/2', count: 1, files: [], tags: []),
  ];
  @override
  Future<void> crateApiCatalogPlaceDownload({required String url, BigInt? size, required String to}) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    File(to).writeAsStringSync('book');
  }

  @override
  Future<ExtensionsView> crateApiExtensionsExtensionsView() async => ExtensionsView(
    updates: [if (stale) for (final n in ['Alder', 'Bramble']) _site(n, news: 'Faster search')],
    installed: [if (!stale) for (final n in had) _site(n, library: n == 'Zinnia' ? 12 : 0)],
    available: [_site('Sorrel'), _site('Nightshade', nsfw: true)],
  );
  var stale = false;
  var had = const <String>[];
  static ExtensionRow _site(String n, {String? news, int library = 0, bool nsfw = false}) => ExtensionRow(
    id: n.toLowerCase(),
    name: n,
    lang: 'en',
    version: '1',
    updateTo: news == null ? null : '2',
    changes: news,
    needsReview: false,
    nsfw: nsfw,
    repo: 'r',
    inLibrary: library,
  );
  @override
  Future<UpdateResult> crateApiExtensionsExtensionsUpdateAll({String? only, required bool unasked}) async {
    asked.add('update ${only ?? 'all'}${unasked ? ' unasked' : ''}');
    if (gone) return const UpdateResult(updated: 0, failed: 2, unreachable: 1, keyChanged: 0);
    stale = false;
    return const UpdateResult(updated: 2, failed: 0, unreachable: 0, keyChanged: 0);
  }

  var gone = false;

  @override
  Future<List<SourceInfo>> crateApiSourcesSourcesList() async => [
    if (stale || library.isNotEmpty)
      for (final n in ['Alder', 'Bramble', 'Zinnia'])
        SourceInfo(
          id: n.toLowerCase(),
          name: n,
          baseUrl: '',
          lang: 'en',
          filters: const [],
          pinned: false,
          nsfw: false,
          byAuthor: false,
        ),
  ];
  @override
  Future<Uint8List?> crateApiExtensionsSourceIcon({required String id}) async => null;
  @override
  Future<int> crateApiExtensionsExtensionsRefresh() async => 0;
  @override
  Future<List<RepoRow>> crateApiExtensionsReposList() async => repos;
  var repos = const <RepoRow>[];
  @override
  Future<String> crateApiExtensionsRepoLink({required String url}) async => 'github.com/somebody-with-a-long-name/their-booktale-extensions';
  @override
  Future<void> crateApiExtensionsRepoTrust({required String url}) async => repos = [_repo('Moved')];
  @override
  Future<void> crateApiExtensionsRepoSetOff({required String url, required bool off}) async =>
      repos = [_repo('Moved', off: off)];
  @override
  Future<List<ExtensionRow>> crateApiExtensionsRepoExtensions({required String url}) async => [_site('Sorrel')];
  @override
  Future<void> crateApiExtensionsRepoRemove({required String url}) async => repos = const [];
  @override
  Future<void> crateApiSourcesSourcePin({required String sourceId, required bool pinned}) async =>
      asked.add('pin $sourceId $pinned');
  @override
  Future<void> crateApiExtensionsExtensionUninstall({required String id}) async => had = [...had.where((n) => n.toLowerCase() != id)];
  @override
  String? crateApiSourcesSourceWebsite({required String id}) => null;
  @override
  Future<ExtensionDetail> crateApiExtensionsExtensionDetail({required String id}) async => ExtensionDetail(
    id: id,
    name: 'Zinnia',
    lang: 'en',
    version: '1.0.0',
    baseUrl: 'https://www.zinnia.test',
    domains: const [],
    repo: 'Moved',
    repoUrl: 'example.org/Moved',
    repoTrusted: true,
    installed: true,
    needsReview: false,
    nsfw: false,
    inLibrary: 12,
  );
  @override
  Future<List<String>> crateApiExtensionsInstalledIds() async => const [];
  static RepoRow _repo(String name, {bool signed = true, bool keyChanged = false, bool off = false}) => RepoRow(
    url: 'example.org/$name',
    name: name,
    count: 1,
    installed: 0,
    trusted: true,
    signed: signed,
    keyChanged: keyChanged,
    off: off,
  );

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

void main() {
  test('a title without what its series says', () {
    expect(shortTitle('Oathbringer: Book Three of the Stormlight Archive', 'The Stormlight Archive'), 'Oathbringer');
    expect(shortTitle('Dawnshard (The Stormlight Archive, #3.5)', 'The Stormlight Archive'), 'Dawnshard');
    expect(shortTitle('Dune: The Graphic Novel', 'Dune Saga'), 'Dune: The Graphic Novel');
    expect(shortTitle('Oathbringer: Book Three', null), 'Oathbringer: Book Three');
  });

  var looks = 0; // for Calibre on the Wi-Fi
  final rust = _Rust();
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    RustLib.initMock(api: rust);
    final temp = Directory.systemTemp.createTempSync('places');
    addTearDown(() => temp.deleteSync(recursive: true));
    void on(String channel, Object? Function(MethodCall) f) =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(channel), (c) async => f(c));
    on(
      'booktale/screen',
      (c) => switch (c.method) {
        'seal' => base64.encode(utf8.encode(c.arguments as String)),
        'unseal' => utf8.decode(base64.decode(c.arguments as String)),
        _ => null,
      },
    );
    looks = 0;
    on('booktale/drive', (c) {
      if (c.method == 'findCalibre') looks++;
      return c.method == 'trackerClient' ? '' : null;
    });
    on('plugins.flutter.io/path_provider', (_) => temp.path);
  });

  Future<void> settle(WidgetTester t, [int ms = 1000]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('add, look, download, offline, remove', (t) async {
    t.view
      ..physicalSize = const Size(780, 1688)
      ..devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: Paper.theme(),
        home: const Scaffold(body: BrowsePage()),
      ),
    );
    await settle(t);
    expect(find.text('More places to get books'), findsOneWidget);
    for (final row in ['Add a Catalogue', 'Google Drive', 'Add a Repository']) {
      expect(find.text(row), findsOneWidget);
    }
    expect(find.text('For You'), findsNothing, reason: 'no tabs while there is nothing behind them');

    await t.tap(find.byKey(const Key('source-add')));
    await settle(t);
    // Drives open their own app; this phone has none.
    expect(find.text('Needs the Dropbox app'), findsOneWidget);
    expect(find.text('Novel Websites'), findsOneWidget);
    // The Wi-Fi search waits for its button, then stops by itself.
    await settle(t, 5000);
    expect(looks, 0);
    await t.tap(find.byKey(const Key('place-search')));
    await settle(t, 5000);
    expect(looks, 2);
    expect(find.text('No Calibre found'), findsOneWidget);
    // Kavita's link has its own key: never a password page.
    await t.tap(find.text('Kavita'));
    await settle(t);
    await t.enterText(find.byKey(const Key('place-address')), 'pc:5000');
    await t.tap(find.byKey(const Key('place-connect')));
    await settle(t, 300);
    expect(find.textContaining('Paste its OPDS link'), findsOneWidget);
    expect(find.byKey(const Key('place-pass')), findsNothing);
    await t.enterText(find.byKey(const Key('place-address')), 'http://127.0.0.1:5000/api/opds/k');
    await t.tap(find.byKey(const Key('place-connect')));
    await settle(t, 300);
    expect(find.textContaining('mean this device'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Back').last);
    await settle(t);
    await t.tap(find.text('Calibre'));
    await settle(t);
    await t.tap(find.byKey(const Key('place-connect')));
    await settle(t, 200);
    expect(find.text('Enter the address of your server.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('place-address')), 'nowhere');
    await t.tap(find.byKey(const Key('place-connect')));
    await settle(t, 200);
    expect(find.textContaining('No answer.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('place-address')), 'pc:8080');
    await t.tap(find.byKey(const Key('place-connect')));
    await settle(t, 300);
    expect(find.text('Sign In to Calibre'), findsOneWidget);
    await t.enterText(find.byKey(const Key('place-user')), 'ann');
    await t.enterText(find.byKey(const Key('place-pass')), 'wrong');
    await t.tap(find.byKey(const Key('place-connect')));
    await settle(t, 300);
    expect(find.textContaining('didn’t work'), findsOneWidget);
    await t.enterText(find.byKey(const Key('place-pass')), 'secret');
    await t.tap(find.byKey(const Key('place-connect')));
    await settle(t, 2000);

    // Its front page, and nothing private readable in what was saved.
    expect(find.text('1,284 books'), findsOneWidget);
    expect(find.byKey(const Key('place-book-3')), findsOneWidget);
    expect(rust.prefs['places'], isNot(contains('secret')));
    expect(rust.prefs['places'], isNot(contains('pc:8080')));

    // As on a novel source's page: Sort & Filter and Search float over the covers, grid or list is in the menu.
    await t.tap(find.byKey(const Key('source-filter')));
    await settle(t);
    expect(find.text('412'), findsOneWidget);
    await t.tap(find.text('New'));
    await settle(t);
    await t.tap(find.byKey(const Key('filter-done')));
    await settle(t);
    expect(find.byKey(const Key('source-filter-count')), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Salt Road Heir'), findsWidgets);
    expect(find.text('Star-Eater'), findsWidgets, reason: 'the second page of New');
    expect(find.text('Moonwell'), findsNothing);
    await t.tap(find.byKey(const Key('source-filter')));
    await settle(t);
    await t.tap(find.text('All Books'));
    await settle(t);
    expect(find.text('1,284 books'), findsOneWidget); // behind the sheet already
    await t.tap(find.bySemanticsLabel('Close').last); // and back to what it was
    await settle(t);
    expect(find.text('1,284 books'), findsNothing);
    await t.tap(find.byKey(const Key('source-filter')));
    await settle(t);
    await t.tap(find.byKey(const Key('sheet-reset')));
    await settle(t);
    await t.tap(find.byKey(const Key('filter-done')));
    await settle(t);
    expect(find.text('1,284 books'), findsOneWidget);
    for (final list in [true, false]) {
      await t.tap(find.byKey(const Key('place-more')));
      await settle(t);
      await t.tap(find.byKey(const Key('source-menu-view')));
      await settle(t);
      expect(rust.asked.last, 'list $list');
      expect(find.byType(NovelRow), list ? findsNWidgets(4) : findsNothing);
    }

    await t.tap(find.byKey(const Key('source-search')));
    await settle(t);
    await t.enterText(find.byKey(const Key('source-search-field')), 'sun');
    await settle(t);
    expect(find.text('No Results for “sun”'), findsOneWidget);
    await t.enterText(find.byKey(const Key('source-search-field')), 'moon');
    await settle(t);
    expect(find.text('1 result for “moon”'), findsOneWidget);
    await t.tap(find.byKey(const Key('place-book-0')));
    await settle(t);
    expect(find.text('2.4 MB'), findsWidgets);
    expect(find.text('Fantasy'), findsOneWidget);
    await t.tap(find.byKey(const Key('place-format')));
    await settle(t);
    await t.tap(find.text('PDF · 11 MB'));
    await settle(t);
    expect(find.text('11 MB'), findsWidgets);
    await t.tap(find.byKey(const Key('place-format')));
    await settle(t);
    await t.tap(find.text('EPUB · 2.4 MB'));
    await settle(t);
    // Its series in reading order, whatever order the server gave, and without the book that isn't in it.
    Offset at(String s) => t.getTopLeft(find.text(s));
    expect(at('Book 1').dx, lessThan(at('Book 2').dx));
    expect(at('Book 2').dx, lessThan(at('This Book').dx));
    expect(find.byKey(const Key('place-shelf-3')), findsNothing);
    await t.tap(find.byKey(const Key('place-series')));
    await settle(t);
    expect(find.text('3 books'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Back').last);
    await settle(t);
    await t.tap(find.byKey(const Key('place-get')));
    await settle(t, 400);
    expect(find.text('Downloading 40%'), findsOneWidget);
    await settle(t, 600);
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30))); // real files
      await settle(t, 100);
    }
    expect(rust.asked.last, 'import Moonwell.epub book');
    expect(find.text('Start Reading'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Back').last);
    await settle(t);
    await t.tap(find.byKey(const Key('source-search-close')));
    await settle(t);
    expect(find.text('1,284 books'), findsOneWidget);

    await t.tap(find.byKey(const Key('source-filter')));
    await settle(t);
    await t.tap(find.byKey(const Key('place-facet-Authors')));
    await settle(t);
    await t.enterText(find.byKey(const Key('place-search')), 'chen');
    await settle(t);
    expect(find.text('Ines Varga'), findsNothing);
    await t.tap(find.text('Chen Yao'));
    await settle(t);
    expect(find.text('2 books'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await t.tap(find.bySemanticsLabel('Back').last);
      await settle(t);
    }

    // The server goes off: what was downloaded is still there to read.
    rust.up = false;
    await t.tap(find.byKey(const Key('place-more')));
    await settle(t);
    await t.tap(find.byKey(const Key('place-refresh')));
    await settle(t);
    expect(find.byKey(const Key('place-offline')), findsOneWidget);
    expect(find.text('On This Device'), findsOneWidget);
    expect(find.text('Moonwell'), findsWidgets); // the title, and on the drawn cover
    rust.up = true;
    await t.tap(find.byKey(const Key('place-retry')));
    await settle(t);
    expect(find.text('1,284 books'), findsOneWidget);

    // Back goes to where Add was tapped, past the form.
    await t.tap(find.bySemanticsLabel('Back').last);
    await settle(t);
    // One list: a new server is pinned, websites follow, and updates say so in all three places.
    expect(find.text('Pinned'), findsOneWidget);
    expect(find.text('1,284 books'), findsOneWidget);
    rust.stale = true;
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(MaterialApp(theme: Paper.theme(), home: const Scaffold(body: BrowsePage())));
    await settle(t);
    expect(find.text('2 Updates'), findsOneWidget);
    expect(find.text('Update available'), findsNWidgets(2));
    expect(sourceUpdates.value, 2);
    expect(find.bySemanticsLabel(RegExp('Sources\\s+Update available')), findsOneWidget);
    double y(String name) => t.getTopLeft(find.text(name)).dy;
    expect(y('Calibre') < y('Alder') && y('Bramble') < y('Zinnia'), isTrue);
    await t.longPress(find.text('Calibre'));
    await settle(t);
    await t.tap(find.byKey(const Key('place-pin')));
    await settle(t);
    expect(find.text('Pinned'), findsNothing);
    expect(y('Bramble') < y('Calibre') && y('Calibre') < y('Zinnia'), isTrue, reason: 'A to Z with the rest');
    // A repository that is gone says so, and the updates keep waiting.
    rust.gone = true;
    await t.tap(find.byKey(const Key('source-update-all')));
    await settle(t);
    expect(find.text('A repository didn’t answer'), findsOneWidget);
    expect(find.text('2 Updates'), findsOneWidget);
    await t.tap(find.text('Show'));
    await settle(t);
    expect(find.byType(ReposPage), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Back').last);
    await settle(t);
    rust.gone = false;
    await t.tap(find.byKey(const Key('source-update-all')));
    await settle(t);
    expect(find.text('2 sources updated'), findsOneWidget);
    expect(sourceUpdates.value, 0);
    expect(find.text('2 Updates'), findsNothing);
    expect(find.text('Update available'), findsNothing);

    // The same place is managed from More › Sources.
    await t.pumpWidget(MaterialApp(theme: Paper.theme(), home: const SourcesPage()));
    await settle(t);
    expect(find.text('Sources'), findsOneWidget);
    expect(find.text('Novel Sources'), findsOneWidget);
    expect(find.byType(TextField), findsNothing); // searching belongs to the lists behind it
    expect(find.text('1 connected'), findsNothing);
    expect(find.text('Google Drive'), findsOneWidget);
    expect(find.byKey(const Key('ext-first-repo')), findsOneWidget);
    await t.tap(find.byKey(const Key('manage-add')));
    await settle(t);
    expect(find.text('Add a Catalogue'), findsOneWidget);
    expect(find.text('Novel Websites'), findsNothing);
    await t.tap(find.bySemanticsLabel('Back').last);
    await settle(t);
    await t.tap(find.text('Calibre'));
    await settle(t);
    expect(find.text('Calibre · 1,284 books'), findsOneWidget);
    expect(find.text('pc:8080'), findsOneWidget);
    await t.tap(find.byKey(const Key('place-remove')));
    await settle(t);
    expect(find.text('Remove Calibre?'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirm-yes')));
    await settle(t);
    expect(Places.list, isEmpty);
    expect(find.text('Sources'), findsOneWidget); // back on the list
    expect(rust.prefs['places'], '[]');
    await t.pumpWidget(const SizedBox());
    await settle(t, 3000);
  });

  // A repository whose signing key changed is stopped until it is trusted again; any can be turned off.
  testWidgets('repositories: signed, key changed, off', (t) async {
    t.view.physicalSize = const Size(720, 1600);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    rust.repos = [_Rust._repo('Moved', keyChanged: true), _Rust._repo('Plain', signed: false)];
    await t.pumpWidget(MaterialApp(theme: Paper.theme(), home: const ReposPage()));
    await t.pumpAndSettle();
    expect(find.text('Paused: its owner may have changed'), findsOneWidget);
    expect(find.text('1 novel source'), findsOneWidget);
    await t.tap(find.byKey(const Key('repo-Moved')));
    await t.pumpAndSettle();
    expect(find.text('Key changed'), findsOneWidget);
    expect(find.byKey(const Key('repo-on')), findsNothing);
    await t.tap(find.byKey(const Key('repo-trust')));
    await t.pumpAndSettle();
    expect(find.text('Trust the New Owner?'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirm-yes')));
    await t.pumpAndSettle();
    expect(find.text('Yes'), findsOneWidget);
    expect(t.getSize(find.text('Address')).width, greaterThan(40), reason: 'a long link leaves room for its label');

    await t.tap(find.byKey(const Key('repo-sources')));
    await t.pumpAndSettle();
    expect(find.text('From Moved'), findsOneWidget);
    expect(find.text('Install'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Back').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('repo-on')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('repo-sources')), findsNothing);
    await t.tap(find.bySemanticsLabel('Back').last);
    await t.pumpAndSettle();
    expect(find.text('Turned off'), findsOneWidget);
    await t.tap(find.byKey(const Key('repo-Moved')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('repo-remove')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirm-yes')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('repo-Moved')), findsNothing);
    await t.pump(const Duration(seconds: 8)); // the toast goes
    await t.pumpAndSettle();
  });

  // Installed: updates, what each row says, the two settings, one source's page; and the ⓘ cards.
  testWidgets('novel sources: installed, settings, info', (t) async {
    t.view.physicalSize = const Size(720, 1600);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    rust
      ..repos = [_Rust._repo('Moved')]
      ..had = const ['Alder', 'Bramble', 'Zinnia']
      ..stale = true;
    await t.pumpWidget(MaterialApp(theme: Paper.theme(), home: const SourcesPage()));
    await t.pumpAndSettle();
    expect(find.text('2 updates available'), findsOneWidget);
    // One ? for the whole page, no ⓘ per section.
    expect(find.byType(InfoButton), findsNothing);
    await t.tap(find.byKey(const Key('help')));
    await t.pumpAndSettle();
    await t.tap(find.text('What is a novel source?'));
    await t.pumpAndSettle();
    expect(find.textContaining('each website needs its own'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Close'));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('ext-installed')));
    await t.pumpAndSettle();
    expect(find.text('2 Updates Available'), findsOneWidget);
    expect(find.text('Update: Faster search'), findsNWidgets(2));
    await t.tap(find.byKey(const Key('ext-update-all')));
    await t.pumpAndSettle();
    expect(find.text('Updated'), findsNWidgets(2));
    expect(find.text('12 novels in your library'), findsOneWidget);
    expect(find.text('3 novel sources, all up to date'), findsOneWidget);

    // Off until asked for; then it takes only what is safe unasked.
    expect(autoUpdateSources, isFalse);
    await t.tap(find.byKey(const Key('sources-menu')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sources-auto')));
    await t.pumpAndSettle();
    expect(autoUpdateSources, isTrue);
    expect(rust.asked.last, 'update all unasked');
    expect(showAdultSources, isTrue);
    await t.tap(find.byKey(const Key('sources-menu')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sources-adult')));
    await t.pumpAndSettle();
    expect(showAdultSources, isFalse);

    await t.tap(find.byKey(const Key('ext-zinnia')));
    await t.pumpAndSettle();
    expect(find.text('Website · English · Version 1.0.0'), findsOneWidget);
    expect(find.text('zinnia.test'), findsOneWidget);
    await t.tap(find.byKey(const Key('ext-pin')));
    await t.pumpAndSettle();
    expect(rust.asked.last, 'pin zinnia true');
    await t.ensureVisible(find.byKey(const Key('ext-uninstall')));
    await t.tap(find.byKey(const Key('ext-uninstall')));
    await t.pumpAndSettle();
    expect(find.textContaining('12 novels stay in your library'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirm-yes')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('ext-zinnia')), findsNothing);
    await t.tap(find.bySemanticsLabel('Back').last);
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('ext-more')));
    await t.pumpAndSettle();
    expect(find.text('Sorrel'), findsOneWidget);
    expect(find.text('Nightshade'), findsNothing, reason: '18+ ones are off');
    await t.pump(const Duration(seconds: 8));
    await t.pumpAndSettle();
  });
}
