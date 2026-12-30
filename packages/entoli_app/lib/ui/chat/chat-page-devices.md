# Paired devices on the new-chat screen

The device picker under the badges, and the bar's way into the devices list.
The badges themselves are in `chat-page-badges.md`.

**Where the next chat is made** is the new-chat screen's own, wherever the
combined project view folded a project's copies into one badge:
`NewChatDevicePicker` (`new_chat_device.dart`) sits centered under the badges,
only in that view, only on that screen, and only while one of the group's other
devices is up to make the chat on — a project on this device alone, or whose
devices are all away, says nothing. It opens and closes through an `Unfold`, so
its height eases rather than snapping and the chips around it move with it. A
chip saying "On Desktop" or "On this device" opens a checked menu of the group's
`places` (a device that is away listed and disabled), and a project only an up
paired device has is a plain label saying which, with nothing to pick. The pick
is `NewChatSession.place`, not `selectedProjectProvider`: combined view holds
the selection to the group's `home` (`placeSelectedProjectProvider`), so the
only place for a per-chat device is the screen that makes the chat. Changing the
project badge — or picking the group again in the switcher, which `ProjectPicks`
counts every pick for — resets the place to the group's home; a chosen device
that goes away, or whose copy leaves the listing, puts the place on a copy the
group has that is online (this device's where there is one). `send` starts the
chat on the place, so the question, the starters, the composer's device and the
settings all follow it. **Voice mode is this device's** — a mirror's voice is
its home device's — so the composer's voice button and the Voice Mode command
are both off where the chat runs elsewhere: the command reads the place through
`NewChatDraft`, the screen's place and settings together, which is null while
that screen is not up.

In the new-chat screen's bar, **`SyncIndicator`** is a devices icon carrying a
dot for whether any paired device is connected, and opens the
**`DevicesDrawer`**: those devices, to connect and disconnect, over a button to
Settings > Sync. With none paired it is not there. A device's row
(`PairedDeviceRow`) and Connect All (`connectAllProvider`) are that page's own.
