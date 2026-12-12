import "package:flutter/material.dart";

import "../model/brand.dart";
import "../model/app_theme.dart";
import "edition.dart";
import "fonts.dart";

/// The indigo the icon sits on. The copies in
/// `packages/entoli_app/assets/icons/` and the Android drawable are this colour
/// written again — there is no generator, so changing it here does not move
/// them.
const entoliIndigo = Color(0xFF4F46E5);

/// The app's name, wherever it is shown from Dart. It has to agree with
/// `@string/app_name`, which `src/debug/` overrides: `MaterialApp.title` is the
/// Android recents entry and *replaces* the launcher label there, so without
/// this a debug build would name itself twice and differently.
const appTitle = appBrand;

/// The two voices on the voice screen, and the only colours in the app not
/// taken from the scheme. A scheme's tones are picked to be *read on* a
/// surface, which makes a pale smudge of something meant to be lit. Both are
/// deeper in light mode, where an orb has to be a colour rather than a glow.
Color heardColour(Brightness brightness) =>
    brightness == Brightness.dark ? const Color(0xFF6C63FF) : entoliIndigo;

Color spokenColour(Brightness brightness) => brightness == Brightness.dark
    ? const Color(0xFF2DD4BF)
    : const Color(0xFF0E9384);

/// Morning Edition in the brightness asked for: its scheme, its faces, and
/// the shape of every component the theme reaches. A widget wanting the desk
/// or the sheet's shadow reads them from [Edition.of].
ThemeData entoliTheme(Brightness brightness) {
  final MorningEdition(:scheme, :edition) = MorningEdition.of(brightness);
  RoundedRectangleBorder rounded(double radius) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
  final control = rounded(Corners.control);
  final buttons = ButtonStyle(shape: WidgetStatePropertyAll(control));
  return ThemeData(
    colorScheme: scheme,
    fontFamily: bodyFamily,
    fontFamilyFallback: fallbackFamilies,
    textTheme: _faces,
    extensions: [edition],
    scaffoldBackgroundColor: scheme.surface,
    shadowColor: scheme.shadow,
    // Clear, so a bar is whatever its Scaffold is: the desk beside a raised
    // sheet, the paper elsewhere.
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: edition.desk,
      surfaceTintColor: Colors.transparent,
    ),
    // Every field and dropdown is outlined, so the border is here rather than
    // at each of them. A field passing its own still wins.
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Corners.control),
      ),
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      shape: rounded(
        Corners.card,
      ).copyWith(side: BorderSide(color: scheme.outlineVariant)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      shape: rounded(Corners.sheet),
    ),
    popupMenuTheme: PopupMenuThemeData(color: scheme.surface, shape: control),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surface),
        shape: WidgetStatePropertyAll(control),
      ),
    ),
    // Square against the edge it is anchored to.
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(Corners.sheet),
        ),
      ),
    ),
    listTileTheme: ListTileThemeData(shape: rounded(Corners.row)),
    chipTheme: ChipThemeData(
      shape: StadiumBorder(side: BorderSide(color: scheme.outlineVariant)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: control,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant),
    filledButtonTheme: FilledButtonThemeData(style: buttons),
    outlinedButtonTheme: OutlinedButtonThemeData(style: buttons),
    textButtonTheme: TextButtonThemeData(style: buttons),
  );
}

/// Which face each tier is set in, passed as a partial `textTheme:` so it
/// merges over what `ThemeData` built with `fontFamily: bodyFamily`: only the
/// family moves, the geometry stays the platform's.
///
/// Three faces, by what the text is for. Headlines and titles down to
/// `titleMedium` are Playfair Display; prose is the body face; what is
/// pressed or glanced at — `titleSmall`, the labels (buttons, chips, tabs)
/// and `bodySmall` (captions, timestamps) — is Inter.
const _faces = TextTheme(
  displayLarge: TextStyle(fontFamily: displayFamily),
  displayMedium: TextStyle(fontFamily: displayFamily),
  displaySmall: TextStyle(fontFamily: displayFamily),
  headlineLarge: TextStyle(fontFamily: displayFamily),
  headlineMedium: TextStyle(fontFamily: displayFamily),
  headlineSmall: TextStyle(fontFamily: displayFamily),
  titleLarge: TextStyle(fontFamily: displayFamily),
  titleMedium: TextStyle(fontFamily: displayFamily),
  titleSmall: TextStyle(fontFamily: uiFamily),
  labelLarge: TextStyle(fontFamily: uiFamily),
  labelMedium: TextStyle(fontFamily: uiFamily),
  labelSmall: TextStyle(fontFamily: uiFamily),
  bodySmall: TextStyle(fontFamily: uiFamily),
);

/// The scheme's own foreground for [fill], paired the way Material pairs its
/// roles, so text on it gets the contrast the scheme was built with. A fill
/// that is no role gets black or white by its brightness.
Color onFill(ColorScheme s, Color fill) {
  final pairs = {
    s.primary: s.onPrimary,
    s.primaryContainer: s.onPrimaryContainer,
    s.secondary: s.onSecondary,
    s.secondaryContainer: s.onSecondaryContainer,
    s.tertiary: s.onTertiary,
    s.tertiaryContainer: s.onTertiaryContainer,
    s.error: s.onError,
    s.errorContainer: s.onErrorContainer,
    s.surface: s.onSurface,
    s.surfaceContainerLowest: s.onSurface,
    s.surfaceContainerLow: s.onSurface,
    s.surfaceContainer: s.onSurface,
    s.surfaceContainerHigh: s.onSurface,
    s.surfaceContainerHighest: s.onSurface,
    s.inverseSurface: s.onInverseSurface,
  };
  return pairs[fill] ??
      (ThemeData.estimateBrightnessForColor(fill) == Brightness.dark
          ? Colors.white
          : Colors.black);
}

/// [theme] for what is drawn on [fill]: its text, and the links and caret
/// that take `primary`, in [onFill]'s colour. What paints its own surface —
/// code, which names `onSurface` — is left as it was.
ThemeData onFillTheme(ThemeData theme, Color fill) {
  final fg = onFill(theme.colorScheme, fill);
  return theme.copyWith(
    textTheme: theme.textTheme.apply(bodyColor: fg, displayColor: fg),
    colorScheme: theme.colorScheme.copyWith(primary: fg),
  );
}

extension AppThemeMode on AppTheme {
  ThemeMode get mode => switch (this) {
    AppTheme.system => ThemeMode.system,
    AppTheme.light => ThemeMode.light,
    AppTheme.dark => ThemeMode.dark,
  };
}
