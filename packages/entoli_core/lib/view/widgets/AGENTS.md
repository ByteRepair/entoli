# Shared UI

`packages/entoli_core/lib/view/widgets/` holds what more than one page needs and
the core draws too: the `promptForText` / `promptForPair` / `confirm` /
`pickProject` dialogs and `copyToClipboard` beside them, `notify` and `say`
(notices, below), `showAnchoredMenu` and `showMenuAt`, `ContextMenuRegion`,
`ActionIcon`, `AttachmentChip` / `AttachmentStrip`, `DiscardGuard`, `PageBar`
and its `PageAction`s — every pushed page's bar, said as data and drawn as an
`AppBar` — `scrolling.dart` and `text_input.dart` — the sections below. The rest
of the app's shared widgets are `packages/entoli_app/lib/ui/widgets/` (see its
`AGENTS.md`).

`anchor.dart` is `Anchor`, a named region of the page that floating UI can be
anchored to: it registers its element in `Anchors` under an id, which is how
the UI measures it and cuts a hole over it, and says again when a layout puts
it somewhere new. `UiHold` (`view/ui_hold.dart`) is the other half of a
surface drawn over the whole app: whatever mounts such a surface takes the hold
— `UiHold.enter`/`leave`, one count per holder — and the app's commands, its
menus and its key handler stand down while `UiHold.held`. The tutorial package
uses both and re-exports `Anchor`; its ids are named for the widget they mark,
not for a step, so a page reads as itself with no guide running.

`ProviderLogoMark` (`provider_logo.dart`) draws a provider's mark on a washed
tile: from `packages/entoli_core/assets/logos/`, or in the theme's ink for
`ProviderLogo.generic` (the cloud) and `ProviderLogo.onDevice` (the chip).

`Paper` is Morning Edition's paper: a `Material` in the scheme's `surface`, with
`Corners` and, while `lifted`, the edition's shadow; its contents are clipped by
a rounded rect rather than the `Material`'s path. It is the one way anything is
raised: the sheet a docked page lies on, the composer's card and a picked row on
the desk. It is a `Material`, not a painted box, so ink lands on it rather than
under its shadow. See "The theme" in `packages/entoli_app/lib/ui/AGENTS.md`.

`Unfold` is how anything opens in place: what its builder builds grows to its
height and folds back away, ease-out cubic opening and ease-in closing over
200ms, and the builder is not called while it is shut, so a folder of
thousands folded away costs nothing. A workspace folder, the activities behind
"Expand activities" and the `/` and `@` menu all open through it, so they move
alike, and a chevron beside one is an `UnfoldTurn`, turning in step. What
changes height in place without opening, a card above all, is an
`UnfoldResize`, easing to its new size in the same time. All three
take no time where the platform asks for no animation. Closing, it keeps what it last built
open, ignoring taps: the menu has no matches left to build from the moment it
shuts, and a tap on a row folding away would take an option that no longer
matches. `rises` fades and slides it in as well, for what takes another's place:
voice mode's dock over the composer. `anchor` is the edge that stays put: the top for a folder's
contents, the bottom for the composer's menu, which rises off the field and so
pushes the conversation up rather than covering it.

`ContextMenuRegion` is how a row offers its menu with no button for it: a
right-click from any pointer, a held finger or stylus, a screen reader's long
press, and the Menu key or Shift+F10 while focus is inside. A pointer opens it
where it landed through `showMenuAt`, the rest over the row's middle. A held
mouse button does nothing, the mouse having right-click; that is a detector of
its own, since `supportedDevices` filters every recognizer in one. The region
is merged into one semantics node, or the long press would land on the node
above the row's and a screen reader would never offer it. The sidebar's chats
and the avatar editor's imported bots use it.

`DiscardGuard` is every editor page's way out: a pop with something to lose
asks, one with nothing leaves, and Save leaves by `Navigator.pop`, which the
guard does not stop. It asks for `edited` when the pop comes rather than at
build, since most of what a page edits sits in controllers that change with no
rebuild. Four pages had written it out, two the same way, one differently, and
two not at all — the trigger editor and the profile page, where back threw the
edits away. `DiscardButton` is the close in the bar of a page whose way out is
discarding.

`scrolling.dart` is the shared scroll rule, and it is two things. `nearBottom`
asks whether the view is close enough to the end to count as reading the
latest — the slack is the caller's, since a conversation and a five-line
transcript disagree about how close that is. `ScrollFollow` is whether a list
keeps itself at the end while new content lands on it, and the answer is the
user's, not the position's: a gesture toward the older messages detaches,
reaching the end again by any means attaches, and the caller's
`NotificationListener` is what tells it which happened. The chat page runs
one; its jump button and the
`_settleAtBottom` that lands a chat at its end are its callers' halves, not
parts of the class.

