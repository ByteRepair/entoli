# How much of an allowance is spent in detail

The detail behind "How much of an allowance is spent" in
`packages/entoli_core/lib/agent/llm/AGENTS.md` — `ProviderUsage`, the six
providers that answer, the two clients that learn it from replies, and
`LlmRegistry.usageOf`. Read it when changing usage or allowances.

`LlmProvider.usage` answers it, as a list of `ProviderUsage`s
(`packages/entoli_core/lib/model/provider_usage.dart`), of two kinds. A
`UsageWindow` is an allowance: a label in the provider's own period, what is
`used` of a `max`, the unit the two are counted in, and when it starts again
where the provider says. `used` is always what is gone — a provider that reports
what is left is converted where it is read — and a max rather than a percentage,
because what a provider counts is not always a share: a dollar cap is a number
of dollars. A `CreditBalance` is money with no allowance behind it, credits
bought rather than granted, so it is what is left and nothing to measure it
against. The default is nothing, which is what most providers have to say; the
Providers section in Settings draws a line per entry under the row, a bar under
each window, and nothing at all for an empty list.

**Only where the answer is the provider's to keep stable.** Six say it:

- **OpenRouter** — `/key`, documented: the key's spending cap, what is left of
  it and whether it resets daily, weekly or monthly. Its periods are UTC's, so
  the reset is computed; a key with no cap has nothing to show.
- **Groq** — no endpoint, but every reply carries documented
  `x-ratelimit-*` headers: the requests a day and the tokens a minute.
- **OpenAI** — the same headers, documented, with the requests and tokens a
  minute and the project's tokens a minute where a project-scoped limit
  applies. Its spend is in usage reports that want an admin key and cover the
  whole organisation, so the paces are what a normal key has. Only the preset
  gets this; a custom OpenAI-compatible endpoint says nothing of the sort.
- **Ollama Cloud** — `ollama.com/api/balance`, documented (outside the `/v1`
  the chat endpoint is under): the plan's included credits, an allowance in
  dollars that resets at the end of its monthly period, and the purchased
  credits as a balance, left out at zero since most accounts never buy any.
  A plan from before credits answers with its session and weekly limits as
  percentages remaining in the included credits' place, which become shares.
  `/api/usage` is not it: that is the request history, and the session and
  weekly fractions it once carried went in October 2026.
- **Mistral** — `/v1/billing/budget`, documented as beta: the API's and
  Vibe's budgets for the billing period, each a size, a percentage spent and
  when the next period starts. A budget in dollars is dollars; one in euros is
  a share, `UsageUnit` having no other currency. A budget of size zero is a
  plan without it and is left out. The numbers are read from strings as well,
  as the documented examples write them. The Admin API's `/v1/admin/usage` is
  Enterprise-only and its credit balance is in no API at all.
- **Codex CLI** — `account/rateLimits/read` on a `CodexCliSession` that
  opens no thread, started for the one question and closed after: not among the methods
  Codex marks experimental, its schema generated and committed, and what
  Codex's own `/status` reads; it has grown fields since February 2026 and
  kept the single `rateLimits` bucket as it was. Its primary and secondary
  windows are shares named by their length (300 minutes is "5-hour"), and a
  workspace's monthly cap in dollars is a dollar window. The per-limit
  buckets beside it, a cap in credits and the credits balance (in credits,
  not dollars) are left out.

The two that say it on their replies are one `RateLimitClient` each, a
`ReportsUsage` — a client that learns usage from its replies rather than a
provider that asks. `OpenAiClient.responded` hands it a reply's headers, and
the subclass names the pairs its host documents and what period each is in,
since the headers' names do not say. Nothing until a reply has arrived.

**A pace is shown, and only while it is true.** A limit counted per minute is
not an allowance: it is how fast, not how much, and the reading a reply left
stops being true within the minute. It is still worth seeing — it is what a
turn that waits on a 429 ran into — so it is shown, labelled with its minute,
and a reading is dropped once the reset its reply named has passed, when the
limit is whole again. The same holds for every window read off a reply. A pace
with no reset is not kept, since nothing says how old it is.

Z.ai's coding-plan quota and Claude CLI's are left out. Z.ai's is not
documented. Claude's, the `usage_report` on `/usage`'s reply, is documented
but marked experimental, its shape free to change, and so is its
`rate_limit_event`. Anthropic's usage and cost reports want
an admin key and cover the whole organisation; its ordinary Messages API has
no account-allowance endpoint.

`LlmRegistry.usageOf` asks the provider with the resolved key, bounded at ten
seconds, and where it has nothing to ask reads the client its turns already
run over, if that client `ReportsUsage` — never one built to ask, since a
client that has run no turn has heard nothing. An endpoint that answers
anything but a 200 holding an object throws (through `sendChecked`, so the
provider's own reason comes with it), and so does one past the ten seconds;
the registry gives either a `logFailure` line and shows nothing — a usage endpoint that changed under us
is otherwise indistinguishable from one with nothing to say. The UI asks
through `AgentBackend.providerUsage`, the seam a fake backend answers in
tests; `providerUsageProvider` asks again when the section comes back to a
provider a minute or more after it last asked, which keeps Ollama's ten
balance requests a minute out of reach of someone moving between settings
categories.
