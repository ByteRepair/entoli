# Local prompt cache notes

See `AGENTS.md` and `models.md` for how models run.

## Prefilling the system prompt

See `prompt-cache-prefill.md` — how the system prompt is split from the
per-chat turn prompt, how `LocalPrefill` warms it, and the invariants that end
a warm-up. Read it when changing prompt splitting or warm-up.

## Persisting the KV cache to disk

The prefill only ever helped the *first* turn. Reopening a long multi-turn chat
was the same wait made worse: with the live server gone (a reload, an app
restart, the model evicted for another), the whole history — thousands of tokens
— is reprocessed from scratch, which on a phone is minutes just to resume a
conversation the user already had. `PromptCache` closes that by having the
instance save its prompt state to disk — llama.cpp's slot save/restore, for a
`LlamaInstance` — and restore it when the chat comes back. Which file, when,
and which to throw away is the cache's, once for every runtime; writing and
reading one is the instance's.

**It is content-addressed, and that is what keeps it the provider's own.**
Nothing hands it a chat id: a dump is keyed on a hash of the prompt prefix that
produced it (`promptPrefixKeys` — one key per message boundary, over the messages
and the tools that head every request, each the hash of the key before it and
its own message, so the whole is one pass), so no identifier crosses
`LlmClient.stream` and no interface a hosted provider shares grew a method — the
same constraint the prefill kept. `PromptCache.lookup` is one request's place
in the cache, a `PromptEntry`: `LocalClient` warms it before the call and keeps
it after, the prefill warms it and keeps its body. Both are best-effort, so a
miss or a build without slot save/restore just pays the prompt the way it did
before. The keys are over the messages as the agent sent them, its two system
messages apart, so the body is a key of its own; the instance is handed them
merged (`mergeLeadingSystem`), since a chat template refuses a second. The code
is `prompt_cache.dart` (the disk and the pure key/eviction math) and each
instance's `saveState`/`restoreState`, handed the file's whole path.

**That `/slots/0` is why the server has one slot (`-np 1`).** Its default is
four sharing the pool, each request routed to whichever slot's prompt matches
best, so a turn could run in slot 2 while slot 0 was saved under its key. What
one slot costs is concurrency: two sub-agents on one model take turns, which on
a phone's cores is close to what they were getting anyway. `--cache-ram 0` sits
beside it: the server's own RAM prompt cache defaults to 8 GiB of slot states
in host memory, which `kvBudgetBytes` does not count and a phone cannot give,
and the disk cache is this app's answer to the same question.

**Invalidation is the keying, not a bookkeeping step.** A rewound or edited chat
hashes to a different key, misses, and its stale dump ages out of the LRU on its
own. A dump is also unreadable by a different model, context length, device or
kind of file, so the filename carries a namespace of exactly those, which the
instance says (`LocalInstance.stateNamespace`): llama.cpp's kind is its `q8`
KV quant, MLX's its own. A change to any of them lands the dump where nothing
looks for it, and the old namespace's files are reaped by the byte budget rather
than tracked. One directory holds every namespace, because `--slot-save-path`
takes a basename and the name is where the namespace rides; the server and the
cache are built from the one join (`PromptCache.dir`, handed to `LlamaRuntime`
as its slot save path) so they cannot disagree on it. A file a runtime keeps
beside a dump under the same name and more — MLX's `<dump>.json`, the messages
it covers — goes with the dump when it is evicted.

**On by default at ten prefixes** (the "Cached prompts" picker; `Off` writes
nothing), because the win is large and the reopen is the common case. The dumps
are not small — a few thousand tokens of a 2B's KV is on the order of hundreds of
megabytes even at the `q8_0` quant the server runs with when the cache is on — so
there are two bounds: the newest N of the active namespace, and a disk budget
across every namespace so an abandoned model's dumps cannot pile up. The quant is
near-lossless but still a change to generation, so it rides on the cache being
on: turn it off and the server runs f16, the behaviour it had before this.

**The number counts prompts, and the picker used to say chats.** One dump is one
turn: `LocalClient.stream` saves after a reply that ends the turn, not after a
step that ends in tool calls — the next step is served by what the model still
holds, and a write of its whole state per tool round would hold each one up for
nothing. The bound is over every chat at once rather than per chat. The
setting is `localModelKvCachePrompts` now; 8.4.0's migration moved the old
key's value under it, so nobody's choice is reset. Which bound actually bites
is the disk budget more often than the count:
at 128 KiB a token for the 4B, halved by `q8_0`, a 3,000-token prompt is around
190 MB and four gigabytes holds about twenty.

The prefill persists too, but the shortest key — the system+tools body every
chat shares (`keys.last`) — so the warmed body survives a reload and every
chat's own restore finds it. That last clause is only true because the body is
its own message: while the workspace was in it, a chat's shortest key was over
its own directories and the warm-up's dump sat there unread. It serves with the
same threads and cache flags a real turn does, or the first turn would find the
server launched differently and relaunch it, throwing the warm away.

**Eviction reads a dump's date as when it was last used, not when it was
written**, and `PromptCache.warm` touching the file it restored is the whole of
what makes that true. It matters because of the body: nothing but the prefill
ever writes it, so on write order it is the oldest of its namespace within a
chat or two and the oldest file outright soon after, and both bounds reap from
that end — the count set to thirty being what deletes the prefix all thirty
restore from, so the next launch prefills from nothing again. Exempting that one
file by name was the first answer and a worse one: it left a second model's body
just as exposed, made an abandoned model's immortal, and threaded which key is
special through three signatures to reach the sort. Sorting on use fixes all of
it in one line, and an abandoned body then ages out the way everything else
does.

The **cores** setting is the other half of the On-device machine questions:
`localModelThreads` caps how many the server runs on (the slider, from every big
core down to one), trading tokens-per-second for battery. Null is the default —
every big core (`bigCoreCount`) — and the slider's top is `LocalRuntime.maxThreads`
so it never offers more than the server would use anyway.
