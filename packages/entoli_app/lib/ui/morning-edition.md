# The theme

**The app has one look, Morning Edition, and these are its rules.** It was
picked from eight candidates drawn side by side on a design canvas: the
newspaper of the artifact stylesheet, made sleek rather than printed. A change
to anything the user sees follows these rules. A change that needs to break
one changes the rule here first.

1. **Desk and paper, two depths and no third.** What navigates — the sidebar,
   settings' categories, a drawer, the bar over a docked panel — lies on the
   desk, `Edition.desk`. What is read or worked in lies on paper,
   `colorScheme.surface`. In a wide window the page is a sheet raised off the
   desk: a 10 px margin, `Corners.sheet` and `Edition.shadow`, drawn once by
   `SidePanelFrame` (see "The side panel frame" in
   `packages/entoli_core/lib/view/widgets/AGENTS.md`). A pushed page that is
   navigation over something to read, like the marketplace, gets the same from
   `DeskScaffold`: its bar and search box on the desk, its list on the sheet.
   A form stays a plain page, except the settings of the thing in front —
   a chat's, a project's, its memories — and a short list about it, a chat's
   plan or the paired devices, which slide in over it as a `DrawerRoute`: lifted paper, raised like the sheet where the window is
   wide, and a plain page again on a phone-width window, switching as
   the window is resized. The welcome tour is the one walk of pages with
   a control or two on them that takes it too: its slides are read, and the
   dots and buttons that walk them lie on the desk. In a narrow window the page is the paper, edge
   to edge. What floats over the paper — the composer, a picked row on the
   desk, a card the reader opens, like a marketplace collection — is `Paper`
   (`view/widgets/paper.dart`), lifted by the same shadow. Nothing else casts
   one, and there is no Material elevation tint: `surfaceTint` is
   transparent and no surface is tinted with the accent. The depth rules are
   rule 5.
2. **One accent, for what acts.** Oxblood in light, rose in dark, as
   `primary`: Send, a filled button, a link, the caret, a selected control.
   It is never decoration. Things set apart *within* the paper — the user's
   bubble, code, a field's fill — take the warm `surfaceContainer*` washes.
   Separators are `outlineVariant` hairlines. `secondary` (sepia) and
   `tertiary` (slate teal) are there for Material's components, the shell
   composer and system notices, never as a second brand colour.
3. **Three faces, by what the text is for.** Playfair Display for titles
   (`display*`, `headline*`, `titleLarge`, `titleMedium`). Source Serif 4 for
   what is read: the body tiers, list rows, the conversation. Inter for what
   is pressed or glanced at: `titleSmall`, the `label*` tiers, `bodySmall`. A
   widget picks the tier for the job and the theme gives the face. The only
   family a widget names itself is `monoFamily`, for verbatim text.
4. **The larger the thing, the rounder.** `Corners` is the scale: row 10,
   control 12, card 14, composer 16, bubble 18, sheet 20. Chips and activity
   pills are stadiums. A new radius comes from `Corners`, not a literal. Some
   older widgets still carry tuned literals; move them onto the scale when you
   touch them.
5. **A line before a box, a box before a shadow.** Separate with space or a
   hairline first, a wash or a border next. A shadow only ever means paper
   lifted off what is under it, and it is always `Edition.shadow` through
   `Paper` or `PaperSlip`, never a `BoxShadow` or an `elevation` of a
   widget's own. Depth rules:
   - **One layer of box per surface.** A box set inside a box with nothing
     between them but a tint reads as a flat stack; a list inside a card
     inside the sheet is rows parted by hairlines on the sheet instead.
   - **Lift what is picked up, wash what is set apart.** Something the
     reader taps to open, one of a few laid side by side (a collection
     card), is `Paper` with the shadow: a slip lying on the sheet. Something
     set apart within the text it belongs to (a bubble, code, a field) is a
     `surfaceContainer*` wash and casts nothing.
   - **A lifted thing holds no second lift.** Inside `Paper` nothing casts
     again; a slip's own parts are lines and words.
   - **Paper on the desk, slips on the sheet.** The sheet is the only paper
     on the desk in a wide window; on the sheet, what lifts is small and few,
     never a whole page of cards.
6. **Newspaper, not pen and paper.** The newspaper is in the faces and the
   colours; the sleekness is in the surfaces. No textures, no ornamental
   rules, no small caps or double rules: those belong to the artifacts' page,
   not the app's chrome.
7. **The app and its artifacts are one look.** `model/artifact_style.dart`
   sets the same faces and the same cream, ink and red, so a change to one
   weighs the other.

**Every colour is a role.** `MorningEdition` (`view/edition.dart`) spells out
the `ColorScheme` role by role for each brightness, not seeded: `fromSeed`
tints every surface, and no seed lands on cream paper. What a scheme has no
role for — the desk, the shadow, `success`, the green of a state reached
(the tour's models ready), `merged`, a merged pull request's purple, and
`warning`, the muted ochre of something to notice that is not a failure — is
`Edition`, a
`ThemeExtension` that a widget reads with `Edition.of`. A new colour goes into
one of the two, never into a widget as a literal. The two voice colours are
the one exception, and "The screen" says why.

**`entoliTheme` is the whole of the theming.** It takes a `Brightness` and
nothing else, since light and dark differ by nothing else, and it sets every
component theme the rules reach: the bars, the drawer, fields, cards,
dialogs, menus, sheets, list tiles, chips, snack bars and buttons. A widget
that sets its own colour or shape where the theme already answers is
drifting from the look.

The faces reach it through `fontFamily: bodyFamily` plus a partial `textTheme:`
of the tiers that leave the body face: `ThemeData` applies the `fontFamily` to
the default theme it builds and merges the passed tiers over it. The family
has to sit on the theme's side of that merge. `Theme.of` re-merges the
englishLike geometry *under* whatever the theme carries, so a family on the
geometry side (`englishLike`) would lose to the default's own `Roboto`. All
four families are bundled in `view/fonts.dart` as static instances of the
Google Fonts variable fonts. The engine reads no `opsz` axis, and a variable
`wght` makes every weight request synthesise or clamp.

`inputDecorationTheme` is there because every field and every dropdown in the
app is outlined. Spelled at each of them instead, it was the same literal
twenty-odd times. A field that wants its own border still passes one and
wins: the composer, which is borderless inside its card; the shell
composer's teal outline; and the search box's hairline.
