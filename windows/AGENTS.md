# Windows

`flutter build windows` produces a directory that moves together — the exe
resolves flutter_windows.dll and the plugin DLLs beside itself and finds the
Dart assets in `data\` beside those — and the installer is what turns it into
one file. The runner is Flutter's generated template
(`flutter create --platforms=windows`, runnable on any host), with the two
names it hardcodes changed: `BINARY_NAME "entoli"` in `windows/CMakeLists.txt`
is what makes the build `entoli.exe` — the app's name, not the package's, the
name the release assets carry — and `main.cpp`'s `window.Create(L"Entoli")`
with `Runner.rc`'s strings say Entoli everywhere else a user looks at a name.

This platform does not run on the Mac the rest of the work happens on: the
build and the installer are CI's (`release-build.yml`'s `windows` job,
`windows-latest`), and any change to either is a push and a run. The runner
image carries Visual Studio and the .NET SDK, so neither needs installing;
the job is `./.github/actions/flutter-setup`, a `flutter build windows`, and
the packaging script — every job that touches Dart sharing the same setup.

## The MSI

The packaging is `tool/windows/make-msi.ps1`, not a workflow step, and it
takes a bundle and an output path, the way `make-appimage.sh` and
`make-dmg.sh` do — plus one thing their signatures lack, `-Version`, the
number the package reports to Add/Remove Programs and what a later installer
installs over: pubspec stays the version job's to read, and the script
refuses a bundle with no `entoli.exe` in it.

`tool/windows/entoli.wxs` is the authoring. `Files Include="$(BundlePath)\**"`
harvests the bundle whole (the exe, the DLLs, `data\` and whatever a later
build adds to the directory), into `ProgramFiles6432Folder\Entoli` — Program
Files on an x64 machine, and the shortcut targets `[INSTALLFOLDER]entoli.exe`
there. `BundlePath` is the absolute path make-msi.ps1 resolves the bundle to,
the fully-qualified pattern the WiX docs recommend over a relative one: a
relative pattern over a bind path resolved to nothing once, and WIX8600
grades a zero-file harvest a warning the build would have shipped green.
The tripwire after it is that failure's: the MSI must carry `entoli.exe` as
a File row or make-msi.ps1 throws. The cabinet embeds (`MediaTemplate
EmbedCab="yes"`): an external one is a second file beside the MSI, present
where it was built and gone when a release carries the MSI alone — the size
check is that regression's tripwire.

**What an uninstall removes and what it keeps.** The installer removes what
its tables hold: the Program Files folder, the Start Menu shortcut, the key
path in `HKLM\Software\ByteRepair\Entoli` — and it keeps everything the app
made while running, all of it outside the tables: the data directory and the
voice cache survive it, the way an update does. A release that moves
anything under the data directory answers by a migration instead. The
**UpgradeCode is the identity of every install to come**: an installer built
later finds this one and replaces it, one built sooner refuses in its name's
sake, and one carrying a different UpgradeCode is a different app Windows
uninstalls beside, not over — it is never re-generated, like the Android
keystore, and neither is the shortcut component's GUID below: the two are
every GUID `entoli.wxs` holds. The shortcut component
keys on a registry value under `Software\ByteRepair\Entoli` in HKLM, the
key path being what a component that installs no file keys on. WiX 7 is the
dotnet tool the script installs, pinned, and its EULA is accepted per
invocation: the Open Source Maintenance Fee is an organization's to pay, not
an open-source release's.

## The icon

`tool/windows/make-ico.py` renders `windows/runner/resources/app_icon.ico`
from `tool/icons/cookie-512.png` — the default icon already rendered, the same
image the AppImage installs — with the stdlib alone, no Pillow and no
package manager: it decodes the PNG, box-averages down to seven sizes, and
writes the BMP layers an ICO has carried since forever. One file is both the
exe's icon and the window's, `Runner.rc` binding the ico by name.

## What is absent, and honestly so

**No model server.** The build is like macOS's: `createLocalEngine` answers
`NoLocalEngine` here, and the On-device page holds only the voice
downloads; a
`llama-server` for Windows is native work not started. **The shell is the
machine's own.** No rootfs, no proot, no bundled git: commands run with what
the machine has, and where a Linux command would be parsed, Windows commands
are escalated, not parsed. The `verifier-setup` skill's script runs in the
bash that exists, Git-for-Windows', and installs no make. **The data directory is
`%USERPROFILE%\.config\entoli`**, the desktop default's shape — the
cache's `%LOCALAPPDATA%\entoli\Cache`, and `$ENTOLI_CONFIG` over
both. **Nothing signs it.** Like the DMG, the first run of both the installer
and the app goes through SmartScreen's Run anyway until a code-signing
certificate exists; the MSI's signing and the DMG's grow together. **The
dialogs are WixUI_Minimal's.** One welcome screen carrying the AGPL off the
repo's `LICENSE` — the Install button that follows it is where the user
commits — then the progress and the finish; what is absent from it is
WixUI_InstallDir's directory-choosing page, the install being to Program
Files and nowhere else a person sets.

## Self-update

A running exe cannot be renamed under itself, so the update is the MSI run:
at startup the app downloads `entoli-installer.msi` into the cache, named per
process (`updates\<pid>-entoli-installer.msi`) so two running copies never
arm the same file, and arms a detached PowerShell that waits for this process
to exit, then starts `msiexec /i "<that msi>" /qn /norestart /l*v
"updates\msi.log"` under `Start-Process -Verb RunAs` — the UAC prompt the
user answers on the way out. The paths carry their own double quotes because
`-ArgumentList` is joined with bare spaces, and a profile path with a space
in it is two arguments otherwise; the verbose log is the only trace an
unattended install that failed leaves. RunAs is load-bearing, not
decorative: silent mode suppresses the elevation prompt itself, and a
per-machine install that cannot ask fails with "insufficient privileges" and
nothing to say so. A declined prompt is a no-op the next launch's check
retries. The next start is the upgraded install, reached through the same
UpgradeCode and so this installer replacing its own prior work —
`AllowSameVersionUpgrades` included, so a rebuild of one version replaces
rather than installs beside. Only the installed exe checks: one that is not
under `%ProgramFiles%\Entoli` (a `flutter run`, a copied Release folder)
would install an MSI over a folder it is not running from. See "The
automatic update" in the root notes.

## Cephalon

Cephalon's native half is `packages/entoli_cephalon/windows/`, one class per
concern behind `EntoliCephalonPlugin`, which only routes the pigeon contract.
Desktop points are physical pixels over the monitor's scale, the runner being
per-monitor DPI aware (`displays.h`). The plugin's timers and hotkey run on
message-only windows of its own, since the app's timer ids are not ours.

**Entoli is never seen and never acted on.** The bar and the ghost carry
`WDA_EXCLUDEFROMCAPTURE`, which GDI capture honours, and the ghost is drawn
into each picture instead. Every pointer target is found with this process's
windows skipped; a point over only Entoli fails with `ownWindow`. Input tries
UI Automation, then `PostMessage` to the window under the point, and only then
`SendInput`, which moves the real pointer and puts it back after. Not built by
CI and not yet compiled.
