---
name: byte-repair-verify
description: Write C and prove its core functions with ESBMC, from spec to verification report. Use only when the user asks for formal verification, a proof of their code, ESBMC or Byte Repair. A plain request to verify, check or test code means running or testing it, not this.
---

This runs a verification task from the request to the report. You do the
spec, the contracts and the code yourself, in this conversation, because each
step needs everything the one before it found. Only the checks go to
sub-agents: one `esbmc-verifier` per function, run at once, since each is
independent and its ESBMC runs and traces would crowd this conversation.

The user's requests come first: if they ask you to skip a step, or to stop and
show results, do that.

## Before you start

Run `esbmc --version`, `pf --version` and `make --version`. If one does not
run, load the `verifier-setup` skill and follow it first. Without ESBMC
nothing can be verified, so if the user does not want it installed, say so and
stop. The other two are optional: without `pf` the report has no
counterexamples, and without `make` the Makefile is written but not run.

## Inputs

The user's request, and the project: the directory of the code being verified,
new, cloned or already there. It lives where your instructions say work goes.

Its verification history is kept inside it, in `.entoli/byte-repair/`. If the
project is a git repository, or will be one, and has no
`.entoli/byte-repair/reports/` yet, ask the user with `ask_user` whether git
should keep those records with the code or leave them out, and pass the answer
to the `verification-report` skill on the first report. Where the spec step
finds blocking questions, ask them in that same call if you can tell them from
the request alone, so the user is asked once.

Write files containing `__ESBMC_` text with the `write` or `edit` tool, not a
heredoc in `bash`: the command safety check wrongly flags that text in a
command.

## Layout

A new project gets its own kebab-case directory, for example `ini-parser/`:

- `ini-parser/spec.md`: the specification (`byte-repair-spec`).
- `ini-parser/src/`: the code, with its contracts (`byte-repair-contracts`).
- `ini-parser/harness/`: written by `esbmc-verifier`; never edit it.
- `ini-parser/Makefile`: written once (`byte-repair-verify`).
- `ini-parser/.entoli/byte-repair/`: the verifiers' results under
  `results/<run>/` and the verification history under `reports/`, written by
  `esbmc-verifier` and the `verification-report` skill. Never edit it.
  Whether git keeps it is the user's choice.

## Writing the code

- Write C. Use C++ only when the task requires it, and then avoid templates
  and exceptions, which ESBMC handles poorly.
- Keep each body to the decomposition in the spec: one job per function.
- `gcc` may not be installed, and you do not need it: ESBMC parses the source
  itself. Do not compile-check files as you write them. Do not run ESBMC
  yourself either; that is the verifier's job.

## Steps

1. **Spec.** Load `byte-repair-spec` with the `skill` tool and follow it.
   Ask the user its blocking questions there, before writing.
2. **Contracts.** Load `byte-repair-contracts` and follow it: every stub
   with its contract, before any body.
3. **Code.** Write each body. Do not change a contract statement while
   writing one; a contract that looks wrong goes through Changing a contract
   in `byte-repair-contracts`. Then write the Makefile below, once.
4. **Verify.** Pick a run id, the current UTC time as `date -u
   +%Y%m%dT%H%M%SZ` prints it, and keep it until you report: every round of
   steps 4 and 5 uses the same one. Send one `task` call per core function,
   under `esbmc-verifier`, all in one message so they run at once. Each
   prompt names the project both ways, as the file tools take it
   (`chat:ini-parser`) and as a command takes it
   (`$ENTOLI_CHAT_WORKSPACE/ini-parser`), or by its absolute path for both
   where it is outside the workspaces, the one function, the file that holds
   it, and the run id.
   A verifier sees nothing of this conversation; that is all it needs.
5. **Fix.** For each FAIL, trace the counterexample through the code
   yourself; the verifier's blame is a lead, not a verdict. Decide what is
   wrong: the code (fix the body), the contract or the spec (follow Changing
   a contract). Verify again every function the fix could change, under the
   same run id. After three rounds, stop and report what still fails.
6. **Report.** Load `verification-report` and follow it, with the run id.
   Its notes list every contract statement changed in the run, with the spec
   line behind each. Do not write your own report instead.

For a small change to a finished project, skip the steps it does not touch:
a fix to one body needs only steps 3 to 6 for that function, under a new run
id. Functions not verified again keep their last result in the report.

## The Makefile

Each verifier writes its function's command to `harness/<function>/check`.
The Makefile runs them all, so `make -C <project> verify` checks the whole
project:

    verify:
    	@status=0; for c in harness/*/check; do \
    		echo "== $$c"; sh "$$c" || status=1; \
    	done; exit $$status

The recipe lines start with a tab.

## Success criteria

- Every core function in the spec has a result in this run: PASS, FAIL or
  SKIP.
- Every contract statement traces to a spec line; every one changed in the
  run is listed in the report's notes with that line.
- No contract was weakened without the check in `byte-repair-contracts`.
- Every FAIL in the report has a blame you traced yourself.
- The reply calls nothing proven beyond what the report says.

## Output

The `verification-report` skill's card, artifact and reply, as it says.
