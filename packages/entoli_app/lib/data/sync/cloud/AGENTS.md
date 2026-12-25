# Sync iCloud notes

See `../AGENTS.md` for the sync overview.

## Meeting through iCloud

`CloudSync` (`cloud/cloud_sync.dart`, with `CloudDialer` swapping the SDP) is
the user's own devices pairing with no code and dialling each other from
anywhere, over notes in their iCloud account: the core's `CloudBoard`, which `entoli_cloud` is on an Apple build
signed for it and nothing is elsewhere. Off with Enable iCloud Sync, an
advanced setting, on by default and drawn only where there is a board.

**A device leaves a card** (`DeviceCard`): its identity's public key, an
X25519 exchange key derived from the identity seed under its own label and
then through libsodium's `crypto_box` seed derivation, a signature by the
identity key over it, its name and the day. Reading another's card pairs with
it: both sides derive the same secret with `crypto_kx`, the lower device id as
the client and the key both take the client's sending one, so there are no
codes to compare: being in the account is the proof. A pair that has a secret
keeps it. A card a month old is a device that is gone, so nothing pairs with
it, and a running device renews its own daily.

**A device paired this way cannot be unpaired or renamed while iCloud Sync is
on** (`SyncHub.cloudKeeps`): the Sync page draws neither for it. The record's
`viaCloud` says which those are, so a pair made by hand is the user's own.

**Unpairing holds.** The registry keeps the ids the user unpaired, and their
cards are passed over until that device is paired with by hand.

**A dial over the board** is an offer left for a device, which answers with a
note of its own. The other device hears by push, the dialler by push or by
looking every 5s for 45, and the dialler clears both away. The handshake still
runs on the pair's secret, so a note nobody in the pair wrote goes nowhere.

**Only a press of Connect wakes a phone.** Its card says it sleeps, and
automatic dials leave one that does alone, or a Mac would wake a phone in a
pocket every five minutes. CloudKit's push is for the whole database, so a
dial between two Macs wakes the phones too: one left unanswered is not
repeated unasked for an hour, unless that device dials meanwhile or the user
comes back to the app. iOS gives a woken app about half a minute, and a Live
Activity cannot be started from there, so Keep connected off screen has
nothing to hold a connection made that way with.
