import "package:flutter/foundation.dart";
import "package:flutter/services.dart" show rootBundle;

/// The face anything shown verbatim is set in — code, a command, a chat id.
///
/// Bundled rather than the `monospace` alias, which resolves to whatever the
/// device has, so the characters do not line up the same everywhere.
const monoFamily = "$_fonts/RobotoMono";

/// A font a package declares is registered under its name, not the app's.
const _fonts = "packages/entoli_core";

/// The two faces the artifact stylesheet names — Playfair Display headings
/// over a Source Serif 4 body — worn by the whole app. Bundled rather than
/// linked the way the stylesheet does it: a Flutter view has no Google Fonts
/// `<link>`.
const displayFamily = "$_fonts/PlayfairDisplay";

const bodyFamily = "$_fonts/SourceSerif4";

/// The face of what is pressed rather than read: a serif at 12pt on a button
/// reads as a sentence.
const uiFamily = "$_fonts/Inter";

/// Where a letter the bundled faces do not hold comes from: a system's serif,
/// else Inter, the one bundled face that has it.
const fallbackFamilies = ["Georgia", "Noto Serif", uiFamily];

/// All four families are under the SIL Open Font Licence, which asks for the
/// licence to travel with the font; the About category's licence page reads
/// this registry.
void registerBundledFontLicences() {
  LicenseRegistry.addLicense(() async* {
    for (final (family, file) in const [
      ("RobotoMono", "$_fonts/assets/fonts/OFL.txt"),
      ("PlayfairDisplay", "$_fonts/assets/fonts/PlayfairDisplay-OFL.txt"),
      ("SourceSerif4", "$_fonts/assets/fonts/SourceSerif4-OFL.txt"),
      ("Inter", "$_fonts/assets/fonts/Inter-OFL.txt"),
    ]) {
      yield LicenseEntryWithLineBreaks([
        family,
      ], await rootBundle.loadString(file));
    }
  });
}
