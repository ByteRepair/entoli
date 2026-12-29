# The chip row and its motion

See `AGENTS.md` for the section index.

`floating_position.dart` and `chip_row.dart` are the empty-chat screen's two
animation mechanisms, and anything else that wants the same motion reaches for
them rather than re-deriving it. `FloatingPosition` is a child of a `Wrap`
whose painted position glides to wherever the wrap next puts it, because the
wrap moves children by rewriting `WrapParentData.offset` after `layout()` and
asks nothing of a child whose constraints did not change — so the render object
reads the new slot in `paint`, where it is already written, and paints at the
offset it is catching up to, starting a glide when the slot moved and none is
running. One fixed deadline per run, each frame closing the same eased share of
what remains: a target that keeps moving (a neighbour's slot growing frame by
frame) is chased smoothly and landed on exactly, not crawled after, and one
pushed onto the next line travels there instead of teleporting. Hit-testing and
paint transforms follow the painted offset, so a tap lands where the chip is
shown.

`ChipRow` is the row over it: a centred `Wrap` that animates a change of set
per entry rather than swapping the row whole. It diffs the desired entries
against what is on screen, holds a removed entry for the 180 ms its shrink
runs (by identity, so a key back mid-exit revives it in place rather than
being vanished by a removal scheduled for the instance it replaced), and
grows every kept or arriving entry's slot through `_EnterExit` — the slot's
width and the child's scale and opacity are the one tween, so painted size
always equals slot size and what appears from nothing is the chip itself.
A row is grown into on first build, not shown settled. `settled` is the caller's
say-so otherwise: it is snapshot at the row's own first build, so the entries
the row is created with are shown at full size and everything arriving after
animates — how a screen the user arrives on opens without motion while every
change after it keeps the one rule. The row's own height is part of the same
motion: an `AnimatedSize` over the `Wrap` glides a change of line count — a
badge pushed onto a new line, or a line collapsing — where the column below
used to snap with it.

`ToggleChip` (`toggle_chip.dart`) is the chip such a row holds where the
user ticks things on and off: a leading mark in the label (a `ChoiceChip`
paints its check over the avatar slot), then a name, inside an `AnimatedSize`
so the check's growth is a width change the row re-flows along with. The
start page's `ProjectBadge`s are one, and so are the Add provider page's
filters.
