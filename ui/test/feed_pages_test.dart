import 'package:booktale/features/browse/browse.dart';
import 'package:booktale/features/browse/for_you.dart';
import 'package:booktale/src/rust/api/sources.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Two sites whose genre never ends, 20 novels a page.
class _Rust implements RustLibApi {
  final asked = <int>[];

  @override
  String? crateApiLibraryAppPref({required String key}) => null;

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

SourceInfo _site(String id) => SourceInfo(
  id: id,
  name: id,
  baseUrl: 'https://$id.test',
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
}
