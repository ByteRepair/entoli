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
app looks up a renderer for the kind and draws it.

A card is drawn only when:

- the call succeeded, and
- this build of the app has a renderer for the card's kind and version.

Otherwise the chat shows the call's usual label, as if there were no card.

## Cards are static

A card shows the data it was made with and nothing else. It does not fetch
anything or update itself later. It can still have parts that open and close,
and links that open.

The one exception is the app's own timer card, which counts down.

## The cards the app ships

| Card    | Kind               | Made by           |
| ------- | ------------------ | ----------------- |
| Weather | `entoli.weather`   | `weather`         |
| Search  | `entoli.search`    | `websearch`       |
| Timer   | `entoli.countdown` | `clock_set_timer` |
| Agenda  | `entoli.agenda`    | `calendar_events` |

Kinds are named by who ships them. `entoli.*` is the app's own.

## Cards from skills

Not built yet. Skills from the marketplace will be able to ship their own
cards, described in a layout file inside the skill and drawn with the app's
own widgets. The elements they can use are in [elements.md](elements.md).

## For contributors

How cards are built in the code is in "Cards" in
[`packages/entoli_core/lib/transcript/AGENTS.md`](../../packages/entoli_core/lib/transcript/AGENTS.md).
