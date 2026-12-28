# What the sandbox takes

**What the sandbox takes on Linux** is 6.12, whose Landlock (ABI 6) scopes
signals, and unprivileged user namespaces: Landlock's network rules name ports
and not addresses, so localhost alone is a network namespace of the command's
own (`landlock.dart`). Older kernels are not supported, and Ubuntu 24.04 and
later refuse the namespaces unless
`kernel.apparmor_restrict_unprivileged_userns` is 0. There the command is not
run, and says why. Path sockets are outside Landlock's reach, so the helper
hides the ones something listens on that would run a command for whoever asks
(`hide_brokers`). CI lifts the restriction, so the helper's tests run there
and fail, rather than skip, where it does not work.

**What the sandbox takes on Windows** is MXC's ProcessContainer, whose host
support comes with Windows 11 24H2 and 25H2's 2026 PSEC updates. `wxc-exec.exe`
is Microsoft's executor rebuilt without its telemetry routing by
`ByteRepair/windows-sandbox`; the app's build fetches that repo's latest
release (`tool/windows/fetch-sandbox.ps1` in the root repo) and ships it beside
`entoli.exe`. `WindowsSandboxHelper` writes one MXC request JSON per command —
writes only the grant, reads over the user's profile folders, localhost alone
unless `network`, the environment layered over the profile block MXC builds —
and prefixes the shell argv with `wxc-exec.exe <policy> --`. The policy sits in
the system temp, carries the command's environment, and is removed when the run
ends (`ReleasingSandboxHelper`). Windows has no
`setsid` and no Ctrl-C: a stop or timeout is `taskkill /T /F` on `wxc-exec.exe`,
whose job (`KILL_ON_JOB_CLOSE`) ends the tree. A host the probe (`wxc-exec
--probe`) answers no to stays `Confinement.none`, and the Terminal page keeps
saying sandboxing is unavailable.
