# A drawer

See `AGENTS.md` for the section index.

## A drawer

`openDrawer` pushes a page as a `DrawerRoute`: slid in from the right over
what it is about, which stays in sight under the scrim and takes no input. A
tap on it, or Escape, is the back key: `Navigator.maybePop`, so a
`DiscardGuard` inside still asks. Escape is the drawer's own shortcut, not the
app's `DismissIntent`, which a `Scaffold` in the page claims for its own drawer
and, disabled, still swallows while a field in it has focus. It is a route
rather than a `Scaffold`'s end drawer so `Navigator.pop`, `popUntil` and
`toConversation` treat it as any page, and a page pushed from inside goes over
the whole window. Wide, the drawer is a raised `Sheet` 480 wide, the page's own
margin, corners and shadow; narrower, the same sheet flat and square against
the edge. Below `compactWidth` (600: a phone, an iPad's narrowest split) it is
a plain page, the theme's transition and a clear barrier that still keeps the
page beneath from input and from a screen reader, decided by the window rather
than the device. A resize moves between the three while it is open: the page
is built once under a `GlobalKey`, so it keeps its state and is not rebuilt as
the window changes, and whether it is a drawer is one field on the route, set
by the layout and handed to the route's scope by `changedInternalState` when
it flips. `InDrawer` says so to what is inside, which is how `PageBar` draws a
close in a drawer and a back arrow on a page, with no flag on the page. A
drawer pushed straight over another is stacked (`didChangePrevious`): no scrim
of its own, since the one below already dims the page, and a back arrow, since
leaving it returns to that drawer. A page between them breaks the stack, so a
drawer over a full page closes and dims again. The chat's, a new chat's and a
project's settings, the memories, a chat's plan and context, a project's
instructions, skills, agents and MCP servers, and the paired devices open in
one; one opened from inside another stacks over it.

Where a drawer sits is its `DrawerAnchor` (`drawer_anchor.dart`), a sealed
class whose two cases each place the page and bring it in: `RightAnchor`, the
sheet above (`right`, or `narrow` at 360 for a short list, as the devices' is),
and `center`, a lifted box at most 560 square in the middle, faded and grown
in, which the project palette and the share dialog use. Where the right sheet
goes flat (narrower than `navBreakpoint`), or where the window is too short to
float it, the box runs top to bottom, square, the change animated as the
sheet's margin is. Whether a drawer stacks is its anchor's to say
(`stacksOver`): only over one in the same place, so a box over a right sheet
dims it and closes. The route owns everything else — the barrier, stacking,
the page below `compactWidth` — so an anchor is only a layout and a transition,
and a third is one more case.
