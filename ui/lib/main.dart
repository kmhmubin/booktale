import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'features/more/settings_extras.dart' show AppLockGate, ErrorScreen;
import 'features/shell.dart';
import 'src/rust/api/library.dart';
import 'src/rust/frb_generated.dart';
import 'theme/components.dart';
import 'theme/look.dart';
import 'theme/paper.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Edge to edge: content runs under clear system bars (Figma screens have no bar backgrounds).
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(barStyle);
  await RustLib.init();
  final quarantined = await libraryOpen(dataDir: (await getApplicationSupportDirectory()).path);
  appLook.load();
  // Figma 7.73 in place of a screen that failed to build; small pieces get a quiet line instead.
  ErrorWidget.builder = (d) => LayoutBuilder(
    builder: (context, c) => c.hasBoundedHeight && c.maxHeight > 500
        ? ErrorScreen(details: '${d.exceptionAsString()}\n\n${d.stack ?? ''}'.trim())
        : const Center(child: Text('Something went wrong here')),
  );
  runApp(
    BooktaleApp(
      notice: quarantined == null ? null : 'Your library file was damaged and has been set aside. Starting fresh.',
    ),
  );
}

final _generation = ValueNotifier(0);
String? _pendingToast;

/// After a restore: back to the first screen, rebuilt from the restored library, then [toast].
void restartApp(BuildContext context, String toast) {
  final nav = Navigator.of(context, rootNavigator: true);
  nav.popUntil((r) => r.isFirst);
  appLook.load();
  _pendingToast = toast;
  _generation.value++;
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
      navigatorObservers: [NavFadeObserver()],
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: barStyle,
        child: NavFade(child: AppLockGate(child: child!)),
      ),
      home: Builder(
        builder: (context) {
          if (notice != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => Toast.show(context, notice!));
          }
          // A restored library starts over from a fresh shell (restartApp).
          return ValueListenableBuilder(
            valueListenable: _generation,
            builder: (context, g, _) {
              if (_pendingToast case final t?) {
                _pendingToast = null;
                WidgetsBinding.instance.addPostFrameCallback((_) => Toast.show(context, t, icon: 'check-circle'));
              }
              return KeyedSubtree(key: ValueKey(g), child: const HomeShell());
            },
          );
        },
      ),
    );
  }
}
