# Cards

A card is a small view drawn in the chat under a tool call: a forecast, an
agenda, a timer, a list of search results. It shows the user a result at a
glance instead of as text.

## How it works

A tool result has two parts:

- **The output**, which the model reads.
- **The card**, which the user sees. The model never reads it.

The model does read one line after the output saying a card is on screen.
Without that line it repeats the result in its reply, because as far as it
knows the user has not seen it.

A card is stored with the result in the chat's log, so it draws again when
the chat is reopened, on a synced device and in a shared chat's web page.
It is stored as data, not as a picture: a kind, a version and some JSON. The
app looks up a renderer for the kind and draws it. A skill's card also
carries its layout, and is drawn from that instead.

A card is drawn only when:

- the call succeeded, and
- this build of the app has a renderer for the card's kind and version, or
  the card carries a layout that parses.

Otherwise the chat shows the call's usual label, as if there were no card.

## Static and dynamic cards

A card shows the data it was made with. It does not fetch anything or update
itself later. It can still have parts that open and close, and links that
open. The app's own timer card counts down.

A skill's card can also be dynamic: it has buttons, and a script that decides
what the card shows after each press. What it shows is saved in the chat and
synced, and a reset button puts it back to how it was shown. See
[scripts.md](scripts.md).

## The cards the app ships

| Card    | Kind               | Made by           |
| ------- | ------------------ | ----------------- |
| Weather | `entoli.weather`   | `weather`         |
| Search  | `entoli.search`    | `websearch`       |
| Timer   | `entoli.countdown` | `clock_set_timer` |
| Agenda  | `entoli.agenda`    | `calendar_events` |

Kinds are named by who ships them. `entoli.*` is the app's own, and
`skill.<skill>.<card>` is a skill's.

## Cards from skills

A skill can ship its own cards: layout files in its `ui/` folder, drawn with
the app's own widgets, and a Lua script beside a layout for a dynamic card.
The model shows one with `show_card`. How to write one is in
[elements.md](elements.md), and its script in [scripts.md](scripts.md).

A skill's page draws each of its cards under Cards, so you can see one before
any chat shows it. It fills every field with placeholder text (`AAAAA`), and
every list with two items. To show real-looking data instead, give it in the
SKILL.md's `metadata:`, as a JSON object under the card's name in `cards:`:

```yaml
metadata:
  cards:
    forecast: '{"place": "Athens", "days": [{"name": "Mon", "high": 21}]}'
```

A dynamic card's buttons work there too; nothing is saved.

## For contributors

How cards are built in the code is in "Cards" in
[`packages/entoli_core/lib/transcript/AGENTS.md`](../../packages/entoli_core/lib/transcript/AGENTS.md).
