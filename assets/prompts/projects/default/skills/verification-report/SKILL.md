---
name: verification-report
description: Record an ESBMC verification run and publish its report. The last step of byte-repair-verify. Use only when that skill says to.
metadata:
  cards:
    report: |
      {"project": "ini-parser", "run": "3", "date": "2026-12-08T10:15:00+00:00",
       "tool": "ESBMC 8.6.0", "summary": "2 verified · 1 failing · 0 skipped · +1 −0 since run 2",
       "verified": 0.667, "verified_text": "66.7%", "trend": true,
       "functions": [
         {"name": "parse_int", "icon": "warning", "status": "FAIL (code)",
          "detail": "s=\"-\", len=1: reads past the buffer", "bounds": "buffers of 16 bytes",
          "open": true,
          "issues": [{"heading": "array bounds violated, at src/parse.c:14 in parse_int",
                      "condition": "array `s' upper bound",
                      "states": [{"where": "main.c:9", "assignment": "len = 1"},
                                 {"where": "parse.c:14", "assignment": ""}]}]},
         {"name": "skip_ws", "icon": "check", "status": "PASS", "was": "was FAIL (code)",
          "detail": "16 properties"},
         {"name": "ini_find", "icon": "check", "status": "PASS",
          "detail": "9 properties (not re-verified; from run 2)"}],
       "coverage": [{"name": "Functions verified", "value": 0.667, "text": "66.7%"},
                    {"name": "Branch", "value": 0.825, "text": "82.5%"}],
       "history": [{"run": "1", "date": "2026-12-07T09:00:00+00:00", "text": "33.3%"},
                   {"run": "2", "date": "2026-12-07T16:30:00+00:00", "text": "33.3%"},
                   {"run": "3", "date": "2026-12-08T10:15:00+00:00", "text": "66.7%"}],
       "chart": "2.0,42.0 160.0,42.0 318.0,22.0",
       "notes": "parse_int's spec needs the user's call on a lone minus sign."}
---

This turns a verification run into the standard report: a card in the chat,
the same Markdown and JSON every time, and an HTML artifact with the coverage
history. The results come
from the verifiers themselves: each wrote
`<project>/.entoli/byte-repair/results/<run>/harness-<function>.json`, and the
script reads them, so you do not copy a result by hand. The history is kept
beside them, in `<project>/.entoli/byte-repair/reports/`, so it stays with the
code wherever it lives and grows across conversations that work on it. Do
not edit anything under `.entoli/` by hand.

## 1. Write what only you know

Write it as JSON with the `write` tool, to `chat:verification-run.json`:

    {
      "results": [
        {"function": "ini_find", "status": "SKIP", "detail": "nested loops (shell function)"},
        {"function": "parse_int", "blame": "spec",
         "detail": "the spec allows a negative result the code never returns"}
      ],
      "coverage": {"Branch": 82.5},
      "notes": "parse_int's spec needs the user's call on negative input."
    }

- `results`: only what the verifiers' files do not say.
  - A shell function, which no verifier checked: its SKIP, with the reason
    the spec gives.
  - A FAIL whose cause you traced further than the verifier did: its
    function, the `blame` you settled on (`code`, `contract` or `spec`) and,
    if it helps, a `detail`: one short line, under 100 characters, that the
    user reads at a glance. How you traced it goes in `notes`. You cannot change a status the verifier found;
    the script refuses it.
  - Leave everything else out. A function not verified in this run keeps its
    result from the last report, marked as not re-verified.
- `coverage`: optional. Any further coverage measure you have, by name, as a
  percentage from 0 to 100, such as ESBMC's branch coverage. Use the same names
  every run, so the history lines up. Leave out "Functions verified": the
  script computes it from the results.
- `bounds`: optional. Left out, the report gives the bounds the verifiers
  wrote.
- `notes`: anything the user should know that the table does not say: what
  changed since the last run, assumptions, what is left to do.

## 2. Run the script

    python3 <base directory>/scripts/report.py "$ENTOLI_CHAT_WORKSPACE/verification-run.json" "<project>" --run <run>

where `<base directory>` is this skill's, given above, `<project>` is the
project as a command names it, such as `$ENTOLI_PROJECT_WORKSPACE/ini-parser`,
and `<run>` is the run id you gave the verifiers. The report is named after the project's
directory, and each function's page shows its section of `spec.md`, its
`check` script, its harness and ESBMC's output, read from there.

If the project is a git repository, whether git keeps the records is the
user's choice, asked before the work started. On the project's first report,
add `--git keep` to commit them with the code, or `--git ignore` to keep them
out (the script lists `.entoli/byte-repair/` in the clone's own
`.git/info/exclude`, so the repository gains no file). The choice is remembered,
so later runs leave the flag off unless the user changes their mind.

Where the project is a git worktree, it is deleted with the conversation. With
`--git keep`, commit `.entoli/byte-repair/` after each report. With
`--git ignore`, copy it to
`$ENTOLI_PROJECT_WORKSPACE/verification/<project's name>/` after each report,
and copy it back from there before the first run of a later conversation.

The script stores the run and prints the report: every result, each FAIL's
counterexample as formal-lib read it from ESBMC's output, the coverage and
the notes. That is yours to reason from, in this turn and the next. The full
report, with up to 40 states of each counterexample, is the JSON file it
names after "Full report". If it refuses the input, it says what to fix: fix
your JSON, or for a verifier's file that is broken, run that verifier again,
then run the script again. A refused run is not stored. If it says a
counterexample was left out because `pf` did not run, the run is still
stored; offer to install it with the `verifier-setup` skill.

## 3. Show, publish and report

1. Show the report with the `show_card` tool, as the line the script printed
   starting "Show with the show_card tool" says: skill
   `verification-report`, card `report`, and that `file`. The card is the
   user's view of the report: every function's result, its counterexample a
   tap away, and the coverage over the runs.
2. Publish the HTML with the `artifact` tool, using the path and title on
   the line starting "Publish with the artifact tool". If you already
   published this project's report in this conversation, pass that
   `artifact_id` too, so the report updates in place.
3. Reply in two or three sentences: what the run found and what is left to
   do. Do not repeat the table or the counterexamples; the card shows them.
   Name the full report's path if the user asked for the results as a file.
