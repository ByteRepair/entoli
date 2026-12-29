# The contract between direct and Omada chats

See `AGENTS.md` for the section index.

## The contract between direct and Omada chats

The two differ in who is in the room, and in nothing else the room decides.
**A direct chat** is the user and Athena: every say is hers, a reply naming
someone hands to no one (there is no one else), and a mention is a
delegation. **An Omada chat** adds the project's agents as participants: a
say naming members is answered by them, members hand off to each other by
mentioning one another in a reply, chain-capped, and a participant may
decline what it was handed with `end_turn` — never a say that reached it by
default. **Turning Omada off ends promotion for every turn
after it**, whatever the prompt names; what is already on the record stays —
history is fact. A regenerate answers the prompt again as it would be
routed now: by the agent it named while that agent is still in the room, by
the default route where it was deleted or Omada went off since. A reply is
carried on only by whoever wrote it, since carrying on appends to their
reply; one whose agent was deleted fails, saying so, and regenerating it is
the way on.

**The label is who spoke.** `Message.author` is stamped on every reply with
the participant the schedule routed the turn to, and nowhere else: never
where a participant merely used another agent's instructions, which would
put a name on a voice that was not theirs.

**The routing record rides the say.** `Message.addressees` is stamped where the
say is written — a fresh send as its turn opens (`Opening`), a say queued while
the room ran as it lands — with who the room resolved it to, sigils on. A
reply's is stamped on its `turnEnd` record when it closes `done` — its routing
is only known once its text is — and the handoff schedules off that stamp, not a
re-read of the text. A reply never addresses its own author: "hello @a, @b and
@me" was every member rescheduling itself. It is room data, not text:
`references` say what the text *named*, this says who the room sent it to, and a
member deleted from the library after the fact does not rewrite the room's past.
The wording half of it is the projection's, per viewer — see "The room's mail is
worded per viewer too" in
`packages/entoli_core/lib/model/projection.md` — and what
makes each participant's session current with it is the dispatch-time sync,
**`_syncSession`** (see "The agent loop": `BuiltinBackend._syncSession`, in
`packages/entoli_core/lib/agent/loop.md`).

**Logs from before Athena had a name** were brought forward by the 8.0.0
migration (`packages/entoli_core/lib/model/migrations.dart`): every reply with
no author became hers, every say with no addressees was addressed to her. The
sync protocol moved to 6 in the same release, so no older build's records reach
a newer one. Nothing reads the older shape.

**The room contract is My Team's note, not a per-turn overlay.** Every Omada
turn runs under `MyTeamProject`'s bundled note (`assets/prompts/projects/
my-team/system/instructions.md`): the room, the handles, `end_turn`, and that
every other participant's handle in a reply is handed a turn — worded once
for every participant. Each tells which one it is by the `You are @name`
line `participantInstructions` opens its prompt with. The project's own note
comes first where it ships one, and the user's instruction files are read on
top, the way they always are for a user project. A project's Omada answer
decides whether the note is there at all — a built-in's spec (`my-team` on,
everything else off), a user project's toggle — so flipping Omada off leaves
the next turn the plain prompt it had.

**The schedule is the room's order of speaking.** `Schedule.addPrompt` and
`addHandoff` put an item on each member's FIFO: a user prompt addressed by
its references, or a handoff — the reply that names them, one generation past
the turn that wrote it. `Schedule.dispatch` runs what the schedule holds,
asking the ordering's `admits` per item: **sequential** order
dispatches one item at a time — the mention list is the schedule, and what
follows dispatches at the settle it causes. **A member holds at most one
waiting handoff**: a later reply naming them replaces it — the later in the
thread kept, so the earlier is in the turn's history — rather than queueing
a second turn. Without that a room whose members all name each other fanned
out by the member count every wave, and the generation cap bounds depth, not
breadth (a three-member chat ran 85 turns under a cap of ten). **parallel**
order dispatches
one item per member at once, each FIFO's head, one turn per member still
standing, and the rest at the settles they cause; **relay** order keeps the
per-member rule and drops the wave barrier — the head of every FIFO whose
member has no turn in flight, dispatched while anything else runs. Either
way the item is off its FIFO before its turn opens, so a settle re-entering
finds the schedule behind it and not the item running.

**A handoff wave waits for the room to settle — in the wave orderings.** A
turn that finishes while a sibling is still speaking parks its reply
(`Schedule.park`); the settle the last sibling causes evaluates every reply
the wave finished, in finish order, against the cap read at dispatch. Relay
has no wave: a reply is evaluated the moment its turn is over, siblings
beside it notwithstanding, and what it names runs through the per-lane check
at dispatch — which is what "members start as soon as they are named" costs.
A generation is the dispatch wave an item belongs to — zero is the user's
own and uncapped, a handoff lands one past the turn that named it, and the
cap (`omadaMaxGenerations`, project override over app default) stops the
wave that would pass it. Under relay the finished turn's generation entry is
spent when its handoff is scheduled — waves overlap, so a wave's cleanup
cannot be the thing that retires the entry.

**A participant says nothing by calling `end_turn`, and silence is not a row.**
A reply is a message, and a model given only messages writes one — a thank-you,
an "all set" — that hands the room another turn; a text `pass` convention was
tried first and models wrote around it. The tool takes an optional `reason`,
ends the loop without another model call, and leaves the call on the log. A
reply that ended with it and wrote no text (`endedSilently`) names no one, so it
hands to no one; it is not drawn (`drawnAsRow`) and not worded into any other
participant's session, and it shows no running label. It does not clear what
siblings handed off — silence is nothing said, not a veto.

**A say nobody else was asked cannot be declined.** `end_turn` is offered
where the turn may decline its say, which the room decides as it opens the
turn (`Roster.byDefault`, carried to the backend as `mayDecline`): a handoff,
or a user's say that named its answerer, may be declined — the name may have
been incidental, and someone else is answering. A say that reached its
answerer by default — one naming nobody in the room, a command, a callback —
is the only answer the user will get, so the tool is not offered and silence
is not possible. The rule is the route's, not a name's: it holds whoever the
default route is. A resumed turn is carrying on a reply, never declining
one, and is not offered it either.

**A say is not refused: it steers, or it is queued.** See "Steering a turn"
in `steering.md` for the default. A queued say — `send(queue: true)`, the
outlined button beside Send or Alt+Enter, and every say no running turn can
read — lands on the log the moment it is said and takes its place in the
schedule, which is the one
queue, and dispatches when the room settles. Until its turn opens it is drawn in
the tray above the composer, under the steers, and not in the conversation
(`ChatViewState.queued`, which `drawn` leaves out): the conversation is what has
happened, and the running reply stays its last row, the one the caret is on.
What the room says in its own name — a reaction, an answer to the app's request
— waits unseen. The composer names what is on
offer: an empty field while the agent speaks shows Stop; anything typed shows
Send, and the queue button beside it where the say would steer — the room's
`steers`, asked rather than copied, since only the room knows who is speaking.
Where the say lands after the settle already read the queue — the turn was
finishing while it was typed — the say dispatches itself rather than waiting for
a settle that already happened. A say whose members are named schedules them
through the same ordering anything else takes. Under relay the settle part of
that rule shrinks to the member's: a say dispatches while the room is still
busy, and the per-lane check is what keeps a say for a busy member on their
FIFO.
