---
name: verifier-setup
description: Install the formal verification tools (ESBMC, make and formal-lib) and show what came of each. Use when the user asks to set up ESBMC or formal verification, or when byte-repair-verify finds a tool missing.
metadata:
  cards:
    setup: |
      {"summary": "2 ready · 1 not installed",
       "tools": [
         {"name": "make", "ok": true, "detail": "GNU Make 4.4.1"},
         {"name": "ESBMC", "failed": true, "detail": "needs Homebrew, which is not installed",
          "link": "https://brew.sh"},
         {"name": "formal-lib", "ok": true, "detail": "1.4.0"}]}
---

This installs the tools formal verification runs on, with the user's consent,
and shows a card of how each one ended.

## 1. See what is missing

    sh <base directory>/scripts/setup.sh --check

where `<base directory>` is this skill's, given above. It installs nothing.
If everything is installed, say so and stop.

## 2. Ask the user

Ask with `ask_user` whether to install what is missing. List every missing
tool, with what it is for and where it comes from:

- `make`: runs every check of a project at once. From Homebrew on a Mac and
  from `apk` on a phone. Elsewhere the script cannot install it, so tell the
  user to use their system's package manager.
- ESBMC: the model checker itself. Its latest GitHub release, about 300 MB on
  Linux and 50 MB on Windows. On a Mac it comes from Homebrew, which also
  installs the libraries it needs, such as LLVM, z3 and boost, into the
  system.
- formal-lib: reads ESBMC's counterexamples for the report. From PyPI, into
  an environment of its own.

If the check says Homebrew is missing, tell the user that ESBMC needs it on a
Mac and that only they can install it, since it asks for their password:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

Install nothing before they agree. If they do not want one of the tools,
leave it out with its flag below; if they want none, stop.

## 3. Install

    sh <base directory>/scripts/setup.sh

with `--skip-make`, `--skip-esbmc` or `--skip-formal-lib` for each tool the
user declined. Run it with `background: true`, since the downloads can take
longer than a command may, and with `unsandboxed: true` where `bash` takes
it, since it writes outside the workspace. A tool that fails does not stop
the others, and one already installed is left as it is.

## 4. Show the result

Show the card with `show_card`, as the last line the script printed says. Then
reply in a sentence or two: what is ready, and for each failure what the user
can do about it. Do not repeat the card. If another skill sent you here, go
back to it once the tools it needs are there.
