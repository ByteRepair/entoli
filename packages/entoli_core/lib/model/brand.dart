import "package:flutter/foundation.dart" show kDebugMode;

import "l10n/translation.dart";

/// The app's name as a user sees it — the launcher, the window title, the bar
/// over the empty pane and the keyring's item labels all read it. The debug
/// build names itself so the two installs are told apart anywhere both are
/// seen.
const appBrand = kDebugMode ? "Entoli (Debug)" : "Entoli";

/// The id the platforms know the app by, set at build time with
/// `--dart-define=APP_ID=…` so another app built on entoli_app keeps its data,
/// keyring items and links apart from Entoli's. It must match the bundle and
/// application id its runners are built with.
const appId = String.fromEnvironment(
  "APP_ID",
  defaultValue: "io.byterepair.entoli",
);

/// [appId]'s last part: the data directory's name and the link scheme.
final appName = appId.split(".").last;

/// Who made it: on the About page, and under the licences.
final madeBy = Phrase((tr) => tr.model.madeByYiannisCharalambous);
