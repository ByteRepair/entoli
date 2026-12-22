import "package:flutter/foundation.dart";
import "package:entoli_core/view/theme.dart" show appTitle;

import "../data/licence_data.dart";

/// Entoli's own licence, shown in the welcome tour and on the licence page.
final appLicence = const LicenseEntryWithLineBreaks([appTitle], bundledLicence);

void registerAppLicence() => LicenseRegistry.addLicense(() async* {
  yield appLicence;
});
