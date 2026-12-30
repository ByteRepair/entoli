# The sidebar drawer and the back key

`NavDrawer`, and why a drawer needs more than Material's back handling. How a
sidebar sits beside the chat or in a drawer is in
`packages/entoli_core/lib/view/widgets/side_panel_frame.md`; the app's other
drawers, which are routes, are in
`packages/entoli_core/lib/view/widgets/drawer.md`.

`NavDrawer` is the drawer `SidePanelFrame` gives the chat's sidebar, and the
only thing it says is a width: below Material's compact breakpoint it takes the
whole screen, since 304dp of panel on a phone leaves a strip of chat nobody can
read and nothing else. A width rather than a platform check, which is how every
other question of room is answered here — `navBreakpoint` above it, the bubble's
share of the line below. It is in core beside `ClosedByBack`, the other half a
drawer needs: the paragraphs below are what a second copy of either would have
to get right. It has no second user — Settings' categories are a `NarrowPage`
of their own.

The back key takes two halves, and a `Drawer` only brings one. An open one puts
a `LocalHistoryEntry` on the route it sits in, and a route holding one answers a
pop by dropping the entry rather than leaving — so if the press arrives, the
right thing happens. It does not arrive. Android forwards one only while the
framework has claimed it through `SystemNavigator.setFrameworkHandlesBack`; that
is dispatched off a `NavigationNotification`; and the only things that recompute
one are the `Navigator`'s route list changing and a `PopEntry` registering.
Opening a drawer is neither. So the platform still holds the `false` it was told
when the app had one route, keeps its own callback disabled, and finishes the
activity without Flutter hearing anything.

`PopScope(canPop: false)` in the drawer is that `PopEntry`, and claiming the key
is what it is for — not the pop, which the history entry would have handled.
`ModalRoute` consults its pop entries *before* `LocalHistoryRoute` gets a say,
so the scope does reach `popDisposition`, and the `doNotPop` it forces is what
makes the notification claim. After that the claim is all of it: the press comes
in, the route declines to pop, and `onPopInvokedWithResult` closes the drawer by
hand.

This shipped broken once, and why is worth more than the fix. A widget test
presses back through `handlePopRoute`, which calls the framework directly and
never consults the platform — so the missing half was exactly the half the test
could not see, and it passed against a build that closed the app on a phone.
Anything asserting about the back key needs `frameworkHandlesBack` beside the
press.
