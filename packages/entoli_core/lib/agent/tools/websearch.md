# Web search in detail

The detail behind "Web search (the `websearch` / `webfetch` tools)" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — DuckDuckGo, `weather`, the
browser fallback and a refused fetch. Read it when changing them.

## Web search (the `websearch` / `webfetch` tools)

`websearch` queries DuckDuckGo Lite — no API key — and returns titles, URLs,
and snippets. `webfetch` is a plain GET with markup stripped to text. Both
are read-only, so they run without an approval banner in every mode — the
classifier gates `webfetch` (it reaches a URL the model chose) but not
`websearch` (it reads a search engine's answer to a query).

`WebSearch` is the interface, like `Shell` for commands: `DuckDuckGoSearch`
wherever the app runs, a fake in a test. A turn with none wired is offered no
`websearch`/`webfetch`, the way `Shell.canRunCommands` drops `bash`. The
search page is HTML, not JSON, so results are parsed out of the table it
renders. A fetch returns a `ShellResult`, so the agent words it the same way
it words a command's outcome. A search returns its hits (`WebSearchResult`):
the model reads them worded the same way, and the chat draws them as a card
(see "Cards" in `packages/entoli_core/lib/transcript/AGENTS.md`).

`weather` asks Open-Meteo (`agent/open_meteo.dart`), free and keyless: a place
by name goes through its geocoder first, coordinates from `location_get` go
straight to the forecast. Its description never names `location_get`, which a
turn has only where Location is switched on and granted: a prompt naming a
tool the list does not carry had the model guess the city from the profile.
It is offered with the web tools, since it sends the place to a service on
the web. The model reads the forecast as JSON, and the
user sees it as a card, which the projection tells the model about.

DuckDuckGo does limit, whatever it once seemed: a client it takes for a bot
gets HTTP 202 and no results, often after the first few searches of a
session. A search that fails is therefore run again in the agent's browser,
where the turn has one and the user has not hidden it — the same query on
page `WebSearch.searchPageUrl` names (DuckDuckGo's HTML results), the
page's text as the result, with a line saying it
was run there. It is done by the tool rather than suggested, since a hint
costs the model a step it may not take, and it is not gated as a navigation:
it is the search the model asked for. The provider's own search tools are
not used for this or anything: the tools are Entoli's, the same whichever
model runs.

A fetch that comes back refused (401, 403, 429, 503), empty, or saying it
wants JavaScript or a human check gets a line pointing at
`browser_goto_url`, where the turn has a browser. `webfetch` stays the first
answer: it needs no window, so a trigger's headless turn and a turn with the
browser off still read pages.
