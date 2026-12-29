# The macOS half

## Why no sandbox

The one thing this platform was not going to get for free is App Sandbox. The
agent's contract is commands on the machine, exec'd with `Process.start` —
`bash`, `git`, whatever the user has. Under App Sandbox that entitlement soup
must all be written down before the first launch, and nothing about it can be
requested as the agent asks: entitlements live in the code signature, widening
the sandbox at runtime means re-signing, and a denied path is a failed
`Operation not permitted`, not a dialog — Powerbox grants exist only where the
app itself asks with an open panel first. Sandbox or not is therefore the
decision the rest follows, and it came out unsandboxed, which is also what
every agent that ships runs on a Mac does: the app is not sandboxed; the
permissions are the app's own approvals; the OS-level isolation anyone has is
a per-command child sandbox built by the helper. That third is Seatbelt:
`SeatbeltSandboxHelper` (`packages/entoli_shell/lib/seatbelt.dart`) prefixes each confined
command with `/usr/bin/sandbox-exec` and a profile of the turn's grant, in the
slot `HostTerminal.driverFor` keeps for Linux's Landlock helper. The profile
also closes the network but for localhost, signals past the command's own
processes, and the ways to have something outside do the work: opening or
scripting an app, a launchd job, a unix socket outside the grant but for the
user's key agents', and a tmux, screen, zellij or Emacs server's inside it.
`sandbox-exec` is deprecated and still works; it is probed once, and where it will not apply a
profile a confined command is not run. A Mac App Store build, being under App
Sandbox, could not apply a second profile, and would be `appSandbox` the way
the phones are.

## The entitlements

See `Runner/AGENTS.md` — DebugProfile, Release and iCloud entitlements, the
deployment target and FoundationModels weak-linking. Read it when changing
signing entitlements or the deployment target.

## What a command runs on

