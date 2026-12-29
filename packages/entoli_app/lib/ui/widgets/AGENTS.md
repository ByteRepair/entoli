# Shared UI

`packages/entoli_app/lib/ui/widgets/` holds what more than one page needs:
`ModelPicker` (one field over every configured model, whose entry storing null
means what [nullLabel] says — None where nothing exists, Off where a feature is
optional — and sharing the loading and failure states every page would otherwise
spell out), the `Default`-plus-reset pairing, `LabelledField` (a field under its
caption) and `ResettableSwitch`, `ResettableDropdown` and `ResettableSlider`
over both (the one control of each shape over a setting, each handed its `Reset`
— see "A reset wherever it would change something" in
`packages/entoli_app/lib/ui/settings/AGENTS.md` — and a dropdown's first entry
storing null and naming what null resolves to where the level inherits),
`Choice` (a round swatch to pick, with the one selected ring), `Nothing`,
`CompletionField`, `PromptField` (below), `SearchField`, `ListHeading`,
`catalog.dart`, and the rows below. What the conversation draws with as well is
the core's, in `packages/entoli_core/lib/view/widgets/` (see its `AGENTS.md`),
and so is the frame every page with a sidebar is drawn in.

`PromptField` is prose the model reads — a trigger's prompt, an agent's system
prompt, the profile's and a project's instructions — shown as markdown the way
the chat sets it, and a tap on it opens `PromptEditor`: the workspace
editor's file view (`TextFilePage`) over a `DraftDocument`, as an
`EditorKind.prompt`: set as a chat bubble sets prose, with no line numbers, and
with the preview, text size and wrapping a file has, its Save handing the text back
and leaving the back key asking first. It is one widget because the three
pages had grown three answers to one question — a field a few lines tall that
scrolled, for text that is written once, read many times, and often long.
`/skills` and `@agents` complete in it through `PromptCompletions`, the
editor's completion source over the composer's rules, where they mean
something (a prompt, which is dispatched through the library), and nothing
completes where they do not (instructions, where `@` pulls in a file). A
message edited in the chat opens the same editor as an
`EditorKind.message`.

`SearchField` is the rounded search box over a list — the sidebar's, the
marketplace's and the project palette's — and `ListHeading` the caption a list's
groups sit under. Two were copies of the sidebar's, one had drifted. Its
`onChanged` is for a caller that filters as it is typed in (memories, the
model catalog) and fires on a change of text alone, the clear button's
included.

The settings rows, each the one of its look:

