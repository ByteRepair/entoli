import "package:flutter/foundation.dart" show kDebugMode;

import "l10n/translation.dart";

/// The app's name as a user sees it — the launcher, the window title, the bar
/// over the empty pane and the keyring's item labels all read it. The debug
/// build names itself so the two installs are told apart anywhere both are
/// seen.
const appBrand = kDebugMode ? "Entoli (Debug)" : "Entoli";

/// The id the platforms know the app by, read from `--dart-define=APP_ID`. It
/// must match the `APP_ID` the runners are built with; see "The app package"
/// in `packages/entoli_app/AGENTS.md`.
const appId = String.fromEnvironment(
  "APP_ID",
  defaultValue: "io.byterepair.entoli",
);

/// [appId]'s last part, which names the desktop data and cache directories.
final appName = appId.split(".").last;

/// Who made it: on the About page, and under the licences.
final madeBy = Phrase((tr) => tr.model.madeByYiannisCharalambous);
