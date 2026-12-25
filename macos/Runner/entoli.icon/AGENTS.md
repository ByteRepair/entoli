# The app icon

`entoli.icon` is an Icon Composer package (Apple's format for the iOS 26 / macOS
26 "Liquid Glass" icon), hand-authored from
`packages/entoli_app/assets/icons/cookie.svg` — the app's default icon, the one
iOS and macOS show (launcher switching is Android's `activity-alias` alone; the
other icon has no copy here, the way it has no Linux or Windows one).
`ios/Runner/entoli.icon` carries the same files, its `AGENTS.md` pointing here:
it is one icon for both platforms, `supported-platforms: squares shared`, and
the build compiles it to whatever each target needs.

The research below is what the format's shape and the guidelines' rules were
verified from, for whoever regenerates or hand-edits this file next.

## What the layers are

- `icon.json`'s top-level `fill` (`automatic-gradient`, seeded with Deep
  sunset's dark blue `#0B3D5C` as extended-srgb floats) sits behind the
  background layer: the system derives the dark and tinted renditions from it,
  so a palette change edits it beside `Assets/background.svg`.
- The layers are flat, square and unmasked — guidelines say to provide square
  layers and never bake the mask, shadows or highlights, because pre-masked
  edges break the specular highlight and go jagged
  (developer.apple.com/design/human-interface-guidelines/app-icons,
  developer.apple.com/videos/play/wwdc2025/361/) — and each element is its own
  layer in the two depth planes `icon.json` lists front to back:
  - `Foreground`: `Assets/prompt-chevron.svg`, `Assets/prompt-bar.svg` and
    `Assets/cookie.svg` — the deep blue chevron and input bar and the white
    blob, at `cookie.svg`'s same inner geometry (its group's
    `translate(7.2,10.67) scale(0.8667)` composed onto the 1024 canvas:
    `translate(68.266668,101.167408) scale(8.2176)`), no drop-shadow filters
    and no background fill: shadows, blur and glass effects are the system's to
    apply, per the same HIG page.
  - `Background`: `Assets/background.svg` — Deep sunset's surface (dark blue to
    cyan with the two bottom-corner pink glows) at full square, no sheen: the
    highlight is the system's.

## What the build does with it

- Wired the way flutter/flutter PR #191059 wires the template's: the `.icon`
  referenced with `lastKnownFileType = folder.iconcomposer.icon` in the
  Resources phase, and the build setting pair
  `ASSETCATALOG_COMPILER_APPICON_NAME = entoli` /
  `ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS = NO` in every
  configuration. Xcode automatically back-deploys: it generates flattened
  renditions at build time for OS releases the layered format predates.
- The asset-catalog `AppIcon.appiconset`s this replaces are deleted; Apple: an
  `.icon` replaces any existing icon asset catalog. On macOS the whole
  `Assets.xcassets` went with it — its only set was the icon — leaving
  `Assets.car` + `entoli.icns` in the bundle; on iOS the catalog stays for
  `LaunchImage`.
- Verified on actool Xcode 27: the package compiles for `iphoneos` and
  `macosx` at deployment targets 13.0 / 12.0 (and 26.0) with zero warnings, the
  iOS car carrying all six renditions (phone and pad, default and dark and
  tintable, each 1024x1024) auto-derived from the layers, and the macOS one
  carrying the ladder 32→1024 with `entoli.icns` beside it.

## Format notes nobody should relearn the hard way

- There is **no layered app icon in the asset catalog**: `foreground` /
  `background` image ids in an `.appiconset` are "unassigned child" warnings
  and compile to a flat rendition. Layering exists only through an `.icon`
  package.
- There is **no single-size icon for macOS in the catalog** either: the
  `"platform": "macos"` key is rejected ("Unknown platform value macos", and no
  icns/car emitted); single-size is an iOS/tvOS/watchOS behavior, macOS keeps
  its per-size ladder (which the `.icon` replaces wholesale).
- A `.icon` package behaves as its own actool document: passing one inside an
  `.xcassets` to the CLI finds no matching icon — the file is referenced
  directly, at the top of the Resources phase like any catalog.
- A catalog's rendition demands exact pixels: a macOS ladder PNG that is not
  `size × scale` fails ("icon_512.png is 1024x1024 but should be 512x512").
- Groups cap at four; each is one depth plane carrying `layers`, `shadow`
  (kind neutral, opacity) and `translucency` (enabled, value). Layers carry
  `name`, `image-name`, `fill`, `glass`, `blend-mode`, `position`
  (scale + translation-in-points). The per-appearance `*-specializations` keys
  are undocumented; Apple says author those with Icon Composer, not by hand.
- Dark and tinted variants of a flat icon stay valid in an `.appiconset`
  (`appearances: [{appearance: luminosity, value: dark|tinted}]`, single-size
  entries carrying no `scale` key): dark wants a transparent background, tinted
  a grayscale image. Under an `.icon` the system derives them, so none are
  authored here.
- Numeric safe areas for the icon grid are not published; the grids live in
  the Apple Design Resources templates and Icon Composer. Keep primary content
  centered and clear of the corners the mask crops.