# Domain tests

The model's own tests. The shared harness is in
`packages/entoli_app/test/AGENTS.md`.

## Turn keep-alive

`FakeBackend.runningTurns` is the one thing on it that a scripted turn does not
drive: a scripted turn is over the moment its events are yielded, so
`turn_keep_alive_test.dart` sets the ids by hand and watches what
`TurnKeepAlive` does with them. `abort` takes one back out, which is what makes
the Stop path end-to-end rather than two assertions. What the real one promises
— that a chat stays listed until its event stream has closed, not until the
agent stops — is pinned on `BuiltinBackend` instead, in
`builtin_backend_test.dart`.
