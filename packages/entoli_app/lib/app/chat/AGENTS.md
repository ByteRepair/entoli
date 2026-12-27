# A chat's model, sources and commands

A chat is built the same way the sidebar is: view, one combined read model,
model sources, and commands apart from the model. See "The app layer's
surfaces" in `packages/entoli_app/lib/app/AGENTS.md`.

- **Model** — `ChatModel` (`chat_model.dart`) is one chat's combined read
  model: its `ChatViewState` beside its `ChatFacts` (where it runs, whether it
  can be written to, whether a copy is kept here, copy progress). State only.
- **Sources** — `ChatSource` (`chat_source.dart`) is one conversation's
  snapshot and changes: `LocalChatSource` is written by the local room,
  `MirrorChatSource` reads `SyncHub`. `ChatFactsSource` gives the facts;
  `ValueChatFactsSource` bridges the hub's entries and copy progress.
- **Commands** — `LocalChatHost` (`local_chat_host.dart`) owns the local
  `ChatRoom`, its turn gate and the services around a turn, and implements
  `HostedChat`/`RoomHost`/`TurnDriver`; `MirrorChatDriver`
  (`mirror_chat_driver.dart`) sends a mirror's verbs to its home device.
- **Wiring** — `chat_providers.dart`: `localChatHostProvider` builds a local
  host with its `OpenChats` keep-alive; `mirrorChatSourceProvider` and
  `mirrorChatModelProvider` are the mirror side; `chatModelProvider` picks the
  local or mirror model by whether the hub lists the chat as its own copy;
  `chatModelStateProvider` republishes the model's snapshot for Riverpod and
  `chatModelViewProvider` its view. `hostedChatOf(id)` is the one way to a
  local host from outside the file; only `devices/chat.dart` names
  `localChatHostProvider` too, for `HeldChat`'s open and reload. `DeviceChat`
  hands the pages the model and the driver.

A model holds no commands and no `Ref`; a view reads the model and calls
`DeviceChat.driver`.
