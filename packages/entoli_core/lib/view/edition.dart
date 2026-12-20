import "package:flutter/material.dart";

/// Morning Edition, the app's one look: the artifact stylesheet's faces and
/// newsprint colours on modern surfaces. What is read sits on a raised sheet
/// of paper; what navigates sits on the desk beneath it; one oxblood accent
/// marks what acts. See "The theme" in `packages/entoli_app/lib/ui/AGENTS.md`.
///
/// Fixed rather than seeded: a [ColorScheme] spelled out role by role, since
/// `fromSeed` tints every surface and no seed lands on cream paper.
final class MorningEdition {
  const MorningEdition._(this.scheme, this.edition);

  final ColorScheme scheme;
  final Edition edition;

  static MorningEdition of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static const light = MorningEdition._(
    ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF7A1F2B),
      onPrimary: Color(0xFFFFF8F0),
      primaryContainer: Color(0xFFF4E1DD),
      onPrimaryContainer: Color(0xFF3D0D14),
      secondary: Color(0xFF6B5E4F),
      onSecondary: Color(0xFFFFFDF8),
      secondaryContainer: Color(0xFFECE3D5),
      onSecondaryContainer: Color(0xFF2A2118),
      tertiary: Color(0xFF2F5D62),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFDCEBEC),
      onTertiaryContainer: Color(0xFF0F2A2D),
      error: Color(0xFFB3261E),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFF9DEDC),
      onErrorContainer: Color(0xFF410E0B),
      surface: Color(0xFFFFFDF8),
      onSurface: Color(0xFF1C1A17),
      onSurfaceVariant: Color(0xFF55504A),
      surfaceDim: Color(0xFFE7E0D1),
      surfaceBright: Color(0xFFFFFDF8),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF8F4EB),
      surfaceContainer: Color(0xFFF3EEE3),
      surfaceContainerHigh: Color(0xFFEDE7DA),
      surfaceContainerHighest: Color(0xFFE7E0D1),
      outline: Color(0xFF948C80),
      outlineVariant: Color(0xFFE3DCCD),
      shadow: Color(0xFF3C2814),
      scrim: Color(0xFF000000),
      inverseSurface: Color(0xFF1C1A17),
      onInverseSurface: Color(0xFFF3EEE3),
      inversePrimary: Color(0xFFE8939C),
      surfaceTint: Colors.transparent,
    ),
    Edition(
      desk: Color(0xFFF2EEE4),
      success: Color(0xFF2F7A45),
      merged: Color(0xFF6F42A0),
      warning: Color(0xFF8A6414),
      shadow: [
        BoxShadow(
          color: Color(0x0F3C2814),
          blurRadius: 2,
          offset: Offset(0, 1),
        ),
        BoxShadow(
          color: Color(0x143C2814),
          blurRadius: 28,
          offset: Offset(0, 10),
        ),
      ],
    ),
  );

  static const dark = MorningEdition._(
    ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFE8939C),
      onPrimary: Color(0xFF2A1215),
      primaryContainer: Color(0xFF4A2228),
      onPrimaryContainer: Color(0xFFF8D9DC),
      secondary: Color(0xFFCBBBA6),
      onSecondary: Color(0xFF2A2118),
      secondaryContainer: Color(0xFF3B342B),
      onSecondaryContainer: Color(0xFFEFE3D2),
      tertiary: Color(0xFF8FC1C6),
      onTertiary: Color(0xFF0F2A2D),
      tertiaryContainer: Color(0xFF1F3D40),
      onTertiaryContainer: Color(0xFFCFE8EA),
      error: Color(0xFFF2B8B5),
      onError: Color(0xFF601410),
      errorContainer: Color(0xFF8C1D18),
      onErrorContainer: Color(0xFFF9DEDC),
      surface: Color(0xFF1E1C1A),
      onSurface: Color(0xFFF0EBE1),
      onSurfaceVariant: Color(0xFFC3BCAF),
      surfaceDim: Color(0xFF171513),
      surfaceBright: Color(0xFF373430),
      surfaceContainerLowest: Color(0xFF171513),
      surfaceContainerLow: Color(0xFF232120),
      surfaceContainer: Color(0xFF292724),
      surfaceContainerHigh: Color(0xFF302D2A),
      surfaceContainerHighest: Color(0xFF373430),
      outline: Color(0xFF7D766B),
      outlineVariant: Color(0xFF36322D),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
      inverseSurface: Color(0xFFF0EBE1),
      onInverseSurface: Color(0xFF1E1C1A),
      inversePrimary: Color(0xFF7A1F2B),
      surfaceTint: Colors.transparent,
    ),
    Edition(
      desk: Color(0xFF121110),
      success: Color(0xFF86C795),
      merged: Color(0xFFC3A2EC),
      warning: Color(0xFFD9B16A),
      shadow: [
        BoxShadow(
          color: Color(0x4D000000),
          blurRadius: 2,
          offset: Offset(0, 1),
        ),
        BoxShadow(
          color: Color(0x59000000),
          blurRadius: 28,
          offset: Offset(0, 10),
        ),
      ],
    ),
  );
}

/// What Morning Edition has that a [ColorScheme] has no role for: the desk
/// the sheet lies on, the shadow that lifts paper off it, the green of
/// something that worked, the purple of work merged, and the ochre of
/// something the user should know about without a failure.
@immutable
class Edition extends ThemeExtension<Edition> {
  const Edition({
    required this.desk,
    required this.success,
    required this.merged,
    required this.warning,
    required this.shadow,
  });

  /// Under the sheet: the sidebar, settings' categories, a drawer.
  final Color desk;

  /// A state the user is waiting on, reached.
  final Color success;

  /// A pull request that went in: the purple its host uses.
  final Color merged;

  /// Something the user should notice that is not an error: a muted ochre
  /// that sits on the paper the way a printer's spot colour would.
  final Color warning;

  final List<BoxShadow> shadow;

  /// A theme built by `entoliTheme` always carries one; a bare `ThemeData`
  /// in a test gets the light one.
  static Edition of(BuildContext context) =>
      Theme.of(context).extension<Edition>() ?? MorningEdition.light.edition;

  @override
  Edition copyWith({
    Color? desk,
    Color? success,
    Color? merged,
    Color? warning,
    List<BoxShadow>? shadow,
  }) => Edition(
    desk: desk ?? this.desk,
    success: success ?? this.success,
    merged: merged ?? this.merged,
    warning: warning ?? this.warning,
    shadow: shadow ?? this.shadow,
  );

  @override
  Edition lerp(Edition? other, double t) => other == null
      ? this
      : Edition(
          desk: Color.lerp(desk, other.desk, t)!,
          success: Color.lerp(success, other.success, t)!,
          merged: Color.lerp(merged, other.merged, t)!,
          warning: Color.lerp(warning, other.warning, t)!,
          shadow: BoxShadow.lerpList(shadow, other.shadow, t)!,
        );
}

/// Morning Edition's corners, smallest to largest: the larger the thing, the
/// rounder. Widgets that tune their own radius against their neighbours still
/// pick from this scale.
abstract final class Corners {
  /// A row in a list, the search box.
  static const double row = 10;

  /// Fields, buttons, menus, code.
  static const double control = 12;

  /// Cards, and an artifact's card.
  static const double card = 14;

  /// The composer, floating over the conversation.
  static const double composer = 16;

  /// What the user said.
  static const double bubble = 18;

  /// The sheet, dialogs and bottom sheets.
  static const double sheet = 20;
}
