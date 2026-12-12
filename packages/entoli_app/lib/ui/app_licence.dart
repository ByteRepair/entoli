import "package:flutter/foundation.dart";
import "package:entoli_core/view/theme.dart" show appTitle;

import "../data/licence_data.dart";

/// Entoli's own licence, as the welcome tour shows it and the licence page
/// lists it.
final appLicence = const LicenseEntryWithLineBreaks([appTitle], bundledLicence);

/// Puts [appLicence] on the licence page About opens, beside what the app is
/// built on.
void registerAppLicence() => LicenseRegistry.addLicense(() async* {
  yield appLicence;
});
