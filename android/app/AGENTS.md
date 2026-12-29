# The Android app module

The `android/app` module: its build configuration, manifest and resources,
the icon it ships and the debug build's own label and vectors. See
`../AGENTS.md` for the Android overview.

## The app icon

One icon, the cookie, in the Deep sunset palette: dark blue top left through
cyan to a deeper blue, sunset pink climbing from the two bottom corners, a
white blob and a deep blue prompt. It exists several times over, because each
platform wants its own form and they are checked in rather than built:
`packages/entoli_app/assets/icons/cookie.svg` is what the app draws (`AppMark`)
and the source of every other copy, `mipmap-anydpi-v26/ic_cookie.xml` names the
Android adaptive layers — `drawable/ic_cookie_bg` and `drawable/ic_cookie_fg`,
the `drawable-*/dpi/ic_cookie_{bg,fg}.png` rasters rendered from `cookie.svg`
by `resvg` (`bg` is the gradient, corner glows and sheen alone, `fg` the blob
and prompt glyphs with their drop shadows, at the five adaptive sizes) — and
`drawable/ic_cookie_monochrome` is the flat silhouette. Android reads no SVG,
so its copies are the same path data as a vector drawable, and editing one
means editing all of them — there is no generator; an artwork edit means
re-rendering the rasters the same way, the SVG filters a vector drawable cannot
carry being why they are rasters. The Apples' copy is one Icon Composer package
for both platforms: `entoli.icon` under `macos/Runner/`, the Liquid Glass
layers, with `ios/Runner/entoli.icon` carrying the same files and its
`AGENTS.md` pointing into it. The monochrome layer stays a flat silhouette, a
themed icon being a tinted one; the debug build keeps its black vectors through
its own `mipmap-anydpi-v26/ic_cookie.xml`.

`tool/icons/cookie-512.png` is the SVG rendered at 512 as it stands, squircle
`clip-path` and all: the AppImage installs it and `tool/windows/make-ico.py`
renders the Windows ico from it. See "The Linux AppImage" in `tool/linux/AGENTS.md`
and "The icon" in `windows/AGENTS.md`.

`minSdk` is pinned to 26 rather than following `flutter.minSdkVersion`, which
is 24. Adaptive icons start at 26; below it every icon needs a full set of
rasters at five densities as well, which was ten files existing only for
Android 7.x. Pinning it is also what let the pre-Lollipop
`drawable/launch_background.xml` go — the `-v21` one it shadowed reads the
theme background instead of hardcoding white, so the splash follows dark mode.

The monochrome layer is not decoration: a themed icon is the silhouette tinted
from the wallpaper, so an icon whose meaning lives in its colour has none there.
`AgentService`'s status bar icon is the same monochrome layer.

`<application android:icon>` points at `@mipmap/ic_cookie` rather than a copy
under a name of its own — the app-info icon then gets the adaptive form too,
and there is one fewer image to keep in step.

`MainActivity` is the one launcher entry, and an explicit intent names it.

### The debug build's own

A debug build installs beside a release one — its application id is suffixed
`.debug` — and until this landed the two were the same Deep sunset cookie under
the same name, which makes the pair unusable for the one thing installing both
is for. So `src/debug/` overrides the label and the artwork: `@string/app_name`
is `Entoli (Debug)` there, and three drawables are the same paths with the
colours turned black.

**The black copies are checked in, not tinted at build time.** A `tint` is one
colour over the whole layer, and the icon is a white cookie with the surface
and the glyph showing through it as the field behind and the prompt on top, so
tinting flattens it to a blob. Routing the two colours through a `@color` the
debug source set overrode would have worked; checked-in copies are what the
rest of this section already does, and the cost is the same one — the paths are
duplicated, and editing the artwork means editing both.

The monochrome layers are shared as they are, being a single colour already —
so on a launcher with themed icons on, the two installs are the same silhouette
again and only the name tells them apart. That is the one case this does not
fix.

`appTitle` in `packages/entoli_core/lib/view/theme.dart` is the Dart half: the
app's identity written where the platform's copy cannot be read. It is not a
second signal — `MaterialApp.title` *replaces* the launcher label in Android's
recents, so without it a debug build would name itself "Entoli" there whatever
`@string/app_name` said. `_AppBrand` reads it too, so the bar over an empty pane
is not the one place left saying "Entoli"; it is `Flexible` now because the name
is no longer a fixed width and the slot is a phone's toolbar. Linux is left
alone: `my_application.cc` hardcodes the window title, `MaterialApp.title` does
nothing on GTK, and there is no second install to tell apart. Profile builds
have no `res/` of their own and so carry the release name and artwork.
