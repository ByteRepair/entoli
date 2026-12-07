# Card elements

The elements a skill's card is made of. This is the planned design; skills
cannot ship cards yet.

A card is an XML file in the skill, `ui/<name>.xml`. Its kind is
`<publisher>.<skill>.<name>`. The app draws each element with its own widgets,
so a card looks like the rest of the app without any styling of its own.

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

## Elements

| Element      | What it draws                    | Attributes                                    |
| ------------ | -------------------------------- | --------------------------------------------- |
| `<card>`     | The card's box. Always the root. |                                               |
| `<row>`      | Its children side by side.       |                                               |
| `<column>`   | Its children one under another.  |                                               |
| `<text>`     | A line of text.                  | `style`: `title`, `body` (default), `caption` |
| `<icon>`     | An icon from the app's set.      | `name`                                        |
| `<image>`    | A picture.                       | `src`: a file in the skill or an https URL    |
|              |                                  | `alt`: what it shows                          |
| `<rule>`     | A thin line between parts.       |                                               |
| `<progress>` | A bar, part filled.              | `value`: 0 to 1                               |
| `<link>`     | Text that opens a URL.           | `href`                                        |
| `<list>`     | Its children once per item.      | `each`: a list in the data                    |
|              |                                  | `as`: the name for one item                   |
| `<fold>`     | Hides children after the first   | `after`: how many to show                     |
|              | few, behind "Show N more".       |                                               |

Any element can take `if="field"`, and is drawn only when that field is
present and not false or empty.

## Data

`{field}` puts a value from the card's data into an attribute or text.
`{a.b}` reaches into an object.

A filter after `|` formats a value. The app formats it for the user's
language and region.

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
- An unknown element, attribute or filter is an error when the skill is
  installed, not when the card is drawn.
- Elements are added when a real card needs one.
