# The publisher

A job of its own, so the one holding the keystore never also holds
`contents: write`. It is a matrix over the files the version job named, one
run per binary: handed several subjects, `actions/attest-build-provenance`
mints one bundle naming all of them, and a bundle on the release should be
about the file it sits beside. Each run attests its file and attaches the
pair — the App Bundle included, so the same check covers both channels:

```sh
gh attestation verify entoli-x86_64.AppImage --repo ByteRepair/entoli
```

**A release publishes every platform or none.** `needs: build` is the
whole called workflow, so one failed build job skips the publish matrix,
`testflight` and `play` alike: nothing is attached and nothing reaches a
store until every build passes. The fix is the failed job's, then *Re-run
failed jobs*, which rebuilds only those and runs the publishers after.

**A dispatch can leave platforms out.** Both workflows' dispatches take a
boolean per platform (`linux`, `ios`, `windows`, `android`, `macos`), on by
default; a release event has no inputs and builds all five. An unticked
platform's jobs are skipped, the version job drops its file from `assets` so
the publish matrix attaches only what was built, and `testflight` and `play`
run only with `ios` and `android`. "Every platform" above means every one
selected. A run with none selected fails in the version job.

**Every channel also waits on the release being published.** The `gate`
job runs after the builds and fails unless the tag's release exists and is
not a draft; the publish matrix, `testflight` and `play` all need it, so an
unpublished release ships to none of them rather than to some. It reads
with a `contents: read` token, to which a draft is a 404 — the same answer
as no release at all, and both mean the same thing here.

`fail-fast: false` on the matrix, since past the builds one entry failing
to attach should not cancel the others. `--clobber` is what makes
re-running safe. A re-run attests
and re-attaches files already built and checked rather than trusting a
rebuild to match. **A job that never checks out has no git remote** —
`gh release upload` reads the repository from it and dies with `not a git
repository` pointing at the runner — so the publisher names the repository
explicitly.

`workflow_dispatch` takes a tag and rebuilds an existing release rather
than making anyone recreate one: recreating changes its timestamp and
notifies every watcher a second time.

**Moving a released tag by force turns its release back into a draft.**
v6.0.0 was repointed at a fix with `git push --tags -f`, and GitHub left its
release a draft from that moment: the dispatched rebuild attached every asset
to it (the publisher's token can write drafts) while Play's read-only token
could not see it at all, so two channels shipped and one did not. The gate
now stops all three on a draft. After a repoint, publish the draft again —
which fires `release.yml` once more, a run to cancel when the dispatched
run's builds are already done — and re-run the failed jobs there.
