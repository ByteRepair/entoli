# Marketplace preview notes

See `AGENTS.md` for the marketplace page and where the other notes are. The
preview's load and a link's entry are `preview.dart` beside this file.

## From list to preview

An agent's page opens on its own masthead — face (its own `profile.png` where
it serves one), byline, External — and keeps what it says apart: the
description as a paragraph of its own, then Details, then the README drawn as
markdown, or "This entry ships no README.". A skill's is the skill page, with
the same Details (`entryFacts`: the authors, the version, the tags, and for a
remote entry its source directory on GitHub as a link), the README, and the
SKILL.md and files a local skill shows.

`EntryPreview` is what the page fetched at open (`loadEntryPreview`): the
README, the parsed `.skill` (or the parser's reason it refused one), the
agent's prompt and its picture. The fetches go out together — the entry's
files are independent round-trips to one host, and serially each is a
round-trip on the spinner the user is staring at.

A refused package is **shown where the button would be**, not taken as a
failure of the page: the parse runs at load — the same intake a picked
`.skill` file goes through — and its reason sits in the body. The install
button is `EntryPreview.installable(kind)`, the one predicate the agent page's
Install row and its refusal both read — a skill's page draws its row from the
preview's package and its refusal from `packageProblem`, the same condition —
so a dead button is never shown for an entry the press would refuse on, and
never withheld from one it wouldn't. The same holds for an agent whose
PROMPT.md is missing or has nothing in it.

The preview loads when its page opens and holds what it fetched, as the
skill-install page does. A failure to reach the site is said with what was
caught — a timeout is not a 500 — beside Try Again, on the list and on the
preview alike.