The host, and that is all. No proot — W^X is Android's problem and the bundled
tools are that platform's answer to it — and no rootfs: `deviceAbi` answers
null here, which is what hides the Terminal
page's catalog. A macOS turn is a Linux-desktop-with-no-Linux-installed turn:
`LocalShell`'s host driver, the machine's real `HOME`, the user's own tools on
PATH. The login-PATH capture covers it the same way (`$SHELL` as a login
shell, macOS's zsh on the list).

The `verifier-setup` skill is the one thing that installs onto this host rather
than into the app: Homebrew's `esbmc` and make, linked into
`<cacheDir>/tools/bin`. Homebrew itself is the user's to install, its installer
wanting sudo; see "The startup tools" in
`packages/entoli_app/lib/data/local/AGENTS.md`.

## The menu bar

The app's menus — `appMenus`, see "The menu bar" in
`packages/entoli_app/lib/ui/AGENTS.md` — are `entoli_menu`'s SwiftUI commands,
added to what macOS puts in the menu bar itself. The first menu is the app's,
titled by macOS with the app's name. About opens Settings > About rather than
the standard panel, so it is the page iPadOS's About opens as well.

Because the bar is always there, the sidebar does not draw Profile,
Marketplace and Settings — `menuBarAlwaysShown` is true here alone.

Window tabbing is off (`NSWindow.allowsAutomaticWindowTabbing`, in
`applicationWillFinishLaunching`): the app has one window, and AppKit would
otherwise add Show Tab Bar and Show All Tabs to the View menu.

The SwiftUI traps the commands work around are in
`packages/entoli_menu/lib/AGENTS.md`.

## The SwiftUI host

See `Runner/AGENTS.md` — `Launch`, `EntoliApp`, the delegate, the engine and
the window. Read it when changing the Runner's SwiftUI entry or app delegate.

## Shortcuts

See `shortcuts.md` — the App Intents, `IntentBridge`, the Dart action boundary
and what a shortcut may do. Read it when changing Shortcuts, Siri or App
Intents.

## Closing the window during a turn

See `Runner/AGENTS.md` — `TurnHold`, `applicationShouldTerminateAfterLastWindowClosed`
and `AppDelegate.quitIfUnwatched`. Read it when changing quitting, window close
or background holds.

## Waking for a trigger

See `waking.md` — `reminders.json` to launchd jobs, the wake job, the hidden
wake session and the prune. Read it when changing trigger scheduling, launchd
or wake launches.

## The model host

See `model-host.md` — the `entoli-models` helper bundle, its socket, lifecycle
and quit path. Read it when changing on-device models on macOS or the model
host process.

## What is absent, and honestly so

No llama.cpp: the bundled server is built for Android and Linux. The
on-device text models here are MLX's, as on iOS — `MlxEngine`, on macOS 27
where the build links `EntoliMLX` (`tool/apple/mlx/build.sh`, which this
Runner now needs before it links at all). The channels are iOS's own
`AppleFmChannel.swift` and `MlxChannel.swift`, compiled into this Runner by
reference, the second registered only in the model host; below 27 the
handshake answers `mlx: false`, `createLocalEngine` answers `NoLocalEngine`
and the On-device page holds only the voice downloads. See "The MLX models"
in `ios/AGENTS.md`.

The keyring is the file fallback (`KeyringSecretStore` probes a Secret Service
through the session bus, which macOS does not run) and says nothing different
from an absence; nothing crashes over either. Triggers, by contrast, are all
here now — see "Waking for a trigger" below.

## Voice mode

See `Runner/AGENTS.md` — `VoiceChannel.swift`, Apple's engines versus sherpa,
and the microphone prompts. Read it when changing voice on macOS.

## The icon

`Runner/entoli.icon` is the app icon's Icon Composer package — the layered
format iOS 26 and macOS 26 render as Liquid Glass — one package for both
platforms (`ios/Runner/entoli.icon` carries the same files, its `AGENTS.md`
pointing here), its layers (the background and each foreground element
separately) generated from `packages/entoli_app/assets/icons/cookie.svg` with
the squircle mask, sheen and shadows left for the system: square layers only,
the glass look is composed by the OS on top. The format's rules, the wiring and
what was verified from where live in `Runner/entoli.icon/AGENTS.md`. The
`prompt` icon has no macOS copy, the way it has no Linux or Windows one.

## The DMG

macOS builds on this host natively: `flutter build macos`, packaged by
`tool/macos/make-dmg.sh build/macos/Build/Products/Release/Entoli.app dist/entoli.dmg`.
See "The entitlements" above for the entitlements and signing.

See `dmg.md` — `make-dmg.sh`, signing and notarization, hardened runtime
prompts and the window layout. Read it when changing macOS packaging or release
signing.

## Self-update

The release asset this platform updates itself from is the DMG: the check
mounts it for the `Entoli.app` inside, `ditto`s that beside the running
bundle — the engine directory checked non-empty first, since a swap is the
whole of the app — and swaps the two with one `renamex_np(RENAME_SWAP)`, so
there is no moment with no app at the path; two renames are the fallback
where the swap is refused, the old put back if the second fails. The aside
stays for the stale sweep a day later, which sweeps nothing while the bundle's
own path is missing. The only permission it takes is writability of the
directory the app sits in, which is what a drag-install needs too; a bundle
whose directory cannot be written — a mounted image, a translocated copy, a
non-admin `/Applications` — checks nothing, as does a trigger's wake
(`ENTOLI_WAKE`), which quits before a download could finish.
See "Putting the update in place" in
`packages/entoli_app/lib/core/platform/AGENTS.md`.

## Tests on this host

The suite runs real processes through the host's real shell, so a macOS host
fails fifteen tests before this branch does anything: the recorder
registration (`LinuxRecorder` is Linux's registration), the skills install's
chmod acquire-and-release (the guard is off for macOS deliberately), and the
whole persistent-shell session contract. They are the host's answer, not
regressions, and CI on Linux is what gates the branch. Everything else, and
everything the harness fakes, passes here.
