# The combined project view

Settings > General > Combined project view, on by default, makes a project of
one name one project across this device and the paired ones: one badge for it
on the start page with no line per device, one row for it in the switcher, and
every device's chats of it in one sidebar list. Off, each device's projects are
listed apart under it, as the sections around this one describe.

It is `ProjectListing` (`packages/entoli_app/lib/app/project_groups.dart`) and
nothing else: the start page, the switcher and the sidebar read its
`ProjectGroup`s, and only how it groups depends on the setting: one subclass
per view. A group is selected by its `home`, this device's project where there
is one, so a new chat in it is made here unless another of the group's places
was picked on the new-chat screen (`NewChatSession.place`, session state since
this view holds the selection to the home); a name only a paired device has is
that device's. `placeSelectedProjectProvider` holds the selection to that,
whatever set it. The copies on the other devices keep their own settings and
memories, so those two buttons beside the switcher are a menu of the devices
where the group is on several.

The memories button follows the shown project's memory setting: **Own** opens
that project's own store, **Shared** opens its device's default project's store
(the one its turns read), and **Off** leaves the button out altogether, as a
built-in with no memory does.
