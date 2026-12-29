# The project palette

The switcher at the top of the sidebar opens `project_palette.dart`, and so does
Ctrl+K (Cmd+K on Apple's platforms). It is the whole screen below `compactWidth`
and a box in the middle above it, moving between the two as the window is
resized — `openPalette`
(`packages/entoli_app/lib/ui/widgets/palette_drawer.dart`), a `DrawerRoute` on
the centre anchor, which the share dialog is framed in too. The default project
and the built-ins sit above a rule, the user's projects below it, other devices'
projects under their own heading; each row is a spinner slot, the icon, the name
and its chat count. Below another rule are the chats of every project, the
paired devices' included whichever way projects are listed, each tagged with
its own: running ones first, then by when each was last touched.
Typing narrows both, projects by name and chats by title, the chats kept in the
same order. It reads the same `SidebarData` as the sidebar, so a project's count
and running dot agree with the list behind it. Picking a chat switches to its
project first, since the sidebar lists one project and would otherwise deny the
chat on screen.

A pick is returned to the opener rather than run in the palette: the palette's
ref is disposed by then, and the drawer a picked chat closes is the opener's.
The shortcut is a `HardwareKeyboard` handler in `AppShell` rather than a
`Shortcuts` widget, which hears nothing once focus has fallen back to the
route's scope above it. It is `Destination.switchProject` — see "The app's
commands" in `packages/entoli_app/lib/ui/AGENTS.md`. Deleting a project is on
its settings page alone.

New Project makes the project on the device the sidebar is showing, a paired
one included, from a page — name, description, the Omada switch, and under it
the project folder where this device's shell offers one — opened as a
palette of its own over the list rather than in its place, so back, Esc, the
system back key and iOS's edge swipe all return to the list with nothing
vetoing a pop: a page that refuses one loses the swipe outright. A blank
description is left unset, which is the default question; an empty string
would be a project that asks nothing. Create is the one pick run in the
palette: it waits there, spinning, until the project is made — on a paired
device, until that device lists it — and the palette closes after, or says it
could not be made.

The rows, the list they make, the New Project button and the new-project
page's controls carry the tutorial's anchors (`ui/anchor_ids.dart`), so a step
can point at any of them without the palette knowing the steps. So do the
switcher itself, the workspace, memories and settings buttons beside it, and
the project settings page — its body and its Delete Project button. The page
lays its rows out whole rather than lazily, so the delete button below the fold
is there to point at. The new-project page publishes whether the typed name is
one a project can be made with (`NewProjectNamed`), for what sits under it and
for the Create button alike.