`text_input.dart` is the pair of things a field wants and Material does not
give it. `replaceIn` writes over a range and leaves the caret after it —
`CompletionField` types a completion with it and `TabIndents` an indent, and
they were the same four lines twice. `TabIndents` makes Tab type two spaces
rather than move the focus on, which every `CompletionField` of more than one
line has — the composer and a trigger's prompt — and so does any
`promptForText` of more than one line; the one-line fields are left alone,
since there Tab is how the caret reaches the buttons.

It wraps a field instead of being one, because `CompletionField`'s own
bindings are already on it: **the wrapper has to stay strictly outside them**.
Key events run from the focused node outwards, so the completion `Shortcuts`
sees Tab first and takes it while the menu has a match, and only what it
ignores reaches the indent. That is why `CompletionField` wraps the field it
has already built rather than anything nearer the `TextField`: moving the
wrapper inward kills tab-completion with nothing to say so, and a widget test
is what holds it. Merging the two into one shortcuts map is not the same thing
and does not work: `SingleActivator` has no `==`, so a second Tab entry does
not replace the first, it queues behind it. Shift+Tab is left unbound, so there
is always a key that leaves the field.

`ActionIcon` is the small icon button, and it carries the height the actions
row keeps whether or not anything is in it — the row and the buttons in it have
to agree on that, and a code block's bar now uses the same button. Its null
`onPressed` is the dead form, which is a thread arrow at either end of the
list. `copyToClipboard` is the other half of the same pairing: copying looks
identical afterwards whatever did it, so what was taken is said in a notice
from one place rather than each caller's own.

`showAnchoredMenu` is a menu under a button, as a **route**. A `MenuAnchor`
draws into an overlay instead, and an overlay is not popped by anything: the
back key passes through it to whatever is behind, which beside the chat is the
app leaving and inside the drawer is the whole sidebar closing. Neither is what
back means over a menu. `PopupMenuButton` gets this right by pushing a route,
and this is the same push without having to be the button — the project switcher
and the add-provider row keep the buttons they had. It takes the button's own
context, so both callers reach for a `Builder`: their build context is the whole
section, and a menu anchored to that hangs off the wrong edge. `showMenuAt` is
the same route at a point — where a right click or a held finger landed.

Streamed deltas are coalesced into one state update per frame: per-token updates
made the reply's text quadratic and rebuilt every visible bubble thousands of
times per turn. One buffer carries both kinds of delta, so switching between
thinking and reply flushes what it held — otherwise the two would fold into each
other's part.

`packages/entoli_core/lib/view/chat/activity/` owns the activities above a
reply and the drawer behind them; the bubble walks the parts and asks the
`ActivityCatalog` which each one is (see "Activities, on screen" in
`packages/entoli_core/lib/transcript/AGENTS.md`).

## A drawer

