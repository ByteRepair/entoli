import "package:flutter/foundation.dart";
import "package:flutter/services.dart" show rootBundle;

import "../../data/bot_avatar_library.dart" show botAvatarLicenceAsset;

/// The engine and presets are Open Bot Avatar's, under MIT, whose notice must
/// travel with them; read lazily.
void registerBotAvatarLicence() => LicenseRegistry.addLicense(() async* {
  yield LicenseEntryWithLineBreaks([
    "Open Bot Avatar",
  ], await rootBundle.loadString(botAvatarLicenceAsset));
});
