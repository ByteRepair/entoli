# Sync pairing notes

See `AGENTS.md` for the sync overview and `signaling/AGENTS.md` for the pairing secret.

## The pairing flows as pages

Any pairing started — a window, or a pasted or scanned code — goes to a
screen of its own, and the Sync page's controls never move for any of it:
pairing another device stays one button away on the page the whole time.
There used to be an inline status that *replaced* the controls with
"Paired." while any pairing was in flight; that made the first pairing the
last until something reset it, which is why nothing here renders the
`PairingActivity` on the list page.

- **Window host** (`PairingWindowPage`): the QR, the codes confirm, then the
  paired screen. "Pair another device" opens a fresh window *on the same
  page* — a `bool` over the page holds a spinner across the gap where
  `startPairingWindow` cancels the old activity before opening the new, so
  the page never says "Pairing cancelled." for a window it is opening.
- **Joiner** (`PairingJoinPage`): pushed by Pair (scanned or pasted), which
  does not await `pairWith` — the page starts it one post-frame in, so the
  wait it is pushed for is what is on screen. A throw with the activity still
  null (usually a code that decodes to nothing) is said and the page pops;
  otherwise the failed arm is on the page.

The two build on `_PairingStageView` — confirm, paired, failed; the
connecting arm is the hosting page's own (the window's QR; a spinner
elsewhere). `PairingJoinPage` builds its whole body with
`watching(context, flow, waitLabel)`: spinner before the activity, then the
stages, pair-another and Done wired. Back is one `_cancelOnBack` scope — the pop
contract (cancel before dispose, tree unlocked) stated once, the per-screen
verb its argument: `cancelPairing` on the joiner, `cancelPairingWindow` on the
window. "Pair another device" is both variants: the window's reopens in place;
the joiner pushes a fresh `PairingWindowPage` over itself
(`PairingWindowPage.openAnother`, the same verb the Sync page's button is).

**Every route opens the pairing card before its handshake.** A route that
ran its handshake with `activity == null` found `_note` a no-op: the
codes-matched gate paused, rendered nothing anywhere, and the pairing hung on
both ends at the same step. A test cannot catch a hang-that-renders-nothing,
and none of them did. The rule is enforced rather than assumed: the gate
(pinned by `pairingGateForTest`) refuses a *fresh* pair where the activity has
gone — the arm whose human backed out while the dial was still connecting
arrives with no screen to show codes on, and fails the handshake instead of
arming a confirmation nobody can complete, which is what had the channel and
its LivePeer leaking until some future pairing action completed the
complement.

Going back cancels through a `PopScope` rather than `dispose`: `dispose` runs
with the widget tree locked, and the activity notifier's
`ValueListenableBuilder` would otherwise be told to rebuild mid-unmount. The
paste-a-code field has a camera-scan button on the phones, Android and iOS
(`_canScan`), which opens `ScanQrPage` over the `CodeScanner` that
`entoli_scanner` binds (see `packages/entoli_scanner/lib/AGENTS.md`): the
Android manifest carries `CAMERA` and a non-required camera feature for it,
and iOS's `Info.plist` the `NSCameraUsageDescription` the permission prompt
shows.
