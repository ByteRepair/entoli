# Approvals in detail

The measurements, the classifier's prompt, the sandbox's grants, exits and
denials. Read it when changing the approval gate, the classifier, the sandbox
or how a denial is read.

The detail is in the notes beside this one:

- "The rules and the policy" in `approvals-rules.md` — `PermissionRule`, the
  tiers, the words a command is matched by, the policy read at every call, a
  rule's sandbox half, and the deterministic tiers.
- "The sandbox and its grants" in `approvals-sandbox.md` — what a confined
  command runs with, and the folders the sandbox is granted by default.
- "Who enforces the sandbox" in `approvals-enforcers.md` — Landlock, Seatbelt
  and MXC, the ruleset each enforces, and the `sandbox` switch.
- "Leaving the sandbox, and what it refused" in `approvals-exits.md` —
  `network` and `unsandboxed`, and reading a denial off the kernel's error.
- "Work folders and the grant nudge" in `approvals-work-folders.md` —
  `add_directory`, a project's work folders, and the note that steers the
  model toward a grant.
- "The classifier" in `approvals-classifier.md` — `auto` mode's classifier, its
  rubric, what was asked and its prompt.

`approveMode` (`meta.json` over `settings.json`) is part of the policy the
gate reads at every call (see "The policy is read, not held" in
`approvals-rules.md`), so a mode changed while a turn runs decides its next
call. A turn that keeps a
mode of its own passes it to `BuiltinAgent`, and that wins. A sub-agent runs
under the chat's mode, and its banner is shown in the chat, naming it. Three
modes: `ask` (every command waits for the banner), `auto` (a sandboxed command
runs, and a classifier model decides allow/ask/deny on the rest), `never` (run
everything). An older file's `approveCommands` bool migrates: `true` → `ask`,
`false` → `never`.

The `ApprovalRequestEvent` is emitted *before* the agent waits on it, because
the banner is where the answer comes from. The completer is therefore created
when the event is forwarded, not when it is awaited, and an answer completes it
in place rather than removing it — a user who clicks faster than the loop asks
would otherwise leave it waiting on a completer nobody holds. A turn that ends
with one outstanding denies it.

`ApprovalBanner` carries four actions: Deny, Allow, **Allow in Chat** and
**Allow in Project** — the prompt is where the decision lives, since nobody
opens a settings page to pre-approve each chat. The two always-answers write
the derived rule, which the running turn's next policy read finds. They are
offered where rules are writable — not a mirrored chat, where the banner is
being answered from the other device and the home device's banner asks the
question.

`ApprovalBanner` shows **the call, not the tool**. It named the tool and put the
arguments JSON under it at two lines and an ellipsis, which is a consent dialog
asking to be waved through: what is being agreed to is the command, and the
command was the half that got cut. It sits in mono on a plain surface inside the
banner, selectable so it can be copied into a terminal or a rule, capped at
`ApprovalBanner.mostHeight` and scrolling past it, so a
command of any length is readable without the banner burying the conversation it
is asking about.

Several calls waiting are one banner at a time (`ApprovalPrompts`), since a
stack of them outgrew the page. The way between them is the question panel's:
`PromptPager` and the segments and arrows drawn from it (`prompt_pager.dart`).
Only that is shared. The panel stands in the composer's place and the banner is
a card above it, so each keeps its own frame. The banner stays on the call
being read as others come and go, and one that takes an answered call's place
ignores the second half of a double click.

What it shows is `ToolApproval.argumentsText`, which is the field `ToolCall`
already carried and is now on both. The banner does not parse: `bash` has the
command in a local, `webfetch` has the URL, and `add_directory` the resolved
directory — each one line above the gate call that raises the approval, so the
wording rides with it. Digging
it back out of the JSON in the widget was the first version, and it meant a list
of argument names — `command`, `url` — kept in a widget file, describing tools
it is nowhere near. The raw JSON stays as the fallback for a tool that words
nothing, which is what a `ToolActivity`'s default detail does with the same
field.

It is its own file rather than the end of `message_bubble.dart`, where it used
to live: it is not a message, and the turn is what is asking.
