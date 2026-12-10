import "dart:async";

import "package:agent_chat/app/settings/provider_edit.dart";
import "package:agent_chat/data/builtin/llm/providers/presets.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  const entry = LlmProviderConfig(
    id: "p",
    api: LlmApi.openai,
    baseUrl: "http://localhost:1234/v1",
    name: "Mine",
  );

  LlmProvider preset(String name) => [
    ...llmProviderPresets,
    ...cliProviderPresets,
  ].firstWhere((p) => p.displayName == name);

  ProviderEdit edit({
    LlmProviderConfig? provider,
    LlmProvider? from,
    String? stored,
    bool Function(String)? taken,
  }) => ProviderEdit(
    provider,
    preset: from,
    id: provider?.id ?? "new",
    nameTaken: taken ?? (_) => false,
    storedKey: stored,
  );

  test("an entry has something to save once a field differs from it", () {
    expect(edit(from: preset("OpenAI")).edited, isTrue, reason: "new");
    final e = edit(provider: entry, stored: "sk-1");
    expect(e.edited, isFalse);
    e.baseUrl = "http://other/v1";
    expect(e.edited, isTrue);
    e.baseUrl = entry.baseUrl;
    expect(e.edited, isFalse);
    e.env = {"A": "1"};
    expect(e.edited, isTrue);
    e.env = {};
    e.removeKey = true;
    expect(e.edited, isTrue);
  });

  test("a refused key is saved anyway, and typing again asks again", () async {
    final asked = <String>[];
    final stored = <String?>[];
    Future<bool> refuse(LlmProviderConfig _, String key) async {
      asked.add(key);
      return false;
    }

    Future<void> store(ProviderDraft draft) async => stored.add(draft.setKey);

    final e = edit(from: preset("OpenAI"))..key = "sk-typo";
    await e.save(refuse, store);
    expect(e.rejected, isTrue);
    expect(stored, isEmpty);
    await e.save(refuse, store);
    expect(stored, ["sk-typo"]);
    e.key = "sk-again";
    expect(e.rejected, isFalse);
    await e.save(refuse, store);
    expect(asked, ["sk-typo", "sk-again"]);
    expect(stored, ["sk-typo"]);
  });

  test("a second Save while one runs is dropped", () async {
    final hold = Completer<void>();
    var stores = 0;
    Future<void> store(ProviderDraft _) async {
      stores++;
      await hold.future;
    }

    Future<bool> accept(LlmProviderConfig _, String _) async => true;
    final e = edit(from: preset("OpenAI"))..key = "sk-o";
    final first = e.save(accept, store);
    await pumpEventQueue();
    expect(e.saving, isTrue);
    await e.save(accept, store);
    hold.complete();
    await first;
    expect(stores, 1);
    expect(e.saving, isFalse);
  });

  test("a name already taken is numbered on from 02", () {
    final names = {"openai", "openai-02", "openai-04"};
    final e = edit(from: preset("OpenAI"), taken: names.contains);
    expect(e.derivedName, "OpenAI");
    final second = edit(
      from: preset("OpenAI"),
      taken: (n) => names.contains(n.toLowerCase()),
    );
    expect(second.derivedName, "OpenAI-03");
    expect(second.resolvedName, "OpenAI-03");
    expect(second.canSave, isTrue);
    expect((second..name = "Work").resolvedName, "Work");
  });

  test("a preset falls back to its own name and address", () {
    final e = edit(from: preset("Ollama Cloud"))..key = "sk-ollama";
    expect(e.title(AppLanguage.english.translations), "Connect Ollama Cloud");
    expect(e.canSave, isTrue);
    final made = e.draft;
    expect(made.config.displayName, "Ollama Cloud");
    expect(made.config.baseUrl, "https://ollama.com/v1");
    expect(made.config.catalogId, "ollama-cloud");
    expect(made.config.id, "new");
    expect(made.setKey, "sk-ollama");
  });

  test("a name typed that is taken is refused", () {
    final e = edit(
      from: preset("Ollama Cloud"),
      taken: (name) => name == "Ollama Cloud",
    )..name = "Ollama Cloud";
    expect(e.canSave, isFalse);
    expect(
      e.nameError(AppLanguage.english.translations),
      "Another provider is called Ollama Cloud",
    );
    e.name = "Ollama work";
    expect(e.canSave, isTrue);
    expect(e.nameError(AppLanguage.english.translations), isNull);
  });

  test("a program keeps its environment and no key", () {
    final e = edit(from: preset("Claude CLI"))..env = {"A": "1"};
    expect(e.api, LlmApi.claudeCli);
    final made = e.draft;
    expect(made.config.id, "new");
    expect(made.config.env, {"A": "1"});
    expect(made.setKey, isNull);
  });

  test("an empty key keeps the stored one, and Remove removes it", () {
    final e = edit(provider: entry, stored: "sk-1");
    expect(e.title(AppLanguage.english.translations), "Edit Mine");
    expect(e.draft.setKey, isNull);
    e.removeKey = true;
    expect(e.draft.setKey, "");
    e.key = "sk-2";
    expect(e.draft.setKey, "sk-2");
  });

  test("over no stored key, an empty field clears", () {
    expect(edit(provider: entry).draft.setKey, "");
  });

  test("one typed in by hand needs a name and an address", () {
    final e = edit();
    expect(e.title(AppLanguage.english.translations), "Add provider");
    expect(e.canSave, isFalse);
    e.name = "Box";
    expect(e.canSave, isFalse);
    e.baseUrl = "http://box/v1";
    expect(e.canSave, isTrue);
  });

  test("an edit keeps its id", () {
    final e = edit(provider: entry)..name = "Renamed";
    expect(e.draft.config.id, "p");
    expect(e.draft.config.displayName, "Renamed");
  });

  test("a refused key is checked, an unanswered one is not a no", () async {
    final e = edit(from: preset("Ollama Cloud"))..key = "sk";
    expect(await checkProviderKey((_, _) async => false, e.draft), isFalse);
    expect(
      await checkProviderKey((_, _) async => throw Exception("down"), e.draft),
      isNull,
    );
    expect(
      await checkProviderKey(
        (_, _) async => false,
        edit(provider: entry).draft,
      ),
      isNull,
    );
  });
}
