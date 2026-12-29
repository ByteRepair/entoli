import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/origin.dart";

import "../providers.dart";
import "chat_edits.dart";
import "devices/chat.dart";
import "settings/scope.dart";

/// A chat's settings as its page edits them: a copy of its `meta.json`,
/// written through [at] as the page changes it and saved whole. A new
/// chat's has no [chatId], and its Save hands the [meta] back instead.
class ChatSettingsDraft extends ChangeNotifier {
  ChatSettingsDraft._(
    this.chatId,
    ChatMeta meta, {
    this.project,
    this.state,
    this.origin = SettingsOrigin.here,
  }) : meta = meta.copy();

  /// A chat not made yet: [initial] copied, so backing out leaves it as it
  /// was. [origin] is the device it will be made on: its project and app
  /// settings are that device's.
  ChatSettingsDraft.newChat(
    ChatMeta initial, {
    String? project,
    SettingsOrigin origin = SettingsOrigin.here,
  }) : this._(null, initial, project: project, origin: origin);

  final String? chatId;
  final ChatMeta meta;

  /// The project the chat is in, which its settings inherit from.
  final String? project;

  /// The device the chat runs on: what its project and the app above it are
  /// read from, and where its settings are saved.
  final SettingsOrigin origin;

  /// Read with the meta so the TTL anchor is written again on Save without
  /// waiting for a turn; null where the chat has no `state.json`.
  final ChatState? state;

  bool get pinned => state?.pinned ?? false;

  bool edited = false;

  /// Where the page's rows read and write the draft.
  late final ChatAddress at = ChatAddress(
    meta.doc,
    chat: chatId,
    project: project,
    origin: origin,
    onChange: () {
      edited = true;
      notifyListeners();
    },
  );
}

class ChatSettingsEditor {
  ChatSettingsEditor(this._ref);

  final Ref _ref;

  Future<ChatSettingsDraft> load(String chatId) async {
    final repo = _ref.read(chatRepositoryProvider);
    final (meta, project) = await (
      repo.loadMeta(chatId),
      repo.projectOf(chatId),
    ).wait;
    ChatState? state;
    try {
      state = (await repo.openChat(chatId)).state;
    } catch (_) {
      // No `state.json`: the next turn's save anchors the TTL instead.
      state = null;
    }
    return ChatSettingsDraft._(
      chatId,
      meta,
      project: project,
      state: state,
      origin: repo.originOf(chatId),
    );
  }

  Future<void> save(ChatSettingsDraft draft) async {
    final chatId = draft.chatId!;
    final repo = _ref.read(chatRepositoryProvider);
    await repo.saveMeta(chatId, draft.meta);
    // Anchored again at once, so the countdown shows without waiting for a
    // turn; the write decides the anchor, so the bar is told what it wrote.
    if (await repo.reanchorTtl(chatId) case final written?) {
      // A mirror's controller hears it from the home device.
      _ref.read(deviceChatProvider(chatId)).hosted?.applyState(written);
    }
    draft.edited = false;
  }

  /// Works with no `state.json` to read, which is when a broken chat is
  /// most wanted gone.
  Future<void> delete(String chatId) =>
      _ref.read(chatEditsProvider).delete(chatId);
}

final chatSettingsEditorProvider = Provider(ChatSettingsEditor.new);
