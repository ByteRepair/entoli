import "package:entoli_core/model/llm_provider.dart";

import "../../data/builtin/llm/providers/presets.dart";
import "../model_trait.dart";

/// What the Add provider page narrows its offers to. A tag is picked one of
/// its group at a time, and every tag picked must be one the offer carries,
/// as must every trait: a model of each kind asked for.
class ProviderFilter {
  const ProviderFilter({
    this.tags = const {},
    this.traits = const {},
    this.makers = const {},
  });

  final Set<ProviderTag> tags;
  final Set<ModelTrait> traits;
  final Set<String> makers;

  bool get isEmpty => tags.isEmpty && traits.isEmpty && makers.isEmpty;

  /// [offered] is what [offer]'s models do between them.
  bool admits(LlmProvider offer, Set<ModelTrait> offered) =>
      offer.tags.containsAll(tags) &&
      offered.containsAll(traits) &&
      (makers.isEmpty || makers.contains(offer.maker));

  /// [tag] picked, in place of any other of its group, or unpicked.
  ProviderFilter toggleTag(ProviderTag tag) => ProviderFilter(
    tags: toggled({
      for (final t in tags)
        if (t == tag || t.group != tag.group) t,
    }, tag),
    traits: traits,
    makers: makers,
  );

  ProviderFilter toggleTrait(ModelTrait trait) => ProviderFilter(
    tags: tags,
    traits: toggled(traits, trait),
    makers: makers,
  );

  ProviderFilter toggleMaker(String maker) => ProviderFilter(
    tags: tags,
    traits: traits,
    makers: toggled(makers, maker),
  );
}

Set<T> toggled<T>(Set<T> set, T item) =>
    set.contains(item) ? ({...set}..remove(item)) : {...set, item};

List<LlmProvider> providerOffers() {
  final offers = <LlmProvider>[
    ...llmProviderPresets,
    ...cliProviderPresets.where((cli) => cli.supported),
  ];
  return [
    for (final maker in makersOf(offers))
      ...offers.where((offer) => offer.maker == maker),
  ];
}

/// The companies behind [offers], in the order they first appear.
List<String> makersOf(Iterable<LlmProvider> offers) =>
    {for (final offer in offers) offer.maker}.toList();