`openDrawer` pushes a page as a `DrawerRoute`: slid in from the right over
what it is about, which stays in sight under the scrim and takes no input. A
tap on it, or Escape, is the back key: `Navigator.maybePop`, so a
`DiscardGuard` inside still asks. Escape is the drawer's own shortcut, not
the app's `DismissIntent`, which a `Scaffold` in the page claims for its own
drawer and, disabled, still swallows while a field in it has focus. It is a
route rather than a `Scaffold`'s end drawer so `Navigator.pop`, `popUntil`
and `toConversation` treat it as any page, and a page pushed from inside
goes over the whole window. Wide,
the drawer is a raised `Sheet` 480 wide, the page's own margin, corners and
shadow; narrower, the same sheet flat and square against the edge. Below
`compactWidth` (600: a phone, an iPad's narrowest split) it is a plain page,
the theme's transition and a clear barrier that still keeps the page beneath
from input and from a screen reader, decided by the window rather than the
device. A resize moves between the three while it is open: the page is built
once under a `GlobalKey`, so it keeps its state and is not rebuilt as the
window changes, and whether it is a drawer is one field on the route, set
by the layout and handed to the route's scope by `changedInternalState` when
it flips. `InDrawer` says so to what is inside, which is how `PageBar` draws
a close in a drawer and a back arrow on a page, with no flag on the page.
A drawer pushed straight over another is stacked (`didChangePrevious`): no
scrim of its own, since the one below already dims the page, and a back
arrow, since leaving it returns to that drawer. A page between them breaks
the stack, so a drawer over a full page closes and dims again.
The chat's, a new chat's and a project's settings, the memories, a chat's
plan and context, a project's instructions, skills and agents, and the paired
devices open in one; one
opened from inside another stacks over it.

Where a drawer sits is its `DrawerAnchor` (`drawer_anchor.dart`), a sealed
class whose two cases each place the page and bring it in: `RightAnchor`, the
sheet above (`right`, or `narrow` at 360 for a short list, as the devices'
is), and `center`, a lifted box at most 560 square in the middle,
faded and grown in, which the project palette and the share dialog use.
Where the right sheet goes flat (narrower than `navBreakpoint`), or where the
window is too short to float it, the box runs top to bottom, square, the
change animated as the sheet's margin is. Whether a drawer stacks is its
anchor's to say (`stacksOver`): only over one in the same place, so a box
over a right sheet dims it and closes. The
route owns everything else — the barrier, stacking, the page below
`compactWidth` — so an anchor is only a layout and a transition, and a third
is one more case.

## The editor's parts

A `TextFileView` is given an `EditorDocument`, an `EditorKind` and a
`CompletionSource` (below). Each is an object that answers for itself, so the
view never asks which kind it holds.

The document is what is edited: a `FileDocument` or a `DraftDocument`
(`editor_document.dart`). It saves itself, reporting back through
`DocumentHost`, which the view implements: a file is written in place
(`savedInPlace`), a draft handed back to whoever opened it (`handBack`). It
says what Copy takes, and where on this device another app can open it
(`pathOnDevice`, null for a draft).

The kind (`editor_kind.dart`) is four parts, composed:

- `EditorToolbar` (`editor_toolbar.dart`) lists its buttons, each an
  `EditorTool` that says what it looks like now, or null for nothing, and acts
  through `EditorControls`, which the view implements. A new button is a new
  tool; an editor with fewer is a shorter list, as a message's Insert, Copy and
  Send are.
- `EditorLook` (`editor_look.dart`) is how the text is set: its font, its
  gutter and its padding, which go together. `CodeLook` is a code block's font
  with numbered lines; `ProseLook` a chat bubble's prose (`replyProseStyle`)
  with none.
- `EditorTyping` (`editor_typing.dart`) is how it is typed, and brings the
  More menu's items for changing it (`EditorKind.actions` adds them).
  `PreferredTyping` wraps and corrects as `EditorPreferences` say, offering
  Auto-correct and Wrap lines, with Alt+W for the wrapping. `ComposerTyping`
  always wraps and corrects, as the composer does, and offers nothing, so no
  kind can show a toggle that does nothing.
- `Caret` (`editor_caret.dart`) is where the caret starts: `Caret.start`, or
  `Caret.end` to carry on writing. It only moves the caret; the view scrolls
  to it once the editor is laid out.

`EditorKind.file` is a file's: code, its preferences, the caret at the start.
`EditorKind.prompt` is what `PromptEditor` opens a prompt or instructions in:
a file's buttons and typing, set as prose. `EditorKind.message` is a chat
message's: its own three buttons, set as prose, typed as the composer types,
the caret at the end.

A toggle out of the More menu, as a button in the bar, draws its on state in
the accent through its own `ButtonStyle`. An app bar's icon colour
(`appBarTheme.foregroundColor`) reaches its buttons through `IconTheme`, which
`IconButton` turns into one foreground colour for every state, so `isSelected`
alone showed nothing; a theme-wide fix cannot reach it, the bar overriding
that colour. Auto-correct is in the More menu, ticked there.

`re_editor` asks for its keyboard with auto-correct off and has no parameter
for it, so `KeyboardAutocorrect` marks a field that wants it and
`AutocorrectMessenger`, installed by the app's `EntoliBinding`, changes the
request on its way to the platform. It holds from the next time the keyboard
opens, which a tap on the button, being outside the field, closes.

## Autocomplete in the editor

`editor_completion.dart` gives `DocumentEditor` a completion menu the way a
customisable editor takes a completion provider, and the whole of it is that
one file. A `CompletionSource` is what a kind of text completes: asked with a
`CompletionRequest` (the document and the caret as an offset), it answers
`CompletionItem`s, each a row and the `TextEdit` taking it makes, and may
offer `CompletionStarter`s for the editor's Insert menu. It knows nothing of
the editor, so a source is a few lines over whole strings
(`TextEdit.between` turns a before and after into the one edit).
`EditorCompletion` runs a source against one `CodeLineEditingController`:
it asks again on every edit and caret move, holds the rows and the highlight,
turns offsets into the editor's line positions and applies the edit as one
replacement. Escape shuts the menu until the text or the caret moves.
`CompletionMenu` draws it, unfolding under the text.

The keys go through `CodeEditor.shortcutOverrideActions`: while the menu is
open `keyActions` puts up and down, return, tab and escape on it, and while
it is shut it is null, so every key is the editor's again. That is also why
it is ours and not `re_editor`'s own `CodeAutocomplete`, whose dismissal is
private, so escape and tab could not reach it. `re_editor` reads keys through
its shortcuts only on a desktop; a phone's menu is tapped. `TextFileView`
takes a source as `completions`, and the app's `PromptCompletions` is the one
there is (see "Shared UI" in `packages/entoli_app/lib/ui/widgets/AGENTS.md`).

While editing, `DocumentEditor`'s own `Focus` does not autofocus, since it
would win the focus from the editor under it and a draft, opened into
editing, would take no typing until clicked.

## Notices

`notify` and `say` show a notice, not a snack bar: a pill at the top of the
root overlay, under the status bar. A snack bar sits on the bottom edge, over
the composer, and swiping it away on a phone starts the system's home and
reach gestures. The notice hit-tests only itself, so the page under it stays
usable; it goes on a tap, an upward swipe or its timer, which a pointer over it
holds. One per overlay, the newest replacing the last rather than queueing
behind it. An error's waits longer and copies its text, which a snack bar did by
being selectable. A notice may carry one button (`NoticeAction`), such as a
reset's Undo; it waits as long as an error's, and pressing it closes it.

## The side panel frame

`SidePanelFrame`, `NavDrawer` and `navBreakpoint` are the core's, so the
workspace explorer can draw its sidebar the way the chat page does, in the
app and in the share viewer alike. A pushed page's panel is built from
`side_panel_bars.dart`: `SidePanelHeader`, the way out and the title, and
`SidePanelBar` under it, a row of buttons over a hairline whose actions are
icons named by their tooltips unless `iconButtons` is off: the workspace's
three are icons, the providers editor's one Add provider is labelled. The
workspace explorer and
the providers editor compose them; a row in either is a `PaperSlip`.

`SidePanelFrame` is a navigation panel beside a page where the window is wide
enough and the panel shown, and, where it is narrow, what its `narrow` says:
the page's drawer (`SidePanelNarrow.drawer()`, the shell's sidebar), a page
of its own with the content opened in front of it while the host's
`contentShown` says so (`SidePanelNarrow.page(...)`, settings' categories),
back returning to it through `onHideContent`, or nowhere, the content alone
the page and back leaving the route (`SidePanelNarrow.none()`, the providers
editor, whose list would repeat the one Settings opened it from).
`SidePanelNarrow` is a sealed class rather than an enum so that what only the
page needs is the page variant's to carry, and each variant answers its own
narrow `mode`. A `bar` builder gives the frame's Scaffold a bar for the mode
it is in, which is how settings titles a category in front of the list. The
page is at the same place in the tree in every mode, so a toggle or a resize
keeps whatever it holds; that is the frame's whole reason over a `Row` here
and a drawer there, which rebuilt the page each time the window crossed the
breakpoint. Whether the panel is shown is
the host's to keep — `shown`, and `onShow` for the frame's own button — so a
menu command and the button drive the same state. A page below reads where
the panel is with `SidePanelFrame.of` and puts `SidePanelButton.leadingOf`
in its bar: the menu button, opening the drawer narrow and docking the panel
again where it is hidden, and nothing where it is docked or a page — a page's
way back is its bar's back button. The panel slides in
and out, pushing the page over.

Wide, the frame is Morning Edition's desk and sheet: its Scaffold is the
desk, and its bar with it, since the theme's bars are clear and show their
Scaffold. The panel is clear over it, and the page lies on a `Sheet` raised
off it, with no divider between them. `Sheet` is in `desk.dart`, next to
`DeskScaffold`, which gives a pushed page the same two depths with no panel.
That page's `header` (a search box) lies on the desk above the sheet.
Narrow, the same sheet is flat and square, so crossing the breakpoint
rebuilds nothing below it. A panel in the frame is therefore a clear
`Material`. A row picked in it is a `PaperSlip`, which paints the selection
itself: paper laid on the desk, not a tinted tile. Where the list is a page
of its own (narrow settings, the workspace tree on a phone) it lies on the
sheet, and there the picked row is a tint instead. One Scaffold holds the
drawer — the frame's — so a page under it carries none of its own.

As pages, the content is pushed over the panel and popped off it by the
theme's own page transition — `pageTransitionsTheme.buildTransitions`, handed
the route the frame is on and run for that route's durations — so it moves as
any page pushed on this platform does, Cupertino's slide on the Apples and the
fade forwards or zoom elsewhere. Each page is under a `RepaintBoundary`
of its own, as a route's page is, because a transition may paint from the
canvas origin rather than its offset, as the zoom's snapshot does. Where that
slide is Cupertino's, the content is left by iOS's swipe from the leading
edge too, the slide following the
finger and deciding at the end as a route's swipe does (past halfway, or a
fling back). The route's own swipe cannot be it: the content's `PopScope`
turns it off while the content is in front, and on it would pop settings
whole rather than the category. Not a nested Navigator: a category pushes its
editors with `Navigator.of`, and they belong over the whole window, not inside
the frame. Docked, a pick switches the content at once, and a resize across
the breakpoint jumps to where the pages are rather than sliding there.
