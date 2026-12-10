import "package:flutter/foundation.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/llm_provider.dart";

import "../../core/l10n/phrases.dart";
import "../../data/builtin/llm/providers/presets.dart";
import "../../providers.dart" show KeyCheck;

/// What saving a provider makes: the endpoint, and what becomes of its key —
/// the text to store, "" to remove the stored one, null to leave it — which
/// goes to the secret store rather than onto the config.
typedef ProviderDraft = ({LlmProviderConfig config, String? setKey});

/// Where a save puts the draft: the providers editor's store, or the tour's,
/// which adopts it.
typedef SaveDraft = Future<void> Function(ProviderDraft draft);

/// A provider being added or edited, as its page holds it. A new one starts
/// from [preset], or from nothing for an endpoint typed in by hand; an edit
/// is read as the preset its entry is of. What is left empty falls back to
/// the preset's: its name, its base URL, its models.dev id. A field is
/// changed through [change], which tells the page.
class ProviderEdit extends ChangeNotifier {
  ProviderEdit(
    this.provider, {
    LlmProvider? preset,
    required this.id,
    required this.nameTaken,
    this.storedKey,
  }) : preset = provider == null ? preset : presetOf(provider),
       _api = provider?.api ?? preset?.config.api ?? LlmApi.openai,
       name = provider?.displayName ?? "",
       baseUrl = provider?.baseUrl ?? "",
       modelsEndpoint = provider?.modelsEndpoint ?? "",
       catalogId = provider?.catalogId ?? "",
       command = provider?.command ?? "",
       env = {...?provider?.env} {
    _saved = _fields;
  }

  /// The entry edited; null for a new one.
  final LlmProviderConfig? provider;

  /// The preset the entry is of. A CLI has none once it is saved: its entry
  /// is its program.
  final LlmProvider? preset;

  /// The id it is saved under: a new entry's is given before the dialog
  /// opens, since a program's account is kept in a folder named by it and
  /// can be signed in before Save.
  final String id;

  final bool Function(String name) nameTaken;

  /// The key kept for it now, where there is one.
  final String? storedKey;

  LlmApi _api;

  /// A preset's API is its own.
  LlmApi get api => preset?.config.api ?? _api;
  set api(LlmApi value) => _api = value;

  String name;

  /// The key typed. Typing clears a refusal, and a "Remove saved key"
  /// pressed before it: a key typed after that replaces rather than removes.
  String get key => _key;
  set key(String value) {
    _key = value;
    _rejected = false;
    if (value.trim().isNotEmpty) removeKey = false;
  }

  String _key = "";

  /// "Remove saved key" pressed.
  bool removeKey = false;
  String baseUrl;
  String modelsEndpoint;
  String catalogId;
  String command;
  Map<String, String> env;

  bool get adding => provider == null;

  /// A save is running: the key being put to the provider, then the store.
  bool get saving => _saving;
  var _saving = false;

  /// The provider refused the key typed, which Save then saves anyway.
  bool get rejected => _rejected;
  var _rejected = false;

  /// What the fields held when the page opened.
  late final _Fields _saved;

  _Fields get _fields => (
    api: _api,
    name: name,
    baseUrl: baseUrl,
    modelsEndpoint: modelsEndpoint,
    catalogId: catalogId,
    command: command,
  );

  /// Whether Save has anything to save. A new entry always does.
  bool get edited =>
      adding ||
      key.trim().isNotEmpty ||
      removeKey ||
      _fields != _saved ||
      !mapEquals(env, provider?.env ?? const {});

  var _disposed = false;

  /// [edit] applied to the fields, and the page told.
  void change(void Function() edit) {
    edit();
    _notify();
  }

  /// [draft] to [store], once its key is taken, there is no key to ask
  /// about, no answer came (which is not a no), or a refusal is being saved
  /// anyway. One save at a time.
  Future<void> save(KeyCheck check, SaveDraft store) async {
    if (_saving) return;
    _saving = true;
    _notify();
    try {
      if (!_rejected) {
        _rejected = await checkProviderKey(check, draft) == false;
        if (_rejected) return;
      }
      await store(draft);
    } finally {
      _saving = false;
      _notify();
    }
  }

  // A check can land after the page that asked was left.
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  String title(Translation tr) => provider != null
      ? tr(SettingsPhrase.editName, {"name": provider!.displayName})
      : preset != null
      ? tr(ModelsPhrase.connectName, {"name": preset!.displayName})
      : tr(ModelsPhrase.addProvider);

