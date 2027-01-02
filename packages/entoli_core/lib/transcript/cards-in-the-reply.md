# Cards in the reply

The detail behind "Cards" in `packages/entoli_core/lib/transcript/AGENTS.md`
— the record, the drawing, skill and dynamic cards, `sm.json` and the kinds
the app ships. Read it when changing them.

A tool result can carry a card (`ToolResult.card`), or the call itself one
(`ToolCall.card`) shown from the moment the call starts, before a result
exists: a small view drawn under the call's label, like a forecast, an agenda
or a timer counting down. It is what the user sees beside `output`. The model
never reads the card. It reads `output`, and after it `cardShownNote` (in the
projection), which says a card is on screen. Without that line the model reads
the results back in full, since as far as it knows the user has not seen them.
The line goes after the output, the last thing read before the reply, like
`fileToolReminder`. The core cannot see which kinds the view can draw, so a
card no renderer here knows still gets the line. A tool's card is one the app
ships or a skill's, which carries the layout it is drawn from.

- **The record** is `ToolCard`: a `kind`, a `version`, the card's own JSON
  and, for a skill's, its layout, kept in `conv.jsonl` with the result, so a reloaded chat, a mirror and
  the share viewer all draw it. Kinds are named by who ships them:
  `entoli.*` is the app's own, and a skill's is `skill.<skill>.<card>`
  (`skillCardKind`), under a prefix of its own so a skill named `entoli`
  cannot write one of the app's kinds.
- **The data** is one `CardData` class per kind (`model/cards/`). It writes
  the JSON and reads it back (`from`), so the tool that writes a card and the
  view that draws it share one shape. `from` returns null for another kind, a
  newer version, or JSON that does not parse. Raise `version` when a change
  would break an older reader.
- **Writing one.** A tool passes `someData.card` to `toolRan`. An
  integration's tool returns `ToolAnswer(data, card: …)` from `perform`, and
  only `data` reaches the model.
- **The node.** The message's assembler wraps the label in a `CardNode`
  where the run has a `shownCard` (the result's card, or the call's where the
  result carries none; none where the call failed), and gives that run a row
  of its own. No tool's activity knows about cards.
- **The drawing** is `view/chat/cards/`. A `CardRenderer` per kind is its kind
  and its data's `from`, and builds the widget from what `from` reads, in
  the chat it is in, for a card that acts on its chat (the MCP setup card). `CardCatalog` maps kinds to
  renderers, built from `CardSource`s: `FirstPartyCards` today, and the
  marketplace's source later, which can add kinds but never replace the
  app's. A card no renderer can read draws as its label alone, exactly as if
  the result had none. A card is a `surfaceContainerLow` wash at
  `Corners.card`, set apart within the reply the way code is.

- **A skill's card** is `show_card`'s (`agent/tools/show_card_tool.dart`),
  and the one card drawn from its own layout rather than by a renderer for
  its kind. The record carries the layout XML as well as the data, so it
  draws without the skill: a chat that outlived the skill, a mirror and the
  share viewer have no skill to look a renderer up in. `CardCatalog` sends
  any card with a layout to `layout_card.dart` whatever its kind. The layout
  is `model/cards/layout.dart`: the `xml` package parses the XML, a table of
  element shapes says what each element takes and holds and how it is read,
  and the text inside is a petitparser grammar (`model/cards/template.dart`).
  `SkillCards` (`store/prompts/skill_validate.dart`) collects a skill's
  `ui/*.xml` with their SVG files inlined, and its problems are the skill's,
  so the loader, the importer and the skill pages refuse a skill whose card
  does not parse. The format is `docs/cards/elements.md`. A skill's cards
  are `SkillCard`s (`model/cards/skill_card.dart`): a layout, and a script
  where it is dynamic.
- **A card's `<img>`s** are copied by `show_card` into the chat's
  `resources/` (`Turn.storeResource`), and `ToolCard.images` maps each filled
  `src` to its resource. The bytes stay out of `conv.jsonl` so the log stays
  small, and out of the message's `FilePart`s because the model never reads a
  card. Being attachments, they sync, back up and share with the chat and
  take its limits; there is no size constant of their own. A fork copies
  them with the `FilePart`s (`ChatRepository.forkInto`). The view reads
  them through `TranscriptHost.resource` (`ChatCardImages`,
  `view/chat/cards/card_images.dart`) and decodes at the card's width, so a
  large picture costs the card's size in memory. A skill's page draws from
  the skill's own files (`SkillCardImages`, `SkillCard.images`).
- **A dynamic card** also carries its script (`ToolCard.script`, the skill's
  `ui/<name>.lua`). A `<button>` press runs `update(data, event)` in the view
  (`CardScript`, `model/cards/card_script.dart`, over the pure-Dart `lua`
  package, interpreted as iOS requires; pinned to our fork for its step limit,
  the web build and the Lua the original lacked), and the data it returns becomes the
  card's state in the chat's `sm.json`, not the log: a state is rewritten
  whole on every press, and a log of them would only grow. The script only ever returns
  data, which the layout fills in with the same escaping as any data, so
  nothing it does reaches the drawing. The state reaches the card as
  `CardNode.state`, from `MessageRow.cardStates`; the move as
  `CardNode.write`, from `TurnDriver.setCardState`, so a mirror moves the
  home device's card (`SyncMessage.cardState`). Where there is no write (a
  sub-agent's transcript, the share viewer) `_LayoutCardView` moves in memory
  and forgets on rebuild. Where there is one, the view still holds the
  pressed state until it comes back, so a second press on a mirror builds on
  the first. Reset writes null. The format is
  `docs/cards/scripts.md`.
- **`sm.json`** is `CardStates` (`model/cards/card_states.dart`), every card's
  state by call id, held under 64 KB. `ChatCardStates`
  (`model/chat_card_states.dart`, the repository's `cards`) keeps it in memory
  and writes it when its cards have sat still for 10 seconds (a press is many
  writes a minute otherwise), and at once when the app is hidden
  (`appHiddenProvider`, since a phone kills it there without asking) or its
  session ends, the chat is shared or backed up, or the repository is rebuilt.
  Leaving a chat writes nothing: the idle save covers it. A chat's room being
  disposed (see "The chats kept in memory" in
  `packages/entoli_app/lib/ui/chat/AGENTS.md`) writes it and drops the copy
  (`unload`), so the cache is as bounded as the controllers; a press landing
  during that write keeps it. A restore discards what is pending, being of the
  data it replaces. `CardStatesChanged` sends it whole to the peers following
  the chat (`cardStatesPatch`, and in `chatSnapshot`). A rewind keeps only the
  states of calls still on some thread (`Replayed.calls`); a share carries it as
  the Cards section.

A card can change inside itself (a section that opens, a timer ticking, a
dynamic card's press), and links open through the `LinkOpener`. It never acts
on the agent: a press is not told to the model. Telling it, as the app's
notification, is a later decision. Whatever changes its height, `CardFrame`
eases it there (`UnfoldResize`), so no card animates its own change.

The app ships six: `entoli.agenda` (`calendar_events`), `entoli.countdown`
(`clock_set_timer`), `entoli.mcpSetup` (`mcp_add`), `entoli.plan`
(`present_plan`), `entoli.search` (`websearch`) and `entoli.weather`
(`weather`). The plan's is the one a call carries rather than a result:
`present_plan` snapshots `PLAN.md` into it, so the plan the user was shown
stays as it was put when the file moves on.
