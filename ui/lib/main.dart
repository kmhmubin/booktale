import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'features/library/library_page.dart';
import 'src/rust/api/library.dart';
import 'src/rust/frb_generated.dart';
import 'theme/paper.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  final quarantined = await libraryOpen(dataDir: (await getApplicationSupportDirectory()).path);
  runApp(
    BooktaleApp(
      notice: quarantined == null ? null : 'Your library file was damaged and has been set aside. Starting fresh.',
    ),
  );
}

class BooktaleApp extends StatelessWidget {
  const BooktaleApp({super.key, this.notice});

  /// Shown once at start (damaged database moved aside).
  final String? notice;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Booktale',
      theme: Paper.theme(),
      home: Builder(
        builder: (context) {
          if (notice != null) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(notice!))),
            );
          }
          return const LibraryPage();
        },
      ),
    );
  }
}
