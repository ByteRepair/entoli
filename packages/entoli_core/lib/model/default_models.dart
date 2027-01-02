import "package:flutter/foundation.dart" show ValueNotifier, visibleForTesting;

import "package:collection/collection.dart";

/// What a provider's account answered for its default chat model, where the
/// preset's is not the plan's: the model a role's Default resolves to for new
/// chats.
class ModelDefaults {
  const ModelDefaults({this.chat});

  final String? chat;

  @override
  bool operator ==(Object other) =>
      other is ModelDefaults && other.chat == chat;

  @override
  int get hashCode => chat.hashCode;

  @override
  String toString() => "ModelDefaults(chat: $chat)";
}

/// What each provider's account said its default chat model is, by provider
/// id.
///
/// Every reader of a default is synchronous while the answer is asked over the
/// network (`LlmProvider.askDefaultModels`), so it is kept here beside
/// `ModelCatalog`, which holds what the endpoints said of their models in the
/// same way.
class DefaultModelsStore {
  static final notifier = ValueNotifier<Map<String, ModelDefaults>>(const {});

  static ModelDefaults? of(String providerId) => notifier.value[providerId];

  /// [byProvider] in place of what was recorded before: one that could not
  /// ask (null) keeps what it answered last time, one that answered an empty
  /// [ModelDefaults] has no default of its own and falls back to its preset's
  /// (so a plan that is no longer paid does not keep the old answer), and one
  /// no longer configured loses its entry. Nothing is published where nothing
  /// changed.
  static void record(Map<String, ModelDefaults?> byProvider) {
    final next = {
      for (final MapEntry(key: id, value: answered) in byProvider.entries)
        id: ?(answered ?? notifier.value[id]),
    };
    if (!const DeepCollectionEquality().equals(next, notifier.value)) {
      notifier.value = next;
    }
  }

  /// What a test starts from, nothing recorded.
  @visibleForTesting
  static void clear() => notifier.value = const {};
}
