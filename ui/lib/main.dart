import 'package:flutter/foundation.dart' show LicenseRegistry;

import 'l10n/l10n.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'features/listen/cloud_voices.dart' show dropRemovedServices;
import 'features/library/folder_books.dart';
import 'features/more/booktale_folder.dart' show bringLocalBooks, startLogging;
import 'features/more/settings_extras.dart' show AppLockGate, ErrorScreen, bundledLicenses, syncAppIcon;
import 'features/onboarding/onboarding.dart';
import 'features/shell.dart';
import 'theme/liquid.dart';
import 'features/more/more_page.dart' show appVersion;
import 'src/rust/api/library.dart';
import 'src/rust/frb_generated.dart';
import 'theme/components.dart';
import 'theme/look.dart';
import 'theme/paper.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Edge to edge: content runs under clear system bars (Figma screens have no bar backgrounds).
  // Not waited for: Android answers only once it is done starting up, a tenth of a second on a slow phone.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).ignore();
  SystemChrome.setSystemUIOverlayStyle(barStyle);
  await RustLib.init();
  LicenseRegistry.addLicense(() => bundledLicenses(rootBundle));
  await _start();
}

Future<void> _start() async {
  final String? quarantined;
  try {
    quarantined = await libraryOpen(dataDir: (await getApplicationSupportDirectory()).path);
  } catch (e) {
    // The library couldn't be opened now (a full device, say): it is untouched, so say so and try again.
    runApp(MaterialApp(key: UniqueKey(), theme: Paper.theme(), home: ErrorScreen(details: '$e', onRestart: _start)));
    return;
  }
  startLogging();
  await dropRemovedServices();
  _onboard.value = FolderBooks.quiet = await needsOnboarding();
  if (_onboard.value) await setAppPref(key: 'whats-new-seen', value: appVersion); // fresh install: nothing new to show
  appLook.load();
  await loadLiquid();
  syncAppIcon();
  // Figma 7.73 in place of a screen that failed to build; small pieces get a quiet line instead.
  ErrorWidget.builder = (d) => LayoutBuilder(
    builder: (context, c) => c.hasBoundedHeight && c.maxHeight > 500
        ? ErrorScreen(details: '${d.exceptionAsString()}\n\n${d.stack ?? ''}'.trim())
        : Center(child: Text(l10n.somethingWentWrongHere)),
  );
  runApp(BooktaleApp(notice: quarantined == null ? null : l10n.yourLibraryFileWasDamagedAnd));
  // Once the library is up: looking through a big folder would hold it back.
  Future<void>.delayed(const Duration(seconds: 2), bringLocalBooks);
}

final _generation = ValueNotifier(0);

/// First launch: onboarding (Figma 0.1–0.21) covers the shell until it closes.
final _onboard = ValueNotifier(false);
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
      title: l10n.booktale,
      theme: Paper.theme(),
      scrollBehavior: einkScroll,
      navigatorObservers: [SettleObserver(), NavFadeObserver()],
      builder: (context, child) => MediaQuery(
        data: appLook.media(MediaQuery.of(context)),
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: barStyle,
          child: NavFade(
            child: RepaintBoundary(key: liquidPage, child: AppLockGate(child: child!)),
          ),
        ),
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
              return Stack(
                children: [
                  KeyedSubtree(key: ValueKey(g), child: const HomeShell()),
                  ValueListenableBuilder(
                    valueListenable: _onboard,
                    builder: (context, on, _) => on
                        ? Onboarding(
                            onDone: ({restored = false}) {
                              _onboard.value = FolderBooks.quiet = false;
                              if (restored) {
                                appLook.load();
                                _generation.value++;
                              }
                              FolderBooks.tell(context); // the books added meanwhile
                            },
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
