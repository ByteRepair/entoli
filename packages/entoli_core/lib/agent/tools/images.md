# Images in detail

The detail behind "Images (the `image_generation` tool)" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — generation, the layers,
what a model is sent and PDFs. Read it when changing how a model is sent
them.

## Images (the `image_generation` tool)

Offered only when Settings > Image Generation names an image model (its "Off"
entry is the switch) and that model's provider answers `imageGenerator`;
Anthropic makes no images, so it is not offered there. On Automatic the role
follows the providers' suggestions, as the others do, and each preset suggests
the cheapest of its own that draws (OpenAI's `gpt-image-2.6-flare`, Gemini 3.1
Flash Lite Image at Google and OpenRouter), since a picture asked for without
the role being chosen is still a paid one. `OpenAiClient.generateImage` asks
`gpt-image*`/`dall-e*` through the Images API, any model on Gemini's host
through Gemini's native `models/<model>:generateContent`, and anything else
(OpenRouter) through `/chat/completions` with `modalities: ["image", "text"]`.
Gemini is native because neither compat route takes all its image models: chat
400s on the image it made, `/images/generations` 404s on a model it does not
list. The quality setting reaches only the Images API (DALL·E's two grades
mapped from it). A chat model that streams `images` back unasked is read too.
Either way the bytes go to the chat's `resources/` and an `ImageEvent` records a
`FilePart` on the reply, which the bubble draws where it was made.

**`references` are images to edit or draw after**: paths the way `read` takes
them, held to where the media tools read (`unreachable`), PNG, JPEG or WebP by
magic number, at most 16 (gpt-image's edits) and 15 MB together, sized before
they are read, for Gemini's 20 MB of inline base64. A `references` that is not
a list of paths is refused rather than dropped, and the call's label names the
paths, since their bytes leave the device. gpt-image gets
them through `images/edits` as `image[]` files, typed, since it refuses
octet-stream; DALL·E refuses them before anything is sent; the chat route
carries them as `image_url` parts and Gemini as `inlineData`. Whether a chat
route model heeds them is the model's affair.

Each layer does one thing with the image. The log holds the `FilePart`; the
projection puts a tool's images on that tool's result (the bytes read back on a
reload, handed over by the agent on a live turn), and the user's on their
message; each client packages them — inside the `tool_result` on Anthropic, a
user message straight after the run of results on the OpenAI shape, whose tool
messages take text alone. An image made by the chat model itself, with no call
before it, is not sent back: an assistant message cannot carry one.

**Whether a model gets images is decided at send time**, by `_resolveModel`
wrapping every client in `ReadableClient`, which names instead of sends what
the model cannot read: images where the catalog says it does not read them
(`ModelInfo.readsImages`), each then a line naming it. A model the catalog
does not know passes images through, as before there was a catalog: a
self-hosted endpoint's vision model would otherwise lose them with no way to
say so. At send time rather than in the projection because a session outlives
its model: switch a chat to a text-only one and a projection made earlier
would still carry the images, and a provider rejects the whole request over
one — after which every later turn fails the same way, the image being in the
history. One rule for the user's attachments and the tools'.

**PDFs follow the same path, with two more conditions.** A PDF is a block of
its own — a `document` on Anthropic, a `file` part on the OpenAI shape — where
the model reads one (`readsPdfs`, models.dev's `pdf` input) *and* the endpoint
takes one (`LlmProvider.takesPdfs`: Anthropic's API and OpenAI's own).
The second is because the model is not the endpoint: Gemini reads PDFs and
its OpenAI-compatible layer documents no way to send one, and most compatible
servers reject the part outright. Unknown is no here, unlike images, for the
same reason. Elsewhere a PDF is named with a pointer to the `pdf` tool, to
the skill that opens it when that can be loaded, or to a command.

**Every request resends every image and PDF in the conversation**, so they
are kept newest first up to `fileBudgetBytes`, one budget for both, and the
older ones named; an image so named says to read it again, which attaches it
as the newest. A request over Anthropic's 32 MB, or Ollama Cloud's, which
answers 413 at about the same size, would otherwise fail every turn after it:
`read` caps each image, and a chat that read a few dozen of them was what
crossed it.

**`read` answers an image or a PDF with the file itself**, saved to
`resources/` and recorded as an `ImageEvent` between the call and its result,
so the projection hangs it on that result as it does a screenshot. The type
comes from the magic number alone (`readBlockTypeOf`), never the name: a block
the provider cannot decode is one more request that fails every turn it stays
in. Where the model cannot take it, or the agent has no `saveResource` (a
sub-agent), the read succeeds with the path and the pointer, since the file is
there and the path is what a tool or a command needs; over the size a
request can carry, it fails saying how to shrink it. The chip it leaves in the
reply is the cost of the record: a reload has to find the same bytes the model
saw, and the workspace file may have changed or gone since.
