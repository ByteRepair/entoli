# Windows

The detail behind "Windows" in
`packages/entoli_integrations/lib/AGENTS.md` — the Global System Media
Transport Controls over C++/WinRT, and `PlatformThread`. Read it when changing
the Windows plugin or its music.

## Windows

**The music player is the Global System Media Transport Controls**, a C++/WinRT
plugin half over `pigeons/windows_music.dart`, which generates C++ beside the
Dart (`windows/music/`, under the namespace `entoli_integrations::windows_music`
so a later contract's helpers do not clash). Whichever app has a media session,
the one playing first, else the one Windows calls current; the app is named by
`AppInfo` where its AUMID has one. A timeline's position is as of its last
update, which a playing app need not refresh, so the time since is added. No
library is shared, so nothing is searched or played by name, and no permission
is asked.

A WinRT `.get()` may not block the UI's single-threaded apartment, so
`PlatformThread` runs each call on a thread of its own in the multithreaded
apartment and posts the reply back to the top-level window, whose proc
delegate answers the channel on the platform thread. The window is found per
call: plugins register before the runner parents the view. The plugin does not
take `apply_standard_settings`, which pins C++17 and turns the standard
library's exceptions off; C++/WinRT wants C++20 and both.
