# Marketplace list notes

See `AGENTS.md` for the marketplace page and where the other notes are. The
organizing is `groups.dart` and the faces are `face.dart`, beside this file.

## The organizing

The list is organized, and the organizing is `groups.dart`, pure and tested on
its own. **Collections** come first: `/<folder>/collections.json`
(`{slug: {name, summary, members}}`, the marketplace build's) names each one
and its members by index key — an ext manifest's sub-entries, or a group the
marketplace declares in `collections/<folder>.toml` — and a listed entry is
that collection's rather than a front-page row. Membership is the list and
nothing else, so a site from before the file (a 404, read as no records) leaves
every entry on the front page as it was, and a key the index no longer has
drops out. A collection card opens `MarketplaceCollectionPage`, the members
already fetched, with a search and tags of its own. With a query the front page
also shows the matching collections and, under each collection's name, its
matching members, so a search finds a skill wherever it is filed.

**The front page's tags filter its own entries only**, and their section stays
while a tick is set even if a search empties it. A tag every entry of a list
carries narrows nothing and is not offered (`tagsOf`), which is what keeps
`external` off a collection of remote entries; a list no tag narrows has no
filter button beside its search box. The search box searches — name and
description alike, over the entries the fetch already holds, nothing re-read
off disk; the needle is the sidebar's `searchNeedle`
(`packages/entoli_core/lib/model/chat_search.dart`), the one shared rule for
what a typed query compares as, and the lowercased name and description the
match reads are `late final` on the entry, once per entry rather than once per
keystroke — and the filter button beside it opens the tab's tag picker. Both
filter the list in the order it is drawn rather than re-ordering it — a
description-only match keeps the alphabetical row it belongs in. The ticks are
a **per-tab** notifier the page owns — the picker page
(`MarketplaceTagPickerPage`, a chip per tag) ticks into it, so going back is
already filtered — and passing means carrying **every** tag ticked: the
intersection, where an empty set filters nothing. Search and tags hold together,
and a no-match result says "Nothing matches here.", distinct from the
empty-index line. The picker lists the section's tags with each one's entry
count under a search of its own, and Clear when anything is ticked.

## Faces

**Every row wears a Bot Avatar picked from its key** (`face.dart`): the preset
at `hashString(key) % presets.length`, coloured `ownColour(key)`, so a row looks
the same on every device with nothing fetched. It follows the bundled presets'
order, so reordering them changes every row's face; that is accepted. The faces
are stills (`MarketplaceFace`, `animate: false`): a collection of hundreds of
live faces is a ticker per row. Until the presets load a row shows its kind's
icon instead.
