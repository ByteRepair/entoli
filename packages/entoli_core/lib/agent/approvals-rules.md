# The rules and the policy

See "Approvals in detail" in `approvals.md`. What decides a call before any
mode does: `PermissionRule`, the words a command is matched by, the policy
read at every call, a rule's sandbox half, and the deterministic tiers.

Before the mode, the **rules** decide. `PermissionRule`
(`packages/entoli_core/lib/model/permission.dart`) names a tool, a pattern and
a decision, and the tiers merge chat over project over app (`meta.json`'s
`permissions`, `project.json`'s, the default project's); deny outranks ask
outranks allow whatever tier wrote it.

**A command is matched by its words, not its text.** The parse splits it at
its top-level operators into segments, and each segment is matched as
`plainCommand`'s words joined — its redirects already left out — so
`podman ps 2>&1 | head` is the segments `podman ps` and `head`, and nothing in
a pattern has to know shell syntax: `*` is anything, a trailing ` *` also
covers the bare command, and braces name alternatives (`{podman,toolbox} *`;
not `|`, which is the pipe, nor a bare comma, which arguments carry). Every
segment must find an allow, so a compound whose tail no rule covers is not
allowed by its head. A segment whose words are not plain text — an
expansion, a substitution — is matched by no rule.

**A deny or an ask rule holds where the parse cannot read.** Under a sandbox
nothing after the rules would judge the command, so `rulesMayMatch` asks
whether one could match any command in it (`commandHeads`: inside a loop or a
substitution too), reading an expansion as anything: with a deny on `rm *`,
`do rm $f` is refused and `do head $f` is not. The refusal tells the model to
write the command so the rule can read it; an ask rule raises the banner, but
in `never`, where an unattended turn would wait on it forever. An allow rule has
no such reading: it needs the words. On a phone, whose sandbox leaves the
network open, and for a call granted it, the `webfetch` rules are read over a
command's fetchers the same way (`fetchRulesMayMatch`).

**The policy is read, not held.** The repository hands a turn a
`PolicyReader` (`TurnSettings.policy`), and the agent calls it at every gated
call: a rule saved from a settings page while a turn runs, or written by a
banner's "always", covers the turn's next call with nothing pushed anywhere.
It is cheap — the project files are held in memory — and the agent reads `~`
in a rule's writes, a file tool's pattern and the `writableDirs` with its
own file-tool resolver, so a rule is in the words of the path it meets,
guest or host. A sub-agent is handed the same reader.

A rule answers two questions, separately: its `decision` is whether a match
is asked about, `unconfined`, `network` and `writes` what a matching `bash`
run may touch — no Landlock at all, the network beyond localhost, or extra
directories beside the turn's grant. Either may stand alone: `decision` is
optional, so "ask, but run podman unconfined" is one rule. They are separate
because an allow stops the asking, and the sandbox matters most for exactly
the runs nobody watches. The sandbox half applies to the commands the rule
matches and no others (`rulesSandbox`): a run is unconfined or networked
where every segment that could use the freedom matches a rule granting it —
a segment the parse proves reads only (`podman ps | head`) has nothing to use
that freedom for and does not hold it back, and at least one segment must
match — and `writes` are the union of the matched rules'. The turn's grant is
the chat's workspace, its tmp, the project's workspace beside it, and the
tiers' `writableDirs`.

The two "always" banner answers on an ordinary banner write the derived rule:
`ruleFromApproval` reads the command's leading words, the file's directory or
the fetch's host, and the repository persists it to the tier the answer
named before the answer reaches the turn.

**The deterministic tiers answer before any mode does.** Where the rules
leave a `bash` command uncovered, the parse is consulted per segment, and
every segment must find a cover before anything runs without asking: a
segment the parse proves **non-modifying** (`safe_command.dart` — the
read-only programs, git's read-only subcommands, with `-C` or without, their
guarded write-capable flags, a `sed` whose whole script is one of the printing
commands it lists, the redirects; anything its words cannot name stands
down), or a fetch the network rules cover: a `webfetch` call and a `curl` or
`wget` segment share one decision, and the webfetch banner's standing answer
writes a `webfetch *` rule covering both carriers. What the tiers do not
cover asks, in every mode — a git commit outside the workspaces included,
which a rule answers for where it recurs.
