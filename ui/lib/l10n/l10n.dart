import 'package:material_ui/material_ui.dart';

import 'app_localizations.dart';

export 'app_localizations.dart';

/// The app's text in the chosen language (Settings › Language, Figma 7.49). A global, not `of(context)`, so
/// helpers and menus without a context can use it too; changing language rebuilds every widget in place.
AppLocalizations l10n = lookupAppLocalizations(const Locale('en'));
