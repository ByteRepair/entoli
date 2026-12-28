# The side panel frame

See `AGENTS.md` for the section index.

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
