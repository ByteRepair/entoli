# The transcript

## Activities, on screen

What a reply is made of is the core's:
`packages/entoli_core/lib/transcript/`, which imports no widget. The UI
draws what it returns and decides nothing of what a row is. The layers, each
knowing only the one below:

- **The kinds** (`activities/`). `Activity` is one stateless class per kind: a
  tool run, a thinking block, an instruction read, a permission answered, an
  artifact or skill card. It answers `important` (does it stand on its own row),
  `node` (what it is on screen) and `detail` (what is behind it), as data, read
  through a `SettingReader` (`packages/entoli_core/lib/transcript/reader.dart`)
  — the drawing widget's ref — so what changes while a turn runs, a job's state
  or the plan, is watched by whoever draws it. `follow` is how an open detail
  re-reads its message as the turn runs: a tool run by its call, a thinking
  block by where it sits. **How a tool's calls look is its `ToolActivity`**: the
  node and detail, and the approval banner's glyph and question.
  `toolActivityFor` gives every other name the default ("Allow x?"). `BashActivity` sets the
  command apart with the exit code under it, labels it with the call's
  `description` where the model gave one (see "The command's label" in
  `packages/entoli_shell/lib/AGENTS.md`), and is the job once a call started one
  (`JobActivity`); `TaskActivity` is a `SubAgentActivity`, whose detail holds
  the sub-agent's own transcript, and so is `SendMessageActivity` where its
  `to` is a sub-agent of the chat (the exchange it asked for); the web tools
  show the query or URL.
  `JobActivity` and `SubAgentActivity` hold what they are drawn from, so a
  running pill opens the same detail with no call in hand, and so does
  `VoiceContextActivity`, which is about a message (`Message.voiceContext`)
  rather than a part of one: it follows the say or steer it went with, in the
  run of what comes next. A call is matched by
  the name the log recorded, never by what this device offers; a test checks
  every `ToolActivity` names a tool the registry has.
- **The nodes** (`activity.dart`). A sealed set, each a kind of *drawing* rather
  than a kind of activity: `LabelNode` (the one muted line — `Edition.warning`
  when it warns, `colorScheme.error` when it failed — a thought's tail
  streaming under it), `DiffNode` (a small write or edit as its lines),
  `OutputNode` (a card for what the turn made). A node knows its
  activity and run, and what pressing it opens: `node.open(handOff, source:)`
  goes through the UI's `TranscriptHandOff` — the artifact or skill for an
  `OutputNode`, and otherwise an `OpensDetail`,
  whose `detail(reader)` is the `ActivityDetail` — title, glyph, command,
  status, sections, actions, and a sub-agent's `NestedTranscript`. A running
  pill opens the same way (`Opens`), so nothing switches over what a press
  opens. A new node kind is a compile error until it is drawn. Glyphs are
  `TranscriptGlyph`s, which the UI maps to its pictures. A section's body is a
  sealed `DetailBody` — `DetailText` (a plain line), `DetailOutput` (verbatim
  program output, set in the monospace block) or `DetailProse` (model-written
  prose, set as markdown) — which the UI's `DetailBodyView` switches over to
  its renderer; `isError` is a status on the section, not a kind, since an
  error can be plain or output.
