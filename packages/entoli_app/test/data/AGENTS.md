# Data tests

What the data-layer tests and the services they exercise stand on. The shared
harness and the fake clock rules are in `packages/entoli_app/test/AGENTS.md`.

## Downloading and the model stores

Downloading runs the real store over
`packages/entoli_app/test/data/fake_network.dart`. What is worth pinning is the
shape of what lands on disk — the marker that says a model is whole, and the
nothing a cancelled download leaves behind — and none of that needs a socket.
`FakeNetwork` answers each path with a body in two halves and holds between
them, which is where a test cancels; closing it ends the response where it got
to, because that is what a cancelled download is relying on to stop.
`voice_model_store_test.dart` is the first, `file_local_model_store_test` adds
the checksum — a GGUF that arrived wrong is not kept — and
`file_rootfs_store_test.dart` goes one further by unpacking with the machine's
real `tar`: the execute bit and the symlink it writes are the whole reason the
app shells out to it, and only a real one proves they survive.

`downloads_test.dart` is what the catalogs share rather than any one of them:
the notification a phone gets while the app is off screen, which is the one
thing `Downloads` owns that no page draws. `installing` on both store fakes
holds a download open so there is a mid-flight to assert about, and `failWith`
on the voice one is a download that stops.

## The CLI providers

`TestApp.create(clis: …)` is the CLI programs the welcome tour installs and
signs in, and the default is a `FakeCli` of each, installed
and signed in, so no test spawns a program. `installed: false` with an
`installing` completer holds an install open; `signedIn: false` makes
connecting one run a sign-in, a `FakeCliProcess` in `processes` that the test
prints the page on (`say`, `complain`) and ends with `finishSignIn`. What the
real programs are asked — the release each publisher states, the checksum,
the unpacking, the link found in what a sign-in prints — is
`cli_provider_test.dart`'s, over `MockClient` and a fake process.

## The local runtime

`TestApp.create(localRuntime: …, localModels: …)` is the same pair for the
On-device page — whether this build runs models at all, and which are
downloaded; the harness puts the two together as a `LlamaEngine`, or a
`NoLocalEngine` where there is no runtime. **Only the runtime is faked**:
`FakeLocalRuntime` and its `FakeLocalInstance` stand in for a server, and
`Residency`, the client, the prompt cache and the prefill are the real ones over
them, so a test of any of those exercises the code every runtime shares rather
than a copy of it. `FakeLocalRuntime.served` is one entry per serve, including
the ones answered from what was already loaded, since "it did not load a second
copy" is worth asserting; `events` is its loads and stops in order, the order
`Residency` promises. What is on disk is `localModels`, a separate list from
what is loaded for the reason the real one keeps them apart: every downloaded
model is in every picker, and only the ones asked for are loaded.
`ready: false` is a model that will not load, which is the one failure the page
has to draw — and reaching that row means serving it in the test
(`app.serveLocal`), because the settings page starts nothing. `loading` is a
completer a load waits on after its row is published, which is a model still
coming up and is where a warm-up sits; `hold` is one a generation waits on after
its first chunk, which is a prompt still being read and is where a warm-up's
Stop lands; `chunks` is what every generation yields, and `restores` whether a
saved prompt is found. `testLocalOptions` is what a turn would serve with, and
the test warm-up is built from it: a loaded model is reused only under the same
options, so two spellings would reload it.

`TestApp.create(prefill: true)` builds a real `LocalPrefill` over the engine and
exposes it as `app.prefill`, since what a page shows of a warm-up and what
stopping one reaches are its own. A page drawing one has a spinner on it, so
`pumpAndSettle` never returns and those tests pump instead.

What llama.cpp is actually asked to do is `llama_server_test.dart`.
`llamaLaunch` is a pure function there for the reason `proot_test.dart` is one;
the engine itself is exercised over a `LlamaRuntime` on `/bin/false`, which
cannot come up — and that is enough, because a failed load still takes its
place in the list, so the eviction order is testable without a server that
answers.

## Live sessions

`FakeLiveSession` is a live conversation with nobody at the other end, which
`FakeBackend.composed` hands a session in `VoiceStyle.conversation`: `say` is
what the voice reports and `reports` what it was told. `FakeLiveCall` is a
realtime call's device half, for `RealtimeSession` over a `MockClient`, and
`FakeLiveAudio` the microphone and speaker as samples, for
`GeminiLiveSession` and the streaming transcriptions over a `FakeSocket`
(`test/data/builtin/llm/fake_socket.dart`).

## Sub-agents

`sub_agent_test.dart` runs sub-agents over the real backend, repository and
`SubAgentRooms`, the model and shell faked. It seeds a killed sub-agent the
way a kill leaves one: `recordsOf` its ask, named after the call, and a reply
with something in it and no `turnEnd` after it.
