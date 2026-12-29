# Large results and reads in detail

The detail behind "Tools" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — a result too large to word
in full, the file it is saved to and its limits, and `read`'s paging. Read it
when changing how a result is worded for the model.

## Tools

**A result too large to word in full is saved to a file, and the model reads
its start and the path.** Claude Code's own mechanism, copied from what was
measured of it (Claude Code 2.1.321, probed from its own `Bash` and `Read` and
confirmed in its bundled source) rather than from memory of it: a result
longer than its tool's limit is written whole to a file, and in its place the
model reads

```
<persisted-output>
Output too large (49.8KB). Full output saved to: <path>

Preview (first 2KB):
<the first 2,000 characters, cut back to the last line break past 1,000>
...
</persisted-output>
```

word for word (`persistedOutput` in `templates.dart`), sizes in kibibytes to
one decimal. The limits are Claude Code's: `bash` at 30,000 characters
(`BashTool.outputLimit`), every other tool at 50,000, and none for `read`,
which bounds itself, and `ask_user`, whose result is the user's own words — a
tool's `inlineLimit`. It is one place for every tool, as Claude Code persists
in its tool-result layer rather than in each tool: `BuiltinAgent._savingLarge`
wraps each call's events, batched ones included, the way `_withNotes` does,
and `saveIfLarge` is the one test of "too large", which the user's `!` command
asks too, with `bash`'s limit. The file is `.entoli-output/<call id>.txt` in
the chat's workspace (`saveOutput`; the id made a file name by `fileStemOf`, as
a job's log is), beside the jobs' logs, so `read` and `tail` reach it from
every shell, a guest's included. The model is given it as an absolute path
(`shellPath`) — the guest's where the commands run in one, which `read` maps
back — so a `tail` after a `cd` still finds it; a job's log is named the same
way. It goes when the chat's workspace does. Not
`.entoli-tmp`, the model's own scratch it is told to fill and may clear: a path
the conversation still names must keep naming something. Never over another
call's file: a provider with no ids of its own numbers them per response, so
`call_0` comes round again and the next save is `call_0-2.txt`.

The path rides the result as a fact, `ToolResult.outputFile`, and the output
stays whole on the log — the chat shows all of it, and a mirror, which reads the
log and never runs the turn (see "Driving a turn from the other end" in
`packages/entoli_app/lib/data/sync/AGENTS.md`), shows all of it too, the path
naming a file on the home device only the home device's turns are ever given.
The projection words the notice from the fact, so a reload words what the live
turn did. A result with no file — a log from before this, or a save that failed
— is worded whole up to 50,000 characters and cut to its ends past that,
upstream's elision kept as the fallback; a `read`'s is always whole. The user's
`!` command saves on `bash`'s terms, onto `ShellRunPart.outputFile`.

What this replaced was the elision alone, at 10,000: a build log's middle was
gone with no way back but running it again, and every result up to the
threshold rode the context whole. The chat that prompted it spent 1.2M
characters on command output and 2.66M on reads.

**`read` pages, on Claude Code's terms.** With no `limit` it returns 2,000
lines from `offset` (`readLineLimit`), and says where the rest starts when the
file goes on — Claude Code leaves that to its description, and a silent cut
read as the whole file. A read is held to 25,000 tokens (`readTokenCap`),
counted the way the app estimates tokens everywhere else, four characters
each. Over it, a read of the whole file — no offset past the first line, no
limit — is the whole lines that fit, closed by Claude Code's `[Truncated:
PARTIAL view — …]` naming the next `offset` and `limit`; one line longer than
the cap is cut by characters. A read that named a range is refused with
Claude Code's own "File content (N tokens) exceeds maximum allowed tokens
(25000)…", the range being the model's to narrow. `readPage` is all of it.