- **The layout** (`message.dart`). `MessageLayout.blocks(reader, moment)` is
  what `_rows` used to decide in the bubble: a `BubbleBlock` (its tint, files,
  what was said, what trails it — the spinner with its line, a running
  command's output, Retry), an `ActivityBlock`, an `ActivityRunBlock` of two or
  more unimportant activities behind one toggle, a reply's file, a `!` run, a
  `SteerBlock` (a `BubbleBlock` with a heading over it), a `CompactionBlock`
  where a compaction cut the reply and a `WorkBlock` where a mark on tracked
  work landed in it (`MessageLayout.inserts`). The layout numbers
  the bubbles it put out, in draw order, in the block itself
  (`BubbleBlock.number`), which is how `MessageBubble` and `findInChat` agree
  on which bubble a match is in. The caret-or-spinner rule, what breaks a run,
  and who the message says spoke (`Speaker`) are all here.
- **The rows** (`transcript.dart`). `Transcript.of` walks the thread into
  `MessageRow`s and the lines between them — the mode flips, a compaction's
  divider (which opens the summary it stands for, and whose failed row carries
  the retry), a mark on the chat's tracked work (`GoalRow`, `PlanRow`: a
  `WorkMarkRow`, whose label and detail are the core's too) — each under a `key`
  stable across a streamed delta. A compaction that cut the reply it names, and
  a mark that landed in one, go in `MessageRow.inserts` (`insertsOf`) instead
  of being rows of their own: the divider or the label is then the reply's own,
  standing after whatever the reply has said so far until it writes past it.
  `MessageActions` is what can be done to a message and does it: the
  threads and the steps between them, delete and its question, edit,
  regenerate, react — every rule of when each is on offer.
- **Ports**, bound at the root. `view/transcript_bindings.dart` is the
  drawing's own: `ActivityCatalog`, which `TranscriptActivities` implements
  over every kind. The catalogue is bound rather than imported because a
  sub-agent's detail holds a transcript that is made of activities: the
  layout depends on the abstraction, and the composite stays acyclic. The
  Flutter side has the same composite one level up — a detail draws a
  `MessageBubble` — and binds it the same way
  (`nestedTranscriptViewProvider`).
- **The host** (`transcript/host.dart`). Everything the drawing reads of its
  chat goes through `TranscriptHost`: the view state, the plan, a sub-agent's
  live message, an agent's face, an attachment's bytes, a job's log, and where
  the workspace is. None of it reaches
  `packages/entoli_app/lib/providers.dart`, so the drawing runs with no app
  behind it. The app's `AppTranscriptHost` maps it onto the chat providers;
  `packages/entoli_app/lib/core/app_transcript_bindings.dart` binds it, the
  hand-off and the ports above, and is what `main` and the harness both spread.
  The shared-chat viewer binds its own (see
  `packages/entoli_share_viewer/AGENTS.md`).

**The UI** draws all of it in `view/chat/activity/`: `ActivityNodeView` switches
over the nodes (`nodes.dart`) and hands each press to the node. What a press
opens is the `TranscriptHandOff` that `transcriptHandOffProvider` builds over
the context of what was tapped — `handOffOf(context)`. Both hosts' are a
`PageHandOff` (`view/chat/activity/page_hand_off.dart`), which opens a detail as
an `ActivityCard` that follows its source while it is open
(`showActivityDetail`, `card.dart`), the plan and an artifact on their own
pages, and says what an open threw. The app's, `ContextHandOff`
(`packages/entoli_app/lib/ui/chat/activity/context_hand_off.dart`), adds a file,
a skill, the agent's browser, the page a message is edited on (`editMessage`)
and the retry of a failed compaction (`retryCompaction`), so a bubble's Edit
shows exactly where `MessageActions.canEdit` says. `MessageBubble` keeps its
public shape and lays its message out through
`MessageLayout`, re-laid only when it is handed another message or other
inserts.

## Background jobs, in the reply

The `bash` call that started a job is drawn as the job (`JobActivity`, from
`BashActivity`), by its `JobState` from `ChatViewState.jobOf`: running, ended,
or lost. Running, the label says "Running in the background" and the drawer
has the command, "Running · pid" under the title, Stop beside the close
button, and the end of the log as it grows (re-read every half second while
the file changes). Stop and Run in the background are `liveCallActions`
(`activities/tool_run.dart`), read from the chat's `CallControls` for the
call — the one place they come from, for a command and a sub-agent, a
foreground call and a job. Ended, it says how, from the log's `jobEnded` call event
(see "The conversation log" in `packages/entoli_core/lib/model/AGENTS.md`),
with the last lines the chat kept and an Open log button to the whole log in
`TextFilePage`, disabled once the workspace no longer has the file and absent on
a mirror, whose workspace is elsewhere. Lost, it ended with the app, or on a
mirror, where only ends arrive, it is "not heard from". What marks a call as a
job is `ToolResult.jobId`, set where the job started: a call asking for the
background on a shell with none ran in the foreground, has none, and is drawn as
a call.

## Cards

The record, the drawing, skill and dynamic cards, `sm.json` and the kinds the
app ships are in `packages/entoli_core/lib/transcript/cards-in-the-reply.md`.
Read it when changing cards.