  /// The preset's own name, which the plain words are about whatever the
  /// entry is called.
  String service(Translation tr) =>
      preset?.displayName ?? tr(ModelsPhrase.theProvider);

  String get resolvedName {
    final typed = name.trim();
    return typed.isNotEmpty ? typed : derivedName;
  }

  /// What an empty name is saved as: the preset's, and where another entry
  /// already has it, numbered on from 02 — the unnumbered one being the
  /// first. The name is what a model is picked by, so two cannot share one.
  String get derivedName {
    final base = preset?.displayName ?? "";
    return base.isEmpty ? base : freeProviderName(base, nameTaken);
  }

  String get resolvedBaseUrl {
    final typed = baseUrl.trim();
    return typed.isNotEmpty ? typed : preset?.config.baseUrl ?? "";
  }

  String? nameError(Translation tr) {
    final name = resolvedName;
    return name.isNotEmpty && nameTaken(name)
        ? tr(ModelsPhrase.anotherProviderIsCalledName, {"name": name})
        : null;
  }

  bool get canSave {
    final name = resolvedName;
    if (name.isEmpty || nameTaken(name)) return false;
    return api.isCli || resolvedBaseUrl.isNotEmpty;
  }

  ProviderDraft get draft {
    final base = provider ?? preset?.config;
    final name = resolvedName;
    if (api.isCli) {
      final command = this.command.trim();
      final cli = cliPresetOf(api).config;
      return (
        config: LlmProviderConfig(
          id: id,
          api: api,
          baseUrl: "",
          name: name,
          defaultModelId: base?.defaultModelId ?? cli.defaultModelId,
          defaultLightModelId:
              base?.defaultLightModelId ?? cli.defaultLightModelId,
          customModels: provider?.customModels ?? const [],
          command: command.isEmpty ? null : command,
          env: env,
        ),
        // A program holds its own sign-in; whatever was stored stays put.
        setKey: null,
      );
    }
    final key = this.key.trim();
    final modelsEndpoint = this.modelsEndpoint.trim();
    final catalogId = this.catalogId.trim();
    return (
      config: LlmProviderConfig(
        id: id,
        api: api,
        baseUrl: resolvedBaseUrl,
        name: name,
        catalogId: catalogId.isEmpty ? base?.catalogId : catalogId,
        apiKeyEnv: base?.apiKeyEnv,
        defaultModelId: base?.defaultModelId,
        defaultLightModelId: base?.defaultLightModelId,
        customModels: provider?.customModels ?? const [],
        modelsEndpoint: modelsEndpoint.isEmpty ? null : modelsEndpoint,
      ),
      // Over no stored key, clearing is the honest answer: a key saved since
      // the dialog opened is not resurrected by a save that typed nothing.
      setKey: key.isNotEmpty
          ? key
          : storedKey == null || removeKey
          ? ""
          : null,
    );
  }
}

typedef _Fields = ({
  LlmApi api,
  String name,
  String baseUrl,
  String modelsEndpoint,
  String catalogId,
  String command,
});

/// Whether [draft]'s typed key is one its provider takes: false where it
/// refused it, null where there is no key to ask about or no answer came,
/// which is not a no.
Future<bool?> checkProviderKey(KeyCheck check, ProviderDraft draft) async {
  final key = draft.setKey;
  if (key == null || key.isEmpty) return null;
  try {
    return await check(draft.config, key);
  } catch (e) {
    logFailure("llm", "checking ${draft.config.id}'s key failed", e);
    return null;
  }
}

/// What a refused key is told.
String keyRefused(LlmProviderConfig config, Translation tr) =>
    switch (presetOf(config)) {
      final preset? => tr(ModelsPhrase.providerDidNotAcceptThis, {
        "provider": preset.displayName,
      }),
      null => tr(ModelsPhrase.theProviderDidNotAccept),
    };

/// Whether [config] can answer, in plain words for a preset. An endpoint
/// typed in by hand is told apart by its address, which its owner knows.
String providerStatus(
  LlmProviderConfig config, {
  required String? storedKey,
  required String? Function(String name) env,
  required Translation tr,
}) {
  final provider = providerOf(config);
  final hasKey =
      (storedKey != null && storedKey.isNotEmpty) ||
      config.resolveKeyWith(env) != null;
  final status = !provider.needsKey
      ? tr(ModelsPhrase.onThisComputer)
      : hasKey
      ? tr(ModelsPhrase.connected)
      : tr(ModelsPhrase.needsAKey);
  if (provider is CliProvider) return "${provider.command} · $status";
  return provider.terms == null ? "${config.baseUrl} · $status" : status;
}