- `PromptedRow` — a value shown on a row that a tap edits in a text prompt,
  with the reset beside it (a token count, a voice's name, a description).
- `OpenerRow` — a row that opens another page, its chevron trailing.
- `CopyableRow` — a value with a copy button (an id, a path).
- `EditableRow` — one entry of a list that a tap changes and a cross drops,
  its icon and the error colour of an entry that no longer reaches anything
  optional, and no cross where the list is read-only.
- `ProjectDropdown` — the field over every project, the default included.
- `DestructiveButton` — the danger-coloured button that confirms first; its
  `confirmOf` words the dialog when pressed, for a count read then.
- `SectionHeader` and `Footnote` — the caption over a section and the muted
  paragraph under a control, `mutedParagraph` being the text of both.
- `FolderSection` and `ProjectFolderField` — the editable folder list under a
  header, and a project's one folder over it, shared by the project settings
  page and the new-project page.

`LogPanel` is a task's output folded under a Log row, hidden while empty:
Data's export. The task writes to the `LiveLog`
(`packages/entoli_app/lib/app/live_log.dart`, a `StringSink`) its notifier owns,
so the log outlives the page and a writer needs no widget to write.

`CheckboxCard` is a wash with a border and a checkbox at its end, the whole
card a tap: the welcome tour's import cards and the import page's list of
tools both use it.

`UnfoldingSwitchTile` is a switch over a set of rows, folded until its
chevron opens it (`Unfold`): the switch sets the whole set. Its switch is a
`TristateSwitch`, a `Switch` whose null value draws the thumb in the middle
for a set that is partly on, the unlabelled form of the Off / Inherit / On
segmented control; Flutter's own switch has no third position.

`CompletionField` is the field a prompt is written in: the menu of `/skills` and
`@agents` that matches what has been typed, the arrows and tab and return that
take one, and escape. The menu grows out of the field's edge as it opens and
folds back as it closes (`Unfold`), so in the composer it pushes the
conversation up. Where the menu goes is the caller's, through `layout`
(`CompletionLayout.menuOver`, the menu always over the field): the composer's
spans the whole composer rather than the field, since the `+` and Send are
either side of it. Where a trigger is typed from a menu is the core's
(`triggerOpened` in `packages/entoli_app/lib/app/composer.dart`), and `reopen`
shows the menu for it. A prompt written anywhere else is written in the document
editor, whose menu is `PromptCompletions` over the same `completionTokenIn`,
`matchingCompletions`, `completionAccepted` and `triggerOpened`. What a caller
must not do is write its own trigger handling: the token has to keep agreeing
with `prompt_library.dart`, and one copy of it can.

`ThinkingSlider` is a choice of how hard something thinks: a bar of points, the
least thought on the left and the most on the right, the labels under them the
caller's (`stops`, in order). The bar is a halftone of contour lines through a
noise field warped by itself — `ValueNoise` in `noise.dart` — with more
layers of noise and more lines the further right a dot is, so the left is a few
slow curves and the right a dense web; it is lit up to the point picked. It
moves for as long as it is on screen — it was once only while hovered and for a
moment after a pick, which on a phone, with no hover, left it still nearly
always — and not at all where the platform asks for no animation. Its ticker is
muted with its route's `TickerMode`, so a page covered by another costs nothing;
a page showing one never settles, so a test of it pumps rather than
`pumpAndSettle`s, as a page with a spinner does. A tap or a drag anywhere over
the bar or the labels picks the nearest point, the arrow keys step through them,
and it is a slider to assistive technology.

`Nothing` is one muted line where a strip of a page would otherwise be
blank: a project with no chats in it, a search nothing answered,
a paired device's list with nothing picked out of it. It is here rather than in
the sidebar it started in because two of them are on screen at once — the
sidebar's list beside the chat pane — and they had already drifted a text style
apart.

`floating_position.dart` and `chip_row.dart` are the empty-chat screen's two
animation mechanisms, and anything else that wants the same motion reaches for
them rather than re-deriving it. `FloatingPosition` is a child of a `Wrap`
whose painted position glides to wherever the wrap next puts it, because the
wrap moves children by rewriting `WrapParentData.offset` after `layout()` and
asks nothing of a child whose constraints did not change — so the render
object asks for its own paint on every layout, where the new slot is already
written, and paints at the offset it is catching up to. One fixed deadline per
run, each frame closing the same eased share of what remains: a target that
keeps moving (a neighbour's slot growing frame by frame) is chased smoothly
and landed on exactly, not crawled after, and one pushed onto the next line
travels there instead of teleporting. Hit-testing and paint transforms follow
the painted offset, so a tap lands where the chip is shown.

`ChipRow` is the row over it: a centred `Wrap` that animates a change of set
per entry rather than swapping the row whole. It diffs the desired entries
against what is on screen, holds a removed entry for the 180 ms its shrink
runs (by identity, so a key back mid-exit revives it in place rather than
being vanished by a removal scheduled for the instance it replaced), and
grows every kept or arriving entry's slot through `_EnterExit` — the slot's
width and the child's scale and opacity are the one tween, so painted size
always equals slot size and what appears from nothing is the chip itself.
A row is grown into on first build, not shown settled; the empty-state line
of the empty chat is an entry of it like any other. `settled` is the caller's
say-so otherwise: it is snapshot at the row's own first build, so the entries
the row is created with are shown at full size and everything arriving after
animates — how a screen the user arrives on opens without motion while every
change after it keeps the one rule. The row's own height is part of the same
motion: an `AnimatedSize` over the `Wrap` glides a change of line count — a
badge pushed onto a new line, or a line collapsing — where the column below
used to snap with it.

`ToggleChip` (`toggle_chip.dart`) is the chip such a row holds where the
user ticks things on and off: a leading mark in the label (a `ChoiceChip`
paints its check over the avatar slot), then a name, inside an `AnimatedSize`
so the check's growth is a width change the row re-flows along with. The
start page's `ProjectBadge`s are one, and so are the Add provider page's
filters.

`Composer` opens a menu above the field when the caret sits in a `/` or `@`
token, over a library that is already loaded — so it takes no chat id, has no
loading state, and starts nothing. Enter, Tab and the arrows are bound only
while the menu has a match — the rest of the time they have to keep doing what
they do in a text box, which for Tab is `TabIndents`. The `+` button left of the
field is a second way in: for a command or an agent it types the trigger
character rather than opening its own list, so both routes share one code path;
for a file it opens the chooser.

Send is dead while there is nothing to send, which `_worthSending` decides —
whitespace is nothing, a file on its own is something. `_submit` asks it again
rather than trusting the button, because Ctrl/Cmd+Enter reaches `_submit`
without passing the button at all.

Which way the button is driven is worth the two lines it takes to say. A
`setState` would rebuild the composer, and the composer's build resolves the
completion menu and its matches — no business re-running because a letter was
typed. Watching the `TextEditingController` directly fixes that but fires on
every `TextEditingValue`, so a bare caret move rebuilt the button and the
thirty-odd widgets Material puts under it for an answer that cannot have
changed. So it is a `ValueNotifier<bool>`, set from the listener the field
already has for the completion token, and the button redraws when the answer
flips rather than when the field is touched.

It never asks for the field's focus, and that is the whole rule. On Android
focus is the keyboard, so a composer that reaches for it is a keyboard rising
over a conversation nobody was typing in — which is what attaching a file did,
and what the `+` menu's own entries did. Neither has anything to type at: the
file is already on the strip, and the menu the trigger character opens is
tapped. The field has no `FocusNode` of its own any more, since nothing was left
to point one at.

Giving focus away is the composer's rule; taking it back when the keyboard goes
is the app's, and is the next section.

## A catalog of things to download

There are two of them: the on-device models, text and voice, and the Linux the
agent runs commands in. They are different enough to be two catalogs — one is
models that are picked, the other is per-architecture and decides where a
command runs — and identical in everything about *downloading*. So that half
is one implementation, at both ends: `DownloadRun` fetches and `Downloads<T>`
reports, and what differs between them is hooks.

The models are one catalog because every one is an `Installable`: a text model
and a voice model each say what their row shows and how they are fetched and
deleted, so `ModelDownloads` queues either and `ModelDownloadTile` draws
either, on the On-device page (`OnDeviceCatalog`), a section per kind.

`Downloads<T>` in `ui/settings/downloads.dart` is the notifier both catalogs
are: the running subscriptions, the bar's state, the Cancel in the
notification, the release on dispose, and the order a delete happens in. A
catalog answers six things — its ids, how to `begin` a download, what one and
several are called, how to look again, what to unpick, and how to erase. Held
above the settings page rather than in it, because a download outlives the page
and, on Android, outlives the app being on screen.

**Unpick, erase, then look again — in that order, and in the base class.** A
setting left naming something deleted fails later and somewhere else: voice
mode staying off with no word of why for a voice model, and the middle of a
turn for a rootfs. It was written twice, and the second copy is the one that
would have drifted.

`begin` returning null is the other rule worth naming: a distribution with no
image for this device has nothing to fetch, so the press does nothing rather
than starting a download that fails. The button that raised it is already dead,
which makes this the belt to that pair of braces.

**The bar is redrawn on every event and the notification is not.** Progress
arrives once a megabyte, and telling Android each time is a channel call, a map
encoded and a notification rebuilt through five binder calls — some fourteen
hundred of them for a rootfs, to move a bar a hundred pixels wide. So the
platform is told when what it would *say* changes: a different set of downloads,
or another whole percent. `state` still moves on every event, because that is
what the row is drawn from.

`DownloadRun` in `data/download.dart` is the other half, and the half that was
harder to have two of: the HTTP client, the throttle on how often a fetch
reports, and — the part that matters — what a **cancelled** download does. A
listener that goes away has to take the half-written directory with it, and
there is nobody left to tell about it. Each store keeps only what is its own:
the voice one loops over a model's files and puts a `.tar.bz2` through an
isolate, the rootfs one hashes the tarball on the way past and hands it to
`tar`. The hash rides on `fetch`'s `watch` sink so that checking a download
costs no second read of the file.

`CatalogTile`, `CatalogAction` and `InstalledPicker` in
`ui/widgets/catalog.dart` are the same again for what is drawn: a row with its
optional note, failure and bar; the one button that is download *or* cancel *or*
delete and never two, except an installed item that can be updated, which
draws Update beside Delete; and the field over what is installed. `CatalogAction` owns
the confirmation as well as the button: *that* deleting asks is the same for
both, while what is being agreed to is not, so each catalog passes the two
strings and nothing else. `InstalledPicker` is deliberately **not**
`ResettableDropdown`, which looks identical and means something else — there
null is "inherit what the level above says" and comes with a reset, here
it is either an answer of its own (Android) or nothing picked yet. It also owns
the one trap both pickers had spelled out separately: a value no item carries is
what `DropdownButton` asserts on, so a setting naming something since deleted
has to fall back to null.

`DownloadProgress` in `model/download.dart` is what a store reports, and it is
one type because it was the same three fields twice — a bar reading one of them
cannot tell which store filled it in.

## The model catalog

Every model picker is a field that opens `ModelCatalogPage`: a search over every
model the configured providers offer, with what each costs and can do, under the
entries that store less than a model — the null entry and each provider's
Default. Both take a `SettingsOrigin` (this device's by default): on a paired
device's settings page they list that device's providers and roles, and the
catalog is read-only there — no Add, no star, no Manage. Under the search is a
row of chips, one per `ModelTrait`
(`app/model_trait.dart`, the Add provider page's too) that tells the listed
models apart: one every model has, or none, filters nothing and is not drawn.
What a picker is offered is its `ModelRole`'s: the chat LLM only models
that talk (text in, text out) and call tools, since the agent works through
tools; title, classifier and memory any model that talks, being plain
completions; the image model only models that make images; the transcription and
speech models only what models.dev says transcribes or speaks, beside the
installed on-device voice models under `localProviderId` — see "A provider's
models" in `packages/entoli_voice/lib/AGENTS.md`. An endpoint's own listing is
offered to the chat roles alone, since nothing says one of its models is
anything else.

`ModelInfo` holds only the models.dev fields something reads, and the cache and
the built-in snapshot are trimmed to those. Structured output went for that
reason: nothing sends a schema, the background roles parse their JSON from text.

The models come from `ModelCatalog` (`model/model_registry.dart`), which is
models.dev's own shape: a provider is matched to its models.dev entry by its
Provider ID (`LlmProviderConfig.catalogId`), then by base URL, and the model by
its exact id inside it. Never by its name. The id (`LlmProviderConfig.id`) is a
UUID given when it is added, what the settings, the secret store and every chat
point at, so a rename moves nothing; the name is what the user calls it, unique
among the providers, so a second account at one service is a second entry under
a name of its own; the Provider ID is its models.dev key. An entry in
`settings.json` with no `name` reads its id as all three.
`ModelCatalogRefresher` (`data/model_catalog.dart`, started by `main`) loads it
— the cached copy in `<dataDir>/models.json`, then a fetch when that is a
day old — asked at launch, every half hour while the app runs, and when the
first provider is added, and by the picker's refresh button whatever its
age. With no cache there is nothing to load: the setup screen's first step,
`ModelCatalogSetup`, fetches it before the app is used, on the first launch
and on any later one whose copy has gone, since the limits, capabilities,
names and prices of every model come from it. Skipped (no network), the
Defaults are still pickable, as the preset names their ids, and are taken
to do what they were picked for; what is lost until a fetch lands is their
limits, so compaction reads the Total Context setting and a reply the
response length fallback. A launch with no copy asks again, so an offline
one is a Skip each time until the network is back. A preset's Defaults are the
preset's, not the entry's: an entry carries the ids it was added with, and
reading any origin's settings puts the current preset's over them
(`withPresetDefaults`), so a release that changes one reaches providers
connected before it.

A card's star puts its model in `AppSettings.favouriteModels`, one app-level
list of (provider, model) pairs, and the Favourites section under Quick picks
lists the starred ones the picker's role can use, in the order they were
starred — so one list serves every picker, and an image model starred there
does not turn up among the chat models. A starred model whose provider has gone
is simply not listed; the pair stays until it is unstarred, should the provider
come back.

**Every model job is answered in one order** (`ModelRoles`,
`app/settings/model_roles.dart`):

1. What the user picked, where it can do the job here; Off turns it off.
2. The provider new chats run on: its own pick for the job, or for a job a chat
   model does, new chats' model itself.
3. The other providers' own picks, as Settings lists them.
4. This device's providers' own picks: the on-device one's, then Apple's.
5. Nothing, which is off.

A provider's own pick for a job is the provider's to answer (`chatModel`,
`lightModel`, `speechModel` and the rest on `LlmProvider`), this device's
included: the on-device provider picks the catalog's first downloaded model,
then one added by link, and for a voice the system's engine last; Apple's names
its model. So a chat on this device keeps every other job on it at step 2,
with no rule of its own. The backend asks a provider the same, so a Default
entry means one thing wherever it is read. The settings as resolved name the
model each setting comes to, so a reader never works a Default out again.

"Can do the job here" is one question, `DeviceModels.serves`: the provider
runs here (set up, or this device's own) and serves the model, or for its
Default entry the one it suggests, as what the job takes (`ModelRole.offers`).
Every step asks it, a chat's own pick too, and the pickers ask the same of a
provider. So a listener a provider cannot be fed on iOS is ruled out by what
the provider serves rather than by a rule beside it. Whether a model is too
small for turns is the same kind of question, asked of its window: a chat, a
memory pass or a sub-agent needs one that holds the agent's prompt and tools
(`ModelInfo.holdsTurns`), a title or a verdict does not. Apple's model, whose
window is 8,192 tokens, is kept to the short asks by that and nothing else. A downloaded model's window
is the one this device plans for it, so a phone short of memory runs no chat on
it. A model nothing describes is taken to call no tools, so it runs no chat
until the user adds it by hand and says it does.

Dictation is one more job (`dictation_models.dart`), with no setting of its
own: what the user picked to listen with in voice mode stands for it, as that
provider's streaming model; with nothing picked, steps 2 to 4 find one. Where
none streams, it listens as voice mode does.

Steps 2 to 5 are **Automatic**, which is what a setting holding nothing is, and
they are worked out when the settings are read (`resolvedSettingsProvider`)
rather than written down, so adding or removing a provider takes effect at once.
`appSettingsProvider` holds what the user picked and is what a picker shows and
a save writes; anything that runs a model reads the resolved one. Off is stored
as `modelOff`.

A picker's reset goes back to Automatic, and so does a pick whose provider is
removed, whose provider no longer lists the model, or whose download is deleted.
A pick naming a model this device does not have, or a provider that is not
configured, is passed by when the settings are read (`DeviceModels.model`) and
shown as Automatic, but kept, since a system engine can be gone for one launch.
A launch probe that fails (Apple's handshake, Android's engines) says nothing
is there, for the same reason: what it names is passed by for that launch, and
Automatic is never handed something that may not run. A chat's own pick is
passed by the same way (`chatModelOf`, through `DeviceModels.serves`): its
turns run on the app default and its field reads as Default, even where that
default is a hosted provider. Whether a hosted model can do a job is
models.dev's word, so the settings are read again when its catalog lands.
"No longer lists" is read off models.dev's catalog alone, once fetched, and
only for providers that list from it: an endpoint's own list can name just
what is loaded, and a model added by hand is in the catalog's listing. A voice
model is never read that way, no endpoint listing them all.

A model the catalog does not list is added through `ModelForm`, the core's form,
onto the provider it is reached through (`LlmProviderConfig.customModels`, in
the same shape), where it comes before the catalog's own entry of the same id.

A provider's own list is asked only where the user names one: the dialog's
Models endpoint (`LlmProviderConfig.modelsEndpoint`), empty by default. The
hosted providers' `/models` add nothing to models.dev's entry — ids alone, plus
retired and non-chat ones — so an empty field lists the catalog's entry, a
filled one lists the endpoint's instead, and a provider models.dev does not know
offers nothing until one is named. Listing is the provider's, and so is
saying what it knows of what it lists (`LlmProvider.describeModels`, a
`ServerModel` each, every property null where it says nothing): Ollama says
what each model can do (`/api/tags`, then `/api/show`), LM Studio the same
(`/api/v1/models`), unless another list is named, and an OpenAI listing says
only the id. A window is said only where it is set (Ollama's `num_ctx`, a
loaded LM Studio copy's), since neither says the default it runs the rest
with. The registry records what each said in the catalog
(`ModelCatalog.recordServed`), and a lookup puts it over models.dev property by
property: the provider's own entry, or for a model that entry lacks, the same
id anywhere in models.dev, the one guess across providers. Only what was said
is kept, so a newer models.dev is read at once; a provider that could not be
asked keeps what it said last, one no longer configured loses it, and the
listing is asked again when models.dev changes, not when what it said lands.
It runs at launch, so a pick of a listed model is known for what it is as soon
as its server answers.
