import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'features/shell.dart';
import 'src/rust/api/library.dart';
import 'src/rust/frb_generated.dart';
import 'theme/components.dart';
import 'theme/paper.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Edge to edge: content runs under clear system bars (Figma screens have no bar backgrounds).
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Color(0x00000000),
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFFF6F1E7), // Paper bg; clear bars render black on some OEM skins
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    ),
  );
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
            WidgetsBinding.instance.addPostFrameCallback((_) => Toast.show(context, notice!));
          }
          return const HomeShell();
        },
      ),
    );
  }
}
