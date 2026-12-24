import "package:flutter/foundation.dart";

import "../data/media_licence_data.dart";

/// The notices of the bundled PDFium, FFmpeg, ImageMagick and jsmn, shown
/// beside every other library licence the app carries.
void registerNativeMediaLicences() => LicenseRegistry.addLicense(() async* {
  for (final entry in bundledMediaLicences) {
    yield LicenseEntryWithLineBreaks([entry.name], entry.text);
  }
});
