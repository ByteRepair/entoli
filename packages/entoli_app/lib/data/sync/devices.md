# Sync device notes

See `AGENTS.md` for the sync overview.

## What a device is called

The sync device name is the machine's own hostname where it has one, falling
back to the first characters of the key fingerprint. A user's own name for it
wins over both. The hostname comes in as a constructor argument rather than
being read in the hub, because `Platform.localHostname` is not the answer
everywhere: on the phones it is `localhost`, so the system device name is read
through `agent_chat/device` instead (`SystemDeviceName`). Android answers
`Settings.Global device_name`, the name the user set in system settings,
falling back to `Build.MODEL`; `minSdk` is 26 and the setting has been there
since 24, so no fallback path is needed. iOS answers `UIDevice.current.name`,
which from iOS 16 is the model ("iPhone") unless the app holds Apple's
user-assigned-device-name entitlement, which it does not. The read is async
because it crosses a method channel, which is why `deviceHostname` is a
`Future<String?>` and `main` awaits it.

A name is for showing and nothing else: no token, probe, discovery reply or
key involves one. A peer's record takes the name the peer gives on every
connection until the user renames it here (`PairedDevice.renamed`), after
which the user's stands; a record from before the flag is the user's,
"localhost" aside (8.9.0's migration).

## What the Sync page can do about a peer

Connect, disconnect, revoke, and one line saying why the last dial failed.
Connect All, above the list, connects every device that is not.
`connect` words that reason once and uses it twice — the row keeps it and the
thrown exception puts the device's name on the front — because the row holding
a null while the snack bar held a sentence was the honest half going missing.
A `Future` handed to `onPressed` is dropped and its failure is unhandled, so
every one of those buttons goes through a catch that reports.

Revoking asks first, and says what it does not do: the other device keeps this
one until somebody revokes there too.

**The row is the device's page's way in.** Clicking a paired device's row
pushes `PairedDevicePage` — the record as this device holds it (the name, the
connection, when it was last reached and on which address, when it was
paired), a rename beside the name, and under all of it the two fingerprints a
pair exists to compare: the peer's, read off the record itself
(`PairedDevice.fingerprint`, which asks `SyncIdentity.fingerprintOf` — both
codes come from one function), and this device's own
labelled "This device". That is where the fingerprint belongs in the
interface and is the only place it is drawn — the Sync page itself carries
none. The point of a fingerprint is two displays agreeing, and this is a page
where one finally has a pair: "Device fingerprint" here against "This
device" *on the other device*. The paragraph under both codes says what they
are (public, naming a key, granting nothing — connecting still needs the
pairing code) and asks the comparison, which no bare hex row on a list could.
`rename` is the registry's verb, one-sided like every name in it: it replaces
the record (`PairedDevice.withName` on both registry implementations — the
name is final on it) and `SyncPeers.renamed` moves the name through the
status without touching whatever the connection earned. A peer's name is
said from one book on every surface, and the surfaces *read* it rather than
hold it: the row sees the `PeerState` the write updated, the chat page's
driven line derives from that same state (`SyncHub.rename` re-runs
`_refreshDriven` — no control change to hang a follow-on on), and the
mirrors' Remotes rows derive theirs at every `PairedChats.relist`.
`MirrorChat.deviceName` and `LivePeer.deviceName` both survive as
establish-time fallbacks for a device gone missing from the book, which is
why neither had to grow a second writer. Before this rename work, the row
showed the new name while the driven line and the Remotes rows kept the old
one until a reconnect.
Connect and disconnect live on the row and on the page — the row keeps them
on sight of the list, the page beside the status they act on (one being
connected to has Cancel), and every one goes through one `catchAndSay` beside `say`: a
sync verb's future nobody awaits, caught and reported, the mounted check on
the report. Revoke
is on both, asking first through one shared dialog (`confirmRevokeDevice`),
which owns the revoke's failure the same way; confirming from the page pops
it, leaving nothing for it to stand in for.

**A peer's settings are a page of their own.** `PairedDeviceSettingsPage`
(`ui/settings/paired_device_settings_page.dart`), opened by
`openPairedDeviceSettings` from the Settings entry on `PairedDevicePage` — a
route rather than an import because the settings pages it builds reach back to
that page. It lists the app-level categories that sync (General, LLMs, Images,
Memory) and draws each at the device's origin, under `_atDevice`'s
`pairedSettingsOriginProvider` override: what the device shares is changed
from here and sent to it, what it keeps to itself is greyed, and a key that
never leaves it is not drawn. A change the device is away to take says so.
