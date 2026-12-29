# The marketplace page

**How it looks** is Morning Edition's (see "The theme" in
`packages/entoli_app/lib/ui/AGENTS.md`), laid out as a newspaper's pages. Each
page is a `DeskScaffold`: the bar, the tabs (left-set sections, the selected one
in the accent) and the filter bar lie on the desk, and a `ReadingColumn` lies on
the sheet, held to a measure a line can be read at (the conversation's
`readableWidth`) and centred on a wide one. The pieces are the marketplace's own
(`packages/entoli_app/lib/ui/marketplace/`) and, for what a page about one thing
shares with the skill page,
`packages/entoli_app/lib/ui/widgets/reading_page.dart`'s (`ReadingColumn`,
`ReadingHeading`, `FactTable`, `LabelPill`), each owning its own look:

- `MarketplaceFilterBar` is the header: the search box, the tag filter
  beside it (a badge says how many are ticked), and each ticked tag as a
  chip that unticks it, so what narrows the list is always in sight. The tag
  picker is a wrap of `FilterChip`s, each with its count.
- `ReadingHeading` heads a section: its name in the title face, its
  count at the far end, a hairline under both.
- `EntryRow` is a line of the index, rows parted by hairlines rather than
  boxed: the face, the name, the byline and the description cut short. The
  byline, the description and the External pill are quiet
  (`onSurfaceVariant`, a hairline), never the accent.
- `CollectionCard` is `Paper` at `Corners.card`, a slip lifted off the sheet
  by the edition's shadow: something picked up to open, so rule 5 lifts it
  rather than washing it. Nothing inside it lifts again.
- `Masthead` heads a page about one thing, an entry or a collection: the
  face, the name as the headline, the byline, and the description as the
  standfirst. An entry's Install (and where it installs to) is the
  masthead's `action`, the shared `InstallRow` the skill page installs with
  too: on the paper with what it installs, not in a bar on the desk under the
  sheet. A package that cannot install says why there
  instead.
- `FactTable` is what is known of an entry: labels in the glance face,
  values in the reading face, hairlines between; the source is the one value
  in the accent, since it opens.

The accent is left for what acts: the selected tab, Install and the source
link.

`MarketplacePage`
(`packages/entoli_app/lib/ui/marketplace/marketplace_page.dart`) is what the
sidebar's Marketplace tile opens: the site's entries over two tabs, Skills and
Agents, each kept alive across a flip so its autoDispose list is not fetched
again, under one search box. Tapping a skill opens the skill page every skill
has (`MarketplaceSkill`; see `packages/entoli_app/lib/ui/skills/AGENTS.md`), and
an agent `MarketplaceAgentPage`; each previews and installs it. What is logic
stays here: the fetch (`marketplace.dart`), the grouping and filtering
(`groups.dart`), the faces (`face.dart`), the list provider, the preview's load
and a link's entry (`preview.dart`), and the installs every route shares
(`install.dart`).

## The list, the site and the faces

See `organizing.md` — how `groups.dart` files the list into collections and
filters it (search, per-tab tags, the picker), and the Bot Avatar every row
wears. Read it when changing grouping, search, tags or faces.

See `fetching.md` — the site's `index.json`, ext index and `collections.json`,
remote entries, the `.skill` package, what a row and a collection card say, and
the list provider, its client, its retry and the tests' `FakeNetwork` keys. Read
it when changing `marketplace.dart` or what the site serves.

## From list to preview

See `entry-preview.md` — an agent's page and a skill's, what `EntryPreview`
fetches at open, a refused package where Install would be, and how a failed
fetch is said. Read it when changing `preview.dart` or what a page shows before
Install.

## Installing

See `installing.md` — a skill's `.skill` and an agent's settings-import shape,
the destination row, and the `PromptInstall` and `runInstall` every route
shares. Read it when changing `install.dart` or how an entry lands.
