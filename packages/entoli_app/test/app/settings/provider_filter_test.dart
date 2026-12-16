import "dart:convert";

import "package:entoli_app/app/model_trait.dart";
import "package:entoli_app/app/settings/provider_filter.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  final offers = providerOffers();

  // What models.dev would say of two of them.
  final catalog = ModelCatalog.parse(
    jsonEncode({
      "anthropic": {
        "models": {
          "claude-thinker": {
            "reasoning": true,
            "tool_call": true,
            "modalities": {
              "input": ["text", "image"],
              "output": ["text"],
            },
          },
        },
      },
      "groq": {
        "models": {
          "plain": {
            "tool_call": true,
            "modalities": {
              "input": ["text"],
              "output": ["text"],
            },
          },
        },
      },
    }),
  );
  List<String> shown(ProviderFilter filter) => [
    for (final offer in offers)
      if (filter.admits(offer, ModelTrait.of(offer, catalog)))
        offer.displayName,
  ];

  test("nothing picked shows every offer", () {
    expect(shown(const ProviderFilter()), hasLength(offers.length));
  });

  test("tags narrow together: no free tier is private", () {
    const free = ProviderFilter(tags: {ProviderTag.free});
    expect(shown(free), containsAll(["Google Gemini", "Mistral"]));
    expect(shown(free), isNot(contains("Groq")));
    expect(shown(free.toggleTag(ProviderTag.private)), isEmpty);
  });

  test("a model run here is private, and neither paid nor free", () {
    const private = ProviderFilter(tags: {ProviderTag.private});
    expect(shown(private), containsAll(["Ollama (local)", "Groq"]));
    for (final tag in [ProviderTag.paid, ProviderTag.free]) {
      expect(shown(private.toggleTag(tag)), isNot(contains("Ollama (local)")));
    }
  });

  test("an opt-in to training is not private, and not opt-out", () {
    List<String> tagged(ProviderTag tag) => shown(ProviderFilter(tags: {tag}));
    expect(
      tagged(ProviderTag.optInCollection),
      containsAll(["Anthropic", "OpenAI", "OpenRouter"]),
    );
    expect(
      tagged(ProviderTag.optOutCollection),
      containsAll(["Google Gemini", "Mistral"]),
    );
    for (final api in ["Anthropic", "OpenAI"]) {
      expect(tagged(ProviderTag.private), isNot(contains(api)));
      expect(tagged(ProviderTag.optOutCollection), isNot(contains(api)));
    }
  });

  test("one tag of a group at a time, and a second group narrows", () {
    final free = const ProviderFilter().toggleTag(ProviderTag.free);
    expect(free.toggleTag(ProviderTag.paid).tags, {ProviderTag.paid});
    final optIn = free
        .toggleTag(ProviderTag.private)
        .toggleTag(ProviderTag.optInCollection);
    expect(optIn.tags, {ProviderTag.free, ProviderTag.optInCollection});
    expect(optIn.toggleTag(ProviderTag.optInCollection).tags, {
      ProviderTag.free,
    });
  });

  test("companies widen among themselves, and a toggle undoes itself", () {
    final ollama = const ProviderFilter().toggleMaker("Ollama");
    expect(shown(ollama), ["Ollama Cloud", "Ollama (local)"]);
    expect(shown(ollama.toggleMaker("Groq")), hasLength(3));
    expect(ollama.toggleMaker("Ollama").isEmpty, isTrue);
  });

  test("a trait asks for a provider with such a model", () {
    List<String> having(ModelTrait trait) =>
        shown(const ProviderFilter().toggleTrait(trait));

    // Served over a call, which only these two hold.
    expect(having(ModelTrait.converses), ["OpenAI", "Google Gemini"]);
    expect(having(ModelTrait.speaks), contains("Google Gemini"));
    expect(having(ModelTrait.transcribes), containsAll(["Groq", "Mistral"]));
    // What models.dev says of the models a provider lists.
    for (final trait in [ModelTrait.reasoning, ModelTrait.seesImages]) {
      expect(having(trait), contains("Anthropic"));
      expect(having(trait), isNot(contains("Groq")));
    }
  });

  test("traits narrow together, and with the tags", () {
    final talks = const ProviderFilter().toggleTrait(ModelTrait.converses);
    expect(shown(talks.toggleTag(ProviderTag.free)), ["Google Gemini"]);
    expect(shown(talks.toggleTrait(ModelTrait.makesImages)), [
      "OpenAI",
      "Google Gemini",
    ]);
    expect(shown(talks.toggleMaker("Anthropic")), isEmpty);
    expect(talks.toggleTrait(ModelTrait.converses).isEmpty, isTrue);
  });

  test("a company's offers sit side by side", () {
    final makers = [for (final offer in offers) offer.maker];
    for (final maker in makersOf(offers)) {
      final first = makers.indexOf(maker);
      final last = makers.lastIndexOf(maker);
      expect(makers.sublist(first, last + 1).toSet(), {maker});
    }
  });
}
