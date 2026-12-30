# What the app is

About is five tiles: the icon the app is wearing beside its name and version,
who made it, a link to the repository, the privacy policy, and the libraries.
It is `about_settings.dart`, beside the keyboard shortcuts.

The version is read out of the bundle rather than written into Dart, so
pubspec's number stays the only one. `tool/prepare.sh` writes `version.json`
from pubspec's `version:` and it is declared as an asset, so every platform's
bundle carries it; Flutter writes its own `version.json` for Linux, which
overrides ours there, and on every other platform ours is the only copy.
`platform.appVersion` reads it, and composing the string is shared. It is awaited into the container in `main` beside the ABI,
so nothing in the UI waits on a future for a string; where it could not be
read the line is simply not drawn, since a version nothing depends on is not
worth failing a startup over.

The build number is not reported. It comes from the build rather than from
pubspec — which deliberately carries none, since the Android version code is
derived from the three numbers and a second one to bump is a second one to
forget. CI passes `--build-number` to every build it makes, the APKs and the
AppImage alike, and it stays in the version code and the attestation rather
than on the About page.

`package_info_plus` answers the same question and was the first version of this.
It drags `win32` into the build graph of every platform, forks `stat` on Linux
for an install time nothing shows — for one field of a file this reads
directly.

The libraries are Flutter's own `showLicensePage`, not a list kept here. The
registry already holds every package that ships, and the app adds its own
AGPL (`registerAppLicence`, the entry the welcome tour shows), the bundled
media libraries' notices (FFmpeg's LGPL text and source offer among them) and
the bundled font and voice licences to it — see "How a reply is set" in
`packages/entoli_core/lib/view/chat/widgets/AGENTS.md` and "What listens and
what speaks" in `packages/entoli_voice/lib/AGENTS.md`, both of which were written against a licence page that did not
exist yet. The bundled skills join them one entry per skill that carries its
own `LICENSE.txt`, named after the skill and read from the embedded data —
`registerBundledSkillLicences` — so the notice travels with the skill wherever
the skill is redistributed, which is what a licence like skill-creator's
Apache asks. The provider marks join them as one notice
(`registerProviderMarkNotice`).
