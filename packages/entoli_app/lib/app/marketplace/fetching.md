# Marketplace site notes

See `AGENTS.md` for the marketplace page and where the other notes are. The
fetch and its types are `marketplace.dart` beside this file.

## The site and its files

The list is the site's `index.json` per section
(`byterepair.github.io/entoli-marketplace`). The URL is `marketplaceBaseUrl`, a
const — promoted to a setting if it ever needs to be one. The section path is
`CompletionKind.folder`, which is `"skills"` / `"agents"`, the site's own
directory names: one fact, written once — and anchored on the field's doc in
`models.dart`, the place an edit would land. Fetched beside it is
`/ext/<folder>/index.json`, the site's record of where every remote entry's
files live, joined into the list by key, and `collections.json`, in the same
wait, so one provider has one loading and one error state.

Entry files fetch as `/{folder}/{slug}/{file}`; the skill package is the one
exception, fetched as `/{folder}/{slug}.skill` — its own function,
`fetchMarketplaceSkillPackage`, so the path shape is named rather than a magic
`.skill` file name the caller has to know — being the installable whole of
`data/skills/<slug>/`, which the build also serves file by file. The package
inside the entry's directory was the first shape, and it 404'd: the install
said "No installable package is served for this skill" for a package that was
live one path over.

## Remote entries

An entry whose ext record joins it is **remote**: the site serves none of its
files. `MarketplaceLocation` carries what its record says — repo, the ref the
publish resolved, the entry directory's path in that repository, every blob
name under it — and the fetchers take it from there: each file from
`raw.githubusercontent.com` at the record's ref (a file the record does not
list is answered without a request), the package as its listed files fetched
and zipped here. The zip is built in the flat shape `parseSkillPackage` reads a
packaged directory out of, so a remote install walks the same intake a local
one does. A listing gone stale against its source — a listed file now 404s,
the drift an unpinned ref is allowed — throws `MarketplacePackageProblem`,
rendered where the button would be: the page itself read fine, there is just
nothing to install. A site published before remote entries had an ext index
answers the ext fetch with a 404, which reads as no locations, which is every
entry local — the old behavior, unbroken.

## The read, and what a row says

`fetchMarketplaceEntries` is the whole read, and it throws on anything it
cannot do. What is absent in an entry's frontmatter — `version`, `tags` — is
null or empty here; nothing is invented for it. Entries are sorted by name, the
way the library below sorts its own. The list's row is for scanning: its
byline says who made it and the version, the description is cut at a word near
140 characters, and **an entry another repository serves is badged External**
(`MarketplaceEntry.external`, a location record), as is a collection whose
every member is. A remote entry's author is up to ten contributors, so the
byline names the first and counts the rest; the preview lists them all.
Collections are drawn as cards (`CollectionCards`, up to three across: a face,
the title, the byline under it set apart from the words, a few lines of those,
and the External pill), their count as the byline, and a collection's page
opens on its own masthead; headings say how many sit under them, and a search
that finds nothing names what was typed.

## The provider and its client

`marketplaceEntriesProvider` is `autoDispose`, per tab: a reopen re-fetches
rather than showing what may have changed underneath it. The fetch rides
`marketplaceClientProvider` — declared in
`packages/entoli_app/lib/providers.dart` beside every other must-override seam
— an override in `app_root.dart` and in every test, since the package:http
default is intercepted wholesale by the test binding (every request a 400), and
a bare `http.Client()` in the provider build would hide the fake. The
provider's **automatic retry is off** (`retry: (_, _) => null`): a marketplace
fetch fails on the network and the retry is the user's own Try-again —
Riverpod's automatic one schedules real timers and holds the spinner up through
ten rounds of backoff the user cannot see or stop, which on a test's fake
clock never fires at all.

## The tests' network

The harness's `FakeNetwork` keys answers on `request.url.path`, which for a
host-with-directory URL is `/entoli-marketplace/skills/index.json` — the repo
prefix included. A test keys bodies through `indexPath(kind)` for that reason;
`/skills/index.json` alone is a path that nothing answers, and the failure it
produces reads as an unreachable marketplace rather than as a mistyped key.
`FakeNetwork({…}, missingAs404: true)` is the marketplace tests' form: a 404
is what the real site answers about a file an entry does not carry, and
`fetchMarketplaceEntryFile` turns it into a null the page reads as "none"
rather than as a failure — an agent's `profile.png` is there and then absent.
