# Local model context notes

See `AGENTS.md` and `models.md` for how models run.

## How much context, and why it is per model

**The context is the runtime's `MemoryPlan`, and it is the chat's window.**
`OnDeviceProvider.modelInfo` answers a downloaded model's `context` from
`LocalEngine.contextOf`, so `contextWindowProvider` takes the smallest of
models.dev's (none, on the device), Total Context, and this: the device's
limit wins wherever it is the lowest, which on a phone it is, and auto-compact
fires at its share of it. The summarizer and the classifier read the same
number. `FixedContextPlan` is llama.cpp's, below. `BudgetPlan` is MLX's: the
measured `ModelBudget`, shared equally between the `maxLocalModels` that may
be resident, holds the weights, the fixed state, the prefill's working memory
(`scratchBytes`), MLX's buffer cache (`cacheBytes`) and the KV cache, which
gets what is left and so decides the context. Nothing of it is a margin taken
from the rest of the app, which keeps what the budget leaves. The shape is
read off the model's `config.json` (`MlxConfig`). A plan with less than
`minimumContext` left is a model that will not load, said on its row before
the channel is asked — naming the setting where the share is small because
two may stay loaded — and has no window rather than a window of nothing.
Plans compare by value, and a model asked for under a different one (a new
share) is loaded again. A device that measured nothing gets a
`FixedContextPlan`: a Mac's models what they were trained on and MLX its
defaults, an iPhone's a refusal, since there a budget is the only thing
keeping the app alive. The catalog is offered by the runtime too
(`LocalRuntime.offers`): MLX offers what `BudgetPlan.floorOf` fits, the
weights and what MLX needs beside them, since an entry has no config yet to
plan the rest from.

**`-c` is always passed.** llama.cpp's `--fit` would otherwise size it, and on a
phone that is wrong in a way it is not on a desktop: the CPU backend reports
`free` as every physical page (`ggml-cpu.cpp`, and it says so in a comment), so
the context would be fitted against the phone's whole RAM rather than against
what Android will let this app keep resident. A KV cache sized that way is an
app the low-memory killer takes.

**The default is the model's own**, `DownloadedModel.defaultContext`:
`kvBudgetBytes` divided by what one token of *that* model's KV cache costs,
rounded down to a power of two and never past what it was trained on. The cost
is K and V for every layer with attention heads, f16, read off the downloaded
file's own header (`data/local/gguf.dart`) rather than guessed from the
parameter count, which does not decide it — and rather than written into the
catalog, so a model added by link is sized the same way. `head_count_kv` is one
number for every layer or, in a hybrid such as LFM3, a list where a convolution
layer has none. LFM3 1.7B costs 22 KiB a token and Qwen3.5 4B 128 KiB, so the
same gigabyte buys 32,768 tokens on one and 8,192 on the other.

It matters more than it looks, because the agent's own prompt is not small: the
system prompt and the tool schemas are about 2,700 tokens before the user has
typed anything. The 4,096 this used to default to left roughly one exchange.

The Context setting overrides it for every model at once. That is the honest
shape now that any downloaded model can be the one a turn asks for — there is no
longer a single picked model for a per-model override to attach to.
