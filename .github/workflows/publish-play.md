# Google Play

`release.yml` calls `publish-play.yml` after the build, in parallel with
the publish matrix. The AppImage is installed as it is; the file sent to
Play is an input to something Google builds — the whole difference between
the channels.

**Play App Signing holds the project's own keystore, not a Google-generated
key, and that is what keeps the two channels interchangeable.** A
Google-generated key would carry a different signature than every APK
released so far and refuse to install over one, so moving either way would
start with uninstalling and losing chats, settings and workspace.
Uploading the project's key makes a move either way an ordinary update.
**A one-time, irreversible choice made when the app was created.**

**The first upload cannot come from here.** The Play Developer API refuses
to create an app's first release; a bundle goes up through the Console by
hand once, after which this workflow owns every release. No workflow can
detect and explain that state: it surfaces as an API error on a run that
otherwise looks correct.

Before the job works at all, none of it lives in this repository:

- a **service account** in a Cloud project with a JSON key, linked to the
  developer account by the grant below — and **Google Play Android
  Developer API** enabled on the project, if an upload says otherwise
- invited under the Play Console's **Users and permissions** with **Release
  apps to testing tracks** and, once production unlocks, **Release to
  production, exclude devices, and use Play App Signing** — both app-level,
  granted on Entoli. **Manage store presence** is not needed; release notes
  ride with the release
- the key stored as the repository secret **`PLAY_SERVICE_ACCOUNT_JSON`**;
  the job fails on an empty secret before downloading anything

That key is the one credential here that is cheap to lose: delete it in the
Cloud console and issue a new one in a minute. Rotate freely, on any doubt.

**Release notes are the GitHub release body, or nothing.** Play caps them
at 500 characters and rejects the upload rather than truncating, so a body
over the cap is dropped with a warning instead of cut. Only
`whatsnew-en-US` is written, the release body being English; a Greek
listing keeps what the Console holds. A release this job cannot read — a
draft, invisible to its read-only token, which the gate should already have
stopped — is uploaded without notes and a warning, not failed: the bundle is
what the job is for.

A rejected upload is usually Console state no workflow can supply — the
data safety form, the content rating, a reachable privacy policy, the
target API level and the declarations tied to specific permissions —
which expires or tightens on Google's schedule rather than a release's.

**Production is locked, so releases go to Alpha.** A developer account
opened after 13 November 2023 needs a closed test with at least twelve
testers opted in for fourteen continuous days before production unlocks;
internal and open testing do not count, and a tester who opts out and back
in resets their clock, so everyone has to be in on the same day.
`publish-play.yml` therefore names `alpha`, the closed track Play creates
with the app, and **`TRACK` and `STATUS` move together** back to
`production` and `${{ inputs.publish && 'completed' || 'draft' }}` in one
edit when Play unlocks it; `publish` is inert until then.

## The application id cannot be a job output

`release-build.yml`'s AAB job parses the id out of Gradle and writes
`dist/package.txt` into the `aab` artifact, and `publish-play.yml` reads it
back. The long way round, because **GitHub drops a job output whose value
contains a registered secret's value** — the signing key alias is a
substring of `io.byterepair.entoli`, so the output would arrive at the
publisher empty and Play would reject an upload naming no package, which
reads as a Play misconfiguration. The only sign is one annotation on the
build job, `Skip output 'package' since it may contain secret`. Nothing
leaked: the masking was working, the alias being a poor secret — a
substring of an id public in Gradle and in every release.

The check applies to outputs crossing a job boundary, not to files, and not
to a step output inside a job where the secret is not in scope, so the id
survives the artifact and the publisher, which references none of the
`ANDROID_*` secrets. Parsing stays in the job that checks out and builds,
so the id uploaded under cannot drift from the id built with.
