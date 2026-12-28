# A chat's pull requests

The badge at the end of a row, ahead of the offline and temporary ones, says
the chat's work is in a pull request: green while one is open, purple once all
that are not closed are merged, grey where every one was closed unmerged, with
how many there are. The row menu lists them above its commands, and picking one
opens its page.

**The app looks them up; the agent does not report them.** An agent forgets to,
and most merges happen on the host after its turn is over. Three classes do it,
one job each:

- `GitHubCli` (`packages/entoli_app/lib/data/pull_requests/`) asks `gh`, so a
  desktop with it installed and signed in has them and nothing else does. A
  branch with no PR of its own is asked about by the commit a worktree has
  checked out, and only a PR whose head is that commit claims it, so a review
  checkout named for the review still finds its PR while a base commit claims
  none.
- `PullRequestFinder`, beside it, knows which to ask about: the branch of each
  worktree in the chat's workspace (see "Project folder" in
  `packages/entoli_app/lib/ui/settings/AGENTS.md`), or its head commit where
  that branch is a local alias, and by address those found before whose
  worktree is gone or on another branch. A worktree more than five directories
  down is not looked for, a workspace being free to hold a whole dependency
  tree.
- `PullRequestWatch` (`packages/entoli_app/lib/app/pull_request_watch.dart`)
  knows when: as a turn starts, for what was merged since the last one, as it
  ends, for what it opened, as a chat is opened once thirty seconds have passed
  since its last lookup, and every three minutes for the five most recently
  updated chats. One chat is looked up at a time.

They are on `ChatState` for the reason `pinned` is, and reach a paired device
with it. `ChatRepository.setPullRequests` is their only writer: `saveState`
keeps what is on disk, as it does a title, or a turn opening from the copy its
room holds would undo the last lookup.
