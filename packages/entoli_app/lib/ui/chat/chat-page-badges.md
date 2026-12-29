# The start screen's project badges

The project badges under the question, on the new-chat screen and on a chat
with nothing said in it yet; the rows' motion and the `settled` first build are
in `chat-page-empty-chat.md`.

The badges are the same discovery for projects: the switcher at the top of the
sidebar is the only other place one is named, and on a phone the sidebar is a
drawer. Picking one is `selectProject` — the switcher's own action, so nothing
that switches projects can disagree about what switching means; deleting a
project leaves for its device's default the same way (`Project._leave`). **The
badge is where the project changes**, and on this screen that is the whole of
what happens: `selectProject` writes the provider, the row redraws, and there is
no chat to take along or leave behind. Which badge is picked out is the open
chat's own project where there *is* one, rather than `selectedProjectProvider`
— so on a chat that exists the row says where this conversation is, and on the
new-chat screen it says where the next one goes.

**The default project is nothing selected**, and so has no badge. It is not a
project beside the others — it is the absence of one, which is what `null`
already means everywhere else it is written down. A `Default` badge would say
otherwise, and would be a thing to press to get back to where the app opens.
Pressing the selected badge is that instead, which makes the row a set of
toggles rather than a set with one always down.

The built-in projects have badges, and they are always on offer: `everyProject`
leads with them after the default, so a user who has never made a project sees
the built-ins alone rather than nothing. What the row names for one is its
label, not its directory — `Anon`, not `anonymous` — the same rule the menus and
the title bar keep. A built-in's badge carries its icon as the chip's leading
icon, and the sidebar's project menu shows the same icon beside the label; a
user project has no icon of its own — its badge carries none and the menu falls
back to a folder — since only a built-in ships one.

Under this device's badges, and only on the new-chat screen, sit **the paired
devices' badges** (`paired_project_badges.dart`): for each device that has
any, a `ConversationSeparator` line naming it (with "· offline" while it is
away), then its projects as `ProjectBadge`s, the default included, a project
there rather than nothing selected: all it listed while it is connected, and
while it is away those with a chat kept here, or the one being read. They come
from `projectListingProvider`'s `apart`, the sidebar switcher's own list, and
are not drawn in the combined project view, which folds them into this
device's. A project that leaves it while selected gives way to this device's
default one (`placeSelectedProjectProvider`). Ticking one is
`selectProject`; unticking it is this device's default. This device's badges
stay on screen whichever device is picked, unticked, so there is always a way
back. All of the projects sit above the `/`-`@` chips, so a pick changes only
what is below it and nothing above moves. They are `_EmptyChat`'s only under
`showSyncedCards`, which `_NewChat` alone passes: an existing empty chat has
no business listing other devices under its question.
