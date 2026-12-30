# Who enforces the sandbox

See "Approvals in detail" in `approvals.md`. Which terminal environment
enforces the sandbox, the ruleset each enforces, and the `sandbox` switch.

**The rules are policy; the terminal environment enforces them or says it
does not.** The rules, their sandbox half and the switch below are set
globally and per project whatever runs the commands, and they stay set when
the environment changes. The approval half is the app's own gate and holds
everywhere, the classifier with it; the sandbox half is the driver's to
enforce, and a host desktop can (their `sandboxHelper`): Linux's under
Landlock (`packages/entoli_shell/lib/landlock.dart`), macOS's under Seatbelt's
`sandbox-exec` (`packages/entoli_shell/lib/seatbelt.dart`) and Windows's under
MXC's ProcessContainer (`packages/entoli_shell/lib/windows_sandbox.dart`, the
executor `wxc-exec.exe` built with its telemetry removed by
`ByteRepair/windows-sandbox`) — a phone needs none, its app sandbox being the
OS's. Each is the same ruleset — read everywhere, write only the grant, reach
localhost alone unless `CommandSandbox.network`, signal only its own processes,
and use nothing outside that would act for it — and none changes a live one:
every confined command is its own subshell with a profile built from that
command's `CommandSandbox`, which is how a grant made mid-chat reaches the next
command. Seatbelt matches the path the kernel resolved, so its helper resolves
symlinks (`/tmp`, `/var`) before granting, and passes the paths as `-D`
parameters so no directory name is ever SBPL source. Windows asks its host
once, with `wxc-exec --probe`, whether the build runs the sandbox at all; a
host without MXC's PSEC updates stays `Confinement.none`. Every environment
declares which it is as a
`Confinement` (`packages/entoli_core/lib/model/confinement.dart`), and the
Terminal page's status card says whether the picked one enforces; where it
does not, the sandbox's controls are not drawn. A new enforcer
is a new `SandboxHelper` and a `Confinement` that says so — not a change to the
rules.

The sandbox itself is a setting, `sandbox` in `project.json` and in a chat's
`meta.json`: the default project's is the app's answer, a project's own
overrides it, a chat's own overrides that, and unset is on.
Off, the gate's sandbox is null for the whole turn and its sub-agents, and
`auto` judges every command the parse cannot prove reads only, as it does
where no helper is there.
