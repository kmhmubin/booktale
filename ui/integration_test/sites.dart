import 'package:booktale/src/rust/api/extensions.dart';

/// Live sites for the device tests. Booktale has no sources, so none is named here: the tests add a repository by
/// link and install from it, as a reader does. Its link and the sites come from a file kept with the plugins:
/// `flutter build apk --debug -t integration_test/<name>_test.dart --dart-define-from-file=../plugins/tests/sites.json`
const siteRepo = String.fromEnvironment('REPO', defaultValue: 'http://127.0.0.1:8000/index.json');

/// `novel` is Shadow Slave's page there; `alias` is what LNReader calls the site.
const siteA = (
  id: String.fromEnvironment('A_ID'),
  name: String.fromEnvironment('A_NAME'),
  url: String.fromEnvironment('A_URL'),
  novel: String.fromEnvironment('A_NOVEL'),
  alias: String.fromEnvironment('A_ALIAS'),
);
const siteB = (id: String.fromEnvironment('B_ID'), name: String.fromEnvironment('B_NAME'));
const siteC = (id: String.fromEnvironment('C_ID'), name: String.fromEnvironment('C_NAME'));
const siteD = (id: String.fromEnvironment('D_ID'), name: String.fromEnvironment('D_NAME'));

/// Sites behind a browser check that passes by itself, comma separated.
const checkedSites = String.fromEnvironment('CHECKED');

/// Adds the repository, trusts it and installs [ids]; all it lists when null.
Future<void> addSites([List<String>? ids]) async {
  final repo = await repoAdd(link: siteRepo);
  await repoTrust(url: repo.url);
  for (final id in ids ?? [for (final e in (await extensionsView()).available) e.id]) {
    await extensionInstall(id: id);
  }
}
