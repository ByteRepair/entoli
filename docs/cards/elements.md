# Card elements

The elements a skill's card is made of.

A card is an XML file in the skill, `ui/<name>.xml`. The app draws each
element with its own widgets, so a card looks like the rest of the app
without any styling of its own.

```xml
<card>
  <row>
    <icon name="sun"/>
    <text style="title">{now.temperature}°</text>
  </row>
  <rule/>
  <list each="days" as="day">
    <row>
      <text>{day.date|weekday}</text>
      <text style="caption">{day.high}°</text>
    </row>
  </list>
</card>
```

## Showing one

The skill's instructions tell the model to call `show_card` with the skill's
name, the card's name, and the data:

- `file`: a JSON file a script wrote. Prefer this: the card then shows what
  the script produced, not the model's retelling of it.
- `data`: the JSON inline, for data the model put together itself.

Give one of the two. If the data lacks a field the card needs, the model is
told which, and no card is shown.

The card is saved with its layout, so it draws the same later, on a synced
device and in a shared chat, even where the skill is not installed or has
changed since.

## Elements

| Element      | What it draws                    | Attributes                                    |
| ------------ | -------------------------------- | --------------------------------------------- |
| `<card>`     | The card's box. Always the root. |                                               |
| `<row>`      | Its children side by side.       |                                               |
| `<column>`   | Its children one under another.  |                                               |
| `<text>`     | A line of text.                  | `style`: `title`, `body` (default),           |
|              |                                  | `label`, `caption`                            |
|              |                                  | `lines`: the most it takes, then `…`          |
| `<icon>`     | An icon from the list below.     | `name`                                        |
| `<rule>`     | A thin line between parts.       |                                               |
| `<spacer>`   | In a row, the width left over,   |                                               |
|              | pushing what follows to the end. |                                               |
| `<svg>`      | A drawing. See below.            | `src`, or SVG's own                           |
| `<img>`      | A picture. See below.            | `src`                                         |
|              |                                  | `alt`: what it shows, for a screen reader     |
| `<progress>` | A bar, part filled.              | `value`: 0 to 1                               |
| `<link>`     | Text that opens a web address.   | `href`                                        |
| `<button>`   | Text that sends the card's       | `on`: the event's name                        |
|              | script an event.                 | `value`: sent with it                         |
|              |                                  | `selected`: a field; drawn as a chip, picked  |
|              |                                  | while the field holds                         |
| `<list>`     | Its children once per item.      | `each`: a list in the data                    |
|              |                                  | `as`: the name for one item                   |
| `<fold>`     | Hides children after the first   | `after`: how many to show                     |
|              | few, behind "Show N more".       |                                               |

Any element can take `if="field"`, and is drawn only when that field is
present and not false or empty; `if="!field"` is drawn only when it is not.

A `<button>` does something only once the card has a script; see
[scripts.md](scripts.md). Buttons with `selected` are a set to pick one
of, like tabs: each names the field its script sets for it, which may be
turned around the same way, `selected="!field"`.

`label` is for a short word that should stand out, like a status;
`caption` for what is secondary. Give long text `lines`, so a row stays one
glance tall. A card is as wide as the reply it is in.

An `<svg>` is either written inside the card, as SVG, or names a file in
the skill with `src`, relative to the card's file:

```xml
<svg src="icons/sun.svg"/>
<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="5"/></svg>
```

A file is read into the card when the skill loads, so the drawing travels
with the card. A drawing can be at most 32 KB, can hold no `<script>` or
`<foreignObject>`, and can link to nothing outside itself, though a picture
inside it as a `data:` URL is fine. `currentColor` is the colour of the
card's text, so a one-colour drawing follows the light and dark themes.

A drawing takes fields like the rest of the card, in its attribute values and
the words of its `<text>`, so `<rect fill="{colour}"/>` paints with the data.
An `href` or a `style` holds no field, since data could make either reach
outside the drawing, and a field whose value is a `url(…)` is left empty.

An `<img>` draws a PNG, GIF, JPEG or WebP, scaled down to the card's width.
Its `src` is a file in the skill, relative to the card's file, or a field
naming a file in the workspace. A plain `src` is only ever the skill's:

```xml
<img src="pictures/logo.png" alt="Logo"/>
<img src="{chart}" alt="{title}"/>
```

When the card is shown, the picture is copied into the chat's attachments,
so it is sent, backed up and shared the way they are, under the same limits.
A workspace file is asked for like any file the agent reads, and one that is
missing or not one of those formats stops the card being shown, telling the
agent why. The same in a skill's file is a broken card (see Rules).

Icons: `sun`, `cloud`, `rain`, `snow`, `storm`, `fog`, `wind`, `calendar`,
`clock`, `location`, `person`, `mail`, `link`, `search`, `star`, `check`,
`warning`, `info`.

## Data

`{field}` puts a value from the card's data into an attribute or text.
`{a.b}` reaches into an object. A missing value shows as nothing. Write `{{`
and `}}` for a brace itself.

A filter after `|` formats a value. Dates are ISO 8601; a time with an offset
is shown in the device's time zone.

| Filter    | Shows                          |
| --------- | ------------------------------ |
| `date`    | Mon 7 Dec                      |
| `weekday` | Mon                            |
| `day`     | Today, Tomorrow, then the date |
| `time`    | 9:00 AM                        |
| `number`  | 1,234.5                        |

There are no expressions or scripts. A card shows its data; it does not
compute anything.

## Rules

- Cards are static: no element updates after the card is drawn. See
  [the overview](README.md).
- An unknown element, attribute, filter or icon is an error when the skill is
  installed or loaded, not when the card is drawn. A skill with a broken card
  is not loaded, and its page says why.
- Elements are added when a real card needs one.
