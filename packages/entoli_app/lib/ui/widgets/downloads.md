# A catalog of things to download

See `AGENTS.md` for the shared widgets these rows are drawn with.

There are two of them: the on-device models, text and voice, and the Linux the
agent runs commands in. They are different enough to be two catalogs — one is
models that are picked, the other is per-architecture and decides where a
command runs — and identical in everything about *downloading*. So that half
is one implementation, at both ends: `DownloadRun` fetches and `Downloads<T>`
reports, and what differs between them is hooks.

The models are one catalog because every one is an `Installable`: a text model
and a voice model each say what their row shows and how they are fetched and
deleted, so `ModelDownloads` queues either and `ModelDownloadTile` draws
either, on the On-device page (`OnDeviceSection`), a section per kind.

`Downloads<T>` in `app/downloads/downloads.dart` is the notifier both catalogs
are: the running subscriptions, the bar's state, the Cancel in the
notification, the release on dispose, and the order a delete happens in. A
catalog answers six things — its ids, how to `begin` a download, what one and
several are called (`nameOf`, `plural`, `several`), how to look again, what to
unpick, and how to erase. Held above the settings page rather than in it,
because a download outlives the page and, on Android, outlives the app being on
screen.

**Unpick, erase, then look again — in that order, and in the base class.** A
setting left naming something deleted fails later and somewhere else: voice
mode staying off with no word of why for a voice model, and the middle of a
turn for a rootfs. It was written twice, and the second copy is the one that
would have drifted.

`begin` returning null is the other rule worth naming: a distribution with no
image for this device has nothing to fetch, so the press does nothing rather
than starting a download that fails. The button that raised it is already dead,
which makes this the belt to that pair of braces.

**The bar is redrawn on every event and the notification is not.** Progress
arrives once a megabyte, and telling Android each time is a channel call, a map
encoded and a notification rebuilt through five binder calls — some fourteen
hundred of them for a rootfs, to move a bar a hundred pixels wide. So the
platform is told when what it would *say* changes: a different set of downloads,
or another whole percent. `state` still moves on every event, because that is
what the row is drawn from.

`DownloadRun` in `data/download.dart` is the other half, and the half that was
harder to have two of: the HTTP client, the throttle on how often a fetch
reports, and — the part that matters — what a **cancelled** download does. A
listener that goes away has to take the half-written directory with it, and
there is nobody left to tell about it. Each store keeps only what is its own:
the voice one loops over a model's files and puts a `.tar.bz2` through an
isolate, the rootfs one hashes the tarball on the way past and hands it to
`tar`. The hash rides on `fetch`'s `watch` sink so that checking a download
costs no second read of the file.

`CatalogTile`, `CatalogAction` and `InstalledPicker` in
`ui/widgets/catalog.dart` are the same again for what is drawn: a row with its
optional note, failure and bar; the one button that is download *or* cancel *or*
delete and never two, except an installed item that can be updated, which
draws Update beside Delete; and the field over what is installed. `CatalogAction` owns
the confirmation as well as the button: *that* deleting asks is the same for
both, while what is being agreed to is not, so each catalog passes the two
strings and nothing else. `InstalledPicker` is deliberately **not**
`ResettableDropdown`, which looks identical and means something else — there
null is "inherit what the level above says" and comes with a reset, here
it is either an answer of its own (Android) or nothing picked yet. It also owns
the one trap both pickers had spelled out separately: a value no item carries is
what `DropdownButton` asserts on, so a setting naming something since deleted
has to fall back to null.

`DownloadProgress` in `packages/entoli_core/lib/model/download.dart` is what a
store reports, and it is one type because it was the same three fields twice —
a bar reading one of them cannot tell which store filled it in.
