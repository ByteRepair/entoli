# Card scripts

A dynamic card has buttons, and a script that decides what the card shows
after each press.

The script is `ui/<name>.lua`, beside the card's `ui/<name>.xml`. It is Lua,
and defines one function:

```lua
function update(data, event)
  data.page = data.page + 1
  return data
end
```

`update = function(data, event) ... end` works too, as long as it is global.

`data` is what the card shows now. `event` is the button pressed: `event.name`
is its `on`, and `event.value` its `value`, if it has one. `update` returns
the data the card shows next, which the layout fills in as usual.

```xml
<card>
  <text>Page {page}</text>
  <button on="next">Next</button>
  <list each="sizes" as="size">
    <button on="pick" value="{size.id}">{size.name}</button>
  </list>
</card>
```

## What a script can do

Only change the card's data. It cannot reach files, the network, the app, or
the drawing, and the model is not told about a press. A list in the data is a
table numbered from 1, and comes back as a list; an empty table comes back as
an empty set of fields.

When a press changes the card's height, the app eases it to the new size, so
neither the layout nor the script animates anything.

A script that fails, runs too long, or would make the chat's card states more
than 64 KB leaves the card where it was.

## Where the state lives

What a card shows after a press is saved with the chat, so it is still there
when the chat is reopened and on a synced device. A shared chat carries it
too, unless you untick Cards when you share. In a shared chat's web page, and
in a sub-agent's transcript, the buttons still work, but nothing is saved:
open the page again and the card is back where it was shared.

Deleting a message takes the state of the cards under it with it.

A dynamic card has a reset button in its top corner, which puts it back to the
data it was shown with.

## Checked when the skill loads

A skill is skipped, with the reason, when a card's script does not parse or
defines no global `update`.

A card with buttons but no script yet still loads, so a layout can be tried
before its script is written. Pressing one of its buttons says it is not
hooked up to anything.
