import "package:entoli_core/model/l10n/translation.dart";

import "chat.dart";
import "devices.dart";
import "library.dart";
import "models.dart";
import "settings.dart";
import "shell.dart";

/// The app's own words in Greek, a constant so that a phrase in
/// two of its files does not compile.
const Catalogue appGreek = {
  ...greekShell,
  ...greekChat,
  ...greekSettings,
  ...greekModels,
  ...greekDevices,
  ...greekLibrary,
};
