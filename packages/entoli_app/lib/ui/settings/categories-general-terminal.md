# General, Update and Terminal

## General

**General** is the app itself: **Appearance** — Light, Dark or Auto, and the
switch that puts the new-chat screen's command chips on it, and the one that
puts the chapter rail's button in a narrow chat's title bar; the palette is the
design rather than a setting (see "What the settings page can change about it")
— the environment, and deleting every chat.

## Update

**Update** is the app keeping itself current: shown exactly where the platform
half exists — Linux, Windows, macOS — and absent everywhere else without a
word, since a phone reaches its newest build by means the row would only stand
in front of. Two switches: Automatically update, which does the check, and
Update indicators, which shows its progress notice at the top of the app and is
dead while Automatically update is off. What the check then does is the platform
side's (see "Putting the update in place" in
`packages/entoli_app/lib/core/platform/AGENTS.md`), so the rows' own story is
one line: newer release, downloaded and put in place of this build.

## Terminal

**Terminal** is where commands run — Android itself, or a Linux downloaded from
the catalog under it; a category of its own for the reason Voice is one, and
drawn on every platform, where it says that installing one is Android's. Its
sections are the **Driver** picker, a **status card**, and the default
project's **Permissions** with the Sandbox switch under them — moved there from
LLMs, beside what they govern. The card is the one place the sandbox policy is
shown: the picker's options name the environment and nothing more, and the
switches elsewhere say only "Sandbox". It reads two things, the picked driver's
`Confinement` and the default project's switch, and says one of three sentences
— no support, supported but off, enforced — and it is drawn whatever the
driver. Every other sandbox control is drawn only where `Project.sandboxed`
says the project's device enforces one — this device's picked `Confinement`, or
the paired device's own answer (see "A paired device's project, while it is
open" in `packages/entoli_app/lib/data/sync/mirroring.md`): the switch and its
grants on the Terminal, project and chat pages, and a rule's sandbox questions
— what it can write to, and network access — with what its row says of them.
The phones, a Linux guest and a Windows build without MXC support see none of
them, since none would change anything; a rule synced from a machine that does
keeps its folders and network grant when edited here, the form not asking
rather than resetting. The rules (`PermissionRulesSection`) and the Sandbox
switch with its grants (`SandboxSettings`) take the level they show, so a
project's page draws the same at its own, where each switch inherits the
default project's until set.
