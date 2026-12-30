import "package:flutter/foundation.dart";
import "package:entoli_core/view/theme.dart" show appTitle;

import "../data/licence_data.dart";
import "../data/native_licence_data.dart";

/// Entoli's own licence, shown in the welcome tour and on the licence page.
final appLicence = const LicenseEntryWithLineBreaks([appTitle], bundledLicence);

/// Entoli's licence and the bundled native libraries' notices, beside every
/// other library licence the app carries.
void registerAppLicence() => LicenseRegistry.addLicense(() async* {
  yield appLicence;
  for (final entry in bundledNativeLicences) {
    yield LicenseEntryWithLineBreaks([entry.name], entry.text);
  }
});
