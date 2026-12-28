# Workspace instructions in detail

The detail behind "Workspace instructions" in
`packages/entoli_core/lib/agent/memory/AGENTS.md` — the files `loadInstructions`
reads, the linked instruction files, `@path` imports, the nested walk,
injection once per conversation and the read stamps. Read it when changing
which instruction files reach a turn or how they are read.

## Workspace instructions

`loadInstructions` reads two files, and the walk is not there anymore: the
user's global one, at the root of the data directory — outside every project
and every workspace, so the file tools cannot reach it and it is the user's
writing rather than the model's — and the project's, at its workspace root,
which its conversations share. There is no chat-level file: a chat's workspace
is scratch, and rules that stand for one chat have no room in a place the next
turn's scratch files share. The files are read into every turn: there is no
switch to turn the reading off, because a user who writes a standing rule
expects it to be in force, and the ways a turn may withhold what a file pulls
in are the ones below. The two render in that order, global first, and a file
whose path matches one of the user's exclude patterns is skipped wherever it
would be read — the patterns are globs, anchored, `**` spanning directories,
and a pattern with no slash matching the file's name alone.

On a desktop the user can also link files from anywhere on the machine — a
`~/.claude/CLAUDE.md`, another repository's AGENTS.md — from the profile page,
in an order they choose. They are read right after the global file, as more of
it (`InstructionKind.global`, references left as text), and before the
project's. The list is `<dataDir>/instruction_files.json`
(`LinkedInstructions`), linked by path rather than copied, so an edit made in
the user's own editor is in the next turn and an edit made here reaches the
original. Being paths on one machine, the file is out of backups and sync. A
project's page switches each of the user's files off for that project, the
global one included: every file is on until switched off, so only the
exceptions are stored, and a file linked later reaches every project. Phones
and the browser get no list: their pickers hand back a copy or no path at all.

A project with a project folder (see "Project folder" in
`packages/entoli_app/lib/ui/settings/AGENTS.md`) also reads the AGENTS.md at
that folder's root, last and as `InstructionKind.directory`, the label the
nested walk would give it, with its references left as text. It is the user's
repository, so its rules apply from the first turn rather than from the first
`read` in it. The chat's worktree holds the same file under another path, so the
nested walk skips a file whose text is already in front of the model
(`LoadedInstructions`). Only the walk does: two imports with the same text in
different folders reach different files.

The context page counts all of these, the project's file and its imports
included, as one "Instructions" segment, apart from the system prompt they are
rendered into and from the profile, which is the "About the user" block and the
reply style. A built-in project's note stays under the system prompt: the app
wrote it.

A built-in project that ships a note of its own, and does not ask for the
user's files after it (`includesUserInstructions`), reads no file at all: the
note, embedded at build time from `assets/prompts/projects/<project>/system/`,
is the turn's instructions in full, and the nested walk on a file read is off
beside it, since there is no file anywhere to pull in.
`anonymous` is the one today — the app's short account of what an anonymous
chat is, which nothing on the user's disk can delete or edit away from under
a turn.

An `@path` line in the project's file imports the file it names, depth-first
after its importer, to a depth of five, and only inside the project workspace
— on by default, and the settings page is where a user takes it back. The
global file's references are left as text: a file that stands for every
project importing one of a project's files would be a project leaking into the
rest. Every file loads whole whatever its size: rules cut short or left out are
rules silently broken. One over `largeInstructionChars` is warned about
instead, an ochre label where it was read and a line on the Context page
(`ContextUsage.largeInstructions`), so the user can trim it. Where they leave a
small model no room, the turn ends on an error saying so before a request is
made (`BuiltinAgent._noRoom`): compacting shrinks only the conversation, and
would run again after every turn.

A nested `AGENTS.md` found above a file the agent reads mid-turn joins the
turn where the nested switch is on, and that one defaults on too: a
directory that writes its own rules is a place the user meant to have them.
The walk goes from the file's directory up to the repository the file is in
— the first directory holding a `.git`, a worktree's file or a checkout's
directory, its own AGENTS.md included — and to `/` only for a file in no
repository: the agent's real work is often a repository elsewhere on the
machine, its rules sit at that repository's root, and the folders it sits in
are not its rules. An AGENTS.md read on purpose is not appended to itself.

**A file is injected once per conversation, not once per turn.** The claim
set the labels spend — what the history's `InstructionsPart`s name — is
also what decides injection, so a file an earlier turn's result already
carries is not sent again; it is counted from the last compaction, so the
rules a summary stands in for come back with the next read that reaches
them. Per turn, as it was, a long session of reads in one repository sent
the same 150 KB of rules with every turn's first read, and that alone was
most of the context. `Turn.loadedInstructions` still holds what this turn has
met, the up-front files with it. They render as
"## Workspace instructions" — the one section of the second message with no
preamble of its own, because these are the instructions.

Only `read` walks. A `cat` or an `ls` through `bash` brings nothing in, so a
`bash` result that does a file tool's work (`isFileToolWork`: a reader naming
a file, `sed` on one, a write through a redirect) carries `fileToolReminder`,
on the reply's first such call and every `fileToolReminderEvery` after. The
projection adds it, counting the reply's own calls, so a reload words what the
live turn sent and nothing is logged.

**`write` and `edit` refuse a file the model has not read**, and one that
changed since: `BuiltinSession.readFiles` stamps each read, write and edit
(modification time and size), and an existing file whose stamp is missing or
stale is refused with an answer telling the model to read it first. A file
that does not exist is a `write` creating it and needs no read. The check runs
before the gate, so a refusal raises no banner, and again inside the run. The
stamps are kept for the session's life, across its turns and its rebuilds —
a resume after the step limit or a stop rebuilds the session, and clearing
them there refused edits to files read a step before. A stamp is checked
against the disk anyway, so one that outlived its read answers "changed
since", never a wrong yes. A chat opened after a restart starts with none.

`read` on a directory lists it — its entries sorted, directories marked with
a slash, cut at 500 — rather than answering "File not found" for a path that
is plainly there.

**The first reach of each file is recorded** as an `InstructionsPart` on the
reply — the turn's up-front load one part naming every file it first put in
front of the model, a nested pull-in its own part — and drawn as an
activity label. A later turn re-reading the same file records nothing: the
claim set is derived per turn from what the history's parts already say, so a
rewind takes the record back with it and a retry records nothing. The part
carries paths, not content — the content rides the system message — and its
label's drawer says what was read and whence, never what the files said; a
`read`'s own drawer is cut below the rendered block for the same reason.
