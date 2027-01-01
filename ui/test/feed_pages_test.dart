import 'package:booktale/features/browse/browse.dart';
import 'package:booktale/features/browse/for_you.dart';
import 'package:booktale/features/browse/links.dart';
import 'package:booktale/src/rust/api/extensions.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Two sites whose genre never ends, 20 novels a page.
class _Rust implements RustLibApi {
  final asked = <int>[];

  @override
  String? crateApiLibraryAppPref({required String key}) => prefs[key];

  final prefs = <String, String>{};

  @override
  Future<void> crateApiExtensionsSourceClearCookies({required String id}) async {}

  @override
  Future<ExtensionDetail> crateApiExtensionsExtensionDetail({required String id}) async => ExtensionDetail(
    id: id,
    name: id,
    lang: 'en',
    version: '1.0.0',
    baseUrl: 'https://$id.test',
    domains: ['$id.test', 'api.$id.test'],
    repo: '',
    repoUrl: '',
    repoTrusted: true,
    installed: true,
    needsReview: false,
    nsfw: false,
    inLibrary: 0,
  );

  @override
  Future<List<SourceInfo>> crateApiSourcesSourcesList() async => [_site('one', signInUrl: 'https://one.test/login')];

  @override
  Future<void> crateApiLibrarySetAppPref({required String key, required String value}) async => prefs[key] = value;

  @override
  Future<void> crateApiSourcesSourceOpened({required String sourceId}) async {}

  @override
  Future<bool> crateApiSourcesBrowseListView() async => false;

  @override
  Future<List<TasteBook>> crateApiSourcesForYouSeed() async => const [];

  @override
  Future<NovelCards> crateApiSourcesSourceNovels({
    required String sourceId,
    String? query,
    required List<FilterPick> picked,
    required int page,
  }) async {
    asked.add(page);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return NovelCards(
      hasNext: true,
      novels: [
        for (var i = 0; i < 20; i++)
          NovelCard(title: '$sourceId $page.$i', url: 'https://$sourceId.test/$page/$i', inLibrary: false),
      ],
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

SourceInfo _site(String id, {String? signInUrl}) => SourceInfo(
  id: id,
  name: id,
  baseUrl: 'https://$id.test',
  signInUrl: signInUrl,
  lang: 'en',
  filters: const [
    FilterGroup(id: 'genre', label: 'Genres', kind: 'chips', optional: true, disabledBy: [], options: [FilterChoice(id: 'a', label: 'Action')]),
  ],
  pinned: false,
  nsfw: false,
  byAuthor: false,
);

void main() {
  final rust = _Rust();
  setUpAll(() => RustLib.initMock(api: rust));

  for (final (name, page) in [
    ('genre', GenrePage(genre: 'Action', sources: [_site('one'), _site('two')])),
    ('source', SourcePage(source: _site('one'))),
  ]) {
    testWidgets('An untouched $name page loads a few screens ahead, then rests', (tester) async {
      rust.asked.clear();
      tester.view
        ..physicalSize = const Size(720, 1600)
        ..devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: Paper.theme(), home: page));
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(rust.asked, isNotEmpty);
      expect(rust.asked.last, lessThanOrEqualTo(6), reason: 'pages asked for: ${rust.asked}');
    });
  }

  test('Signing out clears the site in the sign-in page too, and only that site', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('booktale/challenge');
    final asked = <Object?>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (c) async {
      asked.addAll([c.method, ...(c.arguments as Map)['urls'] as List]);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await signOut('one');
    expect(asked, ['forget', 'https://one.test/', 'https://api.one.test/']);
  });

  testWidgets('Only a source with a sign-in page has the account button', (tester) async {
    for (final url in [null, 'https://one.test/login']) {
      await tester.pumpWidget(
        MaterialApp(theme: Paper.theme(), home: SourcePage(key: UniqueKey(), source: _site('one', signInUrl: url))),
      );
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100)); // its pages come in
      }
      expect(find.byKey(const Key('source-account')), url == null ? findsNothing : findsOneWidget);
      expect(find.byKey(const Key('source-more')), findsOneWidget);
    }
  });

  testWidgets('A locked chapter names its site, and says so when the account isn’t enough', (tester) async {
    for (final (pref, text, action) in [('', 'Sign in to one', 'Sign In'), ('yes', 'Your one account', 'Sign In Again')]) {
      rust.prefs['signin.one'] = pref;
      await tester.pumpWidget(
        MaterialApp(
          theme: Paper.theme(),
          home: Scaffold(body: LockedChapter(key: UniqueKey(), sourceId: 'one', onSignedIn: () {})),
        ),
      );
      await tester.pump();
      expect(find.textContaining(text), findsOneWidget);
      expect(find.text(action), findsOneWidget);
    }
    rust.prefs.clear();
  });
}
