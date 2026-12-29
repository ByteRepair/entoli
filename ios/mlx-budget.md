# The memory budget

The memory MLX is allowed to take, how the app plans it and what stops a reply
at it. See `mlx.md` for MLX's catalog, runtime, channel, conversation cache
and build.

## The memory budget

**MLX runs inside a budget the app sets, and the app keeps the rest.** MLX sizes
itself from Metal's working set and keeps the buffers it frees until it holds
about 7.6 GB on a 12 GB iPhone, while iOS ends the app at 6.0 GiB there — a
JetsamEvent report's `per-process-limit`, the app frontmost, 1–3 seconds into a
4B's prefill. Qwen3.5 4B's prefill was most of it: its 256-wide heads take MLX's
unfused attention, which writes out a chunk's whole score matrix against the
conversation, about 650 MB a layer at 20k tokens with 512-token chunks. Dart's
`BudgetPlan` (see "How much context, and why it is per model" in
`packages/entoli_app/lib/data/local/AGENTS.md`) lays the measured budget out —
weights, state, prefill scratch, buffer cache, and the KV cache from what is
left, which is the context the chat compacts against — and the load carries it
(`MlxLimits`). `MlxBudget` sets MLX's soft limit and cache to the sum over the
loaded models; each reply's prefill runs at the plan's step, short enough that
its scratch fits at the full context; and a reply is stopped where its prompt or
its reply passes the context (`context`), or where MLX's own counters, active
and cache, pass the budget (`resources`) — checked after each prefill chunk,
through the prefill's progress, and after each output chunk. An evicted model's
budget stays counted until MLX has freed it, so another model's reply is not
stopped for memory on its way out. The soft limit only makes an evaluation wait
for work in flight, MLX's allocator never failing at it, which is why the stop
is the app's. Neither measures the app's free memory: the line does not move
with whatever Flutter is doing. Each `done` reports MLX's peak beside its
budget, both the process's, and a reply that came within a tenth of it is
logged, a plan short of what MLX takes. With no model loaded, MLX's limits are
its own and its cache keeps nothing.
