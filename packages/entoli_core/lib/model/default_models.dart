import "package:flutter/foundation.dart" show ValueNotifier, visibleForTesting;

import "package:collection/collection.dart";

/// The models a provider offers where a role's choice is Default: the chat
/// model, and the lighter one short asks and background work want.
class ModelDefaults {
  const ModelDefaults({this.chat, this.light});

  final String? chat;
  final String? light;

  /// [update]'s entries laid over these: an account naming only its chat model
  /// leaves the light one standing.
  ModelDefaults over(ModelDefaults update) =>
      ModelDefaults(chat: update.chat ?? chat, light: update.light ?? light);

  @override
  bool operator ==(Object other) =>
      other is ModelDefaults && other.chat == chat && other.light == light;

  @override
  int get hashCode => Object.hash(chat, light);

  @override
  String toString() => "ModelDefaults(chat: $chat, light: $light)";
}

/// What each provider's account said its default models are, by provider id.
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
